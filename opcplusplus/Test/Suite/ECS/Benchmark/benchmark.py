"""Generate, build and compare the four ECS update paths on identical inputs."""
import argparse
import csv
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
PATHS = ("objects", "flat", "chunks", "generated")


def pin(cpu):
    if os.name == "nt":
        import ctypes
        from ctypes import wintypes
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.GetCurrentProcess.restype = wintypes.HANDLE
        kernel.SetProcessAffinityMask.argtypes = (wintypes.HANDLE, ctypes.c_size_t)
        if not 0 <= cpu < 8 * ctypes.sizeof(ctypes.c_size_t):
            raise ValueError("Invalid CPU index")
        if not kernel.SetProcessAffinityMask(kernel.GetCurrentProcess(), 1 << cpu):
            raise ctypes.WinError(ctypes.get_last_error())
    elif hasattr(os, "sched_setaffinity"):
        os.sched_setaffinity(0, {cpu})
    else:
        raise RuntimeError("CPU affinity is unavailable here. Omit --cpu.")


def build(args, work):
    sdk = args.sdk.resolve()
    shutil.copyfile(HERE / "workloads.oh", work / "workloads.oh")
    subprocess.run([args.opcpp.resolve(), "-d", sdk / "dialects",
                    "-doh", "opc++directdialect.doh,features/ecs.doh", "-oh", "workloads.oh",
                    "-gd", "Gen", "-globmode", "-force"], cwd=work, check=True)
    windows = Path(args.cxx).stem.lower() in ("cl", "clang-cl")
    binary = work / ("bench.exe" if windows else "bench")
    if windows:
        flags = ["/std:c++20", "/utf-8", "/EHsc", "/bigobj", "/O2", "/DNDEBUG",
                 "/fp:precise", "/IGen", f"/I{sdk / 'headers'}", f"/Fe:{binary}"]
        if Path(args.cxx).stem.lower() == "clang-cl":
            flags += ["/clang:-ffp-contract=off"]
    else:
        flags = ["-std=c++20", "-O3", "-DNDEBUG", "-ffp-contract=off", "-Wno-attributes",
                 "-Wno-invalid-offsetof", "-IGen", f"-I{sdk / 'headers'}", "-o", binary]
    subprocess.run([args.cxx, *flags, *args.cxxflag, HERE / "benchmark.cpp"], cwd=work, check=True)
    return binary


def summarize(rows):
    print("   entities  scenario    objects     flat   chunks      ECS   ECS/chunks   paired IQR")
    print("                           median milliseconds per frame       (lower is faster)")
    for key in dict.fromkeys((r["entities"], r["case"]) for r in rows):
        group = [r for r in rows if (r["entities"], r["case"]) == key]
        times = [statistics.median(float(r[p + "_ns"]) for r in group) / 1e6 for p in PATHS]
        ratios = [float(r["generated_ns"]) / float(r["chunks_ns"]) for r in group]
        low, _, high = statistics.quantiles(ratios, method="inclusive")
        print(f"{int(key[0]):11,d}  {key[1]:9} " + "".join(f"{t:9.4f}" for t in times)
              + f"    {statistics.median(ratios):6.3f}x   {low:.3f}-{high:.3f}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--opcpp", required=True, type=Path, help="path to the opC++ executable")
    parser.add_argument("--sdk", type=Path, default=HERE.parents[3] / "Distribution/opcpp")
    parser.add_argument("--cxx", default="cl" if os.name == "nt" else "c++")
    parser.add_argument("--cxxflag", action="append", default=[])
    parser.add_argument("--sizes", nargs="+", type=int, default=[65536, 1048576])
    parser.add_argument("--trials", type=int, default=8, help="positive multiple of four")
    parser.add_argument("--frames", type=int, help="override the per-size timed frame count")
    parser.add_argument("--cpu", type=int, help="pin the benchmark runner and child to a logical CPU")
    parser.add_argument("--csv", type=Path, help="save all paired per-frame timings in nanoseconds")
    args = parser.parse_args()
    if not 4 <= args.trials <= 1000 or args.trials % 4:
        parser.error("Use a multiple of four trials between 4 and 1000")
    if any(not 5 <= n <= 16_000_000 for n in args.sizes):
        parser.error("Use at least five entities and at most 16 million")
    if args.frames is not None and not 1 <= args.frames <= 10000:
        parser.error("Choose 1 to 10000 timed frames")
    with tempfile.TemporaryDirectory(prefix="opcpp-ecs-bench-") as tmp:
        work = Path(tmp)
        binary = build(args, work)
        if args.cpu is not None:
            pin(args.cpu)
        rows = []
        for n in args.sizes:
            frames = args.frames or max(6, min(128, 4194304 // n))
            print(f"Checking {n:,} entities, {args.trials} trials, {frames} timed frames", flush=True)
            output = subprocess.check_output([binary, str(n), str(args.trials), str(frames)],
                                             cwd=work, text=True)
            batch = list(csv.DictReader(output.splitlines()))
            if len(batch) != 8 * args.trials:
                raise RuntimeError("Incomplete benchmark output")
            summarize(batch)
            rows.extend(batch)
        if args.csv:
            with args.csv.open("w", newline="", encoding="utf-8") as out:
                writer = csv.DictWriter(out, fieldnames=rows[0].keys())
                writer.writeheader()
                writer.writerows(rows)


if __name__ == "__main__":
    main()
