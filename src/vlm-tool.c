#define _XOPEN_SOURCE 700
#define _GNU_SOURCE

#ifdef HAVE_CONFIG_H
#include <config.h>
#endif

#ifndef VERSION
#define VERSION "2.3.0-c"
#endif

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <limits.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#include "ac.h"
#include "arena.h"
#include "builtins.h"
#include "decompress.h"
#include "gcc-compat.h"
#include "hosts.h"
#include "post-process.h"
#include "stanzas.h"
#include "timeparse.h"
#include "vlm-tool.h"
#include "x-funcs.h"
#include "xprintf.h"

#define SEC_PER_MINUTE (60UL)
#define SEC_PER_HOUR   (SEC_PER_MINUTE * 60UL)
#define SEC_PER_DAY    (SEC_PER_HOUR * 24UL)

typedef struct log_stats_s {
	unsigned long read;
	unsigned long outside_window;
	unsigned long unvetted;
	unsigned long dropped;
	unsigned long flattened;
	unsigned long output;
	unsigned long poorly_formed;
} log_stats_t;

typedef struct file_result_s {
	const char *filename;
	size_t file_index;
	entry_t *entries;
	size_t count;
	size_t cap;
	arena_t arena;
	host_table_t hosts;
	log_stats_t stats;
	uint64_t *trigger_hits;
	int failed;
} file_result_t;

typedef struct worker_ctx_s {
	file_result_t *results;
	size_t nfiles;
	_Atomic size_t next_idx;
} worker_ctx_t;

static const char *me = "vlm_tool";
static unsigned nonfatal;
static const char *thumb = "- ";
static char *no_thumb;
static size_t thumb_len;
static unsigned list_triggers;
static unsigned mark_entries;
static unsigned load_builtin_rules = 1;
static const char *ofile;
static unsigned show_rules;
static unsigned colorize;
static ruleset_t triggers;
static ruleset_t ignores;
static int full_year;
static unsigned debug;
static int want_lineno;
static log_stats_t log_stats;
static unsigned do_stats;
static time_t gap_threshold = 10 * 60;
static unsigned do_gap;
static timekind_t date_kind = TIMEKIND_USA;
static const char *about;
static time_t incident;
static time_t window;
static time_t delta_hours;
static time_t future_cutoff;
static int want_dump;

static const char sgr_red[] = "\033[1;31;22;47m";
static const char sgr_reset[] = "\033[0m";

static pthread_mutex_t stderr_lock = PTHREAD_MUTEX_INITIALIZER;

static void
error_msg(const char *fn, int lineno, int e, const char *fmt, ...)
{
	va_list ap;
	pthread_mutex_lock(&stderr_lock);
	fprintf(stderr, "%s: File \"%s\", line %d: ", me, fn ? fn : "<unknown>", lineno);
	va_start(ap, fmt);
	vfprintf(stderr, fmt, ap);
	va_end(ap);
	if (e) {
		fprintf(stderr, "; %s (errno=%d)", strerror(e), e);
	}
	fprintf(stderr, ".\n");
	pthread_mutex_unlock(&stderr_lock);
}

static void
bulk_load(ruleset_t *rs, const char *fn)
{
	FILE *fyle = fopen(fn, "r");
	if (!fyle) {
		fprintf(stderr, "%s: cannot read bulk file [%s].\n", me, fn);
		exit(1);
	}

	char *line = NULL;
	size_t cap = 0;
	ssize_t n;
	while ((n = getline(&line, &cap, fyle)) >= 0) {
		while (n > 0 && isspace((unsigned char)line[n - 1])) {
			line[--n] = '\0';
		}
		char *bp = line;
		while (*bp && isspace((unsigned char)*bp)) {
			++bp;
		}
		if (*bp) {
			ruleset_add(rs, bp, 1);
		}
	}
	free(line);
	fclose(fyle);
}

static void
file_result_push(file_result_t *fr, const entry_t *e)
{
	if (fr->count >= fr->cap) {
		size_t new_cap = fr->cap ? fr->cap * 2 : 1024;
		entry_t *ne = realloc(fr->entries, new_cap * sizeof(entry_t));
		if (!ne) {
			perror("out of memory");
			abort();
		}
		fr->entries = ne;
		fr->cap = new_cap;
	}
	fr->entries[fr->count++] = *e;
}

