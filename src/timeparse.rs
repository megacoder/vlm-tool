use chrono::{Datelike, Local, NaiveDate, TimeZone, Timelike};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TimeKind {
    Usa,
    Iso,
}

pub struct TimeCache {
    last_raw: [u8; 40],
    last_raw_len: usize,
    last_ts: i64,
    has_last: bool,

    cached_year: i32,
    cached_mon: u32,
    cached_day: u32,
    day_start: i64,
    day_is_normal: bool,

    fmt_ts: i64,
    has_fmt: bool,
    fmt_buf: Vec<u8>,
}

impl TimeCache {
    pub fn new() -> Self {
        Self {
            last_raw: [0u8; 40],
            last_raw_len: 0,
            last_ts: 0,
            has_last: false,
            cached_year: 0,
            cached_mon: 0,
            cached_day: 0,
            day_start: 0,
            day_is_normal: false,
            fmt_ts: 0,
            has_fmt: false,
            fmt_buf: Vec::with_capacity(32),
        }
    }

    fn local_ymdhms(&mut self, year: i32, mon: u32, day: u32, hh: u32, mm: u32, ss: u32) -> Option<i64> {
        if self.cached_year != year || self.cached_mon != mon || self.cached_day != day {
            let d0 = NaiveDate::from_ymd_opt(year, mon, day)?;
            let d1 = d0.succ_opt()?;
            let start = Local
                .from_local_datetime(&d0.and_hms_opt(0, 0, 0)?)
                .earliest()?
                .timestamp();
            let next = Local
                .from_local_datetime(&d1.and_hms_opt(0, 0, 0)?)
                .earliest()?
                .timestamp();
            self.cached_year = year;
            self.cached_mon = mon;
            self.cached_day = day;
            self.day_start = start;
            self.day_is_normal = (next - start) == 86400;
        }
        if self.day_is_normal {
            return Some(self.day_start + (hh * 3600 + mm * 60 + ss) as i64);
        }
        let d = NaiveDate::from_ymd_opt(year, mon, day)?;
        let dt = d.and_hms_opt(hh, mm, ss.min(59))?;
        let ts = Local.from_local_datetime(&dt).earliest()?.timestamp();
        Some(if ss == 60 { ts + 1 } else { ts })
    }

    pub fn parse_fast(&mut self, kind: TimeKind, default_year: i32, line: &[u8]) -> Option<(i64, usize)> {
        match kind {
            TimeKind::Usa => self.parse_usa(default_year, line),
            TimeKind::Iso => self.parse_iso(line),
        }
    }

    fn parse_usa(&mut self, default_year: i32, line: &[u8]) -> Option<(i64, usize)> {
        let n = line.len();
        if n < 15 {
            return None;
        }

        if self.has_last && self.last_raw_len == 15 && line[..15] == self.last_raw[..15] {
            let mut p = 15;
            while p < n && (line[p] == b' ' || line[p] == b'\t') {
                p += 1;
            }
            return Some((self.last_ts, p));
        }

        let mon = parse_month_usa(line)?;
        let mut p = 3;
        if p >= n || (line[p] != b' ' && line[p] != b'\t') {
            return None;
        }
        while p < n && (line[p] == b' ' || line[p] == b'\t') {
            p += 1;
        }

        if p >= n || !line[p].is_ascii_digit() {
            return None;
        }
        let mut day = (line[p] - b'0') as u32;
        p += 1;
        if p < n && line[p].is_ascii_digit() {
            day = day * 10 + (line[p] - b'0') as u32;
            p += 1;
        }
        if !(1..=31).contains(&day) {
            return None;
        }

        if p >= n || (line[p] != b' ' && line[p] != b'\t') {
            return None;
        }
        while p < n && (line[p] == b' ' || line[p] == b'\t') {
            p += 1;
        }

        if n - p < 8 || line[p + 2] != b':' || line[p + 5] != b':' {
            return None;
        }
        let hh = parse_2d(&line[p..])?;
        let mm = parse_2d(&line[p + 3..])?;
        let ss = parse_2d(&line[p + 6..])?;
        if hh > 23 || mm > 59 || ss > 60 {
            return None;
        }
        p += 8;

        let ts = self.local_ymdhms(default_year, mon, day, hh, mm, ss)?;
        if p == 15 {
            self.last_raw[..15].copy_from_slice(&line[..15]);
            self.last_raw_len = 15;
            self.last_ts = ts;
            self.has_last = true;
        }

        while p < n && (line[p] == b' ' || line[p] == b'\t') {
            p += 1;
        }
        Some((ts, p))
    }

