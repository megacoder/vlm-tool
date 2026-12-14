#ifndef VLM_HOSTS_H
#define VLM_HOSTS_H

#include <stddef.h>
#include <stdint.h>

typedef struct host_table_s {
	char **names;
	size_t *lens;
	uint32_t *ranks; /* Lexicographical rank of each host_id */
	uint32_t count;
	uint32_t cap;
	size_t max_len;

	/* Open-addressing hash table: stores (host_id + 1), 0 = empty */
	uint32_t *buckets;
	uint32_t bucket_cap;
} host_table_t;

void host_table_init(host_table_t *ht);
void host_table_destroy(host_table_t *ht);
uint32_t host_table_intern(host_table_t *ht, const char *name, size_t len);
void host_table_compute_ranks(host_table_t *ht);

#endif /* VLM_HOSTS_H */
