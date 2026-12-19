#define _GNU_SOURCE
#include "ac.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define AC_NONE UINT32_MAX

static void *
ac_xmalloc(size_t n)
{
	void *p = malloc(n);
	if (!p) {
		perror("out of memory");
		abort();
	}
	return p;
}

static void *
ac_xcalloc(size_t n, size_t sz)
{
	void *p = calloc(n, sz);
	if (!p) {
		perror("out of memory");
		abort();
	}
	return p;
}

static inline unsigned char
ascii_lower(unsigned char c)
{
	return (c >= 'A' && c <= 'Z') ? (unsigned char)(c + ('a' - 'A')) : c;
}

/*
 * Sound ERE literal extractor:
 * - If the entire pattern is an unquantified ASCII literal, sets *is_pure_lit = 1
 *   and copies it into out.
 * - Otherwise, extracts the longest literal substring GUARANTEED to appear in
 *   every match of the ERE (0 false negatives). Returns its length (0 if none).
 */
static size_t
extract_required_literal(
	const char *pat,
	char *out,
	size_t out_cap,
	int *is_pure_lit
)
{
	*is_pure_lit = 0;
	size_t plen = strlen(pat);
	if (plen == 0) {
		return 0;
	}

	/* First pass: check for any top-level alternation '|' or non-ASCII bytes */
	int pdepth = 0;
	int in_bracket = 0;
	int has_meta = 0;
	for (size_t i = 0; i < plen; ++i) {
		unsigned char c = (unsigned char)pat[i];
		if (c >= 0x80) {
			/* Non-ASCII: let POSIX regex handle locale case folding */
			return 0;
		}
		if (in_bracket) {
			if (c == '[' && i + 1 < plen &&
			    (pat[i + 1] == ':' || pat[i + 1] == '.' || pat[i + 1] == '=')) {
				char delim = pat[i + 1];
				i += 2;
				while (i + 1 < plen && !(pat[i] == delim && pat[i + 1] == ']')) {
					++i;
				}
				if (i + 1 < plen) {
					++i;
				}
			} else if (c == ']') {
				in_bracket = 0;
			}
			continue;
		}
		if (c == '\\') {
			has_meta = 1;
			if (i + 1 < plen) {
				++i;
			}
			continue;
		}
		if (c == '[') {
			has_meta = 1;
			in_bracket = 1;
			if (i + 1 < plen && pat[i + 1] == '^') {
				++i;
			}
			if (i + 1 < plen && pat[i + 1] == ']') {
				++i;
			}
			continue;
		}
		if (c == '(') {
			has_meta = 1;
			++pdepth;
			continue;
		}
		if (c == ')') {
			has_meta = 1;
			if (pdepth > 0) {
				--pdepth;
			}
			continue;
		}
		if (c == '|' && pdepth == 0) {
			/* Top-level alternation: no single mandatory literal */
			return 0;
		}
		if (c == '.' || c == '*' || c == '+' || c == '?' ||
		    c == '{' || c == '}' || c == '^' || c == '$' || c == '|') {
			has_meta = 1;
		}
	}

	if (!has_meta && plen < out_cap) {
		memcpy(out, pat, plen + 1);
		*is_pure_lit = 1;
		return plen;
	}

	/* Second pass: find longest guaranteed literal run at paren depth 0 */
	char cur[256];
	size_t cur_len = 0;
	char best[256];
	size_t best_len = 0;

	size_t i = 0;
	while (i < plen) {
		unsigned char c = (unsigned char)pat[i];
		int atom_is_lit = 0;
		char lit_char = 0;
		size_t next_i = i + 1;

		if (c == '(') {
			int d = 1;
			next_i = i + 1;
			int br = 0;
			while (next_i < plen && d > 0) {
				char ch = pat[next_i];
				if (br) {
					if (ch == '[' && next_i + 1 < plen &&
					    (pat[next_i + 1] == ':' || pat[next_i + 1] == '.' || pat[next_i + 1] == '=')) {
						char dl = pat[next_i + 1];
						next_i += 2;
						while (next_i + 1 < plen && !(pat[next_i] == dl && pat[next_i + 1] == ']')) {
							++next_i;
						}
						if (next_i + 1 < plen) {
							next_i += 2;
						}
						continue;
					}
					if (ch == ']') {
						br = 0;
					}
					++next_i;
					continue;
				}
				if (ch == '\\' && next_i + 1 < plen) {
					next_i += 2;
					continue;
				}
				if (ch == '[') {
					br = 1;
					++next_i;
					if (next_i < plen && pat[next_i] == '^') {
						++next_i;
					}
					if (next_i < plen && pat[next_i] == ']') {
						++next_i;
					}
					continue;
				}
				if (ch == '(') {
					++d;
				} else if (ch == ')') {
					--d;
				}
				++next_i;
			}
		} else if (c == '[') {
			/* Check for exact single-char bracket class like [(] or [[] or []] */
			if (i + 2 < plen && pat[i + 1] != '^' && pat[i + 2] == ']') {
				atom_is_lit = 1;
				lit_char = pat[i + 1];
				next_i = i + 3;
			} else {
				next_i = i + 1;
				if (next_i < plen && pat[next_i] == '^') {
					++next_i;
				}
				if (next_i < plen && pat[next_i] == ']') {
					++next_i;
				}
				while (next_i < plen && pat[next_i] != ']') {
					if (pat[next_i] == '[' && next_i + 1 < plen &&
					    (pat[next_i + 1] == ':' || pat[next_i + 1] == '.' || pat[next_i + 1] == '=')) {
						char dl = pat[next_i + 1];
						next_i += 2;
						while (next_i + 1 < plen && !(pat[next_i] == dl && pat[next_i + 1] == ']')) {
							++next_i;
						}
						if (next_i + 1 < plen) {
							next_i += 2;
						}
						continue;
					}
					++next_i;
				}
				if (next_i < plen && pat[next_i] == ']') {
					++next_i;
				}
			}
		} else if (c == '\\' && i + 1 < plen) {
			unsigned char esc = (unsigned char)pat[i + 1];
			next_i = i + 2;
			/* Only escaped punctuation is guaranteed literal in GNU ERE */
			if (ispunct(esc)) {
				atom_is_lit = 1;
				lit_char = (char)esc;
			}
		} else if (c == '.' || c == '^' || c == '$' || c == '*' ||
		           c == '+' || c == '?' || c == '{' || c == '}' || c == '|') {
			atom_is_lit = 0;
			next_i = i + 1;
		} else {
			atom_is_lit = 1;
			lit_char = (char)c;
			next_i = i + 1;
		}

		/* Inspect quantifier immediately following this atom */
		int optional = 0;
		int repeats = 0;
		if (next_i < plen) {
			char q = pat[next_i];
			if (q == '?' || q == '*') {
				optional = 1;
				++next_i;
			} else if (q == '+') {
				repeats = 1;
				++next_i;
			} else if (q == '{') {
				size_t qi = next_i + 1;
				int min_rep = 0;
				int have_digits = 0;
				while (qi < plen && isdigit((unsigned char)pat[qi])) {
					min_rep = min_rep * 10 + (pat[qi] - '0');
					have_digits = 1;
					++qi;
				}
				while (qi < plen && pat[qi] != '}') {
					++qi;
				}
				if (qi < plen && pat[qi] == '}' && have_digits) {
					if (min_rep == 0) {
						optional = 1;
					} else {
						repeats = 1;
					}
					next_i = qi + 1;
				}
			}
		}

		if (atom_is_lit && !optional) {
			if (cur_len + 1 < sizeof(cur)) {
				cur[cur_len++] = lit_char;
			}
			if (cur_len > best_len) {
				best_len = cur_len;
				memcpy(best, cur, cur_len);
			}
			if (repeats) {
				/* Could match 2+ copies, so break run after appending 1 guaranteed char */
				cur_len = 0;
			}
		} else {
			cur_len = 0;
		}

		i = next_i;
	}

	if (best_len >= 2 && best_len < out_cap) {
		memcpy(out, best, best_len);
		out[best_len] = '\0';
		return best_len;
	}
	return 0;
}

