#include "hosts.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint32_t
fnv1a_32(const char *s, size_t len)
{
	uint32_t h = 2166136261u;
	for (size_t i = 0; i < len; ++i) {
		h ^= (unsigned char)s[i];
		h *= 16777619u;
	}
	return h;
}

static void *
ht_xmalloc(size_t n)
{
	void *p = malloc(n);
	if (!p) {
		perror("out of memory");
		abort();
	}
	return p;
}

static void *
ht_xcalloc(size_t n, size_t sz)
{
	void *p = calloc(n, sz);
	if (!p) {
		perror("out of memory");
		abort();
	}
	return p;
}

static void
host_table_rehash(host_table_t *ht, uint32_t new_cap)
{
	uint32_t *nb = ht_xcalloc(new_cap, sizeof(uint32_t));
	uint32_t mask = new_cap - 1;

	for (uint32_t i = 0; i < ht->count; ++i) {
		uint32_t slot = fnv1a_32(ht->names[i], ht->lens[i]) & mask;
		while (nb[slot] != 0) {
			slot = (slot + 1) & mask;
		}
		nb[slot] = i + 1;
	}
	free(ht->buckets);
	ht->buckets = nb;
	ht->bucket_cap = new_cap;
}

void
host_table_init(host_table_t *ht)
{
	memset(ht, 0, sizeof(*ht));
}

void
host_table_destroy(host_table_t *ht)
{
	for (uint32_t i = 0; i < ht->count; ++i) {
		free(ht->names[i]);
	}
	free(ht->names);
	free(ht->lens);
	free(ht->ranks);
	free(ht->buckets);
	memset(ht, 0, sizeof(*ht));
}

uint32_t
host_table_intern(host_table_t *ht, const char *name, size_t len)
{
	if (ht->bucket_cap == 0) {
		host_table_rehash(ht, 64);
	} else if ((ht->count + 1) * 10 >= ht->bucket_cap * 7) {
		host_table_rehash(ht, ht->bucket_cap * 2);
	}

	uint32_t mask = ht->bucket_cap - 1;
	uint32_t slot = fnv1a_32(name, len) & mask;
	while (ht->buckets[slot] != 0) {
		uint32_t idx = ht->buckets[slot] - 1;
		if (ht->lens[idx] == len && memcmp(ht->names[idx], name, len) == 0) {
			return idx;
		}
		slot = (slot + 1) & mask;
	}

	if (ht->count >= ht->cap) {
		uint32_t new_cap = ht->cap ? ht->cap * 2 : 32;
		char **nn = realloc(ht->names, new_cap * sizeof(char *));
		size_t *nl = realloc(ht->lens, new_cap * sizeof(size_t));
		if (!nn || !nl) {
			perror("out of memory");
			abort();
		}
		ht->names = nn;
		ht->lens = nl;
		ht->cap = new_cap;
	}

	uint32_t id = ht->count++;
	char *copy = ht_xmalloc(len + 1);
	memcpy(copy, name, len);
	copy[len] = '\0';
	ht->names[id] = copy;
	ht->lens[id] = len;
	if (len > ht->max_len) {
		ht->max_len = len;
	}
	ht->buckets[slot] = id + 1;
	return id;
}

typedef struct host_sort_item_s {
	uint32_t id;
	const char *name;
} host_sort_item_t;

static int
cmp_host_item(const void *a, const void *b)
{
	const host_sort_item_t *ha = a;
	const host_sort_item_t *hb = b;
	return strcmp(ha->name, hb->name);
}

void
host_table_compute_ranks(host_table_t *ht)
{
	free(ht->ranks);
	ht->ranks = NULL;
	if (ht->count == 0) {
		return;
	}
	ht->ranks = ht_xmalloc(ht->count * sizeof(uint32_t));
	host_sort_item_t *items = ht_xmalloc(ht->count * sizeof(host_sort_item_t));
	for (uint32_t i = 0; i < ht->count; ++i) {
		items[i].id = i;
		items[i].name = ht->names[i];
	}
	qsort(items, ht->count, sizeof(items[0]), cmp_host_item);
	for (uint32_t r = 0; r < ht->count; ++r) {
		ht->ranks[items[r].id] = r;
	}
	free(items);
}
