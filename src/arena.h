#ifndef VLM_ARENA_H
#define VLM_ARENA_H

#include <stddef.h>
#include <stdint.h>

typedef struct arena_chunk_s {
	struct arena_chunk_s *next;
	size_t cap;
	size_t used;
	char data[];
} arena_chunk_t;

typedef struct arena_s {
	arena_chunk_t *head;
	arena_chunk_t *cur;
	size_t chunk_size;
} arena_t;

void arena_init(arena_t *a, size_t chunk_size);
void arena_destroy(arena_t *a);
char *arena_strdup_len(arena_t *a, const char *s, size_t len);

#endif /* VLM_ARENA_H */
