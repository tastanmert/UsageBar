use super::*;
use crate::tokenstats::TestHost;

const JAN1: i64 = 20_454; // 2026-01-01

fn read(provider: &str, text: &str) -> Vec<(i64, String, Totals)> {
    let host = TestHost::at(8 * 3600);
    // No workspace folder: every cwd is its own project.
    let map = ProjectMap::build("/nonexistent-usagebar-home", &host);
    buckets_of(text.as_bytes(), provider, &map, &host).into_iter().map(|b| (b.day, b.project, b.totals)).collect()
}

fn t(input: i64, cache_write: i64, cache_read: i64, output: i64) -> Totals {
    Totals { input, cache_write, cache_read, output, cache_write_1h: 0 }
}

#[test]
fn restated_turn_counts_peak() {
    let text = r#"{"cwd":"/p","timestamp":"2026-01-01T15:00:00Z","message":{"id":"m1","usage":{"input_tokens":10,"output_tokens":1}}}
{"cwd":"/p","timestamp":"2026-01-01T15:00:01Z","message":{"id":"m1","usage":{"input_tokens":10,"output_tokens":5}}}
{"cwd":"/p","timestamp":"2026-01-01T15:00:02Z","message":{"id":"m1","usage":{"input_tokens":10,"cache_read_input_tokens":3,"output_tokens":4}}}
{"cwd":"/p","timestamp":"2026-01-01T15:00:03Z","message":{"id":"m2","usage":{"output_tokens":2}}}
"#;
    assert_eq!(read(CLAUDE, text), vec![(JAN1, "/p".into(), t(10, 0, 3, 7))]);
}

#[test]
fn lines_without_an_id_count_whole_and_split_at_local_midnight() {
    // 16:30Z is 00:30 the next day at +08:00. The cut last line has no `message`.
    let text = "{\"cwd\":\"/p\",\"timestamp\":\"2026-01-01T15:59:59Z\",\"message\":{\"usage\":{\"input_tokens\":2,\"output_tokens\":2}}}\n\
                \n\
                {\"cwd\":\"/p\",\"timestamp\":\"2026-01-01T16:30:00Z\",\"message\":{\"usage\":{\"input_tokens\":2,\"output_tokens\":2}}}\r\n\
                {\"cwd\":\"/p\",\"timestamp\":\"2026-01-01T16:31:00Z\",\"message\":{\"usage\":{\"cache_creation_input_tokens\":9}}}\n\
                {\"cwd\":\"/p\",\"timestamp\":\"2026-01-01T16:40:00Z\",\"mess";
    assert_eq!(read(CLAUDE, text), vec![
        (JAN1, "/p".into(), t(2, 0, 0, 2)),
        (JAN1 + 1, "/p".into(), t(2, 9, 0, 2)),
    ]);
}

