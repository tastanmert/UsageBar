//! One transcript file to per (day, project) token buckets. Ported from TokenStatsParser.swift:
//! each line is rejected by a substring test before any parsing, malformed lines are skipped in
//! silence, and nothing but the numeric fields, the cwd and the timestamp is ever converted.

use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom};

use memchr::memmem::Finder;

use super::day::Stamper;
use super::json_scan::Scan;
use super::project_map::ProjectMap;
use super::{Bucket, Host, Totals, OTHER_KEY};

pub const CLAUDE: &str = "claude";
pub const CODEX: &str = "codex";

/// One whole file, read once.
pub fn buckets(path: &str, provider: &str, map: &ProjectMap, host: &dyn Host) -> Vec<Bucket> {
    Reading::advance(None, path, provider, map, host).map_or_else(Vec::new, |(buckets, _)| buckets)
}

/// How much of a transcript is held at once. A live session's file reaches gigabytes, and reading
/// one whole put all of it in memory (2 GB peaks, 2026-12-25).
const BLOCK: usize = 4 << 20;
/// How many bytes before `Reading::offset` must be unchanged for the reading to carry on.
const ANCHOR: u64 = 4096;

/// One file read as far as its last whole line, and everything the next line depends on, so a file
/// that grew is read from where the last reading stopped. Transcripts are append-only; one that was
/// cut or rewritten fails the anchor and is read from the start. What was already read keeps the
/// project it was given, as an unchanged file's cache entry does.
#[derive(Clone, Default)]
pub struct Reading {
    offset: u64,
    /// Fingerprint of the bytes just before `offset`.
    anchor: u64,
    claude: ClaudeState,
    codex: CodexState,
    out: Accumulator,
}

impl Reading {
    /// Reads what `path` holds past `known` (the whole file without one) and returns its buckets
    /// with the reading to carry on from. None when the file cannot be read.
    pub fn advance(known: Option<Reading>, path: &str, provider: &str, map: &ProjectMap, host: &dyn Host)
        -> Option<(Vec<Bucket>, Reading)> {
        let mut file = std::fs::File::open(path).ok()?;
        let mut reading = known.filter(|r| r.offset > 0 && anchor(&mut file, r.offset) == Some(r.anchor))
            .unwrap_or_default();
        file.seek(SeekFrom::Start(reading.offset)).ok()?;

        let mut held: Vec<u8> = vec![];
        loop {
            let before = held.len();
            let got = file.by_ref().take(BLOCK as u64).read_to_end(&mut held).ok()?;
            if got == 0 {
                break;
            }
            // Whole lines only. The search skips what an earlier block already found none in.
            if let Some(i) = memchr::memrchr(b'\n', &held[before..]) {
                let whole = before + i + 1;
                reading.feed(&held[..whole], provider, map, host);
                reading.offset += whole as u64;
                held.drain(..whole);
            }
        }
        reading.anchor = anchor(&mut file, reading.offset).unwrap_or(0);

        // A last line without its newline counts in the answer and is read again next time.
        let mut buckets = if held.is_empty() {
            reading.out.buckets()
        } else {
            let mut whole = reading.clone();
            whole.feed(&held, provider, map, host);
            whole.out.buckets()
        };
        let subagent = path.contains("/subagents/");
        for b in &mut buckets {
            b.subagent = subagent;
        }
        Some((buckets, reading))
    }

    pub fn offset(&self) -> u64 {
        self.offset
    }

    fn feed(&mut self, raw: &[u8], provider: &str, map: &ProjectMap, host: &dyn Host) {
        match provider {
            CLAUDE => read_claude(raw, map, host, &mut self.claude, &mut self.out),
            CODEX => read_codex(raw, map, host, &mut self.codex, &mut self.out),
            _ => {}
        }
    }
}

fn anchor(file: &mut std::fs::File, offset: u64) -> Option<u64> {
    let length = offset.min(ANCHOR);
    file.seek(SeekFrom::Start(offset - length)).ok()?;
    let mut bytes = vec![0; length as usize];
    file.read_exact(&mut bytes).ok()?;
    Some(fingerprint(&bytes))
}

#[cfg(test)]
pub fn buckets_of(raw: &[u8], provider: &str, map: &ProjectMap, host: &dyn Host) -> Vec<Bucket> {
    let mut reading = Reading::default();
    reading.feed(raw, provider, map, host);
    reading.out.buckets()
}

/// The highest usage each turn (by its `message.id`) has reached so far.
type ClaudeState = HashMap<u64, Totals>;

#[derive(Clone)]
struct CodexState {
    project: String,
    model: String,
    previous: Option<Counters>,
}

impl Default for CodexState {
    fn default() -> Self {
        CodexState { project: OTHER_KEY.to_string(), model: String::new(), previous: None }
    }
}