void
ruleset_init(ruleset_t *rs, int need_spans)
{
	memset(rs, 0, sizeof(*rs));
	rs->need_spans = need_spans;
}

void
ruleset_destroy(ruleset_t *rs)
{
	for (uint32_t i = 0; i < rs->count; ++i) {
		if (rs->rules[i].has_re_nosub) {
			regfree(&rs->rules[i].re_nosub);
		}
		if (rs->rules[i].has_re_sub) {
			regfree(&rs->rules[i].re_sub);
		}
		if (rs->rules[i].owned_pattern) {
			free((void *)rs->rules[i].pattern);
		}
	}
	free(rs->rules);
	free(rs->trans);
	free(rs->out_head);
	free(rs->out_nodes);
	free(rs->fallback_ids);
	memset(rs, 0, sizeof(*rs));
}

uint32_t
ruleset_add(ruleset_t *rs, const char *pattern, int copy_str)
{
	if (rs->count >= rs->cap) {
		uint32_t new_cap = rs->cap ? rs->cap * 2 : 64;
		rule_t *nr = realloc(rs->rules, new_cap * sizeof(rule_t));
		if (!nr) {
			perror("out of memory");
			abort();
		}
		rs->rules = nr;
		rs->cap = new_cap;
	}

	uint32_t idx = rs->count++;
	rule_t *r = &rs->rules[idx];
	memset(r, 0, sizeof(*r));
	if (copy_str) {
		char *dup = strdup(pattern);
		if (!dup) {
			perror("out of memory");
			abort();
		}
		r->pattern = dup;
		r->owned_pattern = 1;
	} else {
		r->pattern = pattern;
		r->owned_pattern = 0;
	}
	return idx;
}

