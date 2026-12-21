#ifndef ALML_PROGRAM_H
#define ALML_PROGRAM_H

#include "runtime.h"
#include <string.h>

// The descriptor and its step function live in the defining translation unit.
// Function IDs are meaningful only to that dispatcher.
typedef struct {
  const AlmlFn *fn;
  V *args;
} Frame;

struct AlmlFn {
  int id;
  size_t arity;
  V (*step)(Frame *, bool);
};

static V run(Frame *frame, bool owned);

static inline V invoke(const AlmlFn *fn, const V *xs, bool owned) {
  V slots[ALML_SLOTS];
  if (fn->arity)
    memcpy(slots, xs, fn->arity * sizeof(V));
  Frame frame = {fn, slots};
  return run(&frame, owned);
}

// An imported closure stays rooted in its module. Transfer owned captures
// and arguments to the next dispatcher without growing the native stack.
static inline V forward(Frame *frame, V closure, const V *args) {
  Obj *p = obj(closure);
  frame->fn = p->fn;
  for (size_t i = 0; i < p->n; i++)
    frame->args[i] = alml_retain(p->fields[i]);
  memcpy(frame->args + p->n, args, (p->fn->arity - p->n) * sizeof(V));
  return 0;
}

static inline V partial(V closure, size_t n, const V *args) {
  Obj *p = obj(closure);
  V slots[ALML_SLOTS];
  for (size_t i = 0; i < p->n; i++)
    slots[i] = alml_retain(p->fields[i]);
  memcpy(slots + p->n, args, n * sizeof(V));
  return alml_make(NULL, -1, p->fn, p->n + n, slots);
}

static inline V enter(Frame *frame, V closure, V arg) {
  Obj *p = obj(closure);
  size_t n = p->n;
  frame->fn = p->fn;
  for (size_t i = 0; i < n; i++)
    frame->args[i] = alml_retain(p->fields[i]);
  frame->args[n] = arg;
  alml_release(closure);
  if (n + 1 == frame->fn->arity)
    return 0;
  return alml_make(NULL, -1, frame->fn, n + 1, frame->args);
}

static inline V apply(V closure, V arg) {
  V slots[ALML_SLOTS];
  Frame tmp = {NULL, slots};
  V result = enter(&tmp, closure, arg);
  return result ? result : run(&tmp, true);
}

#endif