/// Claude Code: usage on `message.usage`, cwd and timestamp at the top level. One turn is written
/// as several lines sharing a `message.id`, each restating the usage so far, so a turn counts as
/// the highest value each column reached (per file: see TokenStatsParser.swift for why).
fn read_claude(raw: &[u8], map: &ProjectMap, host: &dyn Host, counted: &mut ClaudeState, out: &mut Accumulator) {
    let scan = Scan { bytes: raw };
    let usage_needle = Finder::new(b"\"usage\"");
    let mut stamper = Stamper::new(host);
    let mut projects = KeyMemo::new(map);
    let mut models = ModelMemo::default();

    for_each_line(raw, |line| {
        if !contains(&usage_needle, &raw[line.clone()]) {
            return;
        }
        let (mut cwd, mut timestamp, mut message) = (None, None, None);
        scan.for_each_member(line, |k, v| {
            if scan.key_is(&k, b"cwd") {
                cwd = Some(v);
            } else if scan.key_is(&k, b"timestamp") {
                timestamp = Some(v);
            } else if scan.key_is(&k, b"message") {
                message = Some(v);
            }
        });
        let (Some(message), Some(timestamp)) = (message, timestamp) else { return };
        let Some(day) = stamper.day_from_iso(raw, timestamp) else { return };

        let (mut usage, mut message_id, mut model) = (None, None, None);
        scan.for_each_member(message, |k, v| {
            if scan.key_is(&k, b"usage") {
                usage = Some(v);
            } else if scan.key_is(&k, b"id") {
                message_id = Some(v);
            } else if scan.key_is(&k, b"model") {
                model = Some(v);
            }
        });
        let Some(usage) = usage else { return };

        let mut totals = Totals::default();
        scan.for_each_member(usage, |k, v| {
            if scan.key_is(&k, b"input_tokens") {
                totals.input = scan.int64(v).unwrap_or(0);
            } else if scan.key_is(&k, b"cache_creation") {
                totals.cache_write_1h = scan.member(b"ephemeral_1h_input_tokens", v)
                    .and_then(|n| scan.int64(n)).unwrap_or(0);
            } else if scan.key_is(&k, b"cache_creation_input_tokens") {
                totals.cache_write = scan.int64(v).unwrap_or(0);
            } else if scan.key_is(&k, b"cache_read_input_tokens") {
                totals.cache_read = scan.int64(v).unwrap_or(0);
            } else if scan.key_is(&k, b"output_tokens") {
                totals.output = scan.int64(v).unwrap_or(0);
            }
        });
        if totals.is_empty() {
            return;
        }
        // No id (older transcripts): counted whole, the safer error.
        let mut turn = 1;
        if let Some(id) = message_id {
            let key = fingerprint(&raw[id]);
            turn = i64::from(!counted.contains_key(&key));
            let added = counted.entry(key).or_default().raise(&totals);
            if added.is_empty() {
                return;
            }
            totals = added;
        }
        let model = models.name(&scan, model);
        let project = projects.key(&scan, cwd);
        out.add(&totals, day, project, model, turn);
    });
}

/// Codex: the cwd is on the `session_meta` line, and `total_token_usage` is cumulative for the
/// session, so consecutive differences are taken; a total that moved backwards is a fresh counter.
/// Codex counts cached tokens inside `input_tokens`, so they are subtracted out.
fn read_codex(raw: &[u8], map: &ProjectMap, host: &dyn Host, state: &mut CodexState, out: &mut Accumulator) {
    let scan = Scan { bytes: raw };
    let token_needle = Finder::new(b"token_count");
    let cwd_needle = Finder::new(b"\"cwd\"");
    let mut stamper = Stamper::new(host);
    let mut projects = KeyMemo::new(map);

    for_each_line(raw, |line| {
        let bytes = &raw[line.clone()];
        if !contains(&token_needle, bytes) && !contains(&cwd_needle, bytes) {
            return;
        }
        let (mut kind, mut timestamp, mut payload) = (None, None, None);
        scan.for_each_member(line, |k, v| {
            if scan.key_is(&k, b"type") {
                kind = Some(v);
            } else if scan.key_is(&k, b"timestamp") {
                timestamp = Some(v);
            } else if scan.key_is(&k, b"payload") {
                payload = Some(v);
            }
        });
        let Some(payload) = payload else { return };

        if let Some(kind) = kind {
            if &raw[kind.clone()] == b"\"session_meta\"" {
                state.project = projects.key(&scan, scan.member(b"cwd", payload)).to_string();
                return;
            }
            if &raw[kind] == b"\"turn_context\"" {
                if let Some(name) = scan.member(b"model", payload).and_then(|v| scan.string(v)) {
                    state.model = name;
                }
                return;
            }
        }

        let (mut payload_type, mut info) = (None, None);
        scan.for_each_member(payload, |k, v| {
            if scan.key_is(&k, b"type") {
                payload_type = Some(v);
            } else if scan.key_is(&k, b"info") {
                info = Some(v);
            }
        });
        let Some(payload_type) = payload_type else { return };
        if &raw[payload_type] != b"\"token_count\"" {
            return;
        }
        let Some(info) = info else { return };
        let Some(usage) = scan.member(b"total_token_usage", info) else { return };
        let Some(timestamp) = timestamp else { return };
        let Some(day) = stamper.day_from_iso(raw, timestamp) else { return };

        let mut current = Counters::default();
        scan.for_each_member(usage, |k, v| {
            if scan.key_is(&k, b"input_tokens") {
                current.input = scan.int64(v).unwrap_or(0);
            } else if scan.key_is(&k, b"cached_input_tokens") {
                current.cached = scan.int64(v).unwrap_or(0);
            } else if scan.key_is(&k, b"cache_write_input_tokens") {
                current.cache_write = scan.int64(v).unwrap_or(0);
            } else if scan.key_is(&k, b"output_tokens") {
                current.output = scan.int64(v).unwrap_or(0);
            }
        });
        let delta = current.delta(state.previous.as_ref());
        state.previous = Some(current);
        if delta.is_empty() {
            return;
        }
        out.add(&delta, day, &state.project, &state.model, 1);
    });
}

