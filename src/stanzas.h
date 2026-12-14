#ifndef _STANZAS_H
#define _STANZAS_H

#include <stdint.h>
#include "ac.h"
#include "vlm-tool.h"

#define STANZA_CONT   (0U << 0) /* Rule match extends stanza */
#define STANZA_STOP   (1U << 0) /* Rule match ends stanza */
#define STANZA_ISLAST (1U << 1) /* Mark stop line of stanza */

typedef struct stanza_s {
	const char *name;
	const char *const *starters;
	const char *const *items;
	uint16_t flags;
	uint16_t budget;
	ruleset_t item_rs;
} stanza_t;

void stanza_setup(int need_spans);
void stanza_destroy(void);

/* Match against all stanza starters in a single pass. */
stanza_t *stanza_match_starter(entry_t *e);

/* Match against a specific stanza's item/ender rules. Returns 1 if matched. */
int stanza_match_item(stanza_t *stanza, entry_t *e);

#endif /* _STANZAS_H */
