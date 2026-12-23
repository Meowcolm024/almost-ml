#ifndef ALML_ALLOCATOR_H
#define ALML_ALLOCATOR_H

// Private to lib.c. Payload sizes exclude the object header.
#include "runtime.h"
#include <stdlib.h>
#include <string.h>

// One size class per word, including the header-only closure class.
// Slabs stay available until shutdown. Large objects go straight to libc.
enum { SLAB_BYTES = 64 * 1024, MAX_PAYLOAD = 256 };
typedef struct Slab {
  struct Slab *prev;
} Slab;
typedef struct {
  Obj *available;
  unsigned char *cursor;
  size_t remaining;
} Pool;
static Slab *slabs;
static Pool pools[MAX_PAYLOAD / sizeof(V) + 1];
_Static_assert(sizeof(Slab) % _Alignof(Obj) == 0 &&
                   sizeof(V) % _Alignof(Obj) == 0,
               "unaligned slab slots");

static inline size_t payload_words(size_t bytes) {
  return (bytes + sizeof(V) - 1) / sizeof(V);
}
static inline Obj *take_slot(size_t bytes) {
  size_t words = payload_words(bytes);
  Pool *pool = &pools[words];
  if (pool->available) {
    Obj *p = pool->available;
    pool->available = p->next;
    return p;
  }
  size_t stride = sizeof(Obj) + words * sizeof(V);
  if (pool->remaining < stride) {
    Slab *s = malloc(SLAB_BYTES);
    if (!s)
      alml_panic("out of memory");
    s->prev = slabs;
    slabs = s;
    pool->cursor = (unsigned char *)s + sizeof(Slab);
    pool->remaining = SLAB_BYTES - sizeof(Slab);
  }
  Obj *p = (Obj *)pool->cursor;
  pool->cursor += stride;
  pool->remaining -= stride;
  return p;
}

static inline Obj *alml_alloc(size_t bytes) {
  return bytes <= MAX_PAYLOAD ? take_slot(bytes) : malloc(sizeof(Obj) + bytes);
}

static inline void alml_recycle(Obj *p) {
  size_t bytes = p->bytes - sizeof(Obj);
  if (bytes > MAX_PAYLOAD) {
    free(p);
    return;
  }
  Pool *pool = &pools[payload_words(bytes)];
  p->next = pool->available;
  pool->available = p;
}

static inline void alml_free_heap(void) {
  while (slabs) {
    Slab *s = slabs;
    slabs = s->prev;
    free(s);
  }
  memset(pools, 0, sizeof pools);
}

#endif