#[derive(Clone, Copy, Default)]
struct Counters {
    input: i64, // includes the cached part
    cached: i64,
    cache_write: i64,
    output: i64, // includes reasoning
}

impl Counters {
    fn delta(&self, previous: Option<&Counters>) -> Totals {
        match previous {
            Some(p) if self.input >= p.input && self.cached >= p.cached
                && self.cache_write >= p.cache_write && self.output >= p.output =>
            {
                let fresh = (self.input - p.input) - (self.cached - p.cached);
                Totals {
                    input: fresh.max(0),
                    cache_write: self.cache_write - p.cache_write,
                    cache_read: self.cached - p.cached,
                    output: self.output - p.output,
                    cache_write_1h: 0,
                }
            }
            _ => Totals {
                input: (self.input - self.cached).max(0),
                cache_write: self.cache_write,
                cache_read: self.cached,
                output: self.output,
                cache_write_1h: 0,
            },
        }
    }
}

/// Splits on `\n` only; empty lines are skipped, a last line without a newline is read.
fn for_each_line(raw: &[u8], mut body: impl FnMut(std::ops::Range<usize>)) {
    let mut start = 0;
    while start < raw.len() {
        let end = memchr::memchr(b'\n', &raw[start..]).map_or(raw.len(), |i| start + i);
        if end > start {
            body(start..end);
        }
        start = end + 1;
    }
}

fn contains(needle: &Finder, hay: &[u8]) -> bool {
    needle.find(hay).is_some()
}

/// 64-bit FNV-1a over a value's raw bytes (quotes included): the dedupe key for `message.id`.
fn fingerprint(bytes: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for &b in bytes {
        hash ^= u64::from(b);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

/// Remembers the last cwd's raw bytes so a file whose lines share one cwd converts it once.
struct KeyMemo<'m> {
    map: &'m ProjectMap,
    last_bytes: Vec<u8>,
    last_key: String,
}

impl<'m> KeyMemo<'m> {
    fn new(map: &'m ProjectMap) -> Self {
        KeyMemo { map, last_bytes: vec![], last_key: OTHER_KEY.to_string() }
    }

    fn key(&mut self, scan: &Scan, range: Option<std::ops::Range<usize>>) -> &str {
        let Some(range) = range else { return OTHER_KEY };
        let bytes = &scan.bytes[range.clone()];
        if self.last_bytes != bytes {
            self.last_bytes = bytes.to_vec();
            self.last_key = self.map.key_for_cwd(scan.string(range).as_deref());
        }
        &self.last_key
    }
}

/// Remembers the last model's raw bytes, for the reason `KeyMemo` remembers the cwd.
#[derive(Default)]
struct ModelMemo {
    last_bytes: Vec<u8>,
    last: String,
}

impl ModelMemo {
    fn name(&mut self, scan: &Scan, range: Option<std::ops::Range<usize>>) -> &str {
        let Some(range) = range else { return "" };
        let bytes = &scan.bytes[range.clone()];
        if self.last_bytes != bytes {
            self.last_bytes = bytes.to_vec();
            self.last = scan.string(range).unwrap_or_default();
        }
        &self.last
    }
}

#[derive(Clone, Default)]
struct Accumulator {
    cells: HashMap<(i64, String, String), (Totals, i64)>,
}

impl Accumulator {
    fn add(&mut self, totals: &Totals, day: i64, project: &str, model: &str, turns: i64) {
        let cell = self.cells.entry((day, project.to_string(), model.to_string())).or_default();
        cell.0.add(totals);
        cell.1 += turns;
    }

    /// Sorted so a re-scan of an unchanged file produces an identical cache entry.
    fn buckets(&self) -> Vec<Bucket> {
        let mut out: Vec<Bucket> = self.cells.iter()
            .map(|((day, project, model), (totals, turns))| Bucket {
                day: *day, project: project.clone(), totals: *totals, model: model.clone(), subagent: false, turns: *turns,
            })
            .collect();
        out.sort_by(|a, b| (a.day, &a.project, &a.model).cmp(&(b.day, &b.project, &b.model)));
        out
    }
}

#[cfg(test)]
#[path = "parser_tests.rs"]
mod tests;
