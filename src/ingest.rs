use crate::cli::Config;
use crate::matcher::{MatchScratch, RuleSet};
use crate::timeparse::{TimeCache, TimeKind};
use bzip2_rs::DecoderReader as Bz2Decoder;
use flate2::read::MultiGzDecoder;
use memchr::memchr_iter;
use memmap2::Mmap;
use std::collections::HashMap;
use std::fs::File;
use std::io::{self, BufRead, BufReader, Read};
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TriggerRef {
    None,
    Main(u32),
    StanzaStarter(u32),
    StanzaItem { stanza_idx: u16, rule_idx: u16 },
}

#[derive(Clone, Copy)]
pub struct Entry {
    pub trigger: TriggerRef,
    pub host_id: u32,
    pub host_rank: u32,
    pub seq_no: u64,
    pub timestamp: i64,
    pub file_idx: u32,
    pub resid_start: u32,
    pub resid_len: u32,
}

#[derive(Default, Clone, Copy)]
pub struct LogStats {
    pub read: u64,
    pub poorly_formed: u64,
    pub unvetted: u64,
    pub outside_window: u64,
    pub dropped: u64,
    pub flattened: u64,
    pub output: u64,
}

pub struct HostTable {
    pub names: Vec<String>,
    pub ranks: Vec<u32>,
    pub max_len: usize,
    index: HashMap<String, u32>,
}

impl HostTable {
    pub fn new() -> Self {
        Self {
            names: Vec::new(),
            ranks: Vec::new(),
            max_len: 0,
            index: HashMap::with_capacity(32),
        }
    }

    pub fn intern_bytes(&mut self, bytes: &[u8]) -> u32 {
        let s = String::from_utf8_lossy(bytes);
        if let Some(&id) = self.index.get(s.as_ref()) {
            return id;
        }
        let owned = s.into_owned();
        self.intern_string(owned)
    }

    pub fn intern_string(&mut self, name: String) -> u32 {
        if let Some(&id) = self.index.get(&name) {
            return id;
        }
        let id = self.names.len() as u32;
        if name.len() > self.max_len {
            self.max_len = name.len();
        }
        self.index.insert(name.clone(), id);
        self.names.push(name);
        id
    }

    pub fn compute_ranks(&mut self) {
        let n = self.names.len();
        if n == 0 {
            self.ranks.clear();
            return;
        }
        let mut order: Vec<usize> = (0..n).collect();
        order.sort_unstable_by(|&a, &b| self.names[a].cmp(&self.names[b]));
        self.ranks = vec![0u32; n];
        for (rank, &id) in order.iter().enumerate() {
            self.ranks[id] = rank as u32;
        }
    }
}

pub struct FileResult {
    pub entries: Vec<Entry>,
    pub arena: Vec<u8>,
    pub hosts: HostTable,
    pub stats: LogStats,
    pub trigger_hits: Vec<u64>,
    pub failed: bool,
}

#[inline]
fn is_space(b: u8) -> bool {
    matches!(b, b' ' | b'\t' | b'\n' | b'\r' | 0x0b | 0x0c)
}

#[allow(clippy::too_many_arguments)]
fn process_line(
    cfg: &Config,
    triggers: &RuleSet,
    ignores: &RuleSet,
    trig_scratch: &mut MatchScratch,
    ign_scratch: &mut MatchScratch,
    fr: &mut FileResult,
    tc: &mut TimeCache,
    fn_str: &str,
    file_index: u32,
    lineno: usize,
    raw_line: &[u8],
) {
    fr.stats.read += 1;

    let mut end = raw_line.len();
    while end > 0 && is_space(raw_line[end - 1]) {
        end -= 1;
    }
    let line = &raw_line[..end];
    if line.is_empty() {
        fr.stats.unvetted += 1;
        return;
    }

    let first = line[0];
    match cfg.date_kind {
        TimeKind::Usa => {
            if !first.is_ascii_alphabetic() {
                fr.stats.unvetted += 1;
                return;
            }
        }
        TimeKind::Iso => {
            if !first.is_ascii_digit() {
                fr.stats.unvetted += 1;
                return;
            }
        }
    }

    let (when, host_off) = match tc.parse_fast(cfg.date_kind, cfg.year, line) {
        Some(v) => v,
        None => {
            eprintln!("{}: File \"{fn_str}\", line {lineno}: unknown date format.", cfg.me);
            fr.stats.poorly_formed += 1;
            (0i64, line.len().min(16))
        }
    };

    if when > cfg.future_cutoff {
        return;
    }

    if cfg.window > 0 && (when - cfg.incident).abs() > cfg.window {
        fr.stats.outside_window += 1;
        return;
    }

    let mut p = host_off;
    while p < line.len() && !is_space(line[p]) {
        p += 1;
    }
    let host_bytes = &line[host_off..p];
    let resid_off = if p < line.len() { p + 1 } else { p };
    let resid = &line[resid_off..];

    if !ignores.rules.is_empty() && ignores.is_match_with(ign_scratch, resid) {
        fr.stats.dropped += 1;
        return;
    }

    let mut fired = TriggerRef::None;
    let mut keep = cfg.mark_entries;
    if !triggers.rules.is_empty()
        && let Some(idx) = triggers.match_first_with(trig_scratch, resid)
    {
        fr.trigger_hits[idx] += 1;
        fired = TriggerRef::Main(idx as u32);
        keep = true;
    }

    if keep {
        let start = fr.arena.len() as u32;
        fr.arena.extend_from_slice(resid);
        let host_id = fr.hosts.intern_bytes(host_bytes);
        fr.entries.push(Entry {
            trigger: fired,
            host_id,
            host_rank: 0,
            seq_no: ((file_index as u64) << 40) | (lineno as u64),
            timestamp: when,
            file_idx: file_index,
            resid_start: start,
            resid_len: resid.len() as u32,
        });
    }
}