static void
process_one_file(
	file_result_t *fr,
	ruleset_worker_t *trig_w,
	ruleset_worker_t *ign_w
)
{
	arena_init(&fr->arena, 1024u * 1024u);
	host_table_init(&fr->hosts);
	if (triggers.count > 0) {
		fr->trigger_hits = calloc(triggers.count, sizeof(uint64_t));
		if (!fr->trigger_hits) {
			perror("out of memory");
			abort();
		}
	}

	const char *fn = fr->filename;
	xprintf(1, "Processing file '%s'", fn);

	log_reader_t *reader = log_reader_open(fn);
	if (!reader) {
		error_msg(fn, 0, errno, "could not open file");
		fr->failed = 1;
		return;
	}

	time_cache_t tc;
	time_cache_init(&tc);

	char *buf = NULL;
	size_t cap = 0;
	ssize_t len;
	int lineno = 0;
	uint64_t seq_base = ((uint64_t)fr->file_index) << 40;
	int have_ignores = (ignores.count > 0);
	int have_triggers = (triggers.count > 0);

	while ((len = log_reader_getline(reader, &buf, &cap)) >= 0) {
		++lineno;
		fr->stats.read += 1;

		if (len == 0) {
			fr->stats.unvetted += 1;
			continue;
		}

		/* Vet leading character appropriately for selected date format */
		unsigned char first = (unsigned char)buf[0];
		if (date_kind == TIMEKIND_USA) {
			if (!isalpha(first)) {
				fr->stats.unvetted += 1;
				continue;
			}
		} else {
			if (!isdigit(first)) {
				fr->stats.unvetted += 1;
				continue;
			}
		}

		time_t when = 0;
		const char *host = parse_timestamp_fast(
			&tc, date_kind, full_year, buf, (size_t)len, &when
		);
		if (!host) {
			error_msg(fn, lineno, 0, "unknown date format");
			fr->stats.poorly_formed += 1;
			when = (time_t)0;
			host = ((size_t)len > 16) ? (buf + 16) : (buf + len);
		}

		if (when > future_cutoff) {
			continue;
		}

		if (window && llabs((long long)when - (long long)incident) > (long long)window) {
			fr->stats.outside_window += 1;
			continue;
		}

		/* Split hostname and residual message */
		const char *end = buf + len;
		const char *p = host;
		while (p < end && !isspace((unsigned char)*p)) {
			++p;
		}
		size_t host_len = (size_t)(p - host);
		const char *resid = p;
		if (resid < end) {
			++resid;
		}
		size_t resid_len = (size_t)(end - resid);

		/* Ignore check */
		if (have_ignores && ruleset_match_worker(&ignores, ign_w, resid, resid_len) != UINT32_MAX) {
			fr->stats.dropped += 1;
			continue;
		}

		/* Trigger check */
		uint32_t fired_idx = UINT32_MAX;
		int keep = (int)mark_entries;
		if (have_triggers) {
			fired_idx = ruleset_match_worker(&triggers, trig_w, resid, resid_len);
			if (fired_idx != UINT32_MAX) {
				fr->trigger_hits[fired_idx] += 1;
				keep = 1;
			}
		}

		if (keep) {
			entry_t e;
			e.trigger_rs = (fired_idx != UINT32_MAX) ? &triggers : NULL;
			e.trigger_idx = fired_idx;
			e.host_id = host_table_intern(&fr->hosts, host, host_len);
			e.host_rank = 0;
			e.resid_len = (uint32_t)resid_len;
			e.seq_no = seq_base | (uint64_t)lineno;
			e.timestamp = when;
			e.resid = arena_strdup_len(&fr->arena, resid, resid_len);
			file_result_push(fr, &e);
		}
	}

	free(buf);
	if (log_reader_close(reader) != 0) {
		error_msg(fn, lineno, errno, "cannot close file");
		fr->failed = 1;
	}
}

