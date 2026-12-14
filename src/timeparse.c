#define _GNU_SOURCE
#include "timeparse.h"

#include <ctype.h>
#include <stdio.h>
#include <string.h>

void
time_cache_init(time_cache_t *tc)
{
	memset(tc, 0, sizeof(*tc));
}

static inline int
parse_2d(const char *p)
{
	unsigned d0 = (unsigned)(unsigned char)p[0] - '0';
	unsigned d1 = (unsigned)(unsigned char)p[1] - '0';
	if (d0 > 9 || d1 > 9) {
		return -1;
	}
	return (int)(d0 * 10 + d1);
}

static inline int
parse_4d(const char *p)
{
	int hi = parse_2d(p);
	int lo = parse_2d(p + 2);
	if (hi < 0 || lo < 0) {
		return -1;
	}
	return hi * 100 + lo;
}

/* Howard Hinnant's civil-to-days algorithm: days since 1970-01-01 */
static int64_t
days_from_civil(int y, unsigned m, unsigned d)
{
	y -= (m <= 2);
	const int era = (y >= 0 ? y : y - 399) / 400;
	const unsigned yoe = (unsigned)(y - era * 400);
	const unsigned doy = (153 * (m + (m > 2 ? (unsigned)-3 : 9)) + 2) / 5 + d - 1;
	const unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
	return (int64_t)era * 146097 + (int64_t)doe - 719468;
}

static int
parse_month_usa(const char *p)
{
	/* Case-insensitive 3-letter English month abbreviations */
	unsigned c0 = (unsigned)(unsigned char)p[0] | 0x20u;
	unsigned c1 = (unsigned)(unsigned char)p[1] | 0x20u;
	unsigned c2 = (unsigned)(unsigned char)p[2] | 0x20u;
	uint32_t k = (c0 << 16) | (c1 << 8) | c2;

	switch (k) {
	case ('j' << 16) | ('a' << 8) | 'n': return 1;
	case ('f' << 16) | ('e' << 8) | 'b': return 2;
	case ('m' << 16) | ('a' << 8) | 'r': return 3;
	case ('a' << 16) | ('p' << 8) | 'r': return 4;
	case ('m' << 16) | ('a' << 8) | 'y': return 5;
	case ('j' << 16) | ('u' << 8) | 'n': return 6;
	case ('j' << 16) | ('u' << 8) | 'l': return 7;
	case ('a' << 16) | ('u' << 8) | 'g': return 8;
	case ('s' << 16) | ('e' << 8) | 'p': return 9;
	case ('o' << 16) | ('c' << 8) | 't': return 10;
	case ('n' << 16) | ('o' << 8) | 'v': return 11;
	case ('d' << 16) | ('e' << 8) | 'c': return 12;
	default: return -1;
	}
}

static time_t
local_ymdhms_to_epoch(time_cache_t *tc, int year, int mon, int day, int hh, int mm, int ss)
{
	if (tc->cached_year != year || tc->cached_mon != mon || tc->cached_day != day) {
		struct tm t0;
		memset(&t0, 0, sizeof(t0));
		t0.tm_year = year - 1900;
		t0.tm_mon = mon - 1;
		t0.tm_mday = day;
		t0.tm_isdst = -1;
		time_t start = mktime(&t0);

		struct tm t1;
		memset(&t1, 0, sizeof(t1));
		t1.tm_year = year - 1900;
		t1.tm_mon = mon - 1;
		t1.tm_mday = day + 1;
		t1.tm_isdst = -1;
		time_t next = mktime(&t1);

		tc->cached_year = year;
		tc->cached_mon = mon;
		tc->cached_day = day;
		tc->day_start = start;
		tc->day_is_normal = (start != (time_t)-1 && next != (time_t)-1 && (next - start) == 86400);
	}

	if (tc->day_is_normal) {
		return tc->day_start + (time_t)(hh * 3600 + mm * 60 + ss);
	}

	struct tm tm;
	memset(&tm, 0, sizeof(tm));
	tm.tm_year = year - 1900;
	tm.tm_mon = mon - 1;
	tm.tm_mday = day;
	tm.tm_hour = hh;
	tm.tm_min = mm;
	tm.tm_sec = ss;
	tm.tm_isdst = -1;
	return mktime(&tm);
}

