# Native microbenchmarks

We size each workload so that the fastest Criterion mean across languages
and optimization settings is at least 10 ms on the test machine. This
limits the share of time spent starting a fresh process. All implementations
use the same inputs within a row.

## Cross-language comparison

Mean wall time in milliseconds on Apple Silicon, macOS arm64. Lower is
faster. **Bold** marks the lowest mean in each row. Both Almost ML
columns use all ML optimizations, slab allocation and Clang 21.1.8 `-O3`
without link-time optimization (LTO).
**Separate** is the default. It compiles Prelude and the client into
separate objects. **Whole** uses `--whole-program` to combine all sources,
including the runtime, into a single C translation unit. OCaml 5.5.2 uses
`ocamlopt -O3` and Lean 4.35.0 uses `leanc -O3`. MLton 20241230 uses
`-default-type int64`.

| Workload | ALML separate | ALML whole | OCaml | Lean 4 | MLton | Output |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 13.83 | **13.70** | 14.73 | 18.18 | 31.14 | 5702887 |
| Tail Fibonacci | 24.37 | 18.56 | 18.24 | 18.56 | **17.26** | 416450835 |
| Quicksort, partition | 25.99 | 17.17 | 35.84 | 28.15 | **15.31** | 167484844 |
| Quicksort, two filters | 61.89 | 35.87 | 46.15 | 47.00 | **20.76** | 167484844 |
| Lists | 22.18 | **12.33** | 50.66 | 44.95 | 19.84 | 500007500000 |
| Expressions | 35.99 | 23.30 | 54.09 | **23.05** | 35.87 | 335 |
| Lambda calculus | 44.33 | 31.50 | **12.73** | 40.65 | 17.31 | 102328462 |
| Trees | 18.72 | **13.50** | 38.69 | 17.67 | 23.04 | 137439215616 |
| Shared updates | 122.18 | 63.44 | 37.71 | 189.08 | **13.35** | 256000032000000 |

## Link-time optimization with slab allocation

Each column uses the same ML optimizations and reports mean milliseconds.
**Default**, **ThinLTO** and **Full LTO** keep separate C units for the
program, Prelude, initialization and runtime. Clang receives no LTO flag,
`-flto=thin` or `-flto=full`, respectively. **Whole + full LTO** combines
`--whole-program` with `-flto=full` on the single bundled C unit. Compare
the two full LTO columns to see the effect of changing the compilation
mode while holding the linker setting fixed.

| Workload | Default | ThinLTO | Full LTO | Whole + full LTO |
| --- | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 13.83 | 13.82 | 14.20 | **13.62** |
| Tail Fibonacci | 24.37 | **18.90** | 19.03 | 19.00 |
| Quicksort, partition | 25.99 | 17.18 | 16.00 | **15.96** |
| Quicksort, two filters | 61.89 | 37.25 | 35.53 | **34.79** |
| Lists | 22.18 | 13.02 | 11.66 | **11.11** |
| Expressions | 35.99 | 24.57 | **24.14** | 24.39 |
| Lambda calculus | 44.33 | 29.84 | **29.11** | 30.39 |
| Trees | 18.72 | 13.42 | 13.12 | **12.83** |
| Shared updates | 122.18 | 69.05 | 66.18 | **52.12** |

Across the nine workloads, the median reduction in runtime relative to
the default was 32.7% for ThinLTO and 34.3% for full LTO. These are medians
of per-workload percentage changes. Small differences between modes
can be noise in this short run.

## Almost ML by allocator

This table uses `--whole-program` without LTO. Each pair compares the
[slab runtime](../runtime/runtime.c)
with the [malloc runtime](../runtime/runtime-no-slab.c) on the same input
and compiler settings. Times are mean milliseconds. **All** enables all
passes. **No reuse** disables constructor reuse, and **No borrow** disables
borrow inference. Small differences can be noise.

| Workload | All malloc | All slab | No reuse malloc | No reuse slab | No borrow malloc | No borrow slab |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 14.29 | 13.70 | 14.30 | 14.02 | 14.08 | 14.03 |
| Tail Fibonacci | 19.22 | 18.56 | 19.03 | 18.76 | 18.89 | 18.80 |
| Quicksort, partition | 18.17 | 17.17 | 50.17 | 23.29 | 18.42 | 16.87 |
| Quicksort, two filters | 70.99 | 35.87 | 70.03 | 35.87 | 71.36 | 38.48 |
| Lists | 23.42 | 12.33 | 52.42 | 19.08 | 23.01 | 12.00 |
| Expressions | 53.17 | 23.30 | 52.43 | 23.70 | 55.08 | 23.67 |
| Lambda calculus | 63.08 | 31.50 | 63.90 | 29.70 | 60.52 | 30.83 |
| Trees | 25.74 | 13.50 | 41.76 | 19.54 | 24.23 | 12.71 |
| Shared updates | 217.77 | 63.44 | 201.99 | 48.17 | 236.41 | 84.65 |

Partition quicksort took 17.17 ms with constructor reuse and
23.29 ms without it on slabs. With malloc the corresponding means
were 18.17 and 50.17 ms.

