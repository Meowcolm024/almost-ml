# Implementation notes

The [original project brief](#an-optimizing-reference-counted-sml-compiler)
follows these notes. The brief describes the target. This section describes
what runs today.

## Language and checking

`Syntax` uses Megaparsec over Text, including nested comments and a precedence
table. It lowers list literals, short-circuit operators, function clauses,
sequencing and conditionals into a smaller syntax. `Core` resolves lexical
names and checks types in one traversal. Unification uses an occurs check and
substitutions. Functions in one recursive group start with monomorphic
assumptions and are generalized together afterwards. Datatypes get fresh
nominal identities. All type constructors in a group are available before
checking their payloads. Type aliases expand by simultaneous substitution.
Every core expression carries a type, with the final substitution applied.
The IO interpreter evaluates that tree left to right with lexical closures
and ordered pattern matching. It uses Haskell's own memory management.

This is an SML subset. Constructors in patterns start with uppercase letters
except for built-in lists. Use parentheses around constructor patterns in
function parameters. Use concrete types in expression annotations.
There are no records, references,
exceptions, numeric overloading or polymorphic equality. Comparisons take
integers. Signed integers wrap at 63 bits, division rounds down, negative
output uses `~`. Strings are byte sequences, source string literals are
encoded as UTF-8, and character codes are 0 through 255. Escapes follow
Megaparsec's character lexer. IO uses byte streams and UTF-8 paths.
`readLine ()` includes the newline if present and returns the empty string
at EOF. Effects need no value restriction because the language has no mutable
cells. Discarded expressions may have any type. Match coverage is unchecked.
Failed matches, invalid primitive arguments and IO failures terminate the
program. Diagnostics and exit details can differ between backends. The
interpreter is a small-input oracle and has no native stack or space guarantee.

## Structures and separate compilation

Structures are nonrecursive and declarations take effect from left to
right. A right-hand side sees the previous environment, including any
older structure with the same name. A replacement hides the entire old
structure. Aliases and `open` reuse existing bindings and type identities.
Named and inline transparent signatures support `val`, abstract and
manifest `type`, single `datatype` and nested `structure` specs. A value
implementation must be at least as polymorphic as its specification.
Matching uses rigid variables for the required type and fresh variables
for the provided type. Only specified members survive. Named signatures
are local to their source scope. Opaque sealing, functors, sharing,
`where type` and signature inclusion are outside this subset.

`Discovery` collects free structure paths and traverses file dependencies
in first-reference order. The linker calls initializers in DFS postorder
and releases their roots in reverse order. Cycles fail before execution.
The source-only frontend nests the same files into one expression for
interpretation, dumps and whole-program compilation.

`Modules` writes a versioned textual interface with the public bindings,
module dependencies, export slots, parameter modes, frame size and bounded
typed function bodies. These are trusted build artifacts. Datatype names
include the defining unit. Imported variables receive fresh local IDs.
A published function has a fixed external arity and its wrapper supplies
hidden captures from the rooted closure. Other values use a slot load.
Cross-module inlining and specialization are enabled by default. Disable
them independently with `--no-cross-inline` and `--no-cross-specialize`.
For cross-module optimization, functions with no free variables except
possibly themselves can supply an unfolding (up to 8192 serialized
characters). The client visits original saturated call sites once,
renames binders and instantiates types. Private copies go through ordinary
CPS specialization and ownership inference. Capturing functions and
partial applications retain the public calling convention.

### Using modules

A file named `Counter.ml` can contain plain declarations or a matching
structure, optionally preceded by signature declarations.

```sml
signature COUNTER = sig
  type t
  val next : t -> t
end

structure Counter : COUNTER = struct
  type t = int
  val step = 1
  fun next n = n + step
end
```

Transparent ascription preserves the equality of `Counter.t` and `int`
and hides `Counter.step`. Omitting `: COUNTER` exports all members.
In `Main.sml` you can use the structure directly.

```sml
val n : Counter.t = 41
val _ = printInt (Counter.next n)
```

```sh
# Build src/Counter.ml once, then use its interface and object in a client.
cabal exec alml -- module src/Counter.ml -o objects
cabal exec alml -- check Main.sml -I objects
cabal exec alml -- compile Main.sml -I objects -o main
# Alternatively, resolve the source modules together.
cabal exec alml -- compile Main.sml -I src --whole-program -o main
```

For each module, the compiler searches the input directory, then each
`-I DIR` in order, then the [library](../library). Use `--library DIR` to
replace the library, including `Prelude.ml`. Separate compilation and
`check` prefer `.almi`, then `.ml`, then `.sml` within each directory.
Whole-program commands use sources.

Each compilation unit except `Prelude` starts with an implicit `open Prelude`.
For example, `map` and `Prelude.map` refer to the same binding until a
local declaration shadows `map`. The implicit open contributes no exports.
Re-exporting an imported function explicitly, as [List](../library/List.ml)
does, preserves its arity, parameter ownership and available unfolding.

`Prelude` initializes once before its clients. Its own source starts with
the compiler built-ins. Since other modules depend on `Prelude`, importing
one of them into `Prelude` creates a cycle. Whole-program compilation and
the interpreter also define and open the structure once. To reuse a
precompiled prelude across builds, put its interface and object on the
search path.

```sh
cabal exec alml -- module library/Prelude.ml -o objects
cabal exec alml -- compile Main.sml -I objects -o main
```

`module` writes interfaces and objects for the input and newly compiled
dependencies to the output directory (default `.`). Keep `.almi` and `.o`
files together. Rebuild dependents after changing a module, the prelude
or the compiler because stale interfaces are not detected automatically.

## Control flow and representations

`CPS` fuses pattern compilation, conversion to second-class continuations,
arity analysis and closure lifting. A `Let` names one operation with variable
operands. A `Branch` tests a scrutinee with ordered, short-circuit field paths.
Only successful alternatives project bindings. `Join` binds a local continuation
with one parameter. `Jump` records the argument and the other live values
needed at the destination. The backend uses C labels and gotos. Return
continuations use the C return convention.

Curried functions combine consecutive irrefutable arguments, including
tuple patterns. Refutable matches and intervening effects stop this process.
After lifting, the arity pass counts each function's parameters including
captures. It tracks known closures through local bindings. Supplying too
few arguments records a larger capture list. Saturation emits a direct
call. The pass deletes intermediate closures once no uses remain.

For a function that never escapes, all direct callers are visible. If they
supply the same target and capture count for a higher-order parameter, the
pass replaces that parameter with individual capture slots. A recursive
call forwarding the parameter unchanged preserves that information.
The function reconstructs a closure if it still needs the value. Unknown
or conflicting targets keep the generic convention. Use `--no-arity` to
disable this specialization and tuple-argument coalescing. A known
saturated call passes captures followed by arguments directly. Lifted
recursive groups share a list of free variables, and references to group
members reconstruct closures only when used as values. No closure contains
a reference to itself. Unknown calls supply one argument at a time.
Inlining reduces immediate lambda applications after evaluating their
argument. A local nonrecursive function called at every exit with one
argument can become a join. Simplification tracks known constructors,
literals and projections, simplifies identity continuations and drops
unused pure bindings. Calls and primitives are retained even when their
results are unused. Unreachable lifted functions are removed.

## Ownership and the C ABI

`Ownership` turns final calls into tail transfers and looks for a constructor
allocation after a final projection. At a branch the search continues
independently in each arm. An arm can reset the parent only if it is dead
and a construction has enough fields to include the projected slot.
Reset and rebuild stay in the same straight-line block. No token crosses
a branch or join. Use
`--no-branch-reuse` to limit the search to the original block or
`--no-reuse` to disable all constructor reuse.
At run time, a uniquely owned object of the right field count releases its
children and supplies storage. Otherwise reset drops the reference and
supplies a null token. The following construction consumes either token.

Mode inference first propagates reset requirements through known calls
and back from projected fields to their parents. Taking ownership lets
the caller release the parent after projection, so an otherwise unique
child can be reused. A second fixed point adds parameters consumed by
returns, jumps, stores and calls.
True denotes ownership. Unknown calls and trampoline transfers take owned
arguments. A field projected from a borrowed argument stays borrowed,
including through nested projections. The caller keeps the original
owner alive. An owned use, such as returning the field or storing it in
a constructor, gets an explicit `Inc`. Fields of owned parents get an
immediate `Inc` before the parent can be released or reset.
A backward live-set analysis moves the last reference, retains duplicates
and releases unused values on each branch. If a call borrows and consumes
the same variable, the compiler preserves the borrowed reference throughout
the call. The verifier symbolically counts owned references, checks reads
and transfers, matches reset tokens to field counts and checks join and
return balances. It assumes well-typed field paths and trusted primitive
signatures. A fatal abort terminates the process without unwinding.

Lowering records the IDs of values known to have type int, bool, char or
unit. After verification the C emitter omits their retains and releases,
including projection retains and cleanup of borrowed dispatcher arguments.
Polymorphic values keep the generic checks. The logical ownership operations
remain visible in `dump-rc`. Use `--no-elide-rc` to emit them all.

### Runtime and generated code

`runtime/runtime.h` defines the value layout, inline accessors and the
`alml_*` interface. Generated units can inline retains, releases and
constructor initialization. A final release transfers the object to
`alml_destroy`, which drains an iterative work list. Constructors use
the caller's reuse token or request storage from `alml_allocate`. Constant
field counts let Clang specialize the copy at each call site.

Executable builds fix `ALML_STATS` when compiling each source unit.
Precompiled modules read `alml_stats_enabled` from the linked runtime
so the same object works with either setting. The library still exports
`alml_retain`, `alml_release` and `alml_make` for older objects.

`runtime/lib.c` owns allocation, destruction, reset, primitives, process
arguments and optional statistics. It includes
one private allocator header, `runtime/allocator.h` for slabs or
`runtime/allocator-no-slab.h` for malloc. Only `lib.c` includes the header,
so the static slab pools belong to one translation unit. The allocator
helpers are `static inline` and sit outside the public runtime ABI.
`runtime/main.c` initializes the library, calls `alml_entry`, releases
its result and shuts down the heap.

`Backend` emits a dispatcher for each translation unit. A closure points
to a static descriptor containing its arity, local ID and dispatcher.
Tail transfers change the descriptor in the current frame. The generated
link driver defines `alml_slots` using the largest frame size across units.
The runtime itself is independent of this size.

`emit-c -o DIR` writes the [C build directory](../README.md#usage)
using the same module graph and link driver as separate compilation.
Run the C compiler from that directory with `@inputs.rsp` to use the
current source units and precompiled objects. Repeated runs may overwrite
files tracked in `.alml-files` and leave older, unused files in place.
The selected allocator is always emitted as `allocator.h`.
`emit-c -o DIR --whole-program` and
`compile --whole-program` bundle the runtime and program into one standalone unit. Native builds select the allocator with
`--no-slab` and statistics with `--stats`.

### Values and allocation

A value is a 64-bit uintptr_t. Odd words hold immediates, including
nullary constructor tags. Aligned pointers identify objects with a count,
field count, allocation size, tag and a slot shared by the live closure descriptor and the release work-list link. Tuple
tag 0 and list tags 1 and 2 are reserved. A cons stores head and tail
directly. The outer product of a declared constructor payload becomes
fields in the tagged object. Nested tuples retain their own representation.
Layout follows the declaration after type alias expansion. For example,
`SOME (x,y)` still has one slot because its payload is a type parameter.
First-class constructors unpack tuple arguments. A pattern binding the
whole product reconstructs a tuple, which simplification can remove if
only its projections are used. Closures use tag -1 and strings use -2. Strings have a byte
length, trailing NUL and no managed children. The release work list
uses dead objects themselves, so destroying deep lists is iterative.

The single-threaded runtime groups payloads up to 256 bytes by size,
rounded up to a word. Each size class draws slots from 64 KiB slabs.
After releasing an object's children, the runtime uses its work-list
link to put the slot on that class's free list. Allocation takes a free
slot first, then tries unused space in the current slab. Slabs stay
reserved until shutdown, so a temporary allocation spike can leave
memory reserved in that class. Larger objects use malloc and free.
The header records the exact requested size to preserve string lengths
and keep padding and unused slab capacity out of managed heap counters.

A frame holds the target ID and slots for the largest lifted arity.
Functions return one owned value or zero to bounce through the dispatcher.
Direct self-tail calls become local `Loop` jumps. The generated C saves
the new arguments in temporaries before updating parameters, so arguments
can swap places. A loop can carry a borrowed parameter or its descendants
in a borrowed slot. If any back edge supplies a value without that
protection, mode inference makes the destination owned. The verifier checks
these lifetimes and accounts for every owned argument on each back edge.
Use `--no-borrow` to keep local jumps with all arguments owned.

Indirect calls and nonlocal tail transfers enter with all slots owned. The dispatcher
keeps borrowed slots alive and releases those references after each such
step. A known non-tail call passes borrowed slots directly from its caller.
When the target has no nonlocal tail transfers, a known non-tail call invokes
its C function with individual value arguments. The dispatcher can still
invoke that function for indirect or tail calls. Functions that can return
the zero sentinel keep the frame convention. Use `--no-direct` to force
the frame convention everywhere, including self-tail transfers. Allocation counters cover
managed objects including headers, excluding allocator overhead, IO buffers,
native stack frames and compiler data. Profiling is optional.

## Scope and tradeoffs

There is no separate general-purpose inliner or global reuse search.
Borrowing can extend object lifetimes. A shared parent can make all reuse
checks fail. Reference-counted projections and generic calls add overhead. Deep non-tail recursion, including the source-level map, can
exhaust the native stack. Prefer tail-recursive folds for large inputs.
The C runtime assumes a conventional 64-bit pointer ABI. Validation so far
is on Apple Silicon. See [tests](../test/Spec.hs) and
[measured results](../bench/README.md).

---

# An Optimizing Reference-Counted SML Compiler

Implement a complete, small optimizing compiler for a subset of Standard ML in Haskell, using continuation-passing style (CPS), reference counting, ownership inference and destructive constructor reuse.

The primary purpose of this project is to experiment with functional-language compilation and memory-management optimizations, rather than achieve full Standard ML compatibility.

## 1. Source language

Implement a strict, call-by-value subset of Standard ML supporting:

- Hindley–Milner type inference and let-polymorphism.
- Base types: `int`, `bool`, `unit`, `char`, and `string`.
- First-class functions, currying and partial application.
- Recursive and mutually recursive functions.
- Tuples.
- Parameterized and mutually recursive algebraic datatypes.
- Nested pattern matching.
- `val`, `fun`, `datatype`, and `type` declarations.
- `let`, `fn`, `case`, `if`, and sequencing expressions.
- Conventional SML syntax and operator precedence.

The language is impure, but language-level data structures are immutable. IO operations are ordinary effectful functions.

Do not implement modules, functors, mutable references, exceptions, concurrency, recursive non-function values, polymorphic equality or numeric overloading.

Document semantic deviations from Standard ML.

## 2. Standard library

Provide a small standard library containing integer arithmetic and conversion, string and character operations, lists, options, common higher-order functions, console IO, basic file IO and command-line arguments.

Implement library functions in the source language whenever possible. Keep the primitive runtime interface small.

## 3. Compiler architecture

Use the following general compilation pipeline:

1. Parsing and name resolution.
2. Hindley–Milner type inference.
3. Elaboration into a typed core language.
4. Pattern-match compilation.
5. CPS conversion.
6. CPS simplification and optimization.
7. Arity analysis and closure conversion.
8. Constructor reset/reuse insertion.
9. Interprocedural ownership inference.
10. Reference-counting insertion and optimization.
11. C code generation.
12. Native executable generation.

Use second-class continuations where appropriate. Lower local continuations to labels and jumps rather than heap-allocated closures.

Keep the intermediate representations independent of the target language and runtime implementation where practical.

Preserve evaluation order, termination behavior and observable effects throughout compilation.

## 4. Functional optimizations

Implement at least:

- Call-by-value beta reduction.
- Continuation simplification.
- Case-of-known-constructor simplification.
- Constructor projection simplification.
- Semantically valid dead binding elimination.
- Conservative function inlining.
- Arity analysis.
- Contification where applicable.

Account for effects and divergence when performing optimizations.

Delegate conventional low-level optimizations to the C compiler.

## 5. Memory management

Base the memory-management design primarily on *Counting Immutable Beans* by Ullrich and de Moura, with *Perceus: Garbage Free Reference Counting with Reuse* as an additional reference.

Use a uniform tagged representation with immediate values and reference-counted heap objects.

Implement:

- Explicit retain and release operations.
- Ownership transfer.
- Owned and borrowed function parameters.
- Interprocedural fixed-point ownership inference.
- Local liveness analysis.
- Constructor reset and reuse.
- Runtime uniqueness checks.
- Elimination of redundant reference-counting operations.

Use owned function results and conservative ownership conventions for unknown higher-order calls.

Perform reference-counting insertion after high-level transformations and closure conversion. Subsequent transformations must preserve resource-management invariants.

Ensure borrowed references remain valid throughout their use, including across function calls and constructor reuse.

Treat reuse tokens as affine compiler-internal resources.

Represent recursive functions without cyclic closure environments. Do not rely on tracing garbage collection or cycle collection.

Preserve proper tail recursion using an explicit lowering strategy where necessary. Do not assume that a C compiler will always perform tail-call optimization.

Ensure that releasing deeply nested data structures does not overflow the native stack.

Provide an RC-IR verifier that checks ownership and resource invariants.

## 6. Backend and runtime

Generate readable, portable C code and link it against a small runtime implemented in C.

The runtime should provide:

- Tagged value representation.
- Allocation and deallocation.
- Reference-counting operations.
- Constructors and field access.
- Closures and function application.
- Partial application.
- Constructor reset and reuse.
- String operations.
- Primitive IO.
- Memory-management instrumentation.

Use a documented runtime ABI and avoid undefined behavior.

Support compilation with Clang or GCC. Delegate arithmetic optimization, low-level inlining, register allocation and machine-code generation to the C compiler.

Keep the backend sufficiently isolated that LLVM or WebAssembly backends could be implemented later. Do not implement them as part of this project.

## 7. Development environment

Implement the compiler in Haskell.

Choose appropriate Haskell libraries, build tools and testing frameworks independently. Prefer established libraries over unnecessary custom infrastructure.

Provide a Nix flake that declares all necessary build and development dependencies, including the Haskell toolchain, C compiler and testing tools.

The project should be buildable and testable through Nix without manually installing dependencies.

Provide `nix build`, `nix develop` and `nix flake check` support.

Support macOS and Linux where practical.

## 8. Command-line interface

Provide commands or options for:

- Type-checking source programs.
- Interpreting source programs.
- Emitting generated C.
- Compiling source programs to native executables.
- Dumping intermediate representations.
- Independently enabling and disabling borrow inference, constructor reuse and major optimization passes.
- Reporting runtime memory-management statistics.

## 9. Correctness and testing

Implement a straightforward interpreter for the core language as a reference implementation.

Use differential testing to compare interpreted and compiled programs, including observable IO behavior.

Test:

- HM polymorphism and type errors.
- Higher-order functions and partial application.
- Recursive and mutually recursive functions.
- Nested pattern matching.
- Shared and uniquely owned data structures.
- Closure environments.
- Borrowed and owned arguments.
- Constructor reuse.
- Tail recursion.
- Deep recursive deallocation.
- Effect ordering.

Use address and undefined-behavior sanitizers where available.

Test both optimized and unoptimized compilation. Include targeted tests for ownership transfer, borrowed projections, aliasing and constructor reuse.

## 10. Benchmarks

Include representative benchmarks covering integer computations, list transformations, binary trees, persistent shared structures, higher-order functions and closure-heavy programs.

Instrument the runtime to report:

- Allocation and deallocation counts.
- Retain and release counts.
- Successful and unsuccessful reuse attempts.
- Peak live heap memory.

Compare at least the following configurations:

1. Baseline reference counting.
2. Reference counting with borrow inference.
3. Reference counting with borrow inference and constructor reuse.

Where practical, include equivalent programs runnable by existing Standard ML implementations.

## 11. Deliverables

Produce a working repository containing:

- Compiler implementation.
- C runtime.
- Standard library.
- Reference interpreter.
- Tests and benchmarks.
- Nix flake and lock file.
- README.md.
- DESIGN.md explaining the intermediate representations, compilation passes, runtime ABI and ownership invariants.

Documentation must accurately describe the implemented system rather than an aspirational design.

## 12. Execution instructions

Implement the project autonomously from beginning to end.

Inspect the environment and available dependencies first. Establish a working build early and implement the compiler incrementally, keeping the repository buildable throughout development.

Run the compiler, tests and representative benchmarks. Investigate and fix failures.

Prioritize correctness and a complete end-to-end compiler over sophisticated but unfinished optimizations.

Do not leave essential functionality as TODOs, undefined functions, mock implementations or placeholders.

Make reasonable implementation decisions without requesting clarification. Document significant assumptions and deviations from this specification.

If a requirement proves infeasible, implement the closest working alternative and explicitly explain the limitation.

At the end, report:

- What was implemented.
- What remains incomplete.
- How to build and run the compiler.
- Actual test and benchmark results.
- Known correctness and performance limitations.

Do not fabricate results or claim that untested functionality works.
