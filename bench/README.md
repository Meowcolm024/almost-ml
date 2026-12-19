# Native microbenchmarks

Run `python3 bench/run.py` from the project root after `cabal build`.
The script needs `ocamlopt`, `lean`, and `leanc` on PATH. With the measured
Elan toolchain installed, use
`ELAN_TOOLCHAIN=leanprover/lean4:v4.32.1 python3 bench/run.py`.

The runner discovers each `bench/*/*.sml` file and its matching OCaml and
Lean sources in the same folder. The runner checks
every executable's stdout against OCaml, warms each executable once and
rotates the launch order across seven measured runs. Times include process
startup and printing one number. Compilation and separately instrumented
runs are excluded. Small differences can be noise. Different representations
and optimizers make these whole-program comparisons, not isolated measures
of memory management.

## Results

Apple Silicon, macOS arm64, Clang 21.1.8 with -O2, OCaml 5.5.2 with
ocamlopt -O3, Lean 4.32.1 with leanc -O3. Median wall time in milliseconds.
RC disables borrowing and reuse. Borrow enables inference only. Reuse
enables both and is the default. No arity adds `--no-arity` to the default
settings. All four enable direct C calls and immediate RC elimination.
To isolate those optimizations on a single workload, compile with
`--no-direct`, `--no-elide-rc` or both.

| Workload | RC | Borrow | Reuse | No arity | OCaml | Lean 4 | Output |
|---|---:|---:|---:|---:|---:|---:|---:|
| Fibonacci 32 | 6.75 | 6.78 | 6.71 | 6.80 | 7.43 | 8.17 | 2178309 |
| Tail Fibonacci | 19.68 | 20.90 | 20.59 | 20.75 | 19.45 | 17.50 | 416450835 |
| Quicksort, partition | 20.77 | 20.21 | 18.70 | 23.03 | 13.44 | 11.21 | 729674936 |
| Quicksort, two filters | 28.45 | 30.54 | 29.30 | 29.69 | 16.57 | 18.07 | 729674936 |
| Lists | 12.86 | 14.95 | 7.67 | 9.40 | 13.53 | 15.00 | 31251875000 |
| Trees | 11.50 | 12.28 | 7.77 | 7.74 | 9.77 | 6.96 | 8590000128 |
| Shared updates | 9.22 | 8.74 | 8.84 | 24.31 | 4.08 | 10.14 | 250001000000 |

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

### Almost ML managed heap

Allocations equaled frees in every run. Peak bytes count live managed
objects including headers. Each cons or binary fork occupies one object.

| Workload | Mode | Allocations | Retains | Releases | Reused | Missed | Peak bytes |
|---|---|---:|---:|---:|---:|---:|---:|
| Fibonacci | All | 3 | 0 | 3 | 0 | 0 | 139 |
| Tail Fibonacci | All | 3 | 0 | 3 | 0 | 0 | 143 |
| Partition | RC | 1,086,211 | 1,036,206 | 2,122,417 | 0 | 0 | 2,800,000 |
| Partition | Borrow | 1,086,211 | 1,036,206 | 2,122,417 | 0 | 0 | 13,294,008 |
| Partition | Reuse | 1,036,211 | 1,036,206 | 2,072,417 | 50,000 | 0 | 13,295,520 |
| Partition | No arity | 1,086,211 | 1,972,414 | 3,058,625 | 50,000 | 0 | 13,295,520 |
| Two filters | RC | 1,136,211 | 3,794,831 | 4,931,042 | 0 | 0 | 4,284,720 |
| Two filters | Borrow | 1,136,211 | 3,754,295 | 4,890,506 | 0 | 0 | 13,294,008 |
| Two filters | Reuse or no arity | 1,086,211 | 3,754,295 | 4,840,506 | 50,000 | 0 | 5,599,992 |
| Lists | RC | 750,003 | 749,997 | 1,500,000 | 0 | 0 | 14,000,000 |
| Lists | Borrow | 750,003 | 749,997 | 1,500,000 | 0 | 0 | 28,000,000 |
| Lists | Reuse | 250,003 | 749,997 | 1,000,000 | 500,000 | 0 | 14,000,000 |
| Lists | No arity | 250,007 | 1,249,997 | 1,500,004 | 500,000 | 0 | 14,000,048 |
| Trees | RC | 524,289 | 524,284 | 1,048,573 | 0 | 0 | 13,631,432 |
| Trees | Borrow | 524,289 | 524,284 | 1,048,573 | 0 | 0 | 27,262,864 |
| Trees | Reuse or no arity | 262,146 | 524,284 | 786,430 | 262,143 | 0 | 13,631,432 |
| Shared | RC | 510,003 | 1,500,000 | 2,010,003 | 0 | 0 | 560,056 |
| Shared | Borrow | 510,003 | 500,000 | 1,010,003 | 0 | 0 | 560,112 |
| Shared | Reuse | 510,003 | 1,000,000 | 1,510,003 | 0 | 500,000 | 560,056 |
| Shared | No arity | 1,510,003 | 1,000,000 | 2,510,003 | 0 | 500,000 | 560,096 |

The list program builds 250,000 elements, runs two higher-order reverse
maps with partially applied additions, and sums the result. Passing the
captured addend directly removed 500,000 retains. The depth-17 tree program
builds, increments and sums a full binary tree. Storing both children
directly reduced default allocations from 393,217 in the previous version
to 262,146. Disabling arity specialization had no effect on tree allocations.

The persistent workload updates the head of a 10,000-element list 500,000
times, sharing the tail and using a partial application to combine old and
new heads. The old head remains live during each update, so every reuse
attempt misses. Arity analysis eliminated two closure allocations per
iteration, cutting median time from 24.31 to 8.84 ms in this run.
