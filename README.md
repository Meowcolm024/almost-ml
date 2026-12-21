# Almost ML

Almost ML is a small Standard ML subset compiler written in Haskell.
It infers types, interprets programs, and compiles them to native executables
through C11. Its runtime uses reference counting and can reuse uniquely
owned data structures. Constructors store product fields directly, and
arity analysis removes closures at known call sites.

## Build

On a 64-bit host with Nix flakes enabled, run `nix build` for the packaged
compiler. For development, use the pinned shell.

```sh
nix develop
cabal build
```

The shell runs Hpack on entry. Without Nix, install GHC with GHC2021 support,
Cabal, Hpack, and Clang or GCC. Run `hpack` before building and whenever
`package.yaml` changes.

## Test

```sh
cabal test --test-show-details=direct
nix flake check
```

The suite checks parsing, typing, ownership, interpreter and native output,
tail calls, and deep deallocation. For sanitizer checks on macOS, run
`CC=/usr/bin/clang ALML_SANITIZE=1 cabal test --test-show-details=direct`.

## Use

```sh
cabal exec alml -- check bench/fib/fib.sml
cabal exec alml -- interpret bench/fib/fib.sml
cabal exec alml -- emit-c bench/fib/fib.sml -o fib.c
cabal exec alml -- compile bench/fib/fib.sml --stats -o fib
./fib
```

The example prints `5702887`. Memory statistics go to stderr. Set `CC` to
choose a C compiler. Native compilation uses `-O3`. The `-O0` option on
`alml compile` disables optional ML passes while keeping C optimization
enabled. Both `compile` and `emit-c` use slab allocation by default,
including at `-O0`. Pass `--no-slab` to use `malloc` and `free` for each
managed object. Use `cabal exec alml -- --help` for all commands and
`cabal exec alml -- compile --help` for optimization switches.

## Link the runtime separately

`emit-unit` writes C that includes `program.h` and exports `alml_entry`.
From the project root, build the runtime once and link it with the program.

```sh
cc -std=c11 -O3 -c runtime/lib.c runtime/runtime.c runtime/main.c
ar rcs libalml.a lib.o runtime.o
cabal exec alml -- emit-unit bench/fib/fib.sml -o fib.c
cc -std=c11 -O3 -Iruntime -c fib.c
cc main.o fib.o libalml.a -o fib
./fib
```

For heap statistics, compile `lib.c` with `-DALML_STATS=1`. To use malloc,
replace `runtime.c` with `runtime-no-slab.c` and build a separate archive
with `lib.o` and `runtime-no-slab.o`. The same program object works with
either allocator. Each executable currently links one generated ML program.

See the [source library](runtime/basis.sml), [language and compiler design](docs/DESIGN.md),
and [native benchmarks against OCaml, Lean 4 and MLton](bench/README.md).

## References

- Luis Damas and Robin Milner. [Principal type-schemes for functional programs](https://doi.org/10.1145/582153.582176). POPL 1982.
- Andrew W. Appel. [Compiling with Continuations](https://doi.org/10.1017/CBO9780511609619). Cambridge University Press.
- Sebastian Ullrich and Leonardo de Moura. [Counting Immutable Beans: Reference Counting Optimized for Purely Functional Programming](https://arxiv.org/abs/1908.05647). IFL 2019.
- Alex Reinking, Ningning Xie, Leonardo de Moura, and Daan Leijen. [Perceus: Garbage Free Reference Counting with Reuse](https://doi.org/10.1145/3453483.3454032). PLDI 2021.
