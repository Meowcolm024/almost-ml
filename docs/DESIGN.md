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
