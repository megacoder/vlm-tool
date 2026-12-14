#ifndef _VLM_TOOL_H
#define _VLM_TOOL_H

#define _GNU_SOURCE

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <time.h>

#include "ac.h"

typedef struct entry_s {
	const ruleset_t *trigger_rs; /* Ruleset that matched, or NULL */
	uint32_t trigger_idx;        /* Rule index in trigger_rs, or UINT32_MAX */
	uint32_t host_id;            /* Global host table index */
	uint32_t host_rank;          /* Lexicographical rank of host name */
	uint32_t resid_len;          /* Byte length of resid */
	uint64_t seq_no;             /* Monotonic ingestion sequence for stability */
	time_t timestamp;            /* Epoch timestamp */
	const char *resid;           /* Message text after hostname (arena-owned) */
} entry_t;

#endif /* _VLM_TOOL_H */
