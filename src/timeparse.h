#ifndef VLM_TIMEPARSE_H
#define VLM_TIMEPARSE_H

#include <stddef.h>
#include <stdint.h>
#include <time.h>

typedef enum timekind_e {
	TIMEKIND_USA = 0,
	TIMEKIND_ISO = 1
} timekind_t;

typedef struct time_cache_s {
	/* Same-second raw prefix cache */
	char last_raw[40];
	size_t last_raw_len;
	time_t last_ts;
	int has_last;

	/* Day-level local midnight cache (for fast non-DST arithmetic) */
	int cached_year;  /* Full year, e.g. 2026 */
	int cached_mon;   /* 1..12 */
	int cached_day;   /* 1..31 */
	time_t day_start; /* local midnight */
	int day_is_normal;/* 1 if day has exactly 86400s (no DST transition) */

	/* Output formatting cache */
	time_t fmt_ts;
	int has_fmt;
	char fmt_buf[64];
	size_t fmt_len;
} time_cache_t;

void time_cache_init(time_cache_t *tc);

/*
 * Parse timestamp at start of line.
 * On success, writes epoch to *out_ts and returns pointer to first char
 * of hostname (skipping whitespace after timestamp).
 * On failure, returns NULL.
 */
const char *parse_timestamp_fast(
	time_cache_t *tc,
	timekind_t kind,
	int default_year, /* full year e.g. 2026 */
	const char *line,
	size_t line_len,
	time_t *out_ts
);

/*
 * Format timestamp into tc->fmt_buf (cached across identical timestamps).
 * Returns pointer to NUL-terminated formatted string and sets *out_len.
 */
const char *format_timestamp_fast(
	time_cache_t *tc,
	timekind_t kind,
	time_t ts,
	size_t *out_len
);

#endif /* VLM_TIMEPARSE_H */
