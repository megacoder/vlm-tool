#include "arena.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static arena_chunk_t *
arena_new_chunk(size_t cap)
{
	arena_chunk_t *c = malloc(sizeof(arena_chunk_t) + cap);
	if (!c) {
		perror("out of memory");
		abort();
	}
	c->next = NULL;
	c->cap = cap;
	c->used = 0;
	return c;
}

void
arena_init(arena_t *a, size_t chunk_size)
{
	a->head = NULL;
	a->cur = NULL;
	a->chunk_size = chunk_size ? chunk_size : (1024u * 1024u);
}

void
arena_destroy(arena_t *a)
{
	arena_chunk_t *c = a->head;
	while (c) {
		arena_chunk_t *next = c->next;
		free(c);
		c = next;
	}
	a->head = NULL;
	a->cur = NULL;
}

char *
arena_strdup_len(arena_t *a, const char *s, size_t len)
{
	size_t need = len + 1;
	arena_chunk_t *c = a->cur;

	if (!c || (c->cap - c->used) < need) {
		size_t cap = a->chunk_size;
		if (need > cap) {
			cap = need;
		}
		arena_chunk_t *nc = arena_new_chunk(cap);
		if (a->cur) {
			a->cur->next = nc;
		} else {
			a->head = nc;
		}
		a->cur = nc;
		c = nc;
	}

	char *dst = c->data + c->used;
	memcpy(dst, s, len);
	dst[len] = '\0';
	c->used += need;
	return dst;
}