static void *
worker_main(void *arg)
{
	worker_ctx_t *ctx = arg;
	ruleset_worker_t trig_w;
	ruleset_worker_t ign_w;
	ruleset_worker_init(&trig_w, &triggers, 1);
	ruleset_worker_init(&ign_w, &ignores, 1);

	for (;;) {
		size_t idx = atomic_fetch_add(&ctx->next_idx, 1);
		if (idx >= ctx->nfiles) {
			break;
		}
		process_one_file(&ctx->results[idx], &trig_w, &ign_w);
	}

	ruleset_worker_destroy(&trig_w);
	ruleset_worker_destroy(&ign_w);
	return NULL;
}

static inline int
entry_cmp(const entry_t *a, const entry_t *b)
{
	if (a->timestamp != b->timestamp) {
		return (a->timestamp < b->timestamp) ? -1 : 1;
	}
	if (a->host_rank != b->host_rank) {
		return (a->host_rank < b->host_rank) ? -1 : 1;
	}
	if (a->seq_no != b->seq_no) {
		return (a->seq_no < b->seq_no) ? -1 : 1;
	}
	return 0;
}

static int
qsort_entry_cmp(const void *a, const void *b)
{
	return entry_cmp((const entry_t *)a, (const entry_t *)b);
}

typedef struct heap_node_s {
	size_t file_idx;
	size_t pos;
	entry_t *entry;
} heap_node_t;

static void
heap_sift_down(heap_node_t *h, size_t n, size_t i)
{
	for (;;) {
		size_t l = 2 * i + 1;
		size_t r = l + 1;
		size_t smallest = i;
		if (l < n && entry_cmp(h[l].entry, h[smallest].entry) < 0) {
			smallest = l;
		}
		if (r < n && entry_cmp(h[r].entry, h[smallest].entry) < 0) {
			smallest = r;
		}
		if (smallest == i) {
			break;
		}
		heap_node_t tmp = h[i];
		h[i] = h[smallest];
		h[smallest] = tmp;
		i = smallest;
	}
}

static entry_t **
merge_results(
	file_result_t *results,
	size_t nfiles,
	host_table_t *global_hosts,
	size_t *out_total
)
{
	/* Step 1: Aggregate stats, hits, and merge host tables */
	size_t total = 0;
	uint32_t **remaps = calloc(nfiles, sizeof(uint32_t *));
	if (!remaps) {
		perror("out of memory");
		abort();
	}

	for (size_t fi = 0; fi < nfiles; ++fi) {
		file_result_t *fr = &results[fi];
		if (fr->failed) {
			++nonfatal;
		}
		log_stats.read += fr->stats.read;
		log_stats.poorly_formed += fr->stats.poorly_formed;
		log_stats.unvetted += fr->stats.unvetted;
		log_stats.outside_window += fr->stats.outside_window;
		log_stats.dropped += fr->stats.dropped;
		total += fr->count;

		if (fr->trigger_hits) {
			for (uint32_t t = 0; t < triggers.count; ++t) {
				triggers.rules[t].hits += fr->trigger_hits[t];
			}
			free(fr->trigger_hits);
			fr->trigger_hits = NULL;
		}

		if (fr->hosts.count > 0) {
			remaps[fi] = xmalloc(fr->hosts.count * sizeof(uint32_t));
			for (uint32_t h = 0; h < fr->hosts.count; ++h) {
				remaps[fi][h] = host_table_intern(
					global_hosts, fr->hosts.names[h], fr->hosts.lens[h]
				);
			}
		}
		host_table_destroy(&fr->hosts);
	}

	host_table_compute_ranks(global_hosts);

	/* Step 2: Remap host IDs/ranks and verify per-file sortedness */
	size_t active_files = 0;
	size_t single_idx = 0;
	for (size_t fi = 0; fi < nfiles; ++fi) {
		file_result_t *fr = &results[fi];
		if (fr->count == 0) {
			free(remaps[fi]);
			continue;
		}
		++active_files;
		single_idx = fi;

		uint32_t *rmap = remaps[fi];
		int sorted = 1;
		for (size_t i = 0; i < fr->count; ++i) {
			entry_t *e = &fr->entries[i];
			uint32_t gid = rmap[e->host_id];
			e->host_id = gid;
			e->host_rank = global_hosts->ranks[gid];
			if (sorted && i > 0 && entry_cmp(&fr->entries[i - 1], e) > 0) {
				sorted = 0;
			}
		}
		free(remaps[fi]);

		if (!sorted) {
			xprintf(1, "Sorting out-of-order file %zu (%zu entries)", fi, fr->count);
			qsort(fr->entries, fr->count, sizeof(entry_t), qsort_entry_cmp);
		}
	}
	free(remaps);

	*out_total = total;
	log_stats.flattened = total;
	if (total == 0) {
		return NULL;
	}

	entry_t **flat = xmalloc(total * sizeof(entry_t *));

	/* Step 3: Fast path for 1 active file (O(N), no heap) */
	if (active_files == 1) {
		file_result_t *fr = &results[single_idx];
		for (size_t i = 0; i < fr->count; ++i) {
			flat[i] = &fr->entries[i];
		}
		return flat;
	}

	/* Step 4: K-way min-heap merge (O(N log K)) */
	xprintf(1, "K-way merging %zu entries from %zu files", total, active_files);
	heap_node_t *heap = xmalloc(active_files * sizeof(heap_node_t));
	size_t hsize = 0;
	for (size_t fi = 0; fi < nfiles; ++fi) {
		if (results[fi].count > 0) {
			heap[hsize].file_idx = fi;
			heap[hsize].pos = 0;
			heap[hsize].entry = &results[fi].entries[0];
			++hsize;
		}
	}
	for (size_t i = hsize / 2; i > 0; --i) {
		heap_sift_down(heap, hsize, i - 1);
	}

	size_t out_i = 0;
	while (hsize > 0) {
		flat[out_i++] = heap[0].entry;
		size_t fi = heap[0].file_idx;
		size_t next_pos = heap[0].pos + 1;
		if (next_pos < results[fi].count) {
			heap[0].pos = next_pos;
			heap[0].entry = &results[fi].entries[next_pos];
			heap_sift_down(heap, hsize, 0);
		} else {
			heap[0] = heap[--hsize];
			if (hsize > 0) {
				heap_sift_down(heap, hsize, 0);
			}
		}
	}

	free(heap);
	return flat;
}