typedef struct trie_node_s {
	uint32_t *next;
	uint32_t fail;
	uint32_t out_head;
} trie_node_t;

static void
compile_regex_or_die(regex_t *re, const char *pat, int flags)
{
	int rc = regcomp(re, pat, flags);
	if (rc != 0) {
		char errbuf[256];
		regerror(rc, re, errbuf, sizeof(errbuf));
		fprintf(stderr, "vlm-tool: failed to compile regex '%s': %s\n", pat, errbuf);
		exit(1);
	}
}

void
ruleset_compile(ruleset_t *rs)
{
	if (rs->compiled) {
		return;
	}
	rs->compiled = 1;

	if (rs->count == 0) {
		return;
	}

	/* Step 1: Analyze each rule and extract literals/anchors */
	char **anchors = ac_xcalloc(rs->count, sizeof(char *));
	size_t *anchor_lens = ac_xcalloc(rs->count, sizeof(size_t));
	uint8_t used_char[256];
	memset(used_char, 0, sizeof(used_char));

	uint32_t ac_patterns = 0;
	uint32_t fallback_cnt = 0;

	for (uint32_t i = 0; i < rs->count; ++i) {
		rule_t *r = &rs->rules[i];
		char litbuf[256];
		int is_pure = 0;
		size_t llen = extract_required_literal(r->pattern, litbuf, sizeof(litbuf), &is_pure);

		if (is_pure && llen > 0) {
			r->kind = RULE_LITERAL;
			r->lit_len = llen;
			anchors[i] = ac_xmalloc(llen + 1);
			for (size_t k = 0; k < llen; ++k) {
				unsigned char lc = ascii_lower((unsigned char)litbuf[k]);
				anchors[i][k] = (char)lc;
				used_char[lc] = 1;
			}
			anchors[i][llen] = '\0';
			anchor_lens[i] = llen;
			++ac_patterns;
		} else {
			if (llen >= 2) {
				r->kind = RULE_ANCHORED_RE;
				r->lit_len = llen;
				anchors[i] = ac_xmalloc(llen + 1);
				for (size_t k = 0; k < llen; ++k) {
					unsigned char lc = ascii_lower((unsigned char)litbuf[k]);
					anchors[i][k] = (char)lc;
					used_char[lc] = 1;
				}
				anchors[i][llen] = '\0';
				anchor_lens[i] = llen;
				++ac_patterns;
			} else {
				r->kind = RULE_FALLBACK_RE;
				++fallback_cnt;
			}
			compile_regex_or_die(&r->re_nosub, r->pattern, REG_EXTENDED | REG_ICASE | REG_NOSUB);
			r->has_re_nosub = 1;
			if (rs->need_spans) {
				compile_regex_or_die(&r->re_sub, r->pattern, REG_EXTENDED | REG_ICASE);
				r->has_re_sub = 1;
			}
		}
	}

	if (fallback_cnt > 0) {
		rs->fallback_ids = ac_xmalloc(fallback_cnt * sizeof(uint32_t));
		rs->fallback_count = 0;
		for (uint32_t i = 0; i < rs->count; ++i) {
			if (rs->rules[i].kind == RULE_FALLBACK_RE) {
				rs->fallback_ids[rs->fallback_count++] = i;
			}
		}
	}

	if (ac_patterns == 0) {
		free(anchors);
		free(anchor_lens);
		return;
	}

	/* Step 2: Build compact case-folded alphabet (0 = "other") */
	memset(rs->char_class, 0, sizeof(rs->char_class));
	uint32_t alpha = 1;
	for (int c = 0; c < 256; ++c) {
		if (used_char[c]) {
			rs->char_class[c] = (uint8_t)alpha;
			if (c >= 'a' && c <= 'z') {
				rs->char_class[c - ('a' - 'A')] = (uint8_t)alpha;
			}
			++alpha;
		}
	}
	rs->alpha_size = alpha;

	/* Step 3: Build Aho-Corasick trie */
	uint32_t states_cap = 256;
	uint32_t num_states = 1;
	uint32_t *trans = ac_xcalloc((size_t)states_cap * alpha, sizeof(uint32_t));
	uint32_t *fail = ac_xcalloc(states_cap, sizeof(uint32_t));
	uint32_t *out_head = ac_xmalloc(states_cap * sizeof(uint32_t));
	out_head[0] = AC_NONE;

	uint32_t out_cap = ac_patterns * 2 + 16;
	uint32_t out_cnt = 0;
	ac_out_t *out_nodes = ac_xmalloc(out_cap * sizeof(ac_out_t));

	for (uint32_t i = 0; i < rs->count; ++i) {
		if (!anchors[i]) {
			continue;
		}
		uint32_t st = 0;
		for (size_t k = 0; k < anchor_lens[i]; ++k) {
			uint8_t cls = rs->char_class[(unsigned char)anchors[i][k]];
			uint32_t nxt = trans[(size_t)st * alpha + cls];
			if (nxt == 0) {
				if (num_states >= states_cap) {
					uint32_t new_cap = states_cap * 2;
					uint32_t *nt = realloc(trans, (size_t)new_cap * alpha * sizeof(uint32_t));
					uint32_t *nf = realloc(fail, new_cap * sizeof(uint32_t));
					uint32_t *no = realloc(out_head, new_cap * sizeof(uint32_t));
					if (!nt || !nf || !no) {
						perror("out of memory");
						abort();
					}
					memset(nt + (size_t)states_cap * alpha, 0,
					       (size_t)(new_cap - states_cap) * alpha * sizeof(uint32_t));
					memset(nf + states_cap, 0, (new_cap - states_cap) * sizeof(uint32_t));
					trans = nt;
					fail = nf;
					out_head = no;
					states_cap = new_cap;
				}
				nxt = num_states++;
				out_head[nxt] = AC_NONE;
				trans[(size_t)st * alpha + cls] = nxt;
			}
			st = nxt;
		}
		/* Append output node (preserving rule order: push front or back) */
		if (out_cnt >= out_cap) {
			out_cap *= 2;
			out_nodes = realloc(out_nodes, out_cap * sizeof(ac_out_t));
			if (!out_nodes) {
				perror("out of memory");
				abort();
			}
		}
		out_nodes[out_cnt].rule_idx = i;
		out_nodes[out_cnt].lit_len = (uint16_t)anchor_lens[i];
		out_nodes[out_cnt].next = out_head[st];
		out_head[st] = out_cnt++;
	}

	/* Step 4: BFS to build failure links and complete DFA transitions */
	uint32_t *queue = ac_xmalloc(num_states * sizeof(uint32_t));
	uint32_t qh = 0, qt = 0;

	for (uint32_t cls = 0; cls < alpha; ++cls) {
		uint32_t nxt = trans[cls];
		if (nxt != 0) {
			fail[nxt] = 0;
			queue[qt++] = nxt;
		}
	}

	while (qh < qt) {
		uint32_t u = queue[qh++];
		uint32_t f = fail[u];

		/* Merge dictionary outputs from failure state into u */
		if (out_head[f] != AC_NONE) {
			/* Copy chain from f so each state has a flat standalone list */
			for (uint32_t oi = out_head[f]; oi != AC_NONE; oi = out_nodes[oi].next) {
				if (out_cnt >= out_cap) {
					out_cap *= 2;
					out_nodes = realloc(out_nodes, out_cap * sizeof(ac_out_t));
					if (!out_nodes) {
						perror("out of memory");
						abort();
					}
				}
				out_nodes[out_cnt].rule_idx = out_nodes[oi].rule_idx;
				out_nodes[out_cnt].lit_len = out_nodes[oi].lit_len;
				out_nodes[out_cnt].next = out_head[u];
				out_head[u] = out_cnt++;
			}
		}

		for (uint32_t cls = 0; cls < alpha; ++cls) {
			uint32_t v = trans[(size_t)u * alpha + cls];
			if (v != 0) {
				fail[v] = trans[(size_t)f * alpha + cls];
				queue[qt++] = v;
			} else {
				/* Direct DFA transition! Zero failure-link chasing at scan time */
				trans[(size_t)u * alpha + cls] = trans[(size_t)f * alpha + cls];
			}
		}
	}

	free(queue);
	free(fail);
	for (uint32_t i = 0; i < rs->count; ++i) {
		free(anchors[i]);
	}
	free(anchors);
	free(anchor_lens);

	rs->num_states = num_states;
	rs->trans = trans;
	rs->out_head = out_head;
	rs->out_nodes = out_nodes;
	rs->out_count = out_cnt;
}

