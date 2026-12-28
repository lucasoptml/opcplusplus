"""Benchmark the reflected COLLADA model. Default input is the bundled animated, skinned banner."""
import argparse
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile
import time

from verify_xml import compare_xml


def run_asset(exe, asset, runs, cache=None, exported=None):
    # The typed harness does its own warm-up. Discard the first tree sample too.
    tree = not exported and not cache
    args = [str(exe), str(asset), str(runs + int(tree))]
    if cache:
        args.append(str(cache))
    if exported:
        args.append(str(exported))
    text = subprocess.check_output(args, text=True)
    print(asset.name, text, sep="\n", end="")
    rows = [dict(v.split("=", 1) for v in line.split())
            for line in text.splitlines() if line.startswith("run=")]
    if not cache:
        if not rows or rows[0].get("run") != ("1" if tree else "0") or rows[0].get("verified") != "yes":
            raise RuntimeError("unverified warm-up")
        rows = rows[1:]
    if exported:
        if asset == Path(__file__).resolve().with_name("HingedBanner.dae"):
            totals = next((line for line in text.splitlines() if line.startswith("geometries=")), "")
            expected = {"geometries": 2, "triangles": 4, "polygons": 1, "channels": 1,
                        "clips": 1, "skins": 1, "influences": 8, "nodes": 5, "cameras": 1}
            counts = dict(pair.split("=", 1) for pair in totals.split())
            if any(counts.get(key) != str(n) for key, n in expected.items()):
                raise RuntimeError("bundled scene lost coverage")
        print(f"independent XML comparison passed for {compare_xml(asset, exported)} elements")
    if len(rows) != runs or any(row.get("verified") != "yes" for row in rows):
        raise RuntimeError("missing verified samples")
    for key in rows[0]:
        if key.endswith("_bytes") and len({r[key] for r in rows}) != 1:
            raise RuntimeError(f"unstable {key}")
    print("median", " ".join(f"{key}={statistics.median(float(r[key]) for r in rows):.6f}"
                             for key in rows[0] if key.endswith("_ms")))


def build(args, here, work, tree):
    sdk = (args.package_sdk or here.parents[1] / "Distribution/opcpp").resolve()
    work.mkdir()
    if tree:
        print("Handwritten element-tree comparison")
        for name in ("main.cpp", "ElementTree.oh", "ElementTree.doh", "dae.hpp", "mapped_file.hpp",
                     "mapped_view.hpp", "mapped_writer.hpp", "mapped_checks.hpp"):
            shutil.copyfile(here / name, work / name)
        model = "ElementTree"
    else:
        print("Reflected ColladaFile1_4_1 with generic XML bindings")
        shutil.copyfile(here.parents[1] / "Oh/Collada.oh", work / "Collada.oh")
        shutil.copyfile(here / "Collada.doh", work / "Collada.doh")
        shutil.copyfile(here / "reflected.cpp", work / "main.cpp")
        if args.package_sdk:
            with (work / "Collada.doh").open("a", encoding="utf-8") as dialect:
                dialect.write('\nopinclude "features/package.doh"\n')
        if args.readonly:
            with (work / "Collada.doh").open("a", encoding="utf-8") as dialect:
                dialect.write('\nopinclude "features/readonly.doh"\n')
        model = "Collada"
    start = time.perf_counter()
    subprocess.run([str(args.opcpp.resolve()), "-d", str(sdk / "dialects"), "-doh", model + ".doh",
                    "-oh", model + ".oh", "-gd", "Generated", "-force", "-globmode"], cwd=work, check=True)
    print(f"opC++ generation {time.perf_counter() - start:.3f} s")
    headers = sdk / "headers"
    exe = work / ("archives.exe" if os.name == "nt" else "archives")
    sources = ["main.cpp", str(headers / "simdjson/simdjson.cpp")]
    if Path(args.cxx).stem.lower() in ("cl", "clang-cl"):
        flags = ["/nologo", "/EHsc", "/bigobj", "/std:c++20", "/O2", "/utf-8",
                 "/I.", "/IGenerated", f"/I{headers}", f"/Fe:{exe}"]
    else:
        flags = ["-std=c++20", "-O3", "-I.", "-IGenerated", f"-I{headers}", "-o", str(exe)]
    start = time.perf_counter()
    subprocess.run([args.cxx, *flags, *sources], cwd=work, check=True)
    print(f"C++ compile and link including simdjson {time.perf_counter() - start:.3f} s")
    return exe


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("assets", type=Path, nargs="*", default=[here / "HingedBanner.dae"])
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--compare", action="store_true", help="run reflected, handwritten and mapped benchmarks")
    parser.add_argument("--tree", action="store_true", help="use the handwritten element-tree comparison")
    parser.add_argument("--mapped", action="store_true", help="measure mapped and sequential file access")
    parser.add_argument("--save-cache", type=Path, help="keep a new .opdae and .opdae.direct pair for one asset")
    parser.add_argument("--readonly", action="store_true", help="also benchmark lazy typed file access")
    parser.add_argument("--package-sdk", type=Path, help="use a staged SDK and benchmark editable packages")
    parser.add_argument("--opcpp", type=Path, required=True)
    parser.add_argument("--cxx", default=os.getenv("CXX", "cl" if os.name == "nt" else "c++"))
    args = parser.parse_args()
    if not 1 <= args.runs <= 100:
        parser.error("--runs must be in [1, 100]")
    if (args.package_sdk or args.readonly) and (args.mapped or args.tree or args.save_cache):
        parser.error("--package-sdk and --readonly require the reflected model")
    if args.compare and (args.tree or args.mapped or args.save_cache):
        parser.error("--compare already includes the tree and mapped runs and uses temporary caches")
    if args.save_cache:
        if len(args.assets) != 1:
            parser.error("--save-cache takes exactly one input")
        if args.save_cache.exists() or Path(str(args.save_cache) + ".direct").exists():
            parser.error("choose a new output name")
    with tempfile.TemporaryDirectory(prefix="opcpp-dae-") as tmp:
        work = Path(tmp)
        mapped = args.mapped or args.save_cache
        typed = tree = None
        if args.compare or not (args.tree or mapped):
            typed = build(args, here, work / "reflected", False)
        if args.compare or args.tree or mapped:
            tree = build(args, here, work / "tree", True)
        for index, asset in enumerate(args.assets):
            asset = asset.resolve(strict=True)
            if typed:
                print("Reflected model")
                run_asset(typed, asset, args.runs, exported=work / f"roundtrip-{index}.dae")
            if tree and (args.compare or not mapped):
                print("Handwritten element tree")
                run_asset(tree, asset, args.runs)
            if args.compare or mapped:
                print("Mapped element tree")
                cache = args.save_cache.resolve() if args.save_cache else work / f"sample{index}.opdae"
                run_asset(tree, asset, args.runs, cache=cache)


if __name__ == "__main__":
    main()
