# Almost ML

Almost ML is a compiler and interpreter for a subset of Standard ML,
written in Haskell. It infers types and compiles programs to native
executables through C11, with separate compilation and reference counting.

The language supports polymorphic higher-order functions, mutual recursion,
tuples, lists, algebraic datatypes, type aliases, and pattern matching.
Modules support nested structures, aliases, `open`, and optional transparent
signatures. Records, mutable references, exceptions, opaque signatures,
and functors are outside the subset.

## Usage

Run `nix build` for the packaged compiler, or use the development shell
to build and run the Fibonacci example.

```sh
nix develop
cabal build
cabal exec alml -- check bench/fib/fib.sml
cabal exec alml -- interpret bench/fib/fib.sml
cabal exec alml -- compile bench/fib/fib.sml -o fib
./fib
```

Both runs print `5702887`. Use `cabal test` to run the test suite and
`cabal exec alml -- --help` to list commands.

To generate C and build it yourself, specify an output directory.

```sh
cabal exec alml -- emit-c bench/fib/fib.sml -o fib-c
(cd fib-c && cc -std=c11 -O3 @inputs.rsp -o fib && ./fib)
```

Without Nix, install GHC with GHC2021 support, Cabal, Hpack, and Clang
or GCC. Run `hpack` before building and whenever `package.yaml` changes.

## References

[Compiler design](docs/DESIGN.md) · [Modules](docs/DESIGN.md#using-modules) ·
[Library](library) · [Benchmarks](bench/README.md)

- Luis Damas and Robin Milner. [Principal type-schemes for functional programs](https://doi.org/10.1145/582153.582176). POPL 1982.
- Andrew W. Appel. [Compiling with Continuations](https://doi.org/10.1017/CBO9780511609619). Cambridge University Press.
- Sebastian Ullrich and Leonardo de Moura. [Counting Immutable Beans: Reference Counting Optimized for Purely Functional Programming](https://arxiv.org/abs/1908.05647). IFL 2019.
- Alex Reinking, Ningning Xie, Leonardo de Moura, and Daan Leijen. [Perceus: Garbage Free Reference Counting with Reuse](https://doi.org/10.1145/3453483.3454032). PLDI 2021.
