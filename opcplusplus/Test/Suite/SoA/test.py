"""Check both SoA loop builds and optionally compare paired hot-column timings."""
import argparse
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
DIALECTS = HERE.parents[2] / "Distribution/opcpp/dialects"


def build(work, generated, args, control):
    name = "control" if control else "restricted"
    folder = work / name
    folder.mkdir()
    msvc = Path(args.cxx).stem.lower() in ("cl", "clang-cl")
    if msvc:
        flags = ["/nologo", "/std:c++20", "/O2", "/EHsc", "/bigobj", "/utf-8",
                 "/fp:precise", f"/I{generated}"]
    else:
        flags = ["-std=c++20", "-O3", "-ffp-contract=off", "-pthread",
                 "-Wno-attributes", f"-I{generated}"]
    if control:
        flags.append(("/D" if msvc else "-D") + "OPCPP_SOA_DISABLE_RESTRICT")
    flags.extend(args.cxxflag)
    # Compile the kernel separately and use the same macro in every translation unit.
    sources = [HERE / "registration.cpp", HERE / "update.cpp"]
    subprocess.run([args.cxx, *flags, "/c" if msvc else "-c", *sources],
                   cwd=folder, check=True)
    objects = [p.with_suffix(".obj" if msvc else ".o").name for p in sources]
    for stem in (["test", "benchmark"] if args.benchmark else ["test"]):
        exe = folder / (stem + (".exe" if msvc else ""))
        output = [f"/Fe:{exe}"] if msvc else ["-o", exe]
        subprocess.run([args.cxx, *flags, HERE / (stem + ".cpp"), *objects, *output],
                       cwd=folder, check=True)
        if stem == "test":
            subprocess.run([exe], cwd=folder, check=True)
    return exe


def compare(programs):
    pairs = []
    for trial in range(22):
        pair = {}
        for name in (["control", "restricted"] if trial % 2 == 0 else ["restricted", "control"]):
            output = subprocess.check_output([programs[name]], text=True)
            pair[name] = {int(n): float(t) for n, t in (s.split() for s in output.splitlines())}
        if trial >= 2:
            pairs.append(pair)
    print("rows    control_ns   restrict_ns   median_ratio    Q1     Q3")
    for n in pairs[0]["control"]:
        a = [p["control"][n] for p in pairs]
        b = [p["restricted"][n] for p in pairs]
        ratios = [x/y for x, y in zip(a, b)]
        low, mid, high = statistics.quantiles(ratios, n=4, method="inclusive")
        print(f"{n:4} {statistics.median(a):13.3f} {statistics.median(b):13.3f}"
              f" {mid:14.3f} {low:6.3f} {high:6.3f}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--opcpp", type=Path, help="path to the opC++ compiler")
    source.add_argument("--generated", type=Path, help="reuse generated indexes from another host")
    parser.add_argument("--cxx", default="c++", help="C++ compiler, e.g. cl or g++")
    parser.add_argument("--cxxflag", action="append", default=[], help="extra compiler flag (repeatable)")
    parser.add_argument("--benchmark", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="opcpp-soa-") as tmp:
        work = Path(tmp)
        if args.opcpp:
            shutil.copyfile(HERE / "types.oh", work / "types.oh")
            subprocess.run([args.opcpp.resolve(), "-d", DIALECTS, "-doh", "opc++directdialect.doh",
                            "-oh", "types.oh", "-gd", "Gen", "-globmode", "-force"],
                           cwd=work, check=True)
            generated = work / "Gen"
        else:
            generated = args.generated.resolve()
        programs = {name: build(work, generated, args, name == "control")
                    for name in ("control", "restricted")}
        if args.benchmark:
            compare(programs)


if __name__ == "__main__":
    main()
