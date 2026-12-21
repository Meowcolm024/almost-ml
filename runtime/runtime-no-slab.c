#include "runtime.h"
#include <stdlib.h>

Obj *alml_alloc(size_t bytes) { return malloc(sizeof(Obj) + bytes); }

void alml_recycle(Obj *p) { free(p); }

void alml_free_heap(void) {}
