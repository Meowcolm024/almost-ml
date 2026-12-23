# Native microbenchmarks

We size each workload so that the fastest Criterion mean across languages
and optimization settings is at least 10 ms on the test machine. This
limits the share of time spent starting a fresh process. All implementations
use the same inputs within a row.

## Cross-language comparison

Mean wall time in milliseconds on Apple Silicon, macOS arm64. Lower is
faster. **Bold** marks the lowest unrounded mean in each row. Both Almost ML
columns use all ML optimizations, slab allocation and Clang 21.1.8 `-O3`
without link-time optimization (LTO).
**Separate** is the default. It compiles Prelude and the client into
separate objects. **Whole** uses `--whole-program` to combine all sources,
including the runtime, into a single C translation unit. OCaml 5.5.2 uses
`ocamlopt -O3` and Lean 4.35.0 uses `leanc -O3`. MLton 20241230 uses
`-default-type int64`. Only Almost ML was retimed for the new runtime.

| Workload | ALML separate | ALML whole | OCaml | Lean 4 | MLton | Output |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 13.91 | **13.89** | 14.73 | 18.18 | 31.14 | 5702887 |
| Tail Fibonacci | 23.78 | 19.14 | 18.24 | 18.56 | **17.26** | 416450835 |
| Quicksort, partition | 17.24 | 16.98 | 35.84 | 28.15 | **15.31** | 167484844 |
| Quicksort, two filters | 42.14 | 35.35 | 46.15 | 47.00 | **20.76** | 167484844 |
| Lists | 14.65 | **12.43** | 50.66 | 44.95 | 19.84 | 500007500000 |
| Expressions | 27.25 | **22.63** | 54.09 | 23.05 | 35.87 | 335 |
| Lambda calculus | 35.47 | 31.26 | **12.73** | 40.65 | 17.31 | 102328462 |
| Trees | 13.90 | **13.01** | 38.69 | 17.67 | 23.04 | 137439215616 |
| Shared updates | 90.08 | 65.77 | 37.71 | 189.08 | **13.35** | 256000032000000 |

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
| Fibonacci 34 | **13.91** | 14.14 | 14.01 | 13.96 |
| Tail Fibonacci | 23.78 | 19.05 | **18.53** | 18.73 |
| Quicksort, partition | 17.24 | 17.30 | 15.94 | **15.89** |
| Quicksort, two filters | 42.14 | 40.70 | 40.24 | **34.77** |
| Lists | 14.65 | 13.18 | 11.46 | **11.09** |
| Expressions | 27.25 | 22.00 | **21.91** | 23.24 |
| Lambda calculus | 35.47 | **29.73** | 29.73 | 30.52 |
| Trees | 13.90 | 13.31 | **12.69** | 12.73 |
| Shared updates | 90.08 | 69.59 | 66.15 | **52.98** |

Across the nine workloads, the median reduction in runtime relative to
the default was 10.0% for ThinLTO and 16.2% for full LTO. These are medians
of per-workload percentage changes. Small differences between modes
can be noise in this short run.

## Inlining allocator helpers without LTO

Moving `alml_alloc`, `alml_recycle` and `alml_free_heap` into private
headers made little difference overall. Median slab runtime fell 0.5%.
The whole-program control, where Clang already saw the allocator bodies,
varied by a similar amount. The results do not establish a general speedup.

The first two columns show mean milliseconds for separately compiled slab
builds. **Before** links a separate allocator object. **After** includes
the allocator in `lib.c` as `static inline` functions. Changes are relative
to each configuration's own baseline. Negative values are faster.
**Malloc** uses separate compilation with `--no-slab`. **Whole** uses slabs
with `--whole-program`.

| Workload | Slab before | Slab after | Slab change | Malloc change | Whole change |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 13.67 | 13.69 | +0.2% | +1.0% | -1.4% |
| Tail Fibonacci | 23.96 | 23.97 | 0.0% | -1.0% | -0.9% |
| Quicksort, partition | 26.10 | 25.86 | -0.9% | -2.4% | -1.3% |
| Quicksort, two filters | 59.79 | 59.23 | -0.9% | +0.6% | +0.3% |
| Lists | 22.05 | 21.96 | -0.4% | -1.9% | -1.5% |
| Expressions | 33.60 | 33.37 | -0.7% | -2.9% | -1.0% |
| Lambda calculus | 44.06 | 43.82 | -0.5% | +0.4% | -0.1% |
| Trees | 18.46 | 18.86 | +2.1% | -2.1% | -0.3% |
| Shared updates | 121.30 | 118.17 | -2.6% | 0.0% | -0.7% |
| Median change | | | -0.5% | -1.0% | -0.9% |

