use crate::cli::Config;
use crate::ingest::{Entry, FileResult, HostTable, LogStats, TriggerRef};
use crate::matcher::RuleSet;
use crate::stanzas::StanzaEngine;
use crate::timeparse::TimeCache;
use memchr::memmem;
use std::io::{self, BufWriter, Write};

const SEC_PER_MINUTE: i64 = 60;
const SEC_PER_HOUR: i64 = 3600;
const SEC_PER_DAY: i64 = 86400;

const SGR_RED: &[u8] = b"\x1b[1;31;22;47m";
const SGR_RESET: &[u8] = b"\x1b[0m";
const HOST_COLORS: [&[u8]; 6] = [
    b"\x1b[1;31m",
    b"\x1b[1;32m",
    b"\x1b[1;33m",
    b"\x1b[1;34m",
    b"\x1b[1;35m",
    b"\x1b[1;36m",
];
const SPACES_64: [u8; 64] = [b' '; 64];

fn write_spaces<W: Write>(w: &mut W, mut count: usize) -> io::Result<()> {
    while count > 0 {
        let chunk = count.min(SPACES_64.len());
        w.write_all(&SPACES_64[..chunk])?;
        count -= chunk;
    }
    Ok(())
}

fn write_gap_banner<W: Write>(w: &mut W, no_thumb: &[u8], delta: i64) -> io::Result<()> {
    let mut seconds = delta;
    let days = seconds / SEC_PER_DAY;
    seconds -= days * SEC_PER_DAY;
    let hours = seconds / SEC_PER_HOUR;
    seconds -= hours * SEC_PER_HOUR;
    let minutes = seconds / SEC_PER_MINUTE;
    seconds -= minutes * SEC_PER_MINUTE;

    let mut desc = String::new();
    if days > 0 {
        desc.push_str(&format!(" {days}-day"));
    }
    if hours > 0 {
        desc.push_str(&format!(" {hours}-hour"));
    }
    if minutes > 0 {
        desc.push_str(&format!(" {minutes}-minute"));
    }
    if seconds > 0 || desc.is_empty() {
        let v = if desc.is_empty() { delta } else { seconds };
        desc.push_str(&format!(" {v}-second"));
    }

    w.write_all(b"\n")?;
    w.write_all(no_thumb)?;
    w.write_all(b"***")?;
    w.write_all(desc.as_bytes())?;
    w.write_all(b" gap detected. ***\n\n")
}

fn emit_resid_lines<W: Write>(
    w: &mut W,
    finder: &memmem::Finder<'_>,
    s: &[u8],
    indent: usize,
) -> io::Result<()> {
    if s.is_empty() {
        return w.write_all(b"\n");
    }
    let mut p = s;
    let mut do_indent = false;
    while !p.is_empty() {
        let (seg, next) = match finder.find(p) {
            Some(pos) => (&p[..pos], &p[pos + 2..]),
            None => (p, &[][..]),
        };
        if do_indent {
            write_spaces(w, indent)?;
            w.write_all(b" ")?;
        }
        w.write_all(seg)?;
        w.write_all(b"\n")?;
        p = next;
        do_indent = true;
    }
    Ok(())
}

fn resolve_rule<'a>(
    trig: TriggerRef,
    triggers: &'a RuleSet,
    stanzas: Option<&'a StanzaEngine>,
) -> Option<(&'a RuleSet, usize)> {
    match trig {
        TriggerRef::None => None,
        TriggerRef::Main(idx) => Some((triggers, idx as usize)),
        TriggerRef::StanzaStarter(idx) => stanzas.map(|s| (&s.all_starters, idx as usize)),
        TriggerRef::StanzaItem {
            stanza_idx,
            rule_idx,
        } => stanzas.map(|s| (&s.stanzas[stanza_idx as usize].item_rs, rule_idx as usize)),
    }
}

