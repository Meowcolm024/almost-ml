#ifndef ALML_ALLOCATOR_H
#define ALML_ALLOCATOR_H

// Private to lib.c. Payload sizes exclude the object header.
#include "runtime.h"
#include <stdlib.h>

static inline Obj *alml_alloc(size_t bytes) { return malloc(sizeof(Obj) + bytes); }

static inline void alml_recycle(Obj *p) { free(p); }

static inline void alml_free_heap(void) {}

#endif
