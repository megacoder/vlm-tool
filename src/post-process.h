#ifndef _POST_PROCESS_H
#define _POST_PROCESS_H

#include <stddef.h>
#include <stdint.h>
#include "vlm-tool.h"

void post_process(entry_t **flat_entries, size_t nentries, uint32_t num_hosts, int need_spans);

#endif /* _POST_PROCESS_H */