void
ruleset_worker_init(ruleset_worker_t *w, const ruleset_t *rs, int own_regexes)
{
	memset(w, 0, sizeof(*w));
	w->rs = rs;
	w->own_regexes = own_regexes;
	if (rs->count == 0) {
		return;
	}
	w->tested = ac_xcalloc(rs->count, sizeof(uint32_t));
	if (own_regexes) {
		w->re_nosub = ac_xcalloc(rs->count, sizeof(regex_t));
		w->compiled = ac_xcalloc(rs->count, sizeof(uint8_t));
	}
}

void
ruleset_worker_destroy(ruleset_worker_t *w)
{
	if (!w || !w->rs) {
		return;
	}
	if (w->own_regexes && w->re_nosub && w->compiled) {
		for (uint32_t i = 0; i < w->rs->count; ++i) {
			if (w->compiled[i]) {
				regfree(&w->re_nosub[i]);
			}
		}
	}
	free(w->re_nosub);
	free(w->compiled);
	free(w->tested);
	memset(w, 0, sizeof(*w));
}

static inline const regex_t *
worker_get_re(const ruleset_t *rs, ruleset_worker_t *w, uint32_t ridx)
{
	if (!w || !w->own_regexes) {
		return &rs->rules[ridx].re_nosub;
	}
	if (!w->compiled[ridx]) {
		if (regcomp(&w->re_nosub[ridx], rs->rules[ridx].pattern,
			    REG_EXTENDED | REG_ICASE | REG_NOSUB) != 0) {
			perror("out of pattern memory");
			abort();
		}
		w->compiled[ridx] = 1;
	}
	return &w->re_nosub[ridx];
}