In the arm64 assembly for separately compiled `lib.c`, calls to all three
allocator helpers disappeared.
Clang also stopped inlining the larger internal `allocate` helper into
`alml_make`. The generated ML code still calls the runtime across a
translation unit boundary. Whole-program builds already inlined the
allocator calls but previously emitted external definitions as well.

These paired measurements use Hyperfine 2.0.0 from `nix develop` and
Clang 21.1.8 on Apple Silicon. For each version, generate a fresh C directory
with `emit-c -o DIR`, then run `cc -std=c11 -O3 -fno-lto @inputs.rsp -o run`
in that directory. Check that outputs match. Run each pair in both orders
and average the 30 measured runs per binary.

```sh
hyperfine -N -w 3 -r 15 ./before/run ./after/run
hyperfine -N -w 3 -r 15 ./after/run ./before/run
```

## Inlining reference counting and constructors

Across nine workloads, median elapsed time fell **6.0%** with inline
reference counting alone, **16.7%** with inline `alml_make` alone and
**24.3%** with both enabled. Full LTO still saved more time, especially
for shared updates. Neither change had much effect on Fibonacci.

Times are mean milliseconds for separate compilation with slabs and
Clang 21.1.8 at `-O3` on arm64 macOS. **Before** and **Full LTO** use the
runtime with private allocator headers, before moving RC and constructor
code into `runtime.h`. Only the last column uses LTO. **Change** compares
both optimizations with the no-LTO baseline.

| Workload | Before | RC only | Make only | Both | Change | Full LTO |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 13.87 | 13.90 | 13.81 | 13.83 | -0.3% | 13.70 |
| Tail Fibonacci | 24.23 | 24.39 | 24.13 | 24.00 | -0.9% | 18.98 |
| Quicksort, partition | 26.52 | 24.17 | 19.53 | 17.60 | -33.6% | 16.58 |
| Quicksort, two filters | 59.75 | 49.51 | 51.10 | 42.00 | -29.7% | 36.49 |
| Lists | 22.27 | 19.44 | 16.07 | 14.65 | -34.2% | 11.63 |
| Expressions | 34.31 | 34.23 | 28.57 | 27.07 | -21.1% | 21.66 |
| Lambda calculus | 44.39 | 41.71 | 37.75 | 35.34 | -20.4% | 29.55 |
| Trees | 19.50 | 18.79 | 14.91 | 14.62 | -25.0% | 13.49 |
| Shared updates | 118.86 | 109.04 | 90.10 | 89.93 | -24.3% | 63.89 |

Hyperfine 2.0.0 ran each binary 12 times after two warmups, then repeated
the measurements in reverse order (`-N -w 2 -r 12`). To isolate the changes
when compiling emitted C, use `-DALML_NO_INLINE_MAKE` for RC only or
`-DALML_NO_INLINE_RC` for constructors only. Both are enabled by default.
All nine outputs and all `--stats` counters matched the baseline.

In the lambda benchmark's `program.c`, Clang eliminated all 20 calls to
`alml_make` and all 23 calls to `alml_retain`. Eight of the 28 release calls
remained as calls to a local helper. Mean executed instructions fell from
962 million to 753 million, compared with 591 million for full LTO.

## Almost ML by allocator

This table uses `--whole-program` without LTO. Each pair compares the
[slab runtime](../runtime/allocator.h)
with the [malloc runtime](../runtime/allocator-no-slab.h) on the same input
and compiler settings. Times are mean milliseconds. **All** enables all
passes. **No reuse** disables constructor reuse, and **No borrow** disables
borrow inference. Small differences can be noise.

