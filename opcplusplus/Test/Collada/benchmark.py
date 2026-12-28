"""Build the Direct archive benchmark in a temporary directory and check every round trip."""
import argparse
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile


def run_asset(exe, asset, runs):
    text = subprocess.check_output([str(exe), str(asset), str(runs)], text=True)
    print(asset.name, text, sep="\n", end="")
    rows = [dict(v.split("=", 1) for v in line.split())
            for line in text.splitlines() if line.startswith("run=")]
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
    parser.add_argument("--opcpp", type=Path, required=True)
    parser.add_argument("--cxx", default=os.getenv("CXX", "cl" if os.name == "nt" else "c++"))
    args = parser.parse_args()
    if not 1 <= args.runs <= 100:
        parser.error("--runs must be in [1, 100]")
    with tempfile.TemporaryDirectory(prefix="opcpp-dae-") as tmp:
        work = Path(tmp)
        for name in ("main.cpp", "Collada.oh", "Collada.doh", "dae.hpp"):
            shutil.copyfile(here / name, work / name)
        subprocess.run([str(args.opcpp.resolve()), "-d", str(dist / "opcpp/dialects"), "-doh", "Collada.doh",
                        "-oh", "Collada.oh", "-gd", "Generated", "-force", "-globmode"], cwd=work, check=True)
        headers = dist / "opcpp/headers"
        exe = work / ("archives.exe" if os.name == "nt" else "archives")
        sources = ["main.cpp", str(headers / "simdjson/simdjson.cpp")]
        if Path(args.cxx).stem.lower() in ("cl", "clang-cl"):
            flags = ["/nologo", "/EHsc", "/bigobj", "/std:c++20", "/O2", "/utf-8",
                     "/I.", "/IGenerated", f"/I{headers}", f"/Fe:{exe}"]
        else:
            flags = ["-std=c++20", "-O3", "-I.", "-IGenerated", f"-I{headers}", "-o", str(exe)]
        subprocess.run([args.cxx, *flags, *sources], cwd=work, check=True)
        for asset in args.assets:
            run_asset(exe, asset.resolve(strict=True), args.runs)


if __name__ == "__main__":
    main()
