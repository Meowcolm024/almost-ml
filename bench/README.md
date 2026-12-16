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
enables both and is the default. No arity adds `--no-arity` to the default
settings. All four use the flat constructor layout.

| Workload | RC | Borrow | Reuse | No arity | OCaml | Lean 4 | Output |
|---|---:|---:|---:|---:|---:|---:|---:|
| Fibonacci 32 | 12.91 | 14.02 | 13.98 | 13.88 | 7.55 | 8.53 | 2178309 |
| Lists | 15.01 | 14.84 | 8.58 | 9.09 | 12.70 | 14.16 | 31251875000 |
| Trees | 11.19 | 12.18 | 8.65 | 8.75 | 9.69 | 6.66 | 8590000128 |
| Shared updates | 11.98 | 12.34 | 13.40 | 28.26 | 3.87 | 10.07 | 250001000000 |

### Almost ML managed heap

Allocations equaled frees in every run. Peak bytes count live managed
objects including headers. Each cons or binary fork occupies one object.

| Workload | Mode | Allocations | Retains | Releases | Reused | Missed | Peak bytes |
|---|---|---:|---:|---:|---:|---:|---:|
| Fibonacci | All | 3 | 0 | 3 | 0 | 0 | 139 |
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
iteration, cutting median time from 28.26 to 13.40 ms in this run.
