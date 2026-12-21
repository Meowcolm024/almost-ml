# Native microbenchmarks

## Cross-language comparison

Mean wall time in milliseconds on Apple Silicon, macOS arm64. Lower is
faster. **Bold** marks the lowest mean in each row. Almost ML uses all
default optimizations and Clang 21.1.8 `-O3`. OCaml 5.5.2 uses
`ocamlopt -O3` and Lean 4.35.0 uses `leanc -O3`. MLton 20241230 uses
`-default-type int64`.

Only Almost ML with all optimizations was retimed after switching to
slab allocation. The other languages retain their earlier measurements.

| Workload | Almost ML (all) | OCaml | Lean 4 | MLton | Output |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 32 | **5.87** | 6.37 | 9.31 | 12.56 | 2178309 |
| Tail Fibonacci | 19.67 | 18.92 | 18.85 | **17.70** | 416450835 |
| Quicksort, partition | 7.57 | 12.30 | 12.04 | **6.34** | 729674936 |
| Quicksort, two filters | 18.04 | 15.33 | 20.21 | **9.21** | 729674936 |
| Lists | **4.78** | 12.08 | 14.25 | 5.02 | 31251875000 |
| Expressions | **5.15** | 9.08 | 7.57 | 5.94 | 62 |
| Lambda calculus | 9.40 | **4.78** | 15.02 | 5.57 | 401020243 |
| Trees | **3.88** | 8.69 | 7.33 | 5.23 | 8590000128 |
| Shared updates | 3.02 | 2.73 | 10.18 | **1.70** | 250001000000 |

## Effect of Almost ML optimizations

This table and the pass comparisons below use the
[malloc runtime](../runtime/runtime-no-slab.c) selected by `--no-slab`.
Compare its **All** column with Almost ML above to see the allocator change.
Each row uses the same input and C compiler settings as above. **All** is
the default. Each **No** column disables one pass, so compare it with
**All** in the same row. Values are mean milliseconds. Small differences
can be noise.

| Workload | All | No branch reuse | No reuse | No borrow | No arity | No direct | No elide RC | No inline | No simplify | RC |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 32 | 5.96 | 6.14 | 5.97 | 5.81 | 5.97 | 9.89 | 6.72 | 5.79 | 5.98 | 6.03 |
| Tail Fibonacci | 20.76 | 19.72 | 20.25 | 18.36 | 19.90 | 19.44 | 18.37 | 18.11 | 20.28 | 20.46 |
| Quicksort, partition | 8.17 | 18.15 | 20.21 | 8.10 | 12.03 | 9.62 | 8.01 | 8.25 | 8.36 | 20.89 |
| Quicksort, two filters | 28.98 | 30.62 | 30.05 | 27.48 | 28.17 | 28.88 | 29.08 | 28.77 | 28.84 | 29.62 |
| Lists | 7.18 | 6.99 | 13.55 | 6.04 | 8.14 | 8.63 | 7.29 | 6.78 | 6.88 | 12.66 |
| Expressions | 10.43 | 11.50 | 12.10 | 10.50 | 10.68 | 11.27 | 10.57 | 11.95 | 10.59 | 10.45 |
| Lambda calculus | 17.87 | 17.72 | 17.89 | 17.28 | 21.27 | 20.47 | 18.69 | 20.01 | 18.21 | 17.16 |
| Trees | 6.87 | 6.72 | 11.24 | 6.16 | 6.72 | 7.80 | 6.61 | 9.15 | 6.44 | 10.69 |
| Shared updates | 7.84 | 8.09 | 7.66 | 8.89 | 23.87 | 12.14 | 8.06 | 7.91 | 7.86 | 8.18 |

The column names correspond to the compiler flags. For example,
`--no-branch-reuse` keeps straight-line reuse, while `--no-reuse` disables
all constructor reuse. **RC** disables both borrowing and reuse
(`--no-borrow --no-reuse`) and leaves the other passes enabled.

- **Partition quicksort** took 8.17 ms with branch reuse and 18.15 ms
  without it. Either predicate outcome can reuse the input cons cell.
  Allocations fell from 1,036,211 to 100,003, and peak live managed
  memory fell from 13,295,520 to 2,800,000 bytes.
- **Shared updates** took 7.84 ms with arity specialization and 23.87 ms
  without it. Specialization removes two closure allocations per iteration.
- **Recursive Fibonacci** took 5.96 ms with direct calls and 9.89 ms
  without them. Its recursive calls allocate no managed objects.

## Reproduce the results

From the project root, enter the pinned development shell and run the
[Cabal benchmark](Main.hs) with Criterion.

```sh
nix develop
cabal bench native
```

