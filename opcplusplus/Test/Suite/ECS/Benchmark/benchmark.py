"""Build and compare ECS updates, system fusion or actor and graph workloads."""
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


def peer_dependencies(args, work, windows):
    entt = args.entt.resolve() / "single_include"
    flecs = args.flecs.resolve() / "distr"
    if windows:
        obj = work / "flecs.obj"
        subprocess.run([args.cc or args.cxx, "/nologo", "/O2", "/DNDEBUG", "/DFLECS_STATIC",
                        "/std:c11", "/c", flecs / "flecs.c", f"/Fo{obj}"], cwd=work, check=True)
        return [f"/I{entt}", f"/I{flecs}", "/DFLECS_STATIC", "/DNOMINMAX"], [obj, "ws2_32.lib", "dbghelp.lib"]
    obj = work / "flecs.o"
    subprocess.run([args.cc or "cc", "-std=gnu11", "-O3", "-DNDEBUG", "-DFLECS_STATIC",
                    "-c", flecs / "flecs.c", "-o", obj], cwd=work, check=True)
    return [f"-I{entt}", f"-I{flecs}", "-DFLECS_STATIC"], [obj, "-pthread", "-ldl"]


def build(args, work, control=False):
    sdk = args.sdk.resolve()
    graph = args.mode == "graph"
    if args.mode == "alias":
        source, inputs = HERE / "alias.cpp", HERE.parent / "types.oh"
    elif args.mode == "peers":
        source, inputs = HERE / "peers.cpp", HERE / "workloads.oh"
    elif graph:
        source, inputs = HERE / "graph.cpp", HERE / "graph.oh"
    else:
        source, inputs = HERE / "benchmark.cpp", HERE / "workloads.oh"
    schema = inputs.name
    shutil.copyfile(inputs, work / schema)
    subprocess.run([args.opcpp.resolve(), "-d", sdk / "dialects",
                    "-doh", "opc++directdialect.doh,features/ecs1.doh", "-oh", schema,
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
        if graph:
            flags.append("-pthread")
    if control:
        flags.append(("/D" if windows else "-D") + "OPCPP_ECS_DISABLE_RESTRICT")
    libraries = []
    if args.mode == "peers":
        includes, libraries = peer_dependencies(args, work, windows)
        flags.extend(includes)
    subprocess.run([args.cxx, *flags, *args.cxxflag, source, *libraries], cwd=work, check=True)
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


def summarize_peers(rows, trials):
    print("case        opC++    EnTT view   EnTT group    Flecs   (median ms/frame)")
    for case in ("move", "wide", "sparks", "mixed"):
        group = [r for r in rows if r["case"] == case]
        if sorted(int(r["trial"]) for r in group) != list(range(trials)):
            raise RuntimeError(f"Incomplete or duplicate trials for {case}")
        times = [statistics.median(float(r[k]) for r in group) / 1e6
                 for k in ("opcpp_ns", "view_ns", "group_ns", "flecs_ns")]
        print(f"{case:7}" + "".join(f"{time:11.4f}" for time in times))


def experiments(rows, graph):
    print("     median milliseconds per step")
    if graph:
        for case in dict.fromkeys(r["case"] for r in rows):
            group = [r for r in rows if r["case"] == case]
            timings = {}
            for path in dict.fromkeys(r["path"] for r in group):
                times = [float(r["step_ns"]) for r in group if r["path"] == path]
                timings[path] = statistics.median(times) / 1e6
            print(f"{case:10}", "  ".join(f"{k} {v:.4f}" for k, v in timings.items()))
    else:
        print("  KiB  case         chunks     split  composed    manual")
        for kib, case in dict.fromkeys((r["KiB"], r["case"]) for r in rows):
            group = [r for r in rows if (r["KiB"], r["case"]) == (kib, case)]
            times = [statistics.median(float(r[k]) for r in group) / 1e6
                     for k in ("chunks_ns", "split_ns", "composed_ns", "manual_ns") if group[0][k]]
            print(f"{kib:>5}  {case:9}" + "".join(f"{t:10.4f}" for t in times))


def alias_trials(binary, control, n, trials, frames):
    rows = []
    for trial in range(trials):
        # Alternate executable order separately from the order inside each run.
        order = [binary, control] if trial % 4 < 2 else [control, binary]
        samples = {}
        for exe in order:
            output = subprocess.check_output([exe, str(n), str(trial), str(frames)],
                                             cwd=exe.parent, text=True)
            samples[exe] = {r["case"]: r for r in csv.DictReader(output.splitlines())}
            if set(samples[exe]) != {"drift", "move", "frozen"}:
                raise RuntimeError("Incomplete alias benchmark output")
        for case, row in samples[binary].items():
            row["control_ns"] = samples[control][case]["disjoint_ns"]
            rows.append(row)
    print("  case      ordinary ns    control ns   disjoint ns    paired control/disjoint")
    for case in ("drift", "move", "frozen"):
        group = [r for r in rows if r["case"] == case]
        times = [statistics.median(float(r[k]) for r in group)
                 for k in ("ordinary_ns", "control_ns", "disjoint_ns")]
        ratios = [float(r["control_ns"]) / float(r["disjoint_ns"]) for r in group]
        q1, median, q3 = statistics.quantiles(ratios, method="inclusive")
        print(f"  {case:8}" + "".join(f"{t:14.2f}" for t in times)
              + f"    {median:.3f}x  [{q1:.3f}, {q3:.3f}]")
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--opcpp", required=True, type=Path, help="path to the opC++ executable")
    parser.add_argument("--sdk", type=Path, default=HERE.parents[3] / "Distribution/opcpp")
    parser.add_argument("--cxx", default="cl" if os.name == "nt" else "c++")
    parser.add_argument("--cxxflag", action="append", default=[])
    parser.add_argument("--sizes", nargs="+", type=int, default=[65536, 1048576])
    parser.add_argument("--mode", choices=["updates", "tune", "graph", "alias", "peers"], default="updates")
    parser.add_argument("--entt", type=Path, help="EnTT source tree for --mode peers")
    parser.add_argument("--flecs", type=Path, help="Flecs source tree for --mode peers")
    parser.add_argument("--cc", help="C compiler for flecs.c (default: cl on Windows, cc elsewhere)")
    parser.add_argument("--trials", type=int, help="multiple of four (graph uses multiples of twelve)")
    parser.add_argument("--frames", type=int, help="override the per-size timed frame count")
    parser.add_argument("--cpu", type=int, help="pin the benchmark runner and child to a logical CPU")
    parser.add_argument("--csv", type=Path, help="save all paired per-frame timings in nanoseconds")
    args = parser.parse_args()
    graph = args.mode == "graph"
    alias = args.mode == "alias"
    if args.mode == "peers":
        if not args.entt or not (args.entt / "single_include/entt/entt.hpp").is_file():
            parser.error("--mode peers requires --entt pointing to an EnTT checkout")
        if not args.flecs or not all((args.flecs / "distr" / name).is_file() for name in ("flecs.h", "flecs.c")):
            parser.error("--mode peers requires --flecs pointing to a Flecs checkout")
    if graph and args.cpu is not None:
        parser.error("Omit --cpu for the four-worker graph run")
    if args.trials is None:
        args.trials = 12 if graph else 8
    block = 12 if graph else 4
    if not block <= args.trials <= 1000 or args.trials % block:
        parser.error(f"Use a multiple of {block} trials between {block} and 1000")
    if any(not 5 <= n <= 16_000_000 for n in args.sizes):
        parser.error("Use at least five entities and at most 16 million")
    if args.frames is not None and not 1 <= args.frames <= 10000:
        parser.error("Choose 1 to 10000 timed frames")
    with tempfile.TemporaryDirectory(prefix="opcpp-ecs-bench-") as tmp:
        work = Path(tmp)
        binary = build(args, work)
        if alias:
            (work / "control").mkdir()
            control = build(args, work / "control", control=True)
        if args.cpu is not None:
            pin(args.cpu)
        rows = []
        for n in args.sizes:
            frames = args.frames or max(6, min(10000 if alias else 128, 4194304 // n))
            print(f"Checking {n:,} entities, {args.trials} trials, {frames} timed frames", flush=True)
            if alias:
                rows.extend(alias_trials(binary, control, n, args.trials, frames))
                continue
            command = [binary, str(n), str(args.trials), str(frames)]
            if args.mode == "tune":
                command.append("tune")
            output = subprocess.check_output(command, cwd=work, text=True)
            batch = list(csv.DictReader(output.splitlines()))
            expected = {"updates": 8 * args.trials, "tune": 16 * args.trials,
                        "graph": 14 * args.trials + 2, "peers": 4 * args.trials}
            if len(batch) != expected[args.mode]:
                raise RuntimeError("Incomplete benchmark output")
            if args.mode == "updates":
                summarize(batch)
            elif args.mode == "peers":
                summarize_peers(batch, args.trials)
            else:
                experiments(batch, graph)
            rows.extend(batch)
        if args.csv:
            with args.csv.open("w", newline="", encoding="utf-8") as out:
                writer = csv.DictWriter(out, fieldnames=rows[0].keys())
                writer.writeheader()
                writer.writerows(rows)


if __name__ == "__main__":
    main()