The list sum uses [borrowed projections and local self-tail jumps](../docs/DESIGN.md#ownership-and-the-c-abi).
With all passes enabled the list workload recorded 1,999,998 retains.
Disabling borrowing raised the count to 2,999,997.
The reverse maps reused 2,000,000 cells in both cases.

## Effect of Almost ML optimizations with malloc

Every column uses `--whole-program --no-slab`. Compare each disabled pass with **All**
in the same row. Times are mean milliseconds.

| Workload | All | No branch reuse | No reuse | No borrow | No arity | No direct | No elide RC | No inline | No simplify | RC |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 14.29 | 14.25 | 14.30 | 14.08 | 13.97 | 29.29 | 16.92 | 14.02 | 14.53 | 14.87 |
| Tail Fibonacci | 19.22 | 19.33 | 19.03 | 18.89 | 19.34 | 18.80 | 18.63 | 18.77 | 19.28 | 19.36 |
| Quicksort, partition | 18.17 | 47.22 | 50.17 | 18.42 | 27.85 | 29.43 | 20.10 | 19.34 | 18.24 | 63.32 |
| Quicksort, two filters | 70.99 | 70.54 | 70.03 | 71.36 | 69.20 | 84.51 | 68.66 | 70.71 | 70.49 | 71.46 |
| Lists | 23.42 | 23.27 | 52.42 | 23.01 | 29.72 | 33.06 | 23.14 | 24.10 | 23.10 | 49.71 |
| Expressions | 53.17 | 53.42 | 52.43 | 55.08 | 54.93 | 55.64 | 54.01 | 62.13 | 52.85 | 53.22 |
| Lambda calculus | 63.08 | 62.12 | 63.90 | 60.52 | 77.09 | 78.57 | 62.40 | 73.20 | 62.56 | 61.92 |
| Trees | 25.74 | 25.17 | 41.76 | 24.23 | 26.05 | 30.17 | 26.20 | 38.08 | 26.42 | 38.27 |
| Shared updates | 217.77 | 217.79 | 201.99 | 236.41 | 696.63 | 336.86 | 237.71 | 222.26 | 217.74 | 224.25 |

The column names correspond to the compiler flags. For example,
`--no-branch-reuse` keeps straight-line reuse, while `--no-reuse` disables
all constructor reuse. **RC** disables both borrowing and reuse
(`--no-borrow --no-reuse`) and leaves the other passes enabled.

- **Partition quicksort** took 18.17 ms with branch reuse and 47.22 ms
  without it. Either predicate outcome can reuse the input cons cell.
  Allocations fell from 3,183,561 to 250,003, and peak live managed
  memory fell from 13,999,944 to 7,000,000 bytes.
- **Shared updates** took 217.77 ms with arity specialization and 696.63 ms
  without it. Specialization removes two closure allocations per iteration.
- **Recursive Fibonacci** took 14.29 ms with direct calls and 29.29 ms
  without them. Its recursive calls allocate no managed objects.

## Reproduce the results

From the project root, enter the pinned development shell and run the
[Cabal benchmark](Main.hs) with Criterion.

```sh
nix develop
cabal bench native
```

The shell provides Criterion and the comparison compilers. Outside Nix,
run `hpack` after installing the [build tools](../README.md#usage), and
put `ocamlopt`, `lean`, `leanc` and `mlton` on PATH. Cabal resolves the
benchmark dependencies.

The suite has 180 cases across nine workloads. Each workload runs OCaml,
Lean, MLton and 17 Almost ML configurations. Four cases under
`alml/slab/all/` compare LTO settings. The existing whole-program group
runs without LTO and includes ten malloc and three slab configurations.
Its `slab/all` case supplies the baseline for the allocator comparison.
The LTO cases require Clang and a linker supporting both ThinLTO and full LTO.
Use Criterion's name prefixes or patterns to select cases.
Listing benchmarks does not compile the native programs.

```sh
cabal bench native --benchmark-options="--list"
cabal bench native --benchmark-options="quicksort/partition"
cabal bench native --benchmark-options="-m pattern /alml/slab/all/"
cabal bench native --benchmark-options="-m pattern /alml/whole-program/malloc/"
cabal bench native --benchmark-options="-m pattern /alml/whole-program/slab/"
```

The tables above use a short run with Criterion 1.6.5.0. The times
come from the CSV `Mean` column, converted from seconds to milliseconds.
The latest run measured all 45 slab/all cases, including the whole-program
baseline without LTO. Other timings are from earlier runs. The following
command reproduces the 45 cases. Use the default time limit for longer runs.

```sh
cabal bench native --benchmark-options="-L 0.1 --csv results.csv -m pattern /slab/all"
```

The runner discovers each `bench/*/*.sml` file and its matching `.ml`
and `.lean` files. Each selected workload uses OCaml's output as its
reference. MLton compiles a temporary copy of the same SML source with
a definition of `println` and 64-bit integers for generator arithmetic
and sums. The runner uses the compiler's C emission path and invokes
`$CC` (default `cc`) with `-std=c11 -O3` and the selected LTO flag. One
driver invocation compiles and links all inputs listed in `inputs.rsp`.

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
all 27 pairs of matching whole-program configurations.

LTO left the managed heap counters unchanged within each compilation mode.
In all nine slab/all comparisons, separate compilation added 19 allocations,
19 releases and 904 peak live bytes. These match the 18 exported Prelude
closures and the tuple that holds them. Retains, successful reuses and
missed reuses were identical in both modes.

The table reports whole-program results. The default row also covers
configurations without a separate row for that workload.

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