#[allow(clippy::too_many_arguments)]
pub fn print_entries<W: Write>(
    w: W,
    cfg: &Config,
    flat: &[Entry],
    results: &[FileResult],
    hosts: &HostTable,
    triggers: &RuleSet,
    stanzas: Option<&StanzaEngine>,
    stats: &mut LogStats,
) -> io::Result<()> {
    let mut bw = BufWriter::with_capacity(256 * 1024, w);

    let thumb_bytes = cfg.thumb.as_bytes();
    let no_thumb = vec![b' '; thumb_bytes.len()];

    let mut lineno_width = 1usize;
    if cfg.want_lineno {
        let mut n = flat.len();
        while n >= 10 {
            lineno_width += 1;
            n /= 10;
        }
    }

    let hlen = hosts.max_len;
    let mut tc = TimeCache::new();
    let esc_nl = memmem::Finder::new(b"\\n");
    let mut color_scratch: Vec<u8> = Vec::new();
    let mut num_buf = String::with_capacity(24);

    let mut last_ts = 0i64;
    let mut have_last_ts = false;

    for (i, e) in flat.iter().enumerate() {
        let mut indent = 0usize;
        stats.output += 1;

        if cfg.do_gap {
            if have_last_ts {
                let delta = e.timestamp - last_ts;
                if delta >= cfg.gap_threshold {
                    write_gap_banner(&mut bw, &no_thumb, delta)?;
                }
            }
            last_ts = e.timestamp;
            have_last_ts = true;
        }

        if cfg.mark_entries {
            if e.trigger == TriggerRef::None {
                bw.write_all(&no_thumb)?;
            } else {
                bw.write_all(thumb_bytes)?;
            }
            indent += thumb_bytes.len();
        }

        if cfg.want_lineno {
            use std::fmt::Write as FmtWrite;
            num_buf.clear();
            let _ = write!(num_buf, "{}", i + 1);
            if num_buf.len() < lineno_width {
                write_spaces(&mut bw, lineno_width - num_buf.len())?;
            }
            bw.write_all(num_buf.as_bytes())?;
            bw.write_all(b" ")?;
            indent += lineno_width;
        }

        if cfg.show_rules {
            let rname = resolve_rule(e.trigger, triggers, stanzas)
                .map(|(rs, idx)| rs.rules[idx].pattern.as_bytes())
                .unwrap_or(b"");
            if rname.len() > 15 {
                bw.write_all(&rname[..15])?;
            } else {
                bw.write_all(rname)?;
                if rname.len() < 15 {
                    write_spaces(&mut bw, 15 - rname.len())?;
                }
            }
            bw.write_all(b" ")?;
            indent += 16;
        }

        let when = tc.format_fast(cfg.date_kind, e.timestamp);
        bw.write_all(when)?;
        bw.write_all(b" ")?;
        indent += when.len() + 1;

        let hname = hosts.names[e.host_id as usize].as_bytes();
        if cfg.colorize {
            bw.write_all(HOST_COLORS[((e.host_id + 1) % 6) as usize])?;
            bw.write_all(hname)?;
            if hlen > hname.len() {
                write_spaces(&mut bw, hlen - hname.len())?;
            }
            bw.write_all(b" ")?;
            bw.write_all(SGR_RESET)?;
        } else {
            bw.write_all(hname)?;
            if hlen > hname.len() {
                write_spaces(&mut bw, hlen - hname.len())?;
            }
            bw.write_all(b" ")?;
        }
        indent += hlen;

        let arena = &results[e.file_idx as usize].arena;
        let resid = &arena[e.resid_start as usize..(e.resid_start + e.resid_len) as usize];

        if cfg.colorize
            && let Some((rs, idx)) = resolve_rule(e.trigger, triggers, stanzas)
            && let Some((so, eo)) = rs.find_span(idx, resid)
        {
            if esc_nl.find(resid).is_none() {
                bw.write_all(&resid[..so])?;
                bw.write_all(SGR_RED)?;
                bw.write_all(&resid[so..eo])?;
                bw.write_all(SGR_RESET)?;
                bw.write_all(&resid[eo..])?;
                bw.write_all(b"\n")?;
                continue;
            }
            color_scratch.clear();
            color_scratch.extend_from_slice(&resid[..so]);
            color_scratch.extend_from_slice(SGR_RED);
            color_scratch.extend_from_slice(&resid[so..eo]);
            color_scratch.extend_from_slice(SGR_RESET);
            color_scratch.extend_from_slice(&resid[eo..]);
            emit_resid_lines(&mut bw, &esc_nl, &color_scratch, indent)?;
            continue;
        }

        emit_resid_lines(&mut bw, &esc_nl, resid, indent)?;
    }

    bw.flush()
}

pub fn dump_rules<W: Write>(w: &mut W, triggers: &RuleSet) -> io::Result<()> {
    writeln!(w, "\n{:>40}  Hits", "R U L E")?;
    writeln!(w, "{:>40}  -----", "------------------")?;
    for r in &triggers.rules {
        if r.hits > 0 {
            writeln!(w, "{:>40}  {}", r.pattern, r.hits)?;
        }
    }
    Ok(())
}

fn needs_quoting(s: &str) -> bool {
    s.bytes().any(|b| {
        matches!(
            b,
            b'\n' | b'\t' | b' ' | b'$' | b'`' | b'{' | b'}' | b'(' | b')' | b'[' | b']' | b'*' | b'#' | b'"'
        )
    })
}

pub fn print_introspect<W: Write>(w: &mut W, args: &[String]) -> io::Result<()> {
    let mut sep = "$ ";
    #[cfg(unix)]
    {
        if unsafe { libc_geteuid() } == 0 {
            sep = "# ";
        }
    }
    for tok in args {
        if needs_quoting(tok) {
            if !tok.contains('\'') {
                write!(w, "{sep}'{tok}'")?;
            } else {
                write!(w, "{sep}\"{tok}\"")?;
            }
        } else {
            write!(w, "{sep}{tok}")?;
        }
        sep = " ";
    }
    writeln!(w, ";")
}

#[cfg(unix)]
unsafe extern "C" {
    #[link_name = "geteuid"]
    fn libc_geteuid() -> u32;
}