static inline void
write_spaces(size_t count)
{
	static const char spaces[65] =
		"                                                                ";
	while (count > 0) {
		size_t chunk = count < 64 ? count : 64;
		fwrite(spaces, 1, chunk, stdout);
		count -= chunk;
	}
}

static void
print_gap_banner(time_t delta)
{
	char buffer[256];
	char *bp = buffer;
	time_t seconds = delta;
	time_t days = seconds / SEC_PER_DAY;
	seconds -= days * SEC_PER_DAY;
	time_t hours = seconds / SEC_PER_HOUR;
	seconds -= hours * SEC_PER_HOUR;
	time_t minutes = seconds / SEC_PER_MINUTE;
	seconds -= minutes * SEC_PER_MINUTE;

	if (days) {
		bp += sprintf(bp, " %lu-day", (unsigned long)days);
	}
	if (hours) {
		bp += sprintf(bp, " %lu-hour", (unsigned long)hours);
	}
	if (minutes) {
		bp += sprintf(bp, " %lu-minute", (unsigned long)minutes);
	}
	if (seconds || bp == buffer) {
		bp += sprintf(bp, " %lu-second", (unsigned long)(seconds ? seconds : delta));
	}
	printf("\n%s***%s gap detected. ***\n\n", no_thumb, buffer);
}

static void
emit_resid_lines(const char *s, size_t len, size_t indent)
{
	const char *p = s;
	const char *end = s + len;
	int do_indent = 0;

	if (len == 0) {
		fputc('\n', stdout);
		return;
	}

	while (p < end) {
		const char *bs = memchr(p, '\\', (size_t)(end - p));
		const char *eos = end;
		while (bs && (bs + 1) < end) {
			if (bs[1] == 'n') {
				eos = bs;
				break;
			}
			bs = memchr(bs + 1, '\\', (size_t)(end - (bs + 1)));
		}
		if (do_indent) {
			write_spaces(indent);
			fputc(' ', stdout);
		}
		fwrite(p, 1, (size_t)(eos - p), stdout);
		fputc('\n', stdout);
		if (eos < end) {
			p = eos + 2;
		} else {
			p = end;
		}
		do_indent = 1;
	}
}

