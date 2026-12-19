use crate::timeparse::{TimeCache, TimeKind};
use chrono::{Datelike, Local};
use std::path::Path;
use std::process;

pub const VERSION: &str = "2.3.0-rust";

pub struct Config {
    pub me: String,
    pub thumb: String,
    pub list_triggers: bool,
    pub mark_entries: bool,
    pub load_builtin_rules: bool,
    pub output_file: Option<String>,
    pub show_rules: bool,
    pub colorize: bool,
    pub year: i32,
    pub debug: u32,
    pub want_lineno: bool,
    pub do_stats: u32,
    pub gap_threshold: i64,
    pub do_gap: bool,
    pub date_kind: TimeKind,
    pub about: Option<String>,
    pub incident: i64,
    pub window: i64,
    pub delta_hours: i64,
    pub future_cutoff: i64,
    pub want_dump: bool,
    pub add_triggers: Vec<String>,
    pub bulk_triggers: Vec<String>,
    pub add_ignores: Vec<String>,
    pub bulk_ignores: Vec<String>,
    pub files: Vec<String>,
    pub raw_args: Vec<String>,
}

fn parse_window(arg: &str) -> Result<i64, String> {
    let bytes = arg.as_bytes();
    let mut i = 0;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        i += 1;
    }
    let val: i64 = arg[..i]
        .parse()
        .map_err(|_| format!("bad window '{arg}'"))?;
    let suffix = &arg[i..];
    match suffix.to_ascii_lowercase().as_str() {
        "" | "s" => Ok(val),
        "m" => Ok(val * 60),
        "h" => Ok(val * 3600),
        "d" => Ok(val * 86400),
        "w" => Ok(val * 7 * 86400),
        _ => Err(format!("bad scaler '{suffix}'")),
    }
}

fn takes_arg(ch: u8) -> bool {
    matches!(
        ch,
        b'a' | b'A' | b'd' | b'G' | b'i' | b'I' | b'o' | b'O' | b't' | b'w' | b'W' | b'y'
    )
}

