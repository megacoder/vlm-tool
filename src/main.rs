mod builtins;
mod cli;
mod ingest;
mod matcher;
mod merge;
mod output;
mod stanzas;
mod timeparse;

use crate::builtins::BUILTIN_TRIGGERS;
use crate::cli::parse_cli;
use crate::ingest::{LogStats, ingest_files};
use crate::matcher::RuleSet;
use crate::merge::merge_results;
use crate::output::{dump_rules, print_entries, print_introspect};
use crate::stanzas::StanzaEngine;
use std::cmp::Ordering;
use std::env;
use std::fs::{self, File};
use std::io::{self, BufRead, BufReader, Write};
use std::path::Path;
use std::process;

fn bulk_load_rules(me: &str, rs: &mut RuleSet, path: &str) {
    let f = File::open(path).unwrap_or_else(|_| {
        eprintln!("{me}: cannot read bulk file [{path}].");
        process::exit(1);
    });
    for line in BufReader::new(f).lines().map_while(Result::ok) {
        let trimmed = line.trim();
        if !trimmed.is_empty() {
            rs.add(trimmed);
        }
    }
}

fn version_cmp(a: &str, b: &str) -> Ordering {
    let (ab, bb) = (a.as_bytes(), b.as_bytes());
    let (mut ia, mut ib) = (0usize, 0usize);
    while ia < ab.len() && ib < bb.len() {
        let da = ab[ia].is_ascii_digit();
        let db = bb[ib].is_ascii_digit();
        if da && db {
            let (sa, sb) = (ia, ib);
            while ia < ab.len() && ab[ia].is_ascii_digit() {
                ia += 1;
            }
            while ib < bb.len() && bb[ib].is_ascii_digit() {
                ib += 1;
            }
            let na: u64 = a[sa..ia].parse().unwrap_or(0);
            let nb: u64 = b[sb..ib].parse().unwrap_or(0);
            if na != nb {
                return na.cmp(&nb);
            }
            continue;
        }
        if ab[ia] != bb[ib] {
            return ab[ia].cmp(&bb[ib]);
        }
        ia += 1;
        ib += 1;
    }
    ab.len().cmp(&bb.len())
}