The shell provides Criterion and the comparison compilers. Outside Nix,
run `hpack` after installing the [build tools](../README.md#build), and
put `ocamlopt`, `lean`, `leanc` and `mlton` on PATH. Cabal resolves the
benchmark dependencies.

Use Criterion's name prefixes to select workloads and implementations.
Listing benchmarks does not compile the native programs.

```sh
cabal bench native --benchmark-options="--list"
cabal bench native --benchmark-options="quicksort/partition"
cabal bench native --benchmark-options="fib/fib/alml/all"
cabal bench native --benchmark-options="-m pattern /alml/no-slab"
```

The tables above use a short run with Criterion 1.6.5.0. The times
come from the CSV `Mean` column, converted from seconds to milliseconds.
Use the default time limit for longer measurements.

```sh
cabal bench native --benchmark-options="-L 0.1 --csv results.csv -m pattern /alml/all"
```

The runner discovers each `bench/*/*.sml` file and its matching `.ml`
and `.lean` files. Each selected workload uses OCaml's output as its
reference. MLton compiles a temporary copy of the same SML source with
a definition of `println` and 64-bit integers for generator arithmetic
and sums. Almost ML uses the same compiler library and C flags as
`alml compile`, including the `CC` environment variable.

Criterion setup builds the selected executables in a temporary directory,
checks their output and reports Almost ML heap counters from separate
instrumented builds. Each timed iteration launches a fresh uninstrumented
process, collects its output and checks it against the reference.
Compilation and statistics collection are excluded. A failed process,
output mismatch or execution longer than 120 seconds aborts the run.

## Workloads

[Recursive Fibonacci](fib/fib.sml) exercises non-tail calls.
[Tail Fibonacci](fib/tail.sml) runs 5,000,000 accumulator steps modulo
1,000,000,007 to avoid overflow. The input sizes differ, so use each
row to compare implementations of the same workload.

Both quicksorts generate 50,000 keys with seed 1, multiplier 48,271 and
modulus 2,147,483,647. Reducing each output modulo 10,000 introduces
duplicates. [Partition](quicksort/partition.sml) returns a pair of lists
in one pass. [Two filters](quicksort/filters.sml) traverses the same
tail twice. Both prepend to accumulators so their pivot sequences match,
put equal keys on the right and print an order-sensitive rolling checksum.
The timings include generation and checksumming. The compiler can specialize
the single partition predicate, while the filter receives two different
predicates. The comparison includes that difference in call overhead.

The [list program](lists/lists.sml) builds 250,000 elements, runs two higher-order reverse
maps with partially applied additions, and sums the result. Passing the
captured addend directly removed 500,000 retains. The [tree program](trees/trees.sml)
builds, increments and sums a full binary tree of depth 17.

The [shared updates](shared/shared.sml) workload updates the head of a
10,000-element list 500,000 times, sharing the tail and using a partial application to combine old and
new heads. The old head remains live during each update, so every reuse
attempt misses.

### Expression trees

The [expression benchmark](expr/expr.sml) runs `eval (generate 15 3)`.
The first argument is the depth and the second is the seed. To change
the workload, edit those arguments in all four files in [expr/](expr/).
Depth zero produces a literal. At each node the generator computes
`s = seed * 48271 mod 2147483647`. Leaves hold `s mod 5`. Internal nodes
use `s mod 3` to choose Add, Sub or Ifz, with child seeds starting at
`3*s` and increasing by one. This makes the tree independent of argument
evaluation order. Size grows exponentially with depth.

The default tree has 446,529 nodes. Generation builds both branches of
each Ifz. Evaluation visits the condition and only the selected branch,
choosing the first branch when the condition is zero.

The runtime reclaims the complete tree, including branches skipped by
evaluation. OCaml can leave the final tree to process exit and Lean caches
the closed expression tree.

### Untyped lambda calculus

The [lambda benchmark](lambda/lambda.sml) generates 1,000 closed terms
using seeds 1,000 down to 1. In `generate 8 0 n`, 8 is the maximum depth
in edges, 0 is the initial number of enclosing lambdas and n is the seed.
A variable is a zero-based de Bruijn index smaller than the current scope.
When the scope is empty the generator reserves at least one edge for a
lambda, so use a depth of at least 1 for closed terms.

Renaming and parallel substitution follow the Autosubst style. A renaming
maps indices to indices and a substitution maps indices to terms.
Under a lambda, `upRen` and `up` preserve index zero and shift the images
of older variables. A beta step contracts `App (Lam b,x)` to
`subst (scons x ids) b`, replacing zero with x and decrementing older
indices. Substitution leaves the inserted term untouched.

Each call to `step` contracts the leftmost outermost redex, descending
under lambdas and into arguments. `eval 12` allows up to 12 contractions
per term. It returns the current term on exhaustion. Fuel bounds the
number of steps, but a single substitution can still grow a term.
The checksum folds the resulting syntax trees in prefix order, including
variable indices. An independent check counted 5,804 contractions and
318 terms still reducible after exhausting fuel.

## Almost ML managed heap

Every instrumented run freed as many objects as it allocated. Peak bytes
count live managed objects including headers and exclude slab padding
and reserved capacity. All nine default runs matched the earlier counters.
The default row also covers any modes without a separate row for that
workload.

<details>
<summary>Allocation, reference counting and reuse counters</summary>

| Workload | Mode | Allocations | Retains | Releases | Reused | Missed | Peak bytes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 32 | All configurations | 3 | 0 | 3 | 0 | 0 | 139 |
| Tail Fibonacci | All configurations | 3 | 0 | 3 | 0 | 0 | 143 |
| Quicksort, partition | Default | 100,003 | 1,036,206 | 1,136,209 | 986,208 | 0 | 2,800,000 |
| Quicksort, partition | no-branch-reuse | 1,036,211 | 1,036,206 | 2,072,417 | 50,000 | 0 | 13,295,520 |
| Quicksort, partition | no-reuse | 1,086,211 | 1,036,206 | 2,122,417 | 0 | 0 | 13,294,008 |
| Quicksort, partition | no-arity | 150,003 | 1,972,414 | 2,122,417 | 986,208 | 0 | 2,800,000 |
| Quicksort, partition | rc | 1,086,211 | 1,036,206 | 2,122,417 | 0 | 0 | 2,800,000 |
| Quicksort, two filters | Default | 1,086,211 | 3,754,295 | 4,840,506 | 50,000 | 0 | 5,599,992 |
| Quicksort, two filters | no-reuse | 1,136,211 | 3,754,295 | 4,890,506 | 0 | 0 | 13,294,008 |
| Quicksort, two filters | no-borrow | 1,086,211 | 3,794,831 | 4,881,042 | 50,000 | 0 | 4,284,832 |
| Quicksort, two filters | rc | 1,136,211 | 3,794,831 | 4,931,042 | 0 | 0 | 4,284,720 |
| Lists | Default | 250,003 | 749,997 | 1,000,000 | 500,000 | 0 | 14,000,000 |
| Lists | no-reuse | 750,003 | 749,997 | 1,500,000 | 0 | 0 | 28,000,000 |
| Lists | no-arity | 250,007 | 1,249,997 | 1,500,004 | 500,000 | 0 | 14,000,048 |
| Lists | rc | 750,003 | 749,997 | 1,500,000 | 0 | 0 | 14,000,000 |
| Expressions | All configurations | 446,532 | 76,316 | 522,848 | 0 | 0 | 23,474,808 |
| Lambda calculus | Default | 679,359 | 1,410,813 | 2,090,172 | 70,606 | 332,069 | 2,124,992 |
| Lambda calculus | no-branch-reuse | 679,359 | 1,410,813 | 2,090,172 | 70,606 | 328,516 | 2,124,992 |
| Lambda calculus | no-reuse | 749,965 | 1,375,605 | 2,125,570 | 0 | 0 | 2,124,992 |
| Lambda calculus | no-arity | 897,233 | 1,448,408 | 2,345,641 | 70,606 | 332,069 | 2,124,992 |
| Lambda calculus | no-inline | 730,070 | 1,410,813 | 2,140,883 | 19,895 | 141,739 | 2,124,992 |
| Lambda calculus | rc | 749,965 | 1,410,813 | 2,160,778 | 0 | 0 | 2,124,992 |
| Trees | Default | 262,146 | 524,284 | 786,430 | 262,143 | 0 | 13,631,432 |
| Trees | no-reuse | 524,289 | 524,284 | 1,048,573 | 0 | 0 | 27,262,864 |
| Trees | no-inline | 393,218 | 524,284 | 917,502 | 131,071 | 0 | 13,631,432 |
| Trees | rc | 524,289 | 524,284 | 1,048,573 | 0 | 0 | 13,631,432 |
| Shared updates | Default | 510,003 | 1,000,000 | 1,510,003 | 0 | 500,000 | 560,056 |
| Shared updates | no-reuse | 510,003 | 500,000 | 1,010,003 | 0 | 0 | 560,112 |
| Shared updates | no-borrow | 510,003 | 1,500,000 | 2,010,003 | 0 | 500,000 | 560,056 |
| Shared updates | no-arity | 1,510,003 | 1,000,000 | 2,510,003 | 0 | 500,000 | 560,096 |
| Shared updates | rc | 510,003 | 1,500,000 | 2,010,003 | 0 | 0 | 560,056 |

</details>