static void
print_entries(entry_t **flat_entries, size_t nentries, const host_table_t *global_hosts)
{
	/* Large stdout buffer for fast bulk emission */
	(void)setvbuf(stdout, NULL, _IOFBF, 262144);

	thumb_len = strlen(thumb);
	no_thumb = xmalloc(thumb_len + 1);
	memset(no_thumb, ' ', thumb_len);
	no_thumb[thumb_len] = '\0';

	unsigned lineno_width = 1;
	if (want_lineno) {
		for (size_t n = nentries; n >= 10; n /= 10) {
			++lineno_width;
		}
	}

	size_t hlen = global_hosts->max_len;
	time_cache_t tc;
	time_cache_init(&tc);

	char *color_scratch = NULL;
	size_t color_cap = 0;

	time_t last_ts = 0;
	int have_last_ts = 0;

	xprintf(1, "Listing %zu entries", nentries);

	for (size_t i = 0; i < nentries; ++i) {
		const entry_t *e = flat_entries[i];
		size_t indent = 0;

		log_stats.output += 1;

		if (do_gap) {
			if (have_last_ts) {
				time_t delta = e->timestamp - last_ts;
				if (delta >= gap_threshold) {
					print_gap_banner(delta);
				}
			}
			last_ts = e->timestamp;
			have_last_ts = 1;
		}

		if (mark_entries) {
			fwrite(e->trigger_rs == NULL ? no_thumb : thumb, 1, thumb_len, stdout);
			indent += thumb_len;
		}

		if (want_lineno) {
			printf("%*lu ", (int)lineno_width, (unsigned long)(i + 1));
			indent += lineno_width;
		}

		if (show_rules) {
			const char *rname = (e->trigger_rs && e->trigger_idx != UINT32_MAX)
				? e->trigger_rs->rules[e->trigger_idx].pattern
				: "";
			printf("%-15.15s ", rname);
			indent += 16;
		}

		size_t when_len = 0;
		const char *when = format_timestamp_fast(&tc, date_kind, e->timestamp, &when_len);
		fwrite(when, 1, when_len, stdout);
		fputc(' ', stdout);
		indent += when_len + 1;

		const char *hname = global_hosts->names[e->host_id];
		size_t hnamelen = global_hosts->lens[e->host_id];
		if (colorize) {
			static const char *const host_colors[6] = {
				"\033[1;31m", "\033[1;32m", "\033[1;33m",
				"\033[1;34m", "\033[1;35m", "\033[1;36m"
			};
			const char *hc = host_colors[(e->host_id + 1) % 6];
			fwrite(hc, 1, 7, stdout);
			fwrite(hname, 1, hnamelen, stdout);
			if (hlen > hnamelen) {
				write_spaces(hlen - hnamelen);
			}
			fputc(' ', stdout);
			fwrite(sgr_reset, 1, sizeof(sgr_reset) - 1, stdout);
		} else {
			fwrite(hname, 1, hnamelen, stdout);
			if (hlen > hnamelen) {
				write_spaces(hlen - hnamelen);
			}
			fputc(' ', stdout);
		}
		indent += hlen;

		/* Residual text (optionally colorizing match span without per-line alloc) */
		if (colorize && e->trigger_rs != NULL && e->trigger_idx != UINT32_MAX) {
			size_t so = 0, eo = 0;
			if (ruleset_find_span(e->trigger_rs, e->trigger_idx, e->resid, e->resid_len, &so, &eo)) {
				/* Check if line contains literal "\\n" */
				int has_esc_nl = 0;
				const char *bs = memchr(e->resid, '\\', e->resid_len);
				while (bs && (size_t)(bs - e->resid) + 1 < e->resid_len) {
					if (bs[1] == 'n') {
						has_esc_nl = 1;
						break;
					}
					bs = memchr(bs + 1, '\\', e->resid_len - (size_t)(bs + 1 - e->resid));
				}

				if (!has_esc_nl) {
					fwrite(e->resid, 1, so, stdout);
					fwrite(sgr_red, 1, sizeof(sgr_red) - 1, stdout);
					fwrite(e->resid + so, 1, eo - so, stdout);
					fwrite(sgr_reset, 1, sizeof(sgr_reset) - 1, stdout);
					fwrite(e->resid + eo, 1, e->resid_len - eo, stdout);
					fputc('\n', stdout);
					continue;
				}

				size_t need = e->resid_len + sizeof(sgr_red) + sizeof(sgr_reset);
				if (need > color_cap) {
					color_cap = need * 2;
					color_scratch = realloc(color_scratch, color_cap);
					if (!color_scratch) {
						perror("out of memory");
						abort();
					}
				}
				char *dst = color_scratch;
				memcpy(dst, e->resid, so);
				dst += so;
				memcpy(dst, sgr_red, sizeof(sgr_red) - 1);
				dst += sizeof(sgr_red) - 1;
				memcpy(dst, e->resid + so, eo - so);
				dst += eo - so;
				memcpy(dst, sgr_reset, sizeof(sgr_reset) - 1);
				dst += sizeof(sgr_reset) - 1;
				memcpy(dst, e->resid + eo, e->resid_len - eo);
				dst += e->resid_len - eo;
				emit_resid_lines(color_scratch, (size_t)(dst - color_scratch), indent);
				continue;
			}
		}

		emit_resid_lines(e->resid, e->resid_len, indent);
	}

	free(color_scratch);
	free(no_thumb);
	no_thumb = NULL;
}

