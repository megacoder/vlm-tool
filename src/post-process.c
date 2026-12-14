#include "post-process.h"
#include "stanzas.h"
#include "xprintf.h"

#include <stdio.h>
#include <stdlib.h>

void
post_process(entry_t **flat_entries, size_t nentries, uint32_t num_hosts, int need_spans)
{
	if (nentries == 0 || num_hosts == 0) {
		return;
	}

	xprintf(1, "Postprocessing %zu entries across %u hosts", nentries, num_hosts);
	stanza_setup(need_spans);

	stanza_t **in_stanza = calloc(num_hosts, sizeof(stanza_t *));
	uint16_t *stanza_budget = calloc(num_hosts, sizeof(uint16_t));
	const ruleset_t **began_rs = calloc(num_hosts, sizeof(const ruleset_t *));
	uint32_t *began_idx = malloc(num_hosts * sizeof(uint32_t));
	if (!in_stanza || !stanza_budget || !began_rs || !began_idx) {
		perror("out of memory");
		abort();
	}
	for (uint32_t h = 0; h < num_hosts; ++h) {
		began_idx[h] = UINT32_MAX;
	}

	for (size_t i = 0; i < nentries; ++i) {
		entry_t *e = flat_entries[i];
		uint32_t hid = e->host_id;

		if (in_stanza[hid]) {
			stanza_t *st = in_stanza[hid];
			int match_ends = (st->flags & STANZA_STOP) != 0;
			int mark_ender = (st->flags & STANZA_ISLAST) != 0;
			int stanza_ended = 0;

			e->trigger_rs = began_rs[hid];
			e->trigger_idx = began_idx[hid];

			if (stanza_budget[hid] > 0 && --stanza_budget[hid] == 0) {
				stanza_ended = 1;
			} else {
				int matched = stanza_match_item(st, e);
				if (matched && match_ends) {
					stanza_ended = 1;
				} else if (!matched && !match_ends) {
					stanza_ended = 1;
				}
			}

			if (!stanza_ended) {
				continue;
			}

			if (!mark_ender) {
				e->trigger_rs = NULL;
				e->trigger_idx = UINT32_MAX;
			}
			stanza_budget[hid] = 0;
			in_stanza[hid] = NULL;
			began_rs[hid] = NULL;
			began_idx[hid] = UINT32_MAX;
			/* Fall through to consider if this entry starts a new stanza */
		}

		stanza_t *started = stanza_match_starter(e);
		if (started) {
			in_stanza[hid] = started;
			began_rs[hid] = e->trigger_rs;
			began_idx[hid] = e->trigger_idx;
			stanza_budget[hid] = started->budget;
		}
	}

	free(in_stanza);
	free(stanza_budget);
	free(began_rs);
	free(began_idx);
}
