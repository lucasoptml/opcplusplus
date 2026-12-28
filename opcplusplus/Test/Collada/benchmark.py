"""Benchmark the reflected XML model, with the old element tree available via --tree."""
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
    args = [str(exe), str(asset), str(runs)]
    if cache:
        args.append(str(cache))
    if exported:
        args.append(str(exported))
    text = subprocess.check_output(args, text=True)
    print(asset.name, text, sep="\n", end="")
    rows = [dict(v.split("=", 1) for v in line.split())
            for line in text.splitlines() if line.startswith("run=")]
    if exported:
        if not rows or rows[0].get("run") != "0" or rows[0].get("verified") != "yes":
            raise RuntimeError("unverified warm-up")
        rows = rows[1:]
        print(f"independent XML comparison passed for {compare_xml(asset, exported)} elements")
    if len(rows) != runs or any(row.get("verified") != "yes" for row in rows):
        raise RuntimeError("missing verified samples")
    for key in rows[0]:
        if key.endswith("_bytes") and len({r[key] for r in rows}) != 1:
            raise RuntimeError(f"unstable {key}")
    print("median", " ".join(f"{key}={statistics.median(float(r[key]) for r in rows):.4f}"
                             for key in rows[0] if key.endswith("_ms")))


def main():
    here = Path(__file__).resolve().parent
    dist = here.parents[1] / "Distribution"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("assets", type=Path, nargs="+")
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--tree", action="store_true", help="use the handwritten element-tree comparison")
    parser.add_argument("--mapped", action="store_true", help="measure mapped and sequential file access")
    parser.add_argument("--save-cache", type=Path, help="keep a new .opdae and .opdae.direct pair for one asset")
    parser.add_argument("--opcpp", type=Path, required=True)
    parser.add_argument("--cxx", default=os.getenv("CXX", "cl" if os.name == "nt" else "c++"))
    args = parser.parse_args()
    if not 1 <= args.runs <= 100:
        parser.error("--runs must be in [1, 100]")
    if args.save_cache:
        if len(args.assets) != 1:
            parser.error("--save-cache takes exactly one input")
        if args.save_cache.exists() or Path(str(args.save_cache) + ".direct").exists():
            parser.error("choose a new output name")
    with tempfile.TemporaryDirectory(prefix="opcpp-dae-") as tmp:
        work = Path(tmp)
        tree = bool(args.tree or args.mapped or args.save_cache)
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
            model = "Collada"
        start = time.perf_counter()
        subprocess.run([str(args.opcpp.resolve()), "-d", str(dist / "opcpp/dialects"), "-doh", model + ".doh",
                        "-oh", model + ".oh", "-gd", "Generated", "-force", "-globmode"], cwd=work, check=True)
        print(f"opC++ generation {time.perf_counter() - start:.3f} s")
        headers = dist / "opcpp/headers"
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
        for index, asset in enumerate(args.assets):
            cache = work / f"sample{index}.opdae" if args.mapped else None
            if args.save_cache:
                cache = args.save_cache.resolve()
            exported = None if tree else work / f"roundtrip-{index}.dae"
            run_asset(exe, asset.resolve(strict=True), args.runs, cache, exported)


if __name__ == "__main__":
    main()