uint32_t
ruleset_match_worker(
	const ruleset_t *rs,
	ruleset_worker_t *w,
	const char *text,
	size_t len
)
{
	if (rs->count == 0) {
		return AC_NONE;
	}

	uint32_t best = AC_NONE;
	uint32_t stamp = ++w->stamp;
	if (stamp == 0) {
		memset(w->tested, 0, rs->count * sizeof(uint32_t));
		stamp = ++w->stamp;
	}
	uint32_t *tested = w->tested;

	if (rs->num_states > 0) {
		const uint8_t *cc = rs->char_class;
		const uint32_t alpha = rs->alpha_size;
		const uint32_t *trans = rs->trans;
		const uint32_t *out_head = rs->out_head;
		const ac_out_t *out_nodes = rs->out_nodes;
		const unsigned char *p = (const unsigned char *)text;
		uint32_t st = 0;

		for (size_t i = 0; i < len; ++i) {
			st = trans[(size_t)st * alpha + cc[p[i]]];
			uint32_t oi = out_head[st];
			if (oi != AC_NONE) {
				do {
					uint32_t ridx = out_nodes[oi].rule_idx;
					if (ridx < best) {
						const rule_t *r = &rs->rules[ridx];
						if (r->kind == RULE_LITERAL) {
							best = ridx;
							if (best == 0) {
								return 0;
							}
						} else if (tested[ridx] != stamp) {
							tested[ridx] = stamp;
							const regex_t *re = worker_get_re(rs, w, ridx);
							if (regexec(re, text, 0, NULL, 0) == 0) {
								best = ridx;
								if (best == 0) {
									return 0;
								}
							}
						}
					}
					oi = out_nodes[oi].next;
				} while (oi != AC_NONE);
			}
		}
	}

	/* Check any unanchorable fallback regexes with lower index than best */
	for (uint32_t i = 0; i < rs->fallback_count; ++i) {
		uint32_t ridx = rs->fallback_ids[i];
		if (ridx >= best) {
			break; /* fallback_ids is sorted ascending */
		}
		const regex_t *re = worker_get_re(rs, w, ridx);
		if (regexec(re, text, 0, NULL, 0) == 0) {
			best = ridx;
			break;
		}
	}

	return best;
}