static const char *
parse_usa(time_cache_t *tc, int default_year, const char *line, size_t len, time_t *out_ts)
{
	/* Standard syslog: "Feb 19 05:32:22 " or "Feb  9 05:32:22 " (15 chars + space) */
	if (len < 15) {
		return NULL;
	}

	/* Ultra-fast same-second hit */
	if (tc->has_last && tc->last_raw_len == 15 && memcmp(line, tc->last_raw, 15) == 0) {
		const char *p = line + 15;
		const char *end = line + len;
		while (p < end && (*p == ' ' || *p == '\t')) {
			++p;
		}
		*out_ts = tc->last_ts;
		return p;
	}

	int mon = parse_month_usa(line);
	if (mon < 0) {
		return NULL;
	}

	const char *p = line + 3;
	const char *end = line + len;
	if (p >= end || (*p != ' ' && *p != '\t')) {
		return NULL;
	}
	while (p < end && (*p == ' ' || *p == '\t')) {
		++p;
	}

	int day = 0;
	if (p >= end || !isdigit((unsigned char)*p)) {
		return NULL;
	}
	day = *p++ - '0';
	if (p < end && isdigit((unsigned char)*p)) {
		day = day * 10 + (*p++ - '0');
	}
	if (day < 1 || day > 31) {
		return NULL;
	}

	if (p >= end || (*p != ' ' && *p != '\t')) {
		return NULL;
	}
	while (p < end && (*p == ' ' || *p == '\t')) {
		++p;
	}

	if ((size_t)(end - p) < 8 || p[2] != ':' || p[5] != ':') {
		return NULL;
	}
	int hh = parse_2d(p);
	int mm = parse_2d(p + 3);
	int ss = parse_2d(p + 6);
	if (hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 60) {
		return NULL;
	}
	p += 8;

	time_t ts = local_ymdhms_to_epoch(tc, default_year, mon, day, hh, mm, ss);
	if (ts == (time_t)-1) {
		return NULL;
	}

	size_t raw_len = (size_t)(p - line);
	if (raw_len == 15) {
		memcpy(tc->last_raw, line, 15);
		tc->last_raw_len = 15;
		tc->last_ts = ts;
		tc->has_last = 1;
	}

	while (p < end && (*p == ' ' || *p == '\t')) {
		++p;
	}
	*out_ts = ts;
	return p;
}

