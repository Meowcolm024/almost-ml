# Native microbenchmarks

We size each workload so that the fastest Criterion mean across languages
and optimization settings is at least 10 ms on the test machine. This
limits the share of time spent starting a fresh process. All implementations
use the same inputs within a row.

## Cross-language comparison

Mean wall time in milliseconds on Apple Silicon, macOS arm64. Lower is
faster. **Bold** marks the lowest mean in each row. Almost ML uses all
default optimizations, slab allocation and Clang 21.1.8 `-O3`. OCaml 5.5.2 uses
`ocamlopt -O3` and Lean 4.35.0 uses `leanc -O3`. MLton 20241230 uses
`-default-type int64`.

| Workload | Almost ML (slab, all) | OCaml | Lean 4 | MLton | Output |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | **14.00** | 14.73 | 18.18 | 31.14 | 5702887 |
| Tail Fibonacci | 18.81 | 18.24 | 18.56 | **17.26** | 416450835 |
| Quicksort, partition | 17.11 | 35.84 | 28.15 | **15.31** | 167484844 |
| Quicksort, two filters | 39.07 | 46.15 | 47.00 | **20.76** | 167484844 |
| Lists | **13.04** | 50.66 | 44.95 | 19.84 | 500007500000 |
| Expressions | 24.65 | 54.09 | **23.05** | 35.87 | 335 |
| Lambda calculus | 30.42 | **12.73** | 40.65 | 17.31 | 102328462 |
| Trees | **13.42** | 38.69 | 17.67 | 23.04 | 137439215616 |
| Shared updates | 65.63 | 37.71 | 189.08 | **13.35** | 256000032000000 |

## Almost ML by allocator

Each pair of columns compares the [slab runtime](../runtime/runtime.c)
with the [malloc runtime](../runtime/runtime-no-slab.c) on the same input
and compiler settings. Times are mean milliseconds. **All** enables all
passes. **No reuse** disables constructor reuse, and **No borrow** disables
borrow inference. Small differences can be noise.

| Workload | All malloc | All slab | No reuse malloc | No reuse slab | No borrow malloc | No borrow slab |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 13.85 | 14.00 | 14.17 | 13.97 | 13.98 | 14.01 |
| Tail Fibonacci | 18.38 | 18.81 | 18.53 | 18.99 | 18.69 | 19.16 |
| Quicksort, partition | 18.58 | 17.11 | 55.80 | 23.90 | 18.43 | 16.99 |
| Quicksort, two filters | 73.10 | 39.07 | 73.31 | 40.09 | 74.00 | 41.60 |
| Lists | 22.88 | 13.04 | 51.70 | 18.07 | 22.26 | 11.84 |
| Expressions | 52.74 | 24.65 | 54.02 | 24.39 | 54.58 | 23.93 |
| Lambda calculus | 61.23 | 30.42 | 62.35 | 28.50 | 58.20 | 28.53 |
| Trees | 26.36 | 13.42 | 44.29 | 19.24 | 24.90 | 13.03 |
| Shared updates | 223.42 | 65.63 | 202.99 | 47.71 | 234.84 | 93.43 |

Partition quicksort took 17.11 ms with constructor reuse and
23.90 ms without it on slabs. With malloc the corresponding means
were 18.58 and 55.80 ms.