uint32_t
ruleset_match(const ruleset_t *rs, const char *text, size_t len)
{
	if (rs->count == 0) {
		return AC_NONE;
	}

	uint32_t best = AC_NONE;

	/* Track which anchored regexes were already tested on this line */
	uint8_t tested_stack[256];
	uint8_t *tested = tested_stack;
	if (rs->count > sizeof(tested_stack)) {
		tested = ac_xcalloc(rs->count, 1);
	} else {
		memset(tested_stack, 0, rs->count);
	}

	if (rs->num_states > 0) {
		const uint8_t *cc = rs->char_class;
		const uint32_t alpha = rs->alpha_size;
		const uint32_t *trans = rs->trans;
		const uint32_t *out_head = rs->out_head;
		const ac_out_t *out_nodes = rs->out_nodes;
		const unsigned char *p = (const unsigned char *)text;
		uint32_t st = 0;

		for (size_t i = 0; i < len; ++i) {
			st = trans[(size_t)st * alpha + cc[p[i]]];
			uint32_t oi = out_head[st];
			if (oi != AC_NONE) {
				do {
					uint32_t ridx = out_nodes[oi].rule_idx;
					if (ridx < best) {
						const rule_t *r = &rs->rules[ridx];
						if (r->kind == RULE_LITERAL) {
							best = ridx;
							if (best == 0) {
								goto done;
							}
						} else if (!tested[ridx]) {
							tested[ridx] = 1;
							if (regexec(&r->re_nosub, text, 0, NULL, 0) == 0) {
								best = ridx;
								if (best == 0) {
									goto done;
								}
							}
						}
					}
					oi = out_nodes[oi].next;
				} while (oi != AC_NONE);
			}
		}
	}

	/* Check any unanchorable fallback regexes with lower index than best */
	for (uint32_t i = 0; i < rs->fallback_count; ++i) {
		uint32_t ridx = rs->fallback_ids[i];
		if (ridx >= best) {
			break; /* fallback_ids is sorted ascending */
		}
		if (regexec(&rs->rules[ridx].re_nosub, text, 0, NULL, 0) == 0) {
			best = ridx;
			break;
		}
	}

done:
	if (tested != tested_stack) {
		free(tested);
	}
	return best;
}

int
ruleset_find_span(
	const ruleset_t *rs,
	uint32_t rule_idx,
	const char *text,
	size_t len,
	size_t *out_so,
	size_t *out_eo
)
{
	if (rule_idx >= rs->count) {
		return 0;
	}
	const rule_t *r = &rs->rules[rule_idx];
	if (r->kind == RULE_LITERAL) {
		/* Fast ASCII case-insensitive substring search */
		const char *needle = r->pattern;
		size_t nlen = r->lit_len;
		if (nlen == 0 || nlen > len) {
			return 0;
		}
		unsigned char first = ascii_lower((unsigned char)needle[0]);
		size_t limit = len - nlen;
		for (size_t i = 0; i <= limit; ++i) {
			if (ascii_lower((unsigned char)text[i]) == first) {
				size_t k = 1;
				while (k < nlen &&
				       ascii_lower((unsigned char)text[i + k]) ==
				       ascii_lower((unsigned char)needle[k])) {
					++k;
				}
				if (k == nlen) {
					*out_so = i;
					*out_eo = i + nlen;
					return 1;
				}
			}
		}
		return 0;
	}

	if (r->has_re_sub) {
		regmatch_t rm[1];
		if (regexec(&r->re_sub, text, 1, rm, 0) == 0 && rm[0].rm_so >= 0 && rm[0].rm_eo >= rm[0].rm_so) {
			*out_so = (size_t)rm[0].rm_so;
			*out_eo = (size_t)rm[0].rm_eo;
			return 1;
		}
	}
	return 0;
}
