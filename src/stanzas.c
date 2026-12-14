#include "stanzas.h"
#include "xprintf.h"

#include <stddef.h>
#include <stdlib.h>

static const char *const oops_starters[] = {
	"---\\[ cut here \\]---",
	NULL
};

static const char *const oops_items[] = {
	"---\\[ end trace .* \\]---",
	NULL
};

static stanza_t oops_stanza = {
	.name     = "oops",
	.starters = oops_starters,
	.items    = oops_items,
	.flags    = (STANZA_STOP | STANZA_ISLAST),
	.budget   = 50
};

static const char *const trace_starters[] = {
	"unable to handle",
	"call trace:",
	"kobject_add failed for.*EXIST",
	NULL
};

static const char *const trace_items[] = {
	"[[]<[0-9a-fA-F]*>[]](.*)?",
	NULL
};

static stanza_t trace_stanza = {
	.name     = "trace",
	.starters = trace_starters,
	.items    = trace_items,
	.flags    = STANZA_CONT,
	.budget   = 50
};

static const char *const mem_starters[] = {
	"^kernel: Mem-Info:",
	NULL
};

static const char *const mem_items[] = {
	".*pages non-shared",
	NULL
};

static stanza_t mem_stanza = {
	.name     = "meminfo",
	.starters = mem_starters,
	.items    = mem_items,
	.flags    = (STANZA_STOP | STANZA_ISLAST),
	.budget   = 200
};

static const char *const task_starters[] = {
	"INFO: task.*blocked for more than",
	NULL
};

static const char *const task_items[] = {
	".*",
	NULL
};

static stanza_t task_stanza = {
	.name     = "task",
	.starters = task_starters,
	.items    = task_items,
	.flags    = STANZA_CONT,
	.budget   = 2
};

static const char *const pvm_starters[] = {
	"You might have to change the root device.*",
	NULL
};

static const char *const pvm_items[] = {
	".*",
	NULL
};

static stanza_t pvm_stanza = {
	.name     = "pvm",
	.starters = pvm_starters,
	.items    = pvm_items,
	.flags    = STANZA_CONT,
	.budget   = 3
};

static stanza_t *stanzas[] = {
	&oops_stanza,
	&trace_stanza,
	&mem_stanza,
	&task_stanza,
	&pvm_stanza,
	NULL
};

/* Combined starter ruleset across all stanzas for single-pass matching */
static ruleset_t all_starters_rs;
static stanza_t **starter_to_stanza;
static uint32_t starter_map_cap;
static int stanzas_initialized;

void
stanza_setup(int need_spans)
{
	if (stanzas_initialized) {
		return;
	}
	stanzas_initialized = 1;

	ruleset_init(&all_starters_rs, need_spans);
	starter_map_cap = 16;
	starter_to_stanza = malloc(starter_map_cap * sizeof(stanza_t *));
	if (!starter_to_stanza) {
		abort();
	}

	for (stanza_t **stp = stanzas; *stp; ++stp) {
		stanza_t *s = *stp;
		xprintf(1, "Compiling stanza '%s'", s->name);
		for (size_t i = 0; s->starters[i]; ++i) {
			uint32_t idx = ruleset_add(&all_starters_rs, s->starters[i], 0);
			if (idx >= starter_map_cap) {
				starter_map_cap *= 2;
				starter_to_stanza = realloc(starter_to_stanza, starter_map_cap * sizeof(stanza_t *));
				if (!starter_to_stanza) {
					abort();
				}
			}
			starter_to_stanza[idx] = s;
		}
		ruleset_init(&s->item_rs, need_spans);
		for (size_t i = 0; s->items[i]; ++i) {
			ruleset_add(&s->item_rs, s->items[i], 0);
		}
		ruleset_compile(&s->item_rs);
	}
	ruleset_compile(&all_starters_rs);
}

void
stanza_destroy(void)
{
	if (!stanzas_initialized) {
		return;
	}
	ruleset_destroy(&all_starters_rs);
	free(starter_to_stanza);
	starter_to_stanza = NULL;
	for (stanza_t **stp = stanzas; *stp; ++stp) {
		ruleset_destroy(&(*stp)->item_rs);
	}
	stanzas_initialized = 0;
}

stanza_t *
stanza_match_starter(entry_t *e)
{
	uint32_t idx = ruleset_match(&all_starters_rs, e->resid, e->resid_len);
	if (idx != UINT32_MAX) {
		e->trigger_rs = &all_starters_rs;
		e->trigger_idx = idx;
		return starter_to_stanza[idx];
	}
	return NULL;
}

int
stanza_match_item(stanza_t *stanza, entry_t *e)
{
	uint32_t idx = ruleset_match(&stanza->item_rs, e->resid, e->resid_len);
	if (idx != UINT32_MAX) {
		e->trigger_rs = &stanza->item_rs;
		e->trigger_idx = idx;
		return 1;
	}
	return 0;
}