The list sum uses [borrowed projections and local self-tail jumps](../docs/DESIGN.md#ownership-and-the-c-abi).
With all passes enabled the list workload recorded 1,999,998 retains.
Disabling borrowing raised the count to 2,999,997.
The reverse maps reused 2,000,000 cells in both cases.

## Effect of Almost ML optimizations with malloc

Every column uses `--no-slab`. Compare each disabled pass with **All**
in the same row. Times are mean milliseconds.

| Workload | All | No branch reuse | No reuse | No borrow | No arity | No direct | No elide RC | No inline | No simplify | RC |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 13.85 | 13.88 | 14.17 | 13.98 | 14.06 | 18.70 | 16.67 | 14.05 | 14.13 | 13.97 |
| Tail Fibonacci | 18.38 | 18.12 | 18.53 | 18.69 | 18.46 | 19.92 | 18.42 | 18.73 | 19.07 | 19.03 |
| Quicksort, partition | 18.58 | 48.26 | 55.80 | 18.43 | 29.40 | 26.76 | 19.49 | 18.67 | 18.53 | 55.02 |
| Quicksort, two filters | 73.10 | 74.36 | 73.31 | 74.00 | 73.87 | 82.17 | 70.67 | 73.68 | 72.11 | 74.43 |
| Lists | 22.88 | 22.47 | 51.70 | 22.26 | 29.51 | 29.21 | 22.94 | 22.95 | 23.27 | 46.13 |
| Expressions | 52.74 | 53.01 | 54.02 | 54.58 | 52.21 | 57.38 | 52.91 | 57.63 | 52.75 | 52.92 |
| Lambda calculus | 61.23 | 61.03 | 62.35 | 58.20 | 76.11 | 72.05 | 60.54 | 67.35 | 62.60 | 60.32 |
| Trees | 26.36 | 25.49 | 44.29 | 24.90 | 25.09 | 32.32 | 26.70 | 36.54 | 25.55 | 38.71 |
| Shared updates | 223.42 | 218.55 | 202.99 | 234.84 | 707.76 | 356.59 | 234.44 | 219.19 | 224.30 | 231.99 |

The column names correspond to the compiler flags. For example,
`--no-branch-reuse` keeps straight-line reuse, while `--no-reuse` disables
all constructor reuse. **RC** disables both borrowing and reuse
(`--no-borrow --no-reuse`) and leaves the other passes enabled.

- **Partition quicksort** took 18.58 ms with branch reuse and 48.26 ms
  without it. Either predicate outcome can reuse the input cons cell.
  Allocations fell from 3,183,561 to 250,003, and peak live managed
  memory fell from 13,999,944 to 7,000,000 bytes.
- **Shared updates** took 223.42 ms with arity specialization and 707.76 ms
  without it. Specialization removes two closure allocations per iteration.
- **Recursive Fibonacci** took 13.85 ms with direct calls and 18.70 ms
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

The suite has 144 cases across nine workloads. Each workload runs OCaml,
Lean and MLton, ten configurations under `alml/malloc`, and three under
`alml/slab` (`all`, `no-reuse`, `no-borrow`).
Use Criterion's name prefixes or patterns to select cases.
Listing benchmarks does not compile the native programs.

```sh
cabal bench native --benchmark-options="--list"
cabal bench native --benchmark-options="quicksort/partition"
cabal bench native --benchmark-options="fib/fib/alml/slab/all"
cabal bench native --benchmark-options="-m pattern /alml/malloc/"
cabal bench native --benchmark-options="-m pattern /alml/slab/"
```

The tables above use a short run with Criterion 1.6.5.0. The times
come from the CSV `Mean` column, converted from seconds to milliseconds.
All Almost ML cases and the other languages on resized workloads were
retimed. Tail Fibonacci kept its input and its earlier OCaml, Lean and
MLton measurements. Use the default time limit for longer measurements.

```sh
cabal bench native --benchmark-options="-L 0.1 --csv results.csv"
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

[Recursive Fibonacci](fib/fib.sml) computes Fibonacci 34 with non-tail calls.
[Tail Fibonacci](fib/tail.sml) runs 5,000,000 accumulator steps modulo
1,000,000,007 to avoid overflow. The input sizes differ, so use each
row to compare implementations of the same workload.

Both quicksorts generate 125,000 keys with seed 1, multiplier 48,271 and
modulus 2,147,483,647. Reducing each output modulo 10,000 introduces
duplicates. [Partition](quicksort/partition.sml) returns a pair of lists
in one pass. [Two filters](quicksort/filters.sml) traverses the same
tail twice. Both prepend to accumulators so their pivot sequences match,
put equal keys on the right and print an order-sensitive rolling checksum.
The timings include generation and checksumming. The compiler can specialize
the single partition predicate, while the filter receives two different
predicates. The comparison includes that difference in call overhead.

The [list program](lists/lists.sml) builds 1,000,000 elements, runs two
higher-order reverse maps with partially applied additions, and sums
the result. The [tree program](trees/trees.sml) builds, increments and
sums a full binary tree of depth 19.

The [shared updates](shared/shared.sml) workload updates the head of a
10,000-element list 16,000,000 times, sharing the tail and using a partial application to combine old and
new heads. The old head remains live during each update, so every reuse
attempt misses.

### Expression trees

The [expression benchmark](expr/expr.sml) runs `eval (generate 17 3)`.
The first argument is the depth and the second is the seed. To change
the workload, edit those arguments in all three files in [expr/](expr/).
Depth zero produces a literal. At each node the generator computes
`s = seed * 48271 mod 2147483647`. Leaves hold `s mod 5`. Internal nodes
use `s mod 3` to choose Add, Sub or Ifz, with child seeds starting at
`3*s` and increasing by one. This makes the tree independent of argument
evaluation order. Size grows exponentially with depth.

The default tree has 2,431,237 nodes. Generation builds both branches of
each Ifz. Evaluation visits the condition and only the selected branch,
choosing the first branch when the condition is zero.

The runtime reclaims the complete tree, including branches skipped by
evaluation. OCaml can leave the final tree to process exit and Lean caches
the closed expression tree.

### Untyped lambda calculus

The [lambda benchmark](lambda/lambda.sml) generates 4,000 closed terms
using seeds 4,000 down to 1. In `generate 8 0 n`, 8 is the maximum depth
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
variable indices. An independent check counted 23,279 contractions and
1,249 terms still reducible after exhausting fuel.

## Almost ML managed heap

Every instrumented run freed as many objects as it allocated. Peak bytes
count live managed objects including headers and exclude slab padding
and reserved capacity. Both allocators produced identical counters for
all 27 pairs of matching configurations.
The default row also covers any modes without a separate row for that
workload.

<details>
<summary>Allocation, reference counting and reuse counters</summary>

| Workload | Mode | Allocations | Retains | Releases | Reused | Missed | Peak bytes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | All configurations | 3 | 0 | 3 | 0 | 0 | 139 |
| Tail Fibonacci | All configurations | 3 | 0 | 3 | 0 | 0 | 143 |
| Quicksort, partition | Default | 250,003 | 3,058,557 | 3,308,560 | 3,058,558 | 0 | 7,000,000 |
| Quicksort, partition | no-branch-reuse | 3,183,561 | 240,000 | 3,423,561 | 125,000 | 0 | 13,999,944 |
| Quicksort, partition | no-reuse | 3,308,561 | 240,000 | 3,548,561 | 0 | 0 | 13,999,944 |
| Quicksort, partition | no-borrow | 250,003 | 3,183,556 | 3,433,559 | 3,058,558 | 0 | 7,000,000 |
| Quicksort, partition | no-arity | 375,003 | 5,992,115 | 6,367,118 | 3,058,558 | 0 | 7,000,000 |
| Quicksort, partition | no-direct | 250,003 | 3,183,556 | 3,433,559 | 3,058,558 | 0 | 7,000,000 |
| Quicksort, partition | rc | 3,308,561 | 3,183,556 | 6,492,117 | 0 | 0 | 7,000,000 |
| Quicksort, two filters | Default | 3,308,561 | 5,982,117 | 9,290,678 | 125,000 | 0 | 13,999,992 |
| Quicksort, two filters | no-reuse | 3,433,561 | 5,982,117 | 9,415,678 | 0 | 0 | 13,999,936 |
| Quicksort, two filters | no-borrow | 3,308,561 | 11,859,231 | 15,167,792 | 125,000 | 0 | 9,899,616 |
| Quicksort, two filters | no-direct | 3,308,561 | 11,744,230 | 15,052,791 | 125,000 | 0 | 13,999,992 |
| Quicksort, two filters | rc | 3,433,561 | 11,859,231 | 15,292,792 | 0 | 0 | 9,899,504 |
| Lists | Default | 1,000,003 | 1,999,998 | 3,000,001 | 2,000,000 | 0 | 56,000,000 |
| Lists | no-reuse | 3,000,003 | 0 | 3,000,003 | 0 | 0 | 112,000,000 |
| Lists | no-borrow | 1,000,003 | 2,999,997 | 4,000,000 | 2,000,000 | 0 | 56,000,000 |
| Lists | no-arity | 1,000,007 | 3,999,998 | 5,000,005 | 2,000,000 | 0 | 56,000,048 |
| Lists | no-direct | 1,000,003 | 2,999,997 | 4,000,000 | 2,000,000 | 0 | 56,000,000 |
| Lists | rc | 3,000,003 | 2,999,997 | 6,000,000 | 0 | 0 | 56,000,000 |
| Expressions | Default | 2,431,240 | 0 | 2,431,240 | 0 | 0 | 127,813,176 |
| Expressions | no-borrow | 2,431,240 | 305,565 | 2,736,805 | 0 | 0 | 127,813,176 |
| Expressions | no-direct | 2,431,240 | 43,423 | 2,474,663 | 0 | 0 | 127,813,176 |
| Expressions | rc | 2,431,240 | 305,565 | 2,736,805 | 0 | 0 | 127,813,176 |
| Lambda calculus | Default | 2,568,864 | 4,124,980 | 6,693,844 | 261,794 | 1,248,834 | 2,124,992 |
| Lambda calculus | no-branch-reuse | 2,568,864 | 4,124,980 | 6,693,844 | 261,794 | 1,234,147 | 2,124,992 |
| Lambda calculus | no-reuse | 2,830,658 | 2,284,368 | 5,115,026 | 0 | 0 | 2,124,992 |
| Lambda calculus | no-borrow | 2,568,864 | 5,400,359 | 7,969,223 | 261,794 | 1,248,834 | 2,124,992 |
| Lambda calculus | no-arity | 3,364,810 | 4,275,764 | 7,640,574 | 261,794 | 1,248,834 | 2,124,992 |
| Lambda calculus | no-direct | 2,568,864 | 4,896,029 | 7,464,893 | 261,794 | 1,248,834 | 2,124,992 |
| Lambda calculus | no-inline | 2,758,381 | 4,124,980 | 6,883,361 | 72,277 | 545,794 | 2,124,992 |
| Lambda calculus | rc | 2,830,658 | 5,400,359 | 8,231,017 | 0 | 0 | 2,124,992 |
| Trees | Default | 1,048,578 | 1,048,574 | 2,097,152 | 1,048,575 | 0 | 54,525,896 |
| Trees | no-reuse | 2,097,153 | 0 | 2,097,153 | 0 | 0 | 109,051,792 |
| Trees | no-borrow | 1,048,578 | 2,097,148 | 3,145,726 | 1,048,575 | 0 | 54,525,896 |
| Trees | no-inline | 1,572,866 | 1,048,574 | 2,621,440 | 524,287 | 0 | 54,525,896 |
| Trees | rc | 2,097,153 | 2,097,148 | 4,194,301 | 0 | 0 | 54,525,896 |
| Shared updates | Default | 16,010,003 | 32,000,000 | 48,010,003 | 0 | 16,000,000 | 560,056 |
| Shared updates | no-reuse | 16,010,003 | 16,000,000 | 32,010,003 | 0 | 0 | 560,056 |
| Shared updates | no-borrow | 16,010,003 | 48,000,000 | 64,010,003 | 0 | 16,000,000 | 560,056 |
| Shared updates | no-arity | 48,010,003 | 32,000,000 | 80,010,003 | 0 | 16,000,000 | 560,096 |
| Shared updates | rc | 16,010,003 | 48,000,000 | 64,010,003 | 0 | 0 | 560,056 |

</details>
