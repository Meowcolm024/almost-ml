#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef uintptr_t V;
_Static_assert(sizeof(V) == 8, "requires 64-bit pointers");
typedef struct Obj {
  size_t rc, n, bytes;
  int tag, fn;
  struct Obj *next;
  V fields[];
} Obj;
typedef struct {
  int fn;
  V args[SLOTS];
} Frame;
static int argc_ml;
static char **argv_ml;
static size_t allocs, frees, retains, releases, hits, misses, live_bytes, peak;
static _Noreturn void panic(const char *msg) {
  fprintf(stderr, "%s\n", msg);
  exit(1);
}
static V num(uint64_t x) { return (x << 1) | 1; }
static int64_t integer(V v) {
  uint64_t x = v >> 1;
  return x >> 62 ? -1 - (int64_t)((UINT64_MAX >> 1) - x) : (int64_t)x;
}
static V divide(V x, V y, bool remainder) {
  int64_t a = integer(x), b = integer(y);
  if (!b)
    panic("division by zero");
  int64_t q = a / b, r = a % b;
  if (r && ((a < 0) != (b < 0))) {
    q--;
    r += b;
  }
  return num(remainder ? r : q);
}
static Obj *obj(V x) { return (Obj *)x; }
static Obj *allocate(size_t bytes) {
  if (bytes > SIZE_MAX - sizeof(Obj))
    panic("allocation overflow");
  size_t total = sizeof(Obj) + bytes;
  Obj *p = malloc(total);
  if (!p)
    panic("out of memory");
  *p = (Obj){.rc = 1, .bytes = total};
  if (STATS) {
    allocs++;
    live_bytes += total;
    if (live_bytes > peak)
      peak = live_bytes;
  }
  return p;
}
static V retain(V x) {
  if (!(x & 1)) {
    if (STATS)
      retains++;
    obj(x)->rc++;
  }
  return x;
}
// Intrusive work list of zero-count objects. No native recursion.
static Obj *enqueue(V x, Obj *pending) {
  if (x & 1)
    return pending;
  if (STATS)
    releases++;
  Obj *p = obj(x);
  if (--p->rc)
    return pending;
  p->next = pending;
  return p;
}
static void release(V x) {
  Obj *pending = enqueue(x, NULL);
  while (pending) {
    Obj *p = pending;
    pending = p->next;
    for (size_t i = 0; i < p->n; i++)
      pending = enqueue(p->fields[i], pending);
    if (STATS) {
      frees++;
      live_bytes -= p->bytes;
    }
    free(p);
  }
}
static Obj *reset(V x, size_t n) {
  if (!(x & 1) && obj(x)->rc == 1 && obj(x)->n == n) {
    Obj *p = obj(x);
    for (size_t i = 0; i < n; i++)
      release(p->fields[i]);
    p->n = 0;
    if (STATS)
      hits++;
    return p;
  }
  if (STATS)
    misses++;
  release(x);
  return NULL;
}
static V make(Obj *token, int tag, int fn, size_t n, const V *xs) {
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
static int tagof(V v) { return v & 1 ? (int)integer(v) : obj(v)->tag; }
static V field(V x, size_t i) { return obj(x)->fields[i]; }
static size_t arity(int fn);
static V run(Frame *frame, bool owned);
static V enter(Frame *frame, V closure, V arg) {
  Obj *p = obj(closure);
  size_t n = p->n;
  frame->fn = p->fn;
  for (size_t i = 0; i < n; i++)
    frame->args[i] = retain(p->fields[i]);
  frame->args[n] = arg;
  release(closure);
  if (n + 1 == arity(frame->fn))
    return 0;
  return make(NULL, -1, frame->fn, n + 1, frame->args);
}
static V apply(V closure, V arg) {
  Frame tmp;
  V result = enter(&tmp, closure, arg);
  return result ? result : run(&tmp, true);
}
static V text(const char *s, size_t n) {
  if (n == SIZE_MAX)
    panic("string too large");
  Obj *p = allocate(n + 1);
  p->tag = -2;
  if (s && n)
    memcpy(p->fields, s, n);
  ((char *)p->fields)[n] = 0;
  return (V)p;
}
static size_t len(V s) { return obj(s)->bytes - sizeof(Obj) - 1; }
static char *data(V s) { return (char *)obj(s)->fields; }
static bool same(V s, const char *b, size_t n) {
  return len(s) == n && memcmp(data(s), b, n) == 0;
}
static V concat(V a, V b) {
  if (len(a) > SIZE_MAX - len(b))
    panic("string too large");
  V r = text(NULL, len(a) + len(b));
  memcpy(data(r), data(a), len(a));
  memcpy(data(r) + len(a), data(b), len(b));
  return r;
}
static V intstr(V x) {
  char buf[32];
  int n = snprintf(buf, sizeof buf, "%" PRId64, integer(x));
  if (buf[0] == '-')
    buf[0] = '~';
  return text(buf, (size_t)n);
}
static V sub(V pair) {
  V s = field(pair, 0);
  size_t i = (size_t)integer(field(pair, 1));
  if (i >= len(s))
    panic("subscript");
  return num((unsigned char)data(s)[i]);
}
static V character(V x) {
  if ((uint64_t)integer(x) > 255)
    panic("invalid character");
  return x;
}
static V singleton(V c) {
  unsigned char b = (unsigned char)integer(c);
  return text((char *)&b, 1);
}
static FILE *open_ml(V name, const char *mode) {
  if (strlen(data(name)) != len(name))
    panic("invalid path");
  FILE *f = fopen(data(name), mode);
  if (!f)
    panic("cannot open file");
  return f;
}
static V output(FILE *f, V s) {
  if (fwrite(data(s), 1, len(s), f) != len(s))
    panic("write failed");
  if (f != stdout && fclose(f))
    panic("close failed");
  return num(0);
}
static V input(FILE *f) {
  size_t cap = 128, n = 0;
  char *buf = malloc(cap);
  if (!buf)
    panic("out of memory");
  int c;
  while ((c = fgetc(f)) != EOF) {
    if (n == cap) {
      if (cap > SIZE_MAX / 2)
        panic("file too large");
      cap *= 2;
      buf = realloc(buf, cap);
      if (!buf)
        panic("out of memory");
    }
    buf[n++] = (char)c;
    if (f == stdin && c == '\n')
      break;
  }
  if (ferror(f))
    panic("read failed");
  if (f != stdin)
    fclose(f);
  V result = text(buf, n);
  free(buf);
  return result;
}
static V arguments(void) {
  V result = num(1);
  for (int i = argc_ml - 1; i > 0; i--) {
    V str = text(argv_ml[i], strlen(argv_ml[i]));
    V pair = make(NULL, 0, 0, 2, (V[]){str, result});
    result = make(NULL, 2, 0, 1, &pair);
  }
  return result;
}
int main(int argc, char **argv) {
  argc_ml = argc;
  argv_ml = argv;
  Frame frame = {0};
  release(run(&frame, true));
  if (STATS)
    fprintf(stderr,
            "alloc=%zu free=%zu retain=%zu release=%zu reuse=%zu missed=%zu "
            "peak_bytes=%zu\n",
            allocs, frees, retains, releases, hits, misses, peak);
  return STATS && allocs != frees;
}