    fn parse_iso(&mut self, line: &[u8]) -> Option<(i64, usize)> {
        let n = line.len();
        if n < 19 {
            return None;
        }
        if line[4] != b'-'
            || line[7] != b'-'
            || (line[10] != b'T' && line[10] != b't' && line[10] != b' ')
            || line[13] != b':'
            || line[16] != b':'
        {
            return None;
        }

        let mut p = 19;
        if p < n && (line[p] == b'.' || line[p] == b',') {
            p += 1;
            while p < n && line[p].is_ascii_digit() {
                p += 1;
            }
        }

        let mut has_tz = false;
        let mut tz_offset: i64 = 0;
        let tz_start = p;
        if p < n && (line[p] == b'Z' || line[p] == b'z') {
            has_tz = true;
            p += 1;
        } else if p < n && (line[p] == b'+' || line[p] == b'-') {
            let sign: i64 = if line[p] == b'+' { 1 } else { -1 };
            p += 1;
            if n - p >= 5 && line[p + 2] == b':' {
                if let (Some(tzh), Some(tzm)) = (parse_2d(&line[p..]), parse_2d(&line[p + 3..]))
                    && tzh <= 23
                    && tzm <= 59
                {
                    has_tz = true;
                    tz_offset = sign * (tzh as i64 * 3600 + tzm as i64 * 60);
                    p += 5;
                }
            } else if n - p >= 4
                && let (Some(tzh), Some(tzm)) = (parse_2d(&line[p..]), parse_2d(&line[p + 2..]))
                && tzh <= 23
                && tzm <= 59
            {
                has_tz = true;
                tz_offset = sign * (tzh as i64 * 3600 + tzm as i64 * 60);
                p += 4;
            }
        }

        let tz_len = p - tz_start;
        let key_len = 19 + tz_len;
        if key_len <= self.last_raw.len()
            && self.has_last
            && self.last_raw_len == key_len
            && line[..19] == self.last_raw[..19]
            && (tz_len == 0 || line[tz_start..p] == self.last_raw[19..key_len])
        {
            while p < n && (line[p] == b' ' || line[p] == b'\t') {
                p += 1;
            }
            return Some((self.last_ts, p));
        }

        let year = parse_4d(line)? as i32;
        let mon = parse_2d(&line[5..])?;
        let day = parse_2d(&line[8..])?;
        let hh = parse_2d(&line[11..])?;
        let mm = parse_2d(&line[14..])?;
        let ss = parse_2d(&line[17..])?;
        if year < 1970 || !(1..=12).contains(&mon) || !(1..=31).contains(&day) || hh > 23 || mm > 59 || ss > 60 {
            return None;
        }

        let ts = if has_tz {
            let days = days_from_civil(year, mon, day);
            days * 86400 + (hh * 3600 + mm * 60 + ss) as i64 - tz_offset
        } else {
            self.local_ymdhms(year, mon, day, hh, mm, ss)?
        };

        if key_len <= self.last_raw.len() {
            self.last_raw[..19].copy_from_slice(&line[..19]);
            if tz_len > 0 {
                self.last_raw[19..key_len].copy_from_slice(&line[tz_start..p]);
            }
            self.last_raw_len = key_len;
            self.last_ts = ts;
            self.has_last = true;
        }

        while p < n && (line[p] == b' ' || line[p] == b'\t') {
            p += 1;
        }
        Some((ts, p))
    }