#[test]
fn codex_takes_differences_and_restarts_on_a_backwards_total() {
    let line = |ts: &str, i: i64, c: i64, o: i64| format!(
        r#"{{"timestamp":"{ts}","type":"event_msg","payload":{{"type":"token_count","info":{{"total_token_usage":{{"input_tokens":{i},"cached_input_tokens":{c},"output_tokens":{o}}}}}}}}}"#);
    let text = [
        line("2026-01-02T01:00:00Z", 100, 40, 10), // before the cwd is known: Other
        r#"{"timestamp":"2026-01-02T01:30:00Z","type":"session_meta","payload":{"cwd":"/q","id":"x"}}"#.to_string(),
        line("2026-01-02T02:00:00Z", 150, 60, 15),
        line("2026-01-02T02:30:00Z", 150, 60, 15), // no change: nothing
        line("2026-01-02T03:00:00Z", 20, 5, 3),    // backwards: a fresh counter
    ].join("\n");
    assert_eq!(read(CODEX, &text), vec![
        (JAN1 + 1, "".into(), t(60, 0, 40, 10)),
        (JAN1 + 1, "/q".into(), t(30 + 15, 0, 20 + 5, 5 + 3)),
    ]);
}

#[test]
fn unknown_providers_and_empty_input_read_nothing() {
    assert!(read("gemini", r#"{"usage":1}"#).is_empty());
    assert!(read(CLAUDE, "").is_empty());
}

#[test]
fn claude_cells_split_by_model_and_keep_the_one_hour_write() {
    let text = r#"{"cwd":"/p","timestamp":"2026-01-01T15:00:00Z","message":{"id":"m1","model":"claude-opus-5-5","usage":{"input_tokens":1,"cache_creation_input_tokens":30,"cache_creation":{"ephemeral_5m_input_tokens":10,"ephemeral_1h_input_tokens":20},"output_tokens":1}}}
{"cwd":"/p","timestamp":"2026-01-01T15:00:01Z","message":{"id":"m1","model":"claude-opus-5-5","usage":{"input_tokens":1,"cache_creation_input_tokens":30,"cache_creation":{"ephemeral_5m_input_tokens":10,"ephemeral_1h_input_tokens":20},"output_tokens":4}}}
{"cwd":"/p","timestamp":"2026-01-01T15:00:02Z","message":{"id":"m2","model":"claude-sonnet-5","usage":{"output_tokens":2}}}
"#;
    let host = TestHost::at(8 * 3600);
    let map = ProjectMap::build("/nonexistent-usagebar-home", &host);
    let got = buckets_of(text.as_bytes(), CLAUDE, &map, &host);
    assert_eq!(got.len(), 2);
    assert_eq!((got[0].model.as_str(), got[0].turns), ("claude-opus-5-5", 1));
    assert_eq!(got[0].totals, Totals { input: 1, cache_write: 30, cache_read: 0, output: 4, cache_write_1h: 20 });
    assert_eq!((got[1].model.as_str(), got[1].turns, got[1].totals.output), ("claude-sonnet-5", 1, 2));
}

#[test]
fn codex_cells_carry_the_turn_context_model() {
    let text = [
        r#"{"timestamp":"2026-01-02T01:30:00Z","type":"session_meta","payload":{"cwd":"/q","id":"x"}}"#,
        r#"{"timestamp":"2026-01-02T01:31:00Z","type":"turn_context","payload":{"cwd":"/q","model":"gpt-6-astra"}}"#,
        r#"{"timestamp":"2026-01-02T02:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10,"cached_input_tokens":0,"output_tokens":1}}}}"#,
    ].join("\n");
    let host = TestHost::at(8 * 3600);
    let map = ProjectMap::build("/nonexistent-usagebar-home", &host);
    let got = buckets_of(text.as_bytes(), CODEX, &map, &host);
    assert_eq!((got.len(), got[0].model.as_str(), got[0].project.as_str()), (1, "gpt-6-astra", "/q"));
}

/// A file on disk that is removed when the test ends.
struct Transcript(String);

impl Transcript {
    fn new(name: &str) -> Self {
        let path = std::env::temp_dir().join(format!("usagebar-reading-{name}-{}.jsonl", std::process::id()));
        Transcript(path.to_string_lossy().into_owned())
    }

    fn append(&self, text: &str) {
        use std::io::Write;
        std::fs::OpenOptions::new().create(true).append(true).open(&self.0).unwrap().write_all(text.as_bytes()).unwrap();
    }
}

impl Drop for Transcript {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

fn claude_turn(id: &str, second: i64, out: i64, padding: usize) -> String {
    format!("{{\"cwd\":\"/p\",\"timestamp\":\"2026-01-01T15:00:{second:02}Z\",\"pad\":\"{}\",\"message\":{{\"id\":\"{id}\",\"usage\":{{\"output_tokens\":{out}}}}}}}\n",
            "x".repeat(padding))
}

/// Every step's answer must be the one a fresh read of the whole file gives.
fn carries_on(name: &str, provider: &str, steps: &[String]) {
    let host = TestHost::at(8 * 3600);
    let map = ProjectMap::build("/nonexistent-usagebar-home", &host);
    let file = Transcript::new(name);
    let mut known = None;
    for (i, step) in steps.iter().enumerate() {
        file.append(step);
        let from = known.as_ref().map_or(0, Reading::offset);
        let (got, reading) = Reading::advance(known, &file.0, provider, &map, &host).unwrap();
        assert_eq!(got, buckets(&file.0, provider, &map, &host), "step {i}");
        assert_eq!(got, buckets_of(&std::fs::read(&file.0).unwrap(), provider, &map, &host), "step {i}, whole");
        assert!(reading.offset() >= from, "step {i} went back");
        known = Some(reading);
    }
}

#[test]
fn a_grown_file_reads_like_a_whole_one() {
    let half = claude_turn("m3", 4, 9, 0);
    let (first, second) = half.split_at(half.len() / 2);
    carries_on("claude", CLAUDE, &[
        claude_turn("m1", 0, 5, 0),
        // The same turn restated after the first reading stopped: raised, not counted twice.
        claude_turn("m1", 1, 8, 0) + &claude_turn("m2", 2, 3, 0),
        // Cut in the middle of a line, then finished; then a whole last line with no newline yet.
        first.to_string(),
        second.to_string() + claude_turn("m4", 5, 7, 0).trim_end(),
        "\n".into(),
        // Longer than a block, so the line spans several reads.
        claude_turn("m5", 6, 11, BLOCK * 2 + 17) + &claude_turn("m5", 7, 12, 0),
        String::new(),
    ]);
}

#[test]
fn a_grown_codex_file_keeps_its_counter_project_and_model() {
    let count = |s: i64, input: i64, out: i64| format!("{{\"timestamp\":\"2026-01-01T15:00:{s:02}Z\",\"type\":\"event_msg\",\"payload\":{{\"type\":\"token_count\",\"info\":{{\"total_token_usage\":{{\"input_tokens\":{input},\"output_tokens\":{out}}}}}}}}}\n");
    carries_on("codex", CODEX, &[
        "{\"type\":\"session_meta\",\"payload\":{\"cwd\":\"/p\"}}\n{\"type\":\"turn_context\",\"payload\":{\"cwd\":\"/p\",\"model\":\"m\"}}\n".into(),
        count(1, 10, 2),
        count(2, 30, 5) + &count(3, 31, 9),
        count(4, 4, 1),
    ]);
}

#[test]
fn a_rewritten_file_is_read_from_the_start() {
    let host = TestHost::at(0);
    let map = ProjectMap::build("/nonexistent-usagebar-home", &host);
    let file = Transcript::new("rewritten");
    file.append(&(claude_turn("m1", 0, 5, 0) + &claude_turn("m2", 1, 6, 0)));
    let (_, known) = Reading::advance(None, &file.0, CLAUDE, &map, &host).unwrap();
    // Cut back to its first turn, then grown past where the reading stopped.
    std::fs::write(&file.0, claude_turn("m1", 0, 5, 0) + &claude_turn("m9", 2, 100, 300)).unwrap();
    let (got, again) = Reading::advance(Some(known.clone()), &file.0, CLAUDE, &map, &host).unwrap();
    assert_eq!(got[0].totals.output, 105);
    // Shorter than the reading, and gone.
    std::fs::write(&file.0, claude_turn("m1", 0, 5, 0)).unwrap();
    assert_eq!(Reading::advance(Some(again.clone()), &file.0, CLAUDE, &map, &host).unwrap().0[0].totals.output, 5);
    std::fs::remove_file(&file.0).unwrap();
    assert!(Reading::advance(Some(again), &file.0, CLAUDE, &map, &host).is_none());
}