static const char *
parse_iso(time_cache_t *tc, const char *line, size_t len, time_t *out_ts)
{
	/* ISO-8601: YYYY-MM-DDTHH:MM:SS[.frac][Z|+HH:MM|-HH:MM|+HHMM] */
	if (len < 19) {
		return NULL;
	}
	if (line[4] != '-' || line[7] != '-' ||
	    (line[10] != 'T' && line[10] != 't' && line[10] != ' ') ||
	    line[13] != ':' || line[16] != ':') {
		return NULL;
	}

	const char *p = line + 19;
	const char *end = line + len;

	/* Optional fractional seconds (.123456) */
	if (p < end && (*p == '.' || *p == ',')) {
		++p;
		while (p < end && isdigit((unsigned char)*p)) {
			++p;
		}
	}

	/* Optional timezone */
	int has_tz = 0;
	int tz_offset_sec = 0;
	const char *tz_start = p;
	if (p < end && (*p == 'Z' || *p == 'z')) {
		has_tz = 1;
		tz_offset_sec = 0;
		++p;
	} else if (p < end && (*p == '+' || *p == '-')) {
		int sign = (*p == '+') ? 1 : -1;
		++p;
		if ((size_t)(end - p) >= 5 && p[2] == ':') {
			int tzh = parse_2d(p);
			int tzm = parse_2d(p + 3);
			if (tzh >= 0 && tzh <= 23 && tzm >= 0 && tzm <= 59) {
				has_tz = 1;
				tz_offset_sec = sign * (tzh * 3600 + tzm * 60);
				p += 5;
			}
		} else if ((size_t)(end - p) >= 4) {
			int tzh = parse_2d(p);
			int tzm = parse_2d(p + 2);
			if (tzh >= 0 && tzh <= 23 && tzm >= 0 && tzm <= 59) {
				has_tz = 1;
				tz_offset_sec = sign * (tzh * 3600 + tzm * 60);
				p += 4;
			}
		}
	}

	/* Fast same-second cache (ignoring fractional seconds) */
	size_t tz_len = (size_t)(p - tz_start);
	size_t key_len = 19 + tz_len;
	if (key_len <= sizeof(tc->last_raw) && tc->has_last && tc->last_raw_len == key_len &&
	    memcmp(line, tc->last_raw, 19) == 0 &&
	    (tz_len == 0 || memcmp(tz_start, tc->last_raw + 19, tz_len) == 0)) {
		while (p < end && (*p == ' ' || *p == '\t')) {
			++p;
		}
		*out_ts = tc->last_ts;
		return p;
	}

	int year = parse_4d(line);
	int mon = parse_2d(line + 5);
	int day = parse_2d(line + 8);
	int hh = parse_2d(line + 11);
	int mm = parse_2d(line + 14);
	int ss = parse_2d(line + 17);
	if (year < 1970 || mon < 1 || mon > 12 || day < 1 || day > 31 ||
	    hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 60) {
		return NULL;
	}

	time_t ts;
	if (has_tz) {
		int64_t days = days_from_civil(year, (unsigned)mon, (unsigned)day);
		ts = (time_t)(days * 86400 + hh * 3600 + mm * 60 + ss - tz_offset_sec);
	} else {
		ts = local_ymdhms_to_epoch(tc, year, mon, day, hh, mm, ss);
		if (ts == (time_t)-1) {
			return NULL;
		}
	}

	if (key_len <= sizeof(tc->last_raw)) {
		memcpy(tc->last_raw, line, 19);
		if (tz_len) {
			memcpy(tc->last_raw + 19, tz_start, tz_len);
		}
		tc->last_raw_len = key_len;
		tc->last_ts = ts;
		tc->has_last = 1;
	}

	while (p < end && (*p == ' ' || *p == '\t')) {
		++p;
	}
	*out_ts = ts;
	return p;
}

const char *
parse_timestamp_fast(
	time_cache_t *tc,
	timekind_t kind,
	int default_year,
	const char *line,
	size_t line_len,
	time_t *out_ts
)
{
	if (kind == TIMEKIND_ISO) {
		return parse_iso(tc, line, line_len, out_ts);
	}
	return parse_usa(tc, default_year, line, line_len, out_ts);
}

const char *
format_timestamp_fast(time_cache_t *tc, timekind_t kind, time_t ts, size_t *out_len)
{
	if (tc->has_fmt && tc->fmt_ts == ts) {
		*out_len = tc->fmt_len;
		return tc->fmt_buf;
	}

	struct tm tm;
	localtime_r(&ts, &tm);
	static const char *const mon_names[12] = {
		"Jan", "Feb", "Mar", "Apr", "May", "Jun",
		"Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
	};

	size_t n;
	if (kind == TIMEKIND_USA) {
		unsigned m = (unsigned)tm.tm_mon;
		const char *mn = (m < 12) ? mon_names[m] : "???";
		n = (size_t)snprintf(
			tc->fmt_buf,
			sizeof(tc->fmt_buf),
			"%s %02d %02d:%02d:%02d",
			mn,
			tm.tm_mday,
			tm.tm_hour,
			tm.tm_min,
			tm.tm_sec
		);
	} else {
		n = strftime(tc->fmt_buf, sizeof(tc->fmt_buf), "%Y-%m-%dT%H:%M:%S%z", &tm);
	}

	tc->fmt_ts = ts;
	tc->fmt_len = n;
	tc->has_fmt = 1;
	*out_len = n;
	return tc->fmt_buf;
}