static void
dump_rules(void)
{
	static const char hdr_fmt[] = "%40s  %s\n";
	static const char cnt_fmt[] = "%40s  %lu\n";

	printf("\n");
	printf(hdr_fmt, "R U L E", "Hits");
	printf(hdr_fmt, "------------------", "-----");
	for (uint32_t i = 0; i < triggers.count; ++i) {
		if (triggers.rules[i].hits) {
			printf(cnt_fmt, triggers.rules[i].pattern, (unsigned long)triggers.rules[i].hits);
		}
	}
}

static int
only_messages(const struct dirent *de)
{
	return strncmp(de->d_name, "messages", 8) == 0;
}

static int
needs_quoting(const char *s)
{
	static const char shell_only[] = "\n\t $`{}()[]*#\"";
	unsigned char c;
	while ((c = (unsigned char)*s++) != 0) {
		if (strchr(shell_only, c)) {
			return 1;
		}
	}
	return 0;
}

static void
introspect(int argc, char **argv)
{
	(void)argc;
	const char *sep = (getuid() == 0) ? "# " : "$ ";
	for (char **p = argv; *p; ++p) {
		const char *token = *p;
		const char *fmt;
		if (needs_quoting(token)) {
			fmt = (strchr(token, '\'') == NULL) ? "%s'%s'" : "%s\"%s\"";
		} else {
			fmt = "%s%s";
		}
		printf(fmt, sep, token);
		sep = " ";
	}
	printf(";\n");
}

