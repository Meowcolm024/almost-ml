#ifndef ALML_PROGRAM_H
#define ALML_PROGRAM_H

#include "runtime.h"

// ALML_SLOTS, arity and run belong to the generated translation unit.
typedef struct {
  int fn;
  V args[ALML_SLOTS];
} Frame;

static size_t arity(int fn);
static V run(Frame *frame, bool owned);
static V enter(Frame *frame, V closure, V arg) {
  Obj *p = obj(closure);
  size_t n = p->n;
  frame->fn = p->fn;
  for (size_t i = 0; i < n; i++)
    frame->args[i] = alml_retain(p->fields[i]);
  frame->args[n] = arg;
  alml_release(closure);
  if (n + 1 == arity(frame->fn))
    return 0;
  return alml_make(NULL, -1, frame->fn, n + 1, frame->args);
}
static inline V apply(V closure, V arg) {
  Frame tmp;
  V result = enter(&tmp, closure, arg);
  return result ? result : run(&tmp, true);
}

#endif
