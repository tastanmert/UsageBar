use super::*;
use crate::tokenstats::TestHost;

/// Written by the Swift engine's own `JSONEncoder` (the cache shape every installed app has).
const SWIFT_CACHE: &str = include_str!("../../tests/fixtures/token-stats-swift-v6.json");

#[test]
fn reads_the_cache_the_swift_engine_wrote() {
    let mut cache: Cache = serde_json::from_str(SWIFT_CACHE).unwrap();
    // A version 6 cache predates the model columns: it reads (they default) and is then rescanned.
    assert_eq!(cache.version, 6);
    assert!(!cache.is_current("Asia/Taipei"));
    cache.version = CURRENT_VERSION;
    assert!(cache.is_current("Asia/Taipei"));
    assert_eq!(cache.files.len(), 3);
    let s1 = &cache.files["/h/.claude/projects/-w-a/s1.jsonl"];
    assert_eq!((s1.provider.as_str(), s1.size, s1.modified), ("claude", 1234, 1759494000.123456));
    assert_eq!(s1.buckets[0], Bucket { day: 20454, project: "/w/a".into(),
                                       totals: Totals { input: 10, cache_write: 1, cache_read: 2, output: 5, cache_write_1h: 0 },
                                       ..Default::default() });
    let samples = merge(&cache.files);
    assert_eq!(samples.len(), 3);
    assert_eq!(samples[2].totals.output, 8 + 0);
    // And what this writes reads back the same.
    let again: Cache = serde_json::from_slice(&serde_json::to_vec(&cache).unwrap()).unwrap();
    assert_eq!(again.files["/h/.claude/projects/-w-a/s1.jsonl"].buckets, s1.buckets);
}

struct Home {
    root: String,
}

