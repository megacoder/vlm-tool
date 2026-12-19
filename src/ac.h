#ifndef VLM_AC_H
#define VLM_AC_H

#include <regex.h>
#include <stddef.h>
#include <stdint.h>

typedef enum rule_kind_e {
	RULE_LITERAL = 0,       /* Pure case-insensitive ASCII literal */
	RULE_ANCHORED_RE = 1,   /* Regex with mandatory literal anchor in AC */
	RULE_FALLBACK_RE = 2    /* Regex with no >=2 byte literal anchor */
} rule_kind_t;

typedef struct rule_s {
	const char *pattern;    /* Original pattern string */
	int owned_pattern;      /* 1 if pattern must be freed */
	rule_kind_t kind;
	size_t lit_len;         /* Length of literal / anchor */
	regex_t re_nosub;       /* Compiled with REG_EXTENDED|REG_ICASE|REG_NOSUB */
	regex_t re_sub;         /* Compiled with REG_EXTENDED|REG_ICASE (for spans) */
	int has_re_nosub;
	int has_re_sub;
	uint64_t hits;          /* Aggregate match count */
} rule_t;

typedef struct ac_out_s {
	uint32_t rule_idx;
	uint16_t lit_len;
	uint32_t next;          /* Index into out_nodes, or UINT32_MAX */
} ac_out_t;

typedef struct ruleset_s {
	rule_t *rules;
	uint32_t count;
	uint32_t cap;
	int need_spans;         /* If 1, also compile re_sub for highlight spans */

	/* Compiled Aho-Corasick DFA (compact alphabet) */
	uint8_t char_class[256];
	uint32_t alpha_size;
	uint32_t num_states;
	uint32_t *trans;        /* num_states * alpha_size */
	uint32_t *out_head;     /* num_states; UINT32_MAX = none */
	ac_out_t *out_nodes;
	uint32_t out_count;

	/* Indices of RULE_FALLBACK_RE rules (in original rule order) */
	uint32_t *fallback_ids;
	uint32_t fallback_count;

	int compiled;
} ruleset_t;

/*
 * Per-thread matcher scratch + lazy thread-private regex_t cache.
 * Eliminates glibc regexec() internal dfa->lock futex contention across
 * worker pthreads and avoids per-line tested-bitmap memset overhead.
 */
typedef struct ruleset_worker_s {
	const ruleset_t *rs;
	int own_regexes;
	regex_t *re_nosub;
	uint8_t *compiled;
	uint32_t *tested;
	uint32_t stamp;
} ruleset_worker_t;

void ruleset_init(ruleset_t *rs, int need_spans);
void ruleset_destroy(ruleset_t *rs);

void ruleset_worker_init(ruleset_worker_t *w, const ruleset_t *rs, int own_regexes);
void ruleset_worker_destroy(ruleset_worker_t *w);

/* Add a pattern to the ruleset (copy_str=1 duplicates pattern). */
uint32_t ruleset_add(ruleset_t *rs, const char *pattern, int copy_str);

/* Compile Aho-Corasick DFA and regexes. Call once before matching. */
void ruleset_compile(ruleset_t *rs);

/*
 * Fast lock-free match using per-thread worker state: returns the lowest
 * matching rule index (first-match-wins), or UINT32_MAX if no rule matches.
 */
uint32_t ruleset_match_worker(
	const ruleset_t *rs,
	ruleset_worker_t *w,
	const char *text,
	size_t len
);

/*
 * Single-threaded / convenience match wrapper.
 */
uint32_t ruleset_match(const ruleset_t *rs, const char *text, size_t len);

/*
 * Find match byte span [out_so, out_eo) for a known matching rule_idx.
 * Returns 1 on match, 0 otherwise.
 */
int ruleset_find_span(
	const ruleset_t *rs,
	uint32_t rule_idx,
	const char *text,
	size_t len,
	size_t *out_so,
	size_t *out_eo
);

#endif /* VLM_AC_H */
