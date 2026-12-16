# Native microbenchmarks

Run `python3 bench/run.py` from the project root after `cabal build`.
The script needs `ocamlopt`, `lean`, and `leanc` on PATH. With the measured
Elan toolchain installed, use
`ELAN_TOOLCHAIN=leanprover/lean4:v4.32.1 python3 bench/run.py`.

Each workload has matching SML, OCaml, and Lean sources. The runner checks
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
enables both. All three keep the same functional optimizations.

| Workload | RC | Borrow | Reuse | OCaml | Lean 4 | Output |
|---|---:|---:|---:|---:|---:|---:|
| Fibonacci 32 | 12.85 | 14.03 | 13.74 | 8.15 | 8.61 | 2178309 |
| Lists | 24.70 | 29.33 | 15.20 | 13.51 | 14.73 | 31251875000 |
| Trees | 16.59 | 18.22 | 12.24 | 10.14 | 6.87 | 8590000128 |
| Shared updates | 35.06 | 33.74 | 35.61 | 3.81 | 9.96 | 250001000000 |

### Almost ML managed heap

Allocations equaled frees in every run. Peak bytes count live managed
objects including headers. A cons cell and its pair payload each count as
one allocation or reuse.

| Workload | Mode | Allocations | Retains | Releases | Reused | Missed | Peak bytes |
|---|---|---:|---:|---:|---:|---:|---:|
| Fibonacci | All | 3 | 0 | 3 | 0 | 0 | 139 |
| Lists | RC | 1,500,007 | 1,999,997 | 3,500,004 | 0 | 0 | 26,000,048 |
| Lists | Borrow | 1,500,007 | 1,999,997 | 3,500,004 | 0 | 0 | 52,000,048 |
| Lists | Reuse | 500,007 | 1,999,997 | 2,500,004 | 1,000,000 | 0 | 26,000,048 |
| Trees | RC | 786,431 | 786,426 | 1,572,857 | 0 | 0 | 19,922,840 |
| Trees | Borrow | 786,431 | 786,426 | 1,572,857 | 0 | 0 | 39,845,680 |
| Trees | Reuse | 393,217 | 786,426 | 1,179,643 | 393,214 | 0 | 19,922,840 |
| Shared | RC | 2,020,003 | 3,000,000 | 5,020,003 | 0 | 0 | 1,040,144 |
| Shared | Borrow | 2,020,003 | 2,000,000 | 4,020,003 | 0 | 0 | 1,040,256 |
| Shared | Reuse | 2,020,003 | 2,500,000 | 4,520,003 | 0 | 1,000,000 | 1,040,144 |

The list program builds 250,000 elements, runs two higher-order reverse
maps with partially applied additions, and sums the result. Reuse removed
two thirds of allocations. The tree program builds a full binary tree of
depth 17, increments every leaf, and sums the result. Reuse nearly halved
allocations. Borrowing alone kept the inputs alive longer in both cases.

The persistent workload updates the head of a 10,000-element list 500,000
times, sharing the tail and using a partial application to combine old and
new heads. The old head is still needed when the update occurs. All reuse
attempts missed, and the closure-heavy loop was the largest performance gap.
