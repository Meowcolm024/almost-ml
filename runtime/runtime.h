#ifndef ALML_RUNTIME_H
#define ALML_RUNTIME_H

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

typedef uintptr_t V;
_Static_assert(sizeof(V) == 8, "requires 64-bit pointers");
typedef struct AlmlFn AlmlFn;
typedef struct Obj {
  size_t rc, n, bytes;
  int tag;
  // Closures need their target only while live.
  union {
    struct Obj *next;
    const AlmlFn *fn;
  };
  V fields[];
} Obj;

static inline V num(uint64_t x) { return (x << 1) | 1; }
static inline int64_t integer(V v) {
  uint64_t x = v >> 1;
  return x >> 62 ? -1 - (int64_t)((UINT64_MAX >> 1) - x) : (int64_t)x;
}
static inline Obj *obj(V x) { return (Obj *)x; }

static inline int tagof(V v) { return v & 1 ? (int)integer(v) : obj(v)->tag; }
static inline V field(V x, size_t i) { return obj(x)->fields[i]; }
static inline size_t len(V s) { return obj(s)->bytes - sizeof(Obj) - 1; }

// Process lifecycle. The generated program returns one owned value.
void alml_init(int argc, char **argv);
V alml_entry(void);
int alml_shutdown(void);

_Noreturn void alml_panic(const char *msg);
V alml_divide(V x, V y, bool remainder);

// make consumes the token and fields. reset consumes its argument.
V alml_retain(V x);
void alml_release(V x);
Obj *alml_reset(V x, size_t n);
V alml_make(Obj *token, int tag, const AlmlFn *fn, size_t n, const V *xs);

V alml_text(const char *s, size_t n);
bool alml_same(V s, const char *b, size_t n);
V alml_concat(V a, V b);
V alml_intstr(V x);
V alml_sub(V pair);
V alml_character(V x);
V alml_singleton(V c);
FILE *alml_open(V name, const char *mode);
V alml_output(FILE *f, V s);
V alml_input(FILE *f);
V alml_arguments(void);

// Link exactly one allocator. Sizes exclude the object header.
Obj *alml_alloc(size_t bytes);
void alml_recycle(Obj *p);
void alml_free_heap(void);

#endif
