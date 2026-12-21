#include "runtime.h"
#include <inttypes.h>
#include <stdlib.h>
#include <string.h>

#ifndef ALML_STATS
#define ALML_STATS 0
#endif

static int argc_ml;
static char **argv_ml;
static size_t allocs, frees, retains, releases, hits, misses, live_bytes, peak;

void alml_init(int argc, char **argv) {
  argc_ml = argc;
  argv_ml = argv;
}

_Noreturn void alml_panic(const char *msg) {
  fprintf(stderr, "%s\n", msg);
  exit(1);
}

V alml_divide(V x, V y, bool remainder) {
  int64_t a = integer(x), b = integer(y);
  if (!b)
    alml_panic("division by zero");
  int64_t q = a / b, r = a % b;
  if (r && ((a < 0) != (b < 0))) {
    q--;
    r += b;
  }
  return num(remainder ? r : q);
}

static Obj *allocate(size_t bytes) {
  if (bytes > SIZE_MAX - sizeof(Obj))
    alml_panic("allocation overflow");
  size_t total = sizeof(Obj) + bytes;
  Obj *p = alml_alloc(bytes);
  if (!p)
    alml_panic("out of memory");
  *p = (Obj){.rc = 1, .bytes = total};
  if (ALML_STATS) {
    allocs++;
    live_bytes += total;
    if (live_bytes > peak)
      peak = live_bytes;
  }
  return p;
}
V alml_retain(V x) {
  if (!(x & 1)) {
    if (ALML_STATS)
      retains++;
    obj(x)->rc++;
  }
  return x;
}
// Intrusive work list of zero-count objects. No native recursion.
static Obj *enqueue(V x, Obj *pending) {
  if (x & 1)
    return pending;
  if (ALML_STATS)
    releases++;
  Obj *p = obj(x);
  if (--p->rc)
    return pending;
  p->next = pending;
  return p;
}
void alml_release(V x) {
  Obj *pending = enqueue(x, NULL);
  while (pending) {
    Obj *p = pending;
    pending = p->next;
    for (size_t i = 0; i < p->n; i++)
      pending = enqueue(p->fields[i], pending);
    if (ALML_STATS) {
      frees++;
      live_bytes -= p->bytes;
    }
    alml_recycle(p);
  }
}
Obj *alml_reset(V x, size_t n) {
  if (!(x & 1) && obj(x)->rc == 1 && obj(x)->n == n) {
    Obj *p = obj(x);
    for (size_t i = 0; i < n; i++)
      alml_release(p->fields[i]);
    p->n = 0;
    if (ALML_STATS)
      hits++;
    return p;
  }
  if (ALML_STATS)
    misses++;
  alml_release(x);
  return NULL;
}
V alml_make(Obj *token, int tag, const AlmlFn *fn, size_t n, const V *xs) {
  if (!n && tag >= 0)
    return num(tag);
  Obj *p = token ? token : allocate(n * sizeof(V));
  p->tag = tag;
  p->fn = fn;
  p->n = n;
  if (n)
    memcpy(p->fields, xs, n * sizeof(V));
  return (V)p;
}

V alml_text(const char *s, size_t n) {
  if (n == SIZE_MAX)
    alml_panic("string too large");
  Obj *p = allocate(n + 1);
  p->tag = -2;
  if (s && n)
    memcpy(p->fields, s, n);
  ((char *)p->fields)[n] = 0;
  return (V)p;
}
static char *data(V s) { return (char *)obj(s)->fields; }
bool alml_same(V s, const char *b, size_t n) {
  return len(s) == n && memcmp(data(s), b, n) == 0;
}
V alml_concat(V a, V b) {
  if (len(a) > SIZE_MAX - len(b))
    alml_panic("string too large");
  V r = alml_text(NULL, len(a) + len(b));
  memcpy(data(r), data(a), len(a));
  memcpy(data(r) + len(a), data(b), len(b));
  return r;
}
V alml_intstr(V x) {
  char buf[32];
  int n = snprintf(buf, sizeof buf, "%" PRId64, integer(x));
  if (buf[0] == '-')
    buf[0] = '~';
  return alml_text(buf, (size_t)n);
}
V alml_sub(V pair) {
  V s = field(pair, 0);
  size_t i = (size_t)integer(field(pair, 1));
  if (i >= len(s))
    alml_panic("subscript");
  return num((unsigned char)data(s)[i]);
}
V alml_character(V x) {
  if ((uint64_t)integer(x) > 255)
    alml_panic("invalid character");
  return x;
}
V alml_singleton(V c) {
  unsigned char b = (unsigned char)integer(c);
  return alml_text((char *)&b, 1);
}
FILE *alml_open(V name, const char *mode) {
  if (strlen(data(name)) != len(name))
    alml_panic("invalid path");
  FILE *f = fopen(data(name), mode);
  if (!f)
    alml_panic("cannot open file");
  return f;
}
V alml_output(FILE *f, V s) {
  if (fwrite(data(s), 1, len(s), f) != len(s))
    alml_panic("write failed");
  if (f != stdout && fclose(f))
    alml_panic("close failed");
  return num(0);
}
V alml_input(FILE *f) {
  size_t cap = 128, n = 0;
  char *buf = malloc(cap);
  if (!buf)
    alml_panic("out of memory");
  int c;
  while ((c = fgetc(f)) != EOF) {
    if (n == cap) {
      if (cap > SIZE_MAX / 2)
        alml_panic("file too large");
      cap *= 2;
      buf = realloc(buf, cap);
      if (!buf)
        alml_panic("out of memory");
    }
    buf[n++] = (char)c;
    if (f == stdin && c == '\n')
      break;
  }
  if (ferror(f))
    alml_panic("read failed");
  if (f != stdin)
    fclose(f);
  V result = alml_text(buf, n);
  free(buf);
  return result;
}
V alml_arguments(void) {
  V result = num(1);
  for (int i = argc_ml - 1; i > 0; i--) {
    V str = alml_text(argv_ml[i], strlen(argv_ml[i]));
    result = alml_make(NULL, 2, 0, 2, (V[]){str, result});
  }
  return result;
}

int alml_shutdown(void) {
  alml_free_heap();
  if (ALML_STATS)
    fprintf(stderr,
            "alloc=%zu free=%zu retain=%zu release=%zu reuse=%zu missed=%zu "
            "peak_bytes=%zu\n",
            allocs, frees, retains, releases, hits, misses, peak);
  return ALML_STATS && allocs != frees;
}