#[allow(clippy::too_many_arguments)]
fn process_reader<R: Read>(
    cfg: &Config,
    triggers: &RuleSet,
    ignores: &RuleSet,
    trig_scratch: &mut MatchScratch,
    ign_scratch: &mut MatchScratch,
    fr: &mut FileResult,
    fn_str: &str,
    file_index: u32,
    reader: R,
) {
    let mut br = BufReader::with_capacity(128 * 1024, reader);
    let mut tc = TimeCache::new();
    let mut buf = Vec::with_capacity(4096);
    let mut lineno = 0usize;

    loop {
        buf.clear();
        match br.read_until(b'\n', &mut buf) {
            Ok(0) => break,
            Ok(_) => {
                lineno += 1;
                process_line(
                    cfg,
                    triggers,
                    ignores,
                    trig_scratch,
                    ign_scratch,
                    fr,
                    &mut tc,
                    fn_str,
                    file_index,
                    lineno,
                    &buf,
                );
            }
            Err(e) => {
                eprintln!("{}: File \"{fn_str}\", line {lineno}: read error; {e}.", cfg.me);
                fr.failed = true;
                break;
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn process_exec_decompressor(
    cfg: &Config,
    triggers: &RuleSet,
    ignores: &RuleSet,
    trig_scratch: &mut MatchScratch,
    ign_scratch: &mut MatchScratch,
    fr: &mut FileResult,
    path: &str,
    file_index: u32,
    prog: &str,
    args: &[&str],
) {
    if let Err(e) = std::fs::metadata(path) {
        eprintln!("{}: File \"{path}\", line 0: could not open file; {e}.", cfg.me);
        fr.failed = true;
        return;
    }

    let mut child = match Command::new(prog)
        .args(args)
        .stdout(Stdio::piped())
        .spawn()
    {
        Ok(c) => c,
        Err(e) => {
            eprintln!("{}: File \"{path}\", line 0: could not spawn {prog}; {e}.", cfg.me);
            fr.failed = true;
            return;
        }
    };

    if let Some(stdout) = child.stdout.take() {
        process_reader(
            cfg,
            triggers,
            ignores,
            trig_scratch,
            ign_scratch,
            fr,
            path,
            file_index,
            stdout,
        );
    }

    match child.wait() {
        Ok(st) if st.success() => {}
        Ok(st) => {
            eprintln!("{}: File \"{path}\", line 0: {prog} exited with {st}.", cfg.me);
            fr.failed = true;
        }
        Err(e) => {
            eprintln!("{}: File \"{path}\", line 0: wait failed; {e}.", cfg.me);
            fr.failed = true;
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn process_one_file_with(
    cfg: &Config,
    triggers: &RuleSet,
    ignores: &RuleSet,
    trig_scratch: &mut MatchScratch,
    ign_scratch: &mut MatchScratch,
    path: &str,
    file_index: u32,
) -> FileResult {
    let mut fr = FileResult {
        entries: Vec::with_capacity(1024),
        arena: Vec::with_capacity(256 * 1024),
        hosts: HostTable::new(),
        stats: LogStats::default(),
        trigger_hits: vec![0u64; triggers.rules.len()],
        failed: false,
    };

    if path == "-" {
        let stdin = io::stdin();
        let locked = stdin.lock();
        process_reader(
            cfg,
            triggers,
            ignores,
            trig_scratch,
            ign_scratch,
            &mut fr,
            path,
            file_index,
            locked,
        );
        return fr;
    }

    let ext = Path::new(path)
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("");

    match ext {
        "gz" => match File::open(path) {
            Ok(f) => {
                let br = BufReader::with_capacity(128 * 1024, f);
                let dec = MultiGzDecoder::new(br);
                process_reader(
                    cfg,
                    triggers,
                    ignores,
                    trig_scratch,
                    ign_scratch,
                    &mut fr,
                    path,
                    file_index,
                    dec,
                );
            }
            Err(e) => {
                eprintln!("{}: File \"{path}\", line 0: could not open file; {e}.", cfg.me);
                fr.failed = true;
            }
        },
        "bz2" => match File::open(path) {
            Ok(f) => {
                let br = BufReader::with_capacity(128 * 1024, f);
                let dec = Bz2Decoder::new(br);
                process_reader(
                    cfg,
                    triggers,
                    ignores,
                    trig_scratch,
                    ign_scratch,
                    &mut fr,
                    path,
                    file_index,
                    dec,
                );
            }
            Err(e) => {
                eprintln!("{}: File \"{path}\", line 0: could not open file; {e}.", cfg.me);
                fr.failed = true;
            }
        },
        "xz" => {
            process_exec_decompressor(
                cfg,
                triggers,
                ignores,
                trig_scratch,
                ign_scratch,
                &mut fr,
                path,
                file_index,
                "xzcat",
                &["--", path],
            );
        }
        "Z" => {
            process_exec_decompressor(
                cfg,
                triggers,
                ignores,
                trig_scratch,
                ign_scratch,
                &mut fr,
                path,
                file_index,
                "zcat",
                &[path],
            );
        }
        _ => match File::open(path) {
            Ok(f) => {
                let meta_len = f.metadata().map(|m| m.len()).unwrap_or(0);
                // Zero-copy mmap fast path for regular non-empty files
                if meta_len > 0 {
                    // SAFETY: File is opened read-only for sequential log scanning.
                    if let Ok(mmap) = unsafe { Mmap::map(&f) } {
                        let data: &[u8] = &mmap;
                        let mut tc = TimeCache::new();
                        let mut start = 0usize;
                        let mut lineno = 0usize;
                        for nl in memchr_iter(b'\n', data) {
                            lineno += 1;
                            process_line(
                                cfg,
                                triggers,
                                ignores,
                                trig_scratch,
                                ign_scratch,
                                &mut fr,
                                &mut tc,
                                path,
                                file_index,
                                lineno,
                                &data[start..nl],
                            );
                            start = nl + 1;
                        }
                        if start < data.len() {
                            lineno += 1;
                            process_line(
                                cfg,
                                triggers,
                                ignores,
                                trig_scratch,
                                ign_scratch,
                                &mut fr,
                                &mut tc,
                                path,
                                file_index,
                                lineno,
                                &data[start..],
                            );
                        }
                        return fr;
                    }
                }
                process_reader(
                    cfg,
                    triggers,
                    ignores,
                    trig_scratch,
                    ign_scratch,
                    &mut fr,
                    path,
                    file_index,
                    f,
                );
            }
            Err(e) => {
                eprintln!("{}: File \"{path}\", line 0: could not open file; {e}.", cfg.me);
                fr.failed = true;
            }
        },
    }

    fr
}

pub fn ingest_files(
    cfg: &Config,
    triggers: &RuleSet,
    ignores: &RuleSet,
    files: &[String],
) -> Vec<FileResult> {
    let has_stdin = files.iter().any(|f| f == "-");
    if files.len() <= 1 || has_stdin {
        let mut trig_scratch = triggers.new_scratch();
        let mut ign_scratch = ignores.new_scratch();
        return files
            .iter()
            .enumerate()
            .map(|(i, path)| {
                process_one_file_with(
                    cfg,
                    triggers,
                    ignores,
                    &mut trig_scratch,
                    &mut ign_scratch,
                    path,
                    i as u32,
                )
            })
            .collect();
    }

    let ncpu = thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(1);
    let workers = files.len().min(ncpu).max(1);
    let next_idx = AtomicUsize::new(0);
    let slots: Vec<std::sync::Mutex<Option<FileResult>>> =
        (0..files.len()).map(|_| std::sync::Mutex::new(None)).collect();

    thread::scope(|s| {
        // Spawn (workers - 1) background threads; main thread works as worker 0.
        for _ in 1..workers {
            s.spawn(|| {
                let mut trig_scratch = triggers.new_scratch();
                let mut ign_scratch = ignores.new_scratch();
                loop {
                    let i = next_idx.fetch_add(1, Ordering::Relaxed);
                    if i >= files.len() {
                        break;
                    }
                    let fr = process_one_file_with(
                        cfg,
                        triggers,
                        ignores,
                        &mut trig_scratch,
                        &mut ign_scratch,
                        &files[i],
                        i as u32,
                    );
                    *slots[i].lock().unwrap() = Some(fr);
                }
            });
        }

        let mut trig_scratch = triggers.new_scratch();
        let mut ign_scratch = ignores.new_scratch();
        loop {
            let i = next_idx.fetch_add(1, Ordering::Relaxed);
            if i >= files.len() {
                break;
            }
            let fr = process_one_file_with(
                cfg,
                triggers,
                ignores,
                &mut trig_scratch,
                &mut ign_scratch,
                &files[i],
                i as u32,
            );
            *slots[i].lock().unwrap() = Some(fr);
        }
    });

    slots
        .into_iter()
        .map(|m| m.into_inner().unwrap().unwrap())
        .collect()
}