impl Drop for Home {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

fn usage(ts: &str, out: i64) -> String {
    format!("{{\"cwd\":\"/p\",\"timestamp\":\"{ts}\",\"message\":{{\"usage\":{{\"output_tokens\":{out}}}}}}}\n")
}

#[test]
fn rescans_only_what_changed() {
    let root = std::env::temp_dir().join(format!("usagebar-engine-{}", std::process::id())).to_string_lossy().into_owned();
    let home = Home { root: root.clone() };
    std::fs::create_dir_all(format!("{root}/.claude/projects/-p")).unwrap();
    std::fs::create_dir_all(format!("{root}/.codex/sessions/2026/01/02")).unwrap();
    let a = format!("{root}/.claude/projects/-p/a.jsonl");
    let b = format!("{root}/.claude/projects/-p/b.jsonl");
    std::fs::write(&a, usage("2026-01-01T00:00:00Z", 5)).unwrap();
    std::fs::write(&b, usage("2026-01-02T00:00:00Z", 7)).unwrap();
    std::fs::write(format!("{root}/.codex/sessions/2026/01/02/rollout-1.jsonl"), "").unwrap();

    let input = |zone: &str| ScanInput {
        home: root.clone(),
        claude_homes: vec![format!("{root}/.claude")],
        codex_homes: vec![format!("{root}/.codex")],
        zone: zone.into(),
        cache_path: format!("{root}/.usagebar/token-stats.json"),
    };
    let host = TestHost::at(0);
    let engine = Engine::default();
    let first = engine.scan(&input("UTC"), &host);
    assert_eq!((first.files_seen, first.files_reparsed), (3, 3));
    assert_eq!(first.samples.iter().map(|s| (s.day, s.totals.output)).collect::<Vec<_>>(), vec![(20454, 5), (20455, 7)]);
    assert_eq!(engine.scan(&input("UTC"), &host).files_reparsed, 0);
    // A fresh engine starts from the disk cache.
    assert_eq!(Engine::default().scan(&input("UTC"), &host).files_reparsed, 0);

    std::fs::write(&a, usage("2026-01-01T00:00:00Z", 50)).unwrap();
    let changed = engine.scan(&input("UTC"), &host);
    assert_eq!(changed.files_reparsed, 1);
    assert_eq!(changed.samples[0].totals.output, 50);

    std::fs::remove_file(&b).unwrap();
    let removed = engine.scan(&input("UTC"), &host);
    assert_eq!((removed.files_seen, removed.samples.len()), (2, 1));

    // Another zone discards every entry.
    assert_eq!(engine.scan(&input("Asia/Taipei"), &host).files_reparsed, 2);
    drop(home);
}

/// A transcript past `REMEMBER_FROM` is read on from where the last scan stopped; what it counts
/// has to be what an engine that reads it whole counts, also after it was cut and in another zone.
#[test]
fn a_large_file_that_grows_counts_like_a_whole_read() {
    use std::io::Write;
    let root = std::env::temp_dir().join(format!("usagebar-engine-large-{}", std::process::id())).to_string_lossy().into_owned();
    let home = Home { root: root.clone() };
    std::fs::create_dir_all(format!("{root}/.claude/projects/-p")).unwrap();
    let path = format!("{root}/.claude/projects/-p/a.jsonl");
    let input = |zone: &str, cache: &str| ScanInput {
        home: root.clone(),
        claude_homes: vec![format!("{root}/.claude")],
        codex_homes: vec![],
        zone: zone.into(),
        cache_path: format!("{root}/.usagebar/{cache}.json"),
    };
    let host = TestHost::at(0);
    let engine = Engine::default();
    let total = |zone: &str, step: &str| {
        let grown = engine.scan(&input(zone, "kept"), &host).samples;
        let whole = Engine::default().scan(&input(zone, step), &host).samples;
        let cells = |s: &[crate::tokenstats::Sample]| s.iter().map(|s| (s.day, s.totals.output)).collect::<Vec<_>>();
        assert_eq!(cells(&grown), cells(&whole), "{step}");
        grown.iter().map(|s| s.totals.output).sum::<i64>()
    };
    let filler = format!("{{\"text\":\"{}\"}}\n", "x".repeat(REMEMBER_FROM as usize + 100));
    std::fs::write(&path, format!("{}{filler}", usage("2026-01-01T00:00:00Z", 5))).unwrap();
    assert_eq!(total("UTC", "first"), 5);
    assert_eq!(engine.state.lock().unwrap().readings.len(), 1);
    let append = |s: &str| std::fs::OpenOptions::new().append(true).open(&path).unwrap().write_all(s.as_bytes()).unwrap();
    append(&usage("2026-01-02T00:00:00Z", 7));
    assert_eq!(total("UTC", "grown"), 12);
    append(&usage("2026-01-02T23:30:00Z", 11));
    assert_eq!(total("Asia/Taipei", "zone"), 23);
    std::fs::write(&path, usage("2026-01-03T00:00:00Z", 2)).unwrap();
    assert_eq!(total("Asia/Taipei", "cut"), 2);
    assert!(engine.state.lock().unwrap().readings.is_empty());
    std::fs::remove_file(&path).unwrap();
    assert_eq!(total("Asia/Taipei", "gone"), 0);
    drop(home);
}

#[test]
fn a_new_project_counts_a_large_file_again() {
    use std::io::Write;
    let root = std::env::temp_dir().join(format!("usagebar-engine-project-{}", std::process::id())).to_string_lossy().into_owned();
    let home = Home { root: root.clone() };
    std::fs::create_dir_all(format!("{root}/.claude/projects/-p")).unwrap();
    std::fs::create_dir_all(format!("{root}/workspace/client/site")).unwrap();
    let path = format!("{root}/.claude/projects/-p/a.jsonl");
    let input = ScanInput {
        home: root.clone(),
        claude_homes: vec![format!("{root}/.claude")],
        codex_homes: vec![],
        zone: "UTC".into(),
        cache_path: format!("{root}/.usagebar/kept.json"),
    };
    let host = TestHost::at(0);
    let engine = Engine::default();
    let projects = || {
        let mut names: Vec<_> = engine.scan(&input, &host).samples.into_iter().map(|s| (s.project.replace(&format!("{root}/workspace/"), ""), s.totals.output)).collect();
        names.sort();
        names
    };
    let line = |ts: &str, out: i64| usage(ts, out).replace("/p", &format!("{root}/workspace/client/site"));
    let filler = format!("{{\"text\":\"{}\"}}\n", "x".repeat(REMEMBER_FROM as usize + 100));
    std::fs::write(&path, format!("{}{filler}", line("2026-01-01T00:00:00Z", 5))).unwrap();
    assert_eq!(projects(), [("client".to_string(), 5)]);
    std::fs::create_dir_all(format!("{root}/workspace/client/site/.git")).unwrap();
    std::fs::OpenOptions::new().append(true).open(&path).unwrap().write_all(line("2026-01-01T01:00:00Z", 7).as_bytes()).unwrap();
    assert_eq!(projects(), [("client/site".to_string(), 12)]);
    drop(home);
}

#[test]
fn an_old_version_is_discarded() {
    let mut cache: Cache = serde_json::from_str(SWIFT_CACHE).unwrap();
    cache.version = 5;
    assert!(!cache.is_current("Asia/Taipei"));
    assert!(!Cache::current("UTC", BTreeMap::new()).is_current("Asia/Taipei"));
}