/// GNU getopt-compatible CLI parser supporting bundled short flags (`-mr`, `-c`)
/// and interleaved flags/positional filenames.
pub fn parse_cli(args: Vec<String>) -> (Config, u32) {
    let me = args
        .first()
        .and_then(|s| Path::new(s).file_name())
        .and_then(|s| s.to_str())
        .unwrap_or("vlm-tool")
        .to_string();

    let mut cfg = Config {
        me,
        thumb: "- ".to_string(),
        list_triggers: false,
        mark_entries: false,
        load_builtin_rules: true,
        output_file: None,
        show_rules: false,
        colorize: false,
        year: 0,
        debug: 0,
        want_lineno: false,
        do_stats: 0,
        gap_threshold: 10 * 60,
        do_gap: false,
        date_kind: TimeKind::Usa,
        about: None,
        incident: 0,
        window: 0,
        delta_hours: 0,
        future_cutoff: 0,
        want_dump: false,
        add_triggers: Vec::new(),
        bulk_triggers: Vec::new(),
        add_ignores: Vec::new(),
        bulk_ignores: Vec::new(),
        files: Vec::new(),
        raw_args: args.clone(),
    };

    let mut nonfatal = 0u32;
    let mut stop_opts = false;
    let mut idx = 1usize;

    while idx < args.len() {
        let arg = &args[idx];
        if stop_opts || arg.len() < 2 || !arg.starts_with('-') {
            cfg.files.push(arg.clone());
            idx += 1;
            continue;
        }
        if arg == "--" {
            stop_opts = true;
            idx += 1;
            continue;
        }

        let bytes = arg.as_bytes();
        let mut j = 1usize;
        while j < bytes.len() {
            let ch = bytes[j];
            let optarg = if takes_arg(ch) {
                if j + 1 < bytes.len() {
                    let s = arg[j + 1..].to_string();
                    j = bytes.len();
                    Some(s)
                } else if idx + 1 < args.len() {
                    idx += 1;
                    Some(args[idx].clone())
                } else {
                    eprintln!("{}: option requires an argument -- '{}'", cfg.me, ch as char);
                    nonfatal += 1;
                    break;
                }
            } else {
                None
            };

            match ch {
                b'D' => cfg.want_dump = true,
                b'X' => cfg.debug += 1,
                b'a' => cfg.add_triggers.push(optarg.unwrap()),
                b'A' => cfg.bulk_triggers.push(optarg.unwrap()),
                b'c' => {
                    cfg.colorize = true;
                    cfg.mark_entries = true;
                }
                b'd' => {
                    let v = optarg.unwrap();
                    if v.eq_ignore_ascii_case("USA") {
                        cfg.date_kind = TimeKind::Usa;
                    } else if v.eq_ignore_ascii_case("ISO") {
                        cfg.date_kind = TimeKind::Iso;
                    } else {
                        eprintln!("Date type not recognized: {v}");
                        process::exit(1);
                    }
                }
                b'g' => {
                    cfg.do_gap = true;
                    cfg.mark_entries = true;
                }
                b'G' => {
                    let v = optarg.unwrap();
                    cfg.gap_threshold = v.parse().unwrap_or_else(|_| {
                        eprintln!("{}: bad gap threshold '{v}'.", cfg.me);
                        process::exit(1);
                    });
                }
                b'i' => cfg.add_ignores.push(optarg.unwrap()),
                b'I' => cfg.bulk_ignores.push(optarg.unwrap()),
                b'l' => cfg.list_triggers = true,
                b'm' => cfg.mark_entries = true,
                b'n' => cfg.load_builtin_rules = false,
                b'N' => cfg.want_lineno = true,
                b'o' => cfg.output_file = optarg,
                b'O' => {
                    let v = optarg.unwrap();
                    cfg.delta_hours = v.parse().unwrap_or_else(|_| {
                        eprintln!("{}: bad delta hours '{v}'.", cfg.me);
                        process::exit(1);
                    });
                }
                b'r' => {
                    cfg.show_rules = true;
                    cfg.mark_entries = true;
                }
                b's' => cfg.do_stats += 1,
                b't' => cfg.thumb = optarg.unwrap(),
                b'v' => {
                    println!("{} {} (regex-automata+scoped-threads+mmap+flate2/bzip2)", cfg.me, VERSION);
                    process::exit(0);
                }
                b'w' => cfg.about = optarg,
                b'W' => {
                    let v = optarg.unwrap();
                    cfg.window = parse_window(&v).unwrap_or_else(|e| {
                        eprintln!("{}: {e}.", cfg.me);
                        process::exit(1);
                    });
                }
                b'y' => {
                    let v = optarg.unwrap();
                    cfg.year = v.parse().unwrap_or_else(|_| {
                        eprintln!("{}: bad year '{v}'.", cfg.me);
                        process::exit(1);
                    });
                }
                _ => {
                    eprintln!("{}: unknown switch [-{}]", cfg.me, ch as char);
                    nonfatal += 1;
                }
            }
            j += 1;
        }
        idx += 1;
    }

    let now = Local::now();
    if cfg.year <= 0 {
        cfg.year = now.year();
    }
    cfg.future_cutoff = now.timestamp() + cfg.delta_hours * 3600;

    if let Some(ref about) = cfg.about {
        let mut tc = TimeCache::new();
        match tc.parse_fast(cfg.date_kind, cfg.year, about.as_bytes()) {
            Some((ts, _)) => {
                cfg.incident = ts;
                if cfg.window == 0 {
                    cfg.window = 24 * 3600;
                }
            }
            None => {
                eprintln!("{}: illegal incident time '{about}'.", cfg.me);
                process::exit(1);
            }
        }
    }

    (cfg, nonfatal)
}