| Workload | All malloc | All slab | No reuse malloc | No reuse slab | No borrow malloc | No borrow slab |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 14.67 | 13.89 | 14.31 | 13.91 | 13.91 | 14.02 |
| Tail Fibonacci | 18.92 | 19.14 | 19.03 | 19.03 | 18.71 | 19.49 |
| Quicksort, partition | 18.27 | 16.98 | 48.29 | 23.66 | 18.59 | 16.58 |
| Quicksort, two filters | 68.98 | 35.35 | 69.90 | 37.23 | 70.20 | 37.08 |
| Lists | 22.96 | 12.43 | 48.53 | 16.64 | 21.51 | 11.36 |
| Expressions | 51.21 | 22.63 | 52.21 | 21.77 | 51.88 | 21.75 |
| Lambda calculus | 61.75 | 31.26 | 64.20 | 29.40 | 58.87 | 30.03 |
| Trees | 25.07 | 13.01 | 41.00 | 17.35 | 25.00 | 12.59 |
| Shared updates | 212.22 | 65.77 | 199.71 | 47.58 | 233.44 | 84.56 |

Partition quicksort took 16.98 ms with constructor reuse and
23.66 ms without it on slabs. With malloc the corresponding means
were 18.27 and 48.29 ms.

The list sum uses [borrowed projections and local self-tail jumps](../docs/DESIGN.md#ownership-and-the-c-abi).
With all passes enabled the list workload recorded 1,999,998 retains.
Disabling borrowing raised the count to 2,999,997.
The reverse maps reused 2,000,000 cells in both cases.

## Effect of Almost ML optimizations with malloc

Every column uses `--whole-program --no-slab`. Compare each disabled pass with **All**
in the same row. Times are mean milliseconds.

| Workload | All | No branch reuse | No reuse | No borrow | No arity | No direct | No elide RC | No inline | No simplify | RC |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fibonacci 34 | 14.67 | 13.96 | 14.31 | 13.91 | 13.86 | 28.61 | 16.63 | 13.90 | 13.98 | 13.89 |
| Tail Fibonacci | 18.92 | 18.84 | 19.03 | 18.71 | 19.23 | 18.37 | 18.39 | 19.05 | 18.65 | 18.97 |
| Quicksort, partition | 18.27 | 47.27 | 48.29 | 18.59 | 27.55 | 27.22 | 20.17 | 19.89 | 19.41 | 57.31 |
| Quicksort, two filters | 68.98 | 70.92 | 69.90 | 70.20 | 69.79 | 84.26 | 68.70 | 70.38 | 68.92 | 70.70 |
| Lists | 22.96 | 22.29 | 48.53 | 21.51 | 28.00 | 31.44 | 22.43 | 22.71 | 22.53 | 45.51 |
| Expressions | 51.21 | 52.34 | 52.21 | 51.88 | 50.62 | 54.42 | 51.99 | 59.68 | 51.60 | 52.27 |
| Lambda calculus | 61.75 | 62.57 | 64.20 | 58.87 | 75.62 | 76.64 | 62.62 | 73.84 | 61.85 | 62.04 |
| Trees | 25.07 | 25.24 | 41.00 | 25.00 | 25.09 | 28.19 | 24.96 | 34.88 | 24.48 | 36.79 |
| Shared updates | 212.22 | 213.19 | 199.71 | 233.44 | 672.96 | 329.00 | 232.52 | 220.34 | 213.97 | 227.62 |

The column names correspond to the compiler flags. For example,
`--no-branch-reuse` keeps straight-line reuse, while `--no-reuse` disables
all constructor reuse. **RC** disables both borrowing and reuse
(`--no-borrow --no-reuse`) and leaves the other passes enabled.

- **Partition quicksort** took 18.27 ms with branch reuse and 47.27 ms
  without it. Either predicate outcome can reuse the input cons cell.
  Allocations fell from 3,183,561 to 250,003, and peak live managed
  memory fell from 13,999,944 to 7,000,000 bytes.
- **Shared updates** took 212.22 ms with arity specialization and 672.96 ms
  without it. Specialization removes two closure allocations per iteration.
- **Recursive Fibonacci** took 14.67 ms with direct calls and 28.61 ms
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

All 153 Almost ML timings use the runtime with inline allocator helpers,
reference counting and constructor initialization. The OCaml, Lean and
MLton timings come from earlier runs. The two Hyperfine experiments above
retain their original baselines.

The tables use the Criterion 1.6.5.0 CSV `Mean` column in milliseconds.
To reproduce the short Almost ML run, use the command below. Omit `-L 0.1`
for longer measurements.

```sh
cabal bench native --benchmark-options="-L 0.1 --csv results.csv -m pattern /alml/"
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
