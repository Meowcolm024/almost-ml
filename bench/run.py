"""Run from the project root after cabal build. Requires ocamlopt, lean, leanc, mlton and swiftc."""
import os
from pathlib import Path
import shutil
from statistics import median
import subprocess
import tempfile
from time import perf_counter_ns

PASSES = ("branch-reuse", "reuse", "borrow", "arity", "direct", "elide-rc", "inline", "simplify")
CONFIGS = {
    "all": [],
    **{f"no-{p}": [f"--no-{p}"] for p in PASSES},
    "rc": ["--no-borrow", "--no-reuse"],
}
ROUNDS = 7


def run(*cmd):
    return subprocess.run(cmd, check=True, text=True, capture_output=True, timeout=120)


def benchmark(source, tmp):
    name = source.stem
    print(source.with_suffix(""), flush=True)
    bins = {}
    instrumented = {}
    for config, flags in CONFIGS.items():
        bins[config] = tmp / config
        instrumented[config] = tmp / (config + "-stats")
        for exe, opts in [(bins[config], []), (instrumented[config], ["--stats"])]:
            subprocess.run(["cabal", "exec", "alml", "--", "compile",
                            source.with_suffix(".sml"), *flags, *opts, "-o", exe], check=True)
    bins["ocaml"] = tmp / "ocaml"
    ml = tmp / (name + ".ml")
    shutil.copyfile(source.with_suffix(".ml"), ml)
    subprocess.run(["ocamlopt", "-O3", ml, "-o", bins["ocaml"]], check=True)
    bins["lean"] = tmp / "lean"
    c = tmp / (name + ".c")
    subprocess.run(["lean", "-c", c, source.with_suffix(".lean")], check=True)
    subprocess.run(["leanc", "-O3", c, "-o", bins["lean"]], check=True)
    bins["mlton"] = tmp / "mlton"
    sml = tmp / source.name
    # Use the same SML source with the one Almost ML basis helper it needs.
    sml.write_text('fun println s = print (s ^ "\\n")\n' + source.read_text())
    subprocess.run(["mlton", "-default-type", "int64", "-output", bins["mlton"], sml], check=True)
    bins["swift"] = tmp / "swift"
    main = tmp / "main.swift"
    shutil.copyfile(source.with_suffix(".swift"), main)
    subprocess.run(["swiftc", "-O", "-whole-module-optimization", main,
                    Path("bench/List.swift"), "-o", bins["swift"]], check=True)
    expected = run(bins["ocaml"]).stdout
    print("  result", expected.strip())
    for config, exe in instrumented.items():
        report = run(exe)
        if report.stdout != expected:
            raise ValueError((name, config, report.stdout, expected))
        print(" ", config, report.stderr.strip())
    times = {k: [] for k in bins}
    order = list(bins)
    for i in range(ROUNDS + 1):
        order = order[1:] + order[:1]
        for k in order:
            start = perf_counter_ns()
            result = run(bins[k])
            elapsed = (perf_counter_ns() - start) / 1e6
            if result.stdout != expected:
                raise ValueError((name, k, result.stdout, expected))
            if i:
                times[k].append(elapsed)
    print("  median ms", " ".join(f"{k}={median(ts):.2f}" for k, ts in times.items()), flush=True)


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parent.parent)
    for program in sorted(Path("bench").glob("*/*.sml")):
        with tempfile.TemporaryDirectory() as directory:
            benchmark(program, Path(directory))