fn default_var_log_files() -> io::Result<Vec<String>> {
    let vdir = Path::new("/var/log");
    let mut names: Vec<String> = Vec::new();
    for entry in fs::read_dir(vdir)? {
        let entry = entry?;
        if let Some(name) = entry.file_name().to_str()
            && name.starts_with("messages")
        {
            names.push(name.to_string());
        }
    }
    names.sort_by(|a, b| version_cmp(a, b));
    Ok(names
        .into_iter()
        .map(|n| vdir.join(n).to_string_lossy().into_owned())
        .collect())
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let (cfg, mut nonfatal) = parse_cli(args);

    let mut triggers = RuleSet::new(cfg.colorize);
    let mut ignores = RuleSet::new(false);

    for p in &cfg.add_triggers {
        triggers.add(p.clone());
    }
    for fn_path in &cfg.bulk_triggers {
        bulk_load_rules(&cfg.me, &mut triggers, fn_path);
    }
    for p in &cfg.add_ignores {
        ignores.add(p.clone());
    }
    for fn_path in &cfg.bulk_ignores {
        bulk_load_rules(&cfg.me, &mut ignores, fn_path);
    }
    if cfg.load_builtin_rules {
        for &p in BUILTIN_TRIGGERS {
            triggers.add(p);
        }
    }

    if cfg.list_triggers {
        for r in &triggers.rules {
            println!("{}", r.pattern);
        }
    }

    triggers.set_need_spans(cfg.colorize);
    triggers.compile();
    ignores.compile();

    let mut out_writer: Box<dyn Write> = match &cfg.output_file {
        Some(path) => {
            let f = File::create(path).unwrap_or_else(|_| {
                eprintln!("{}: cannot redirect output to \"{path}\".", cfg.me);
                process::exit(1);
            });
            Box::new(f)
        }
        None => Box::new(io::stdout().lock()),
    };

    if cfg.mark_entries {
        let _ = print_introspect(&mut out_writer, &cfg.raw_args);
        let _ = writeln!(out_writer);
    }

    let files = if !cfg.files.is_empty() {
        cfg.files.clone()
    } else {
        default_var_log_files().unwrap_or_else(|e| {
            eprintln!("{}: /var/log: {e}", cfg.me);
            process::exit(1);
        })
    };

    let mut results = ingest_files(&cfg, &triggers, &ignores, &files);
    let mut stats = LogStats::default();
    let (mut flat, hosts) = merge_results(&mut results, &mut triggers, &mut stats, &mut nonfatal);

    let stanza_engine = if cfg.mark_entries {
        let engine = StanzaEngine::new(cfg.colorize);
        engine.post_process(&mut flat, &results, hosts.names.len());
        Some(engine)
    } else {
        None
    };

    if let Err(e) = print_entries(
        &mut out_writer,
        &cfg,
        &flat,
        &results,
        &hosts,
        &triggers,
        stanza_engine.as_ref(),
        &mut stats,
    ) {
        eprintln!("{}: write error: {e}", cfg.me);
        nonfatal += 1;
    }

    if cfg.want_dump {
        let _ = dump_rules(&mut out_writer, &triggers);
    }

    if cfg.do_stats > 0 {
        eprintln!("{:15} entries read.", stats.read);
        eprintln!("{:15} poorly-formed entries.", stats.poorly_formed);
        eprintln!("{:15} unvetted line.", stats.unvetted);
        eprintln!("{:15} outside consideration window.", stats.outside_window);
        eprintln!("{:15} entries dropped.", stats.dropped);
        eprintln!("{:15} entries kept.", stats.flattened);
        eprintln!("{:15} entries output.", stats.output);
    }

    if nonfatal > 0 {
        process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::timeparse::{TimeCache, TimeKind};
    use flate2::Compression;
    use flate2::write::GzEncoder;

    #[test]
    fn builtin_rules_compile_and_preserve_precedence() {
        let mut rs = RuleSet::new(true);
        for &p in BUILTIN_TRIGGERS {
            rs.add(p);
        }
        rs.compile();

        let idx = rs
            .match_first(b"EXT4-fs: remounting filesystem read-only")
            .expect("should match read-?only");
        assert_eq!(rs.rules[idx].pattern, "read-?only");

        for sample in [
            &b"ssl: invalid certificate expired"[..],
            &b"dlm: fencing node02"[..],
            &b"snmpd: Got trap from peer 10.0.0.1"[..],
        ] {
            assert!(rs.match_first(sample).is_some(), "expected match");
        }
    }

    #[test]
    fn time_parse_usa_and_iso() {
        let mut tc = TimeCache::new();
        let (ts1, off1) = tc
            .parse_fast(TimeKind::Usa, 2026, b"Jun 12 21:09:45 tristr12db1 kernel: hi")
            .expect("USA parse");
        assert_eq!(off1, 16);
        assert_eq!(tc.format_fast(TimeKind::Usa, ts1), b"Jun 12 21:09:45");

        let (ts2, off2) = tc
            .parse_fast(
                TimeKind::Iso,
                2026,
                b"2026-06-12T21:09:45-05:00 host1 kernel: panic",
            )
            .expect("ISO parse");
        assert_eq!(off2, 26);
        assert!(ts2 > 0);
    }

    #[test]
    fn end_to_end_stanzas_and_gzip() {
        let dir = env::temp_dir().join(format!("vlm_rust_test_{}", process::id()));
        fs::create_dir_all(&dir).unwrap();
        let gz_path = dir.join("node1.gz");
        {
            let f = File::create(&gz_path).unwrap();
            let mut enc = GzEncoder::new(f, Compression::fast());
            enc.write_all(b"Jun 12 21:09:45 h1 kernel: ------------[ cut here ]------------\n")
                .unwrap();
            enc.write_all(b"Jun 12 21:09:45 h1 kernel: inner oops line\n")
                .unwrap();
            enc.write_all(b"Jun 12 21:09:45 h1 kernel: ---[ end trace 1234 ]---\n")
                .unwrap();
            enc.write_all(b"Jun 12 21:09:45 h1 kernel: normal trailing line\n")
                .unwrap();
            enc.finish().unwrap();
        }

        let path_str = gz_path.to_string_lossy().into_owned();
        let (mut cfg, _) = parse_cli(vec![
            "vlm-tool".into(),
            "-y".into(),
            "2026".into(),
            "-m".into(),
            "-c".into(),
            path_str.clone(),
        ]);
        cfg.future_cutoff = i64::MAX / 2;

        let mut triggers = RuleSet::new(true);
        for &p in BUILTIN_TRIGGERS {
            triggers.add(p);
        }
        triggers.compile();
        let mut ignores = RuleSet::new(false);
        ignores.compile();

        let mut results = ingest_files(&cfg, &triggers, &ignores, &[path_str]);
        let mut stats = LogStats::default();
        let mut nonfatal = 0;
        let (mut flat, hosts) = merge_results(&mut results, &mut triggers, &mut stats, &mut nonfatal);
        let engine = StanzaEngine::new(true);
        engine.post_process(&mut flat, &results, hosts.names.len());

        let mut out = Vec::new();
        print_entries(
            &mut out,
            &cfg,
            &flat,
            &results,
            &hosts,
            &triggers,
            Some(&engine),
            &mut stats,
        )
        .unwrap();

        let _ = fs::remove_dir_all(&dir);

        let text = String::from_utf8(out).unwrap();
        let lines: Vec<&str> = text.lines().collect();
        assert_eq!(lines.len(), 4, "output:\n{text}");
        assert!(lines[0].starts_with("- "));
        assert!(lines[1].starts_with("- "));
        assert!(lines[2].starts_with("- "));
        assert!(lines[3].starts_with("  "));
    }
}
