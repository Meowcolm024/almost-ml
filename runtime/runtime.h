#ifndef ALML_RUNTIME_H
#define ALML_RUNTIME_H

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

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

// Precompiled modules learn the statistics mode from the linked runtime.
// Fresh executable builds define ALML_STATS so these checks fold away.
#if !defined(ALML_STATS) && defined(ALML_RUNTIME_IMPL)
#define ALML_STATS 0
#elif !defined(ALML_STATS)
extern const bool alml_stats_enabled;
#define ALML_STATS alml_stats_enabled
#endif
extern size_t alml_retains, alml_releases;

// lib.c exports the same entry points for existing module objects.
#ifdef ALML_RUNTIME_IMPL
#define ALML_INLINE
#else
#define ALML_INLINE static inline
#endif

void alml_destroy(Obj *p);
Obj *alml_allocate(size_t bytes);
Obj *alml_reset(V x, size_t n);

#if defined(ALML_NO_INLINE_RC) && !defined(ALML_RUNTIME_IMPL)
V alml_retain(V x);
void alml_release(V x);
#else
ALML_INLINE V alml_retain(V x) {
  if (!(x & 1)) {
    if (ALML_STATS)
      alml_retains++;
    obj(x)->rc++;
  }
  return x;
}

// Return the object only when this drop transfers its last reference.
static inline Obj *alml_drop(V x) {
  if (x & 1)
    return NULL;
  if (ALML_STATS)
    alml_releases++;
  Obj *p = obj(x);
  return --p->rc == 0 ? p : NULL;
}

ALML_INLINE void alml_release(V x) {
  Obj *p = alml_drop(x);
  if (p)
    alml_destroy(p);
}
#endif

// The tag, field count and presence of a reuse token are usually known
// at the call site. Keep allocation and its accounting in lib.c.
#if defined(ALML_NO_INLINE_MAKE) && !defined(ALML_RUNTIME_IMPL)
V alml_make(Obj *token, int tag, const AlmlFn *fn, size_t n, const V *xs);
#else
ALML_INLINE V alml_make(Obj *token, int tag, const AlmlFn *fn, size_t n,
                        const V *xs) {
  if (!n && tag >= 0)
    return num(tag);
  if (n > SIZE_MAX / sizeof(V))
    alml_panic("allocation overflow");
  Obj *p = token ? token : alml_allocate(n * sizeof(V));
  p->tag = tag;
  p->fn = fn;
  p->n = n;
  if (n)
    memcpy(p->fields, xs, n * sizeof(V));
  return (V)p;
}
#endif
#undef ALML_INLINE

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

#endif