int
main(int argc, char *argv[])
{
	const char *slash = strrchr(argv[0], '/');
	me = slash ? (slash + 1) : argv[0];

	ruleset_init(&triggers, 0);
	ruleset_init(&ignores, 0);

	int c;
	while ((c = getopt(argc, argv, "Xa:A:cd:DG:gi:I:lmnNO:o:rst:w:W:vy:")) != EOF) {
		switch (c) {
		default:
			fprintf(stderr, "%s: not implemented yet [-%c]\n", me, c);
			++nonfatal;
			break;
		case '?':
			fprintf(stderr, "%s: unknown switch [-%c]\n", me, optopt ? optopt : c);
			++nonfatal;
			break;
		case 'D':
			want_dump = 1;
			break;
		case 'X':
			++debug;
			xprintf_set_debug(debug);
			break;
		case 'a':
			ruleset_add(&triggers, optarg, 0);
			break;
		case 'A':
			bulk_load(&triggers, optarg);
			break;
		case 'c':
			colorize = 1;
			mark_entries = 1;
			break;
		case 'd':
			if (strcasecmp(optarg, "USA") == 0) {
				date_kind = TIMEKIND_USA;
			} else if (strcasecmp(optarg, "ISO") == 0) {
				date_kind = TIMEKIND_ISO;
			} else {
				fprintf(stderr, "Date type not recognized: %s\n", optarg);
				exit(1);
			}
			break;
		case 'g':
			do_gap = 1;
			mark_entries = 1;
			break;
		case 'G':
			gap_threshold = (time_t)strtoul(optarg, NULL, 10);
			break;
		case 'i':
			ruleset_add(&ignores, optarg, 0);
			break;
		case 'I':
			bulk_load(&ignores, optarg);
			break;
		case 'l':
			list_triggers = 1;
			break;
		case 'm':
			mark_entries = 1;
			break;
		case 'n':
			load_builtin_rules = 0;
			break;
		case 'N':
			want_lineno = 1;
			break;
		case 'o':
			ofile = optarg;
			break;
		case 'O':
			delta_hours = (time_t)strtol(optarg, NULL, 0);
			break;
		case 'r':
			show_rules = 1;
			mark_entries = 1;
			break;
		case 's':
			do_stats += 1;
			break;
		case 't':
			thumb = optarg;
			break;
		case 'v':
			printf("%s %s (AC+pthreads"
#ifdef HAVE_ZLIB
			       "+zlib"
#endif
			       ")\n", me, VERSION);
			exit(0);
		case 'w':
			about = optarg;
			break;
		case 'W': {
			char *eos = NULL;
			unsigned long val = strtoul(optarg, &eos, 10);
			switch (tolower((unsigned char)*eos)) {
			case 'w':
				val *= 7UL * 24UL * 3600UL;
				break;
			case 'd':
				val *= 24UL * 3600UL;
				break;
			case 'h':
				val *= 3600UL;
				break;
			case 'm':
				val *= 60UL;
				break;
			case 's':
			case '\0':
				break;
			default:
				fprintf(stderr, "%s: bad scaler '%s'.\n", me, eos);
				exit(1);
			}
			window = (time_t)val;
			break;
		}
		case 'y':
			full_year = (int)strtol(optarg, NULL, 10);
			break;
		}
	}

	if (full_year <= 0) {
		time_t now = time(NULL);
		struct tm tm;
		localtime_r(&now, &tm);
		full_year = tm.tm_year + 1900;
	}

	future_cutoff = time(NULL) + (delta_hours * 3600);

	if (about) {
		time_cache_t tc;
		time_cache_init(&tc);
		if (!parse_timestamp_fast(&tc, date_kind, full_year, about, strlen(about), &incident)) {
			fprintf(stderr, "%s: illegal incident time '%s'.\n", me, about);
			exit(1);
		}
		if (!window) {
			window = (time_t)(24 * 60 * 60);
		}
	}

	if (load_builtin_rules) {
		for (const char *const *bp = builtin_triggers; *bp; ++bp) {
			if (*bp != (const char *)-1) {
				ruleset_add(&triggers, *bp, 0);
			}
		}
	}

	if (list_triggers) {
		for (uint32_t i = 0; i < triggers.count; ++i) {
			puts(triggers.rules[i].pattern);
		}
	}

	/* Compile multi-pattern Aho-Corasick DFAs and regexes */
	triggers.need_spans = (int)colorize;
	ruleset_compile(&triggers);
	ruleset_compile(&ignores);

	if (ofile) {
		if (freopen(ofile, "w", stdout) != stdout) {
			fprintf(stderr, "%s: cannot redirect output to \"%s\".\n", me, ofile);
			exit(1);
		}
	}

	if (mark_entries) {
		introspect(argc, argv);
		printf("\n");
	}

	/* Collect input file list */
	const char **files = NULL;
	char **owned_files = NULL;
	size_t nfiles = 0;

	if (optind < argc) {
		nfiles = (size_t)(argc - optind);
		files = xmalloc(nfiles * sizeof(const char *));
		for (size_t i = 0; i < nfiles; ++i) {
			files[i] = argv[optind + (int)i];
		}
	} else {
		static const char vdir[] = "/var/log";
		struct dirent **namelist = NULL;
		int nf = scandir(vdir, &namelist, only_messages, versionsort);
		if (nf == -1) {
			perror(vdir);
			exit(1);
		}
		nfiles = (size_t)nf;
		files = xmalloc((nfiles ? nfiles : 1) * sizeof(const char *));
		owned_files = xmalloc((nfiles ? nfiles : 1) * sizeof(char *));
		for (size_t i = 0; i < nfiles; ++i) {
			char path[PATH_MAX];
			snprintf(path, sizeof(path), "%s/%s", vdir, namelist[i]->d_name);
			owned_files[i] = xstrdup(path);
			files[i] = owned_files[i];
			free(namelist[i]);
		}
		free(namelist);
	}

	/* Process files (in parallel when multiple non-stdin files exist) */
	file_result_t *results = calloc(nfiles ? nfiles : 1, sizeof(file_result_t));
	if (!results) {
		perror("out of memory");
		abort();
	}
	int has_stdin = 0;
	for (size_t i = 0; i < nfiles; ++i) {
		results[i].filename = files[i];
		results[i].file_index = i;
		if (strcmp(files[i], "-") == 0) {
			has_stdin = 1;
		}
	}

	if (nfiles <= 1 || has_stdin) {
		ruleset_worker_t trig_w;
		ruleset_worker_t ign_w;
		ruleset_worker_init(&trig_w, &triggers, 0);
		ruleset_worker_init(&ign_w, &ignores, 0);
		for (size_t i = 0; i < nfiles; ++i) {
			process_one_file(&results[i], &trig_w, &ign_w);
		}
		ruleset_worker_destroy(&trig_w);
		ruleset_worker_destroy(&ign_w);
	} else {
		long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
		size_t nworkers = (ncpu > 1) ? (size_t)ncpu : 1;
		if (nworkers > nfiles) {
			nworkers = nfiles;
		}
		worker_ctx_t ctx;
		ctx.results = results;
		ctx.nfiles = nfiles;
		atomic_init(&ctx.next_idx, 0);

		/* Main thread participates as worker 0 (reusing shared regex_t),
		 * spawning only (nworkers - 1) additional pthreads. */
		size_t extra = nworkers - 1;
		pthread_t *threads = extra ? xmalloc(extra * sizeof(pthread_t)) : NULL;
		for (size_t w = 0; w < extra; ++w) {
			if (pthread_create(&threads[w], NULL, worker_main, &ctx) != 0) {
				perror("pthread_create");
				abort();
			}
		}

		ruleset_worker_t trig_w;
		ruleset_worker_t ign_w;
		ruleset_worker_init(&trig_w, &triggers, 0);
		ruleset_worker_init(&ign_w, &ignores, 0);
		for (;;) {
			size_t idx = atomic_fetch_add(&ctx.next_idx, 1);
			if (idx >= ctx.nfiles) {
				break;
			}
			process_one_file(&ctx.results[idx], &trig_w, &ign_w);
		}
		ruleset_worker_destroy(&trig_w);
		ruleset_worker_destroy(&ign_w);

		for (size_t w = 0; w < extra; ++w) {
			pthread_join(threads[w], NULL);
		}
		free(threads);
	}

	/* Merge host tables and K-way merge entries */
	host_table_t global_hosts;
	host_table_init(&global_hosts);
	size_t nentries = 0;
	entry_t **flat_entries = merge_results(results, nfiles, &global_hosts, &nentries);

	/* Stanza post-processing on sorted entries */
	if (mark_entries) {
		post_process(flat_entries, nentries, global_hosts.count, (int)colorize);
	}

	/* Emit results */
	print_entries(flat_entries, nentries, &global_hosts);

	if (want_dump) {
		dump_rules();
	}

	if (do_stats) {
		static const char fmt[] = "%15lu %s.\n";
		fprintf(stderr, fmt, log_stats.read,           "entries read");
		fprintf(stderr, fmt, log_stats.poorly_formed,  "poorly-formed entries");
		fprintf(stderr, fmt, log_stats.unvetted,       "unvetted line");
		fprintf(stderr, fmt, log_stats.outside_window, "outside consideration window");
		fprintf(stderr, fmt, log_stats.dropped,        "entries dropped");
		fprintf(stderr, fmt, log_stats.flattened,      "entries kept");
		fprintf(stderr, fmt, log_stats.output,         "entries output");
	}

	/* Clean teardown */
	free(flat_entries);
	for (size_t i = 0; i < nfiles; ++i) {
		free(results[i].entries);
		arena_destroy(&results[i].arena);
	}
	free(results);
	if (owned_files) {
		for (size_t i = 0; i < nfiles; ++i) {
			free(owned_files[i]);
		}
		free(owned_files);
	}
	free(files);
	host_table_destroy(&global_hosts);
	stanza_destroy();
	ruleset_destroy(&triggers);
	ruleset_destroy(&ignores);

	return nonfatal ? 1 : 0;
}