    pub fn format_fast(&mut self, kind: TimeKind, ts: i64) -> &[u8] {
        if self.has_fmt && self.fmt_ts == ts {
            return &self.fmt_buf;
        }

        self.fmt_buf.clear();
        let dt = Local.timestamp_opt(ts, 0).earliest().unwrap_or_else(|| {
            Local.timestamp_opt(0, 0).earliest().unwrap()
        });

        match kind {
            TimeKind::Usa => {
                const MONTHS: [&[u8; 3]; 12] = [
                    b"Jan", b"Feb", b"Mar", b"Apr", b"May", b"Jun",
                    b"Jul", b"Aug", b"Sep", b"Oct", b"Nov", b"Dec",
                ];
                let m = (dt.month() as usize).saturating_sub(1).min(11);
                self.fmt_buf.extend_from_slice(MONTHS[m]);
                self.fmt_buf.push(b' ');
                push_2d(&mut self.fmt_buf, dt.day());
                self.fmt_buf.push(b' ');
                push_2d(&mut self.fmt_buf, dt.hour());
                self.fmt_buf.push(b':');
                push_2d(&mut self.fmt_buf, dt.minute());
                self.fmt_buf.push(b':');
                push_2d(&mut self.fmt_buf, dt.second());
            }
            TimeKind::Iso => {
                use std::io::Write;
                let _ = write!(self.fmt_buf, "{}", dt.format("%Y-%m-%dT%H:%M:%S%z"));
            }
        }

        self.fmt_ts = ts;
        self.has_fmt = true;
        &self.fmt_buf
    }
}

#[inline]
fn push_2d(buf: &mut Vec<u8>, v: u32) {
    buf.push(b'0' + (v / 10) as u8);
    buf.push(b'0' + (v % 10) as u8);
}

#[inline]
fn parse_2d(b: &[u8]) -> Option<u32> {
    let d0 = b[0].wrapping_sub(b'0');
    let d1 = b[1].wrapping_sub(b'0');
    if d0 > 9 || d1 > 9 {
        return None;
    }
    Some(d0 as u32 * 10 + d1 as u32)
}

#[inline]
fn parse_4d(b: &[u8]) -> Option<u32> {
    Some(parse_2d(b)? * 100 + parse_2d(&b[2..])?)
}

fn days_from_civil(mut y: i32, m: u32, d: u32) -> i64 {
    if m <= 2 {
        y -= 1;
    }
    let era = if y >= 0 { y / 400 } else { (y - 399) / 400 };
    let yoe = (y - era * 400) as u32;
    let mp = if m > 2 { m - 3 } else { m + 9 };
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era as i64 * 146097 + doe as i64 - 719468
}

#[inline]
fn parse_month_usa(b: &[u8]) -> Option<u32> {
    let key = (((b[0] | 0x20) as u32) << 16) | (((b[1] | 0x20) as u32) << 8) | ((b[2] | 0x20) as u32);
    const fn k(s: &[u8; 3]) -> u32 {
        ((s[0] as u32) << 16) | ((s[1] as u32) << 8) | (s[2] as u32)
    }
    match key {
        x if x == k(b"jan") => Some(1),
        x if x == k(b"feb") => Some(2),
        x if x == k(b"mar") => Some(3),
        x if x == k(b"apr") => Some(4),
        x if x == k(b"may") => Some(5),
        x if x == k(b"jun") => Some(6),
        x if x == k(b"jul") => Some(7),
        x if x == k(b"aug") => Some(8),
        x if x == k(b"sep") => Some(9),
        x if x == k(b"oct") => Some(10),
        x if x == k(b"nov") => Some(11),
        x if x == k(b"dec") => Some(12),
        _ => None,
    }
}
