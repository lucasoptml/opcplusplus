"""Compare generated field dispatch against the stock visitors on one complete DAE."""
import argparse
import json
import os
from pathlib import Path
import shutil
import statistics
import struct
import subprocess
import tempfile
import time


def text_size(path):
    # PE virtual section size excludes file-alignment padding.
    with path.open("rb") as file:
        if file.read(2) == b"MZ":
            file.seek(60)
            file.seek(struct.unpack("<I", file.read(4))[0] + 4)
            _, count, _, _, _, opt, _ = struct.unpack("<HHIIIHH", file.read(20))
            file.seek(opt, 1)
            for _ in range(count):
                section = file.read(40)
                if section[:8].rstrip(b"\0") == b".text":
                    return struct.unpack_from("<I", section, 8)[0]
    if shutil.which("size"):
        report = subprocess.run(["size", "-A", str(path)], capture_output=True, text=True)
        for line in report.stdout.splitlines():
            parts = line.split()
            if len(parts) >= 2 and parts[0] in (".text", "__text"):
                return int(parts[1])
    return None


def sample(exe, asset):
    log = subprocess.check_output([str(exe), str(asset), "1"], text=True)
    row = next(line for line in log.splitlines() if line.startswith("run="))
    if not row.endswith("verified=yes"):
        raise RuntimeError(log)
    return {key: float(value) for key, value in (p.split("=", 1) for p in log.split())
            if key != "verified"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("asset", type=Path)
    parser.add_argument("--opcpp", type=Path, required=True)
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--cxx", default=os.getenv("CXX", "cl" if os.name == "nt" else "c++"))
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    if not 1 <= args.runs <= 100:
        parser.error("runs must be 1 through 100")
    if args.report and args.report.exists():
        parser.error("choose a new report path")
    here = Path(__file__).resolve().parent
    asset = args.asset.resolve(strict=True)
    dist = here.parents[1] / "Distribution/opcpp"
    headers = dist / "headers"
    msvc = Path(args.cxx).stem.lower() in ("cl", "clang-cl")
    common = (["/nologo", "/EHsc", "/bigobj", "/std:c++20", "/O2", "/utf-8", "/I.", "/IGenerated", f"/I{headers}"]
              if msvc else ["-std=c++20", "-O3", "-I.", "-IGenerated", f"-I{headers}"])
    # (generated field walk, batched numeric arrays, disabled paths)
    variants = {
        "table": (False, False, []),
        "json": (True, False, ["OPCPP_NO_FAST_XML"]),
        "xml": (True, False, ["OPCPP_NO_FAST_JSON"]),
        "both": (True, False, []),
        "arrays": (False, True, []),
        "all": (True, True, []),
    }
    results = {}
    with tempfile.TemporaryDirectory(prefix="opcpp-fields-") as temp:
        work = Path(temp)
        obj = "simdjson.obj" if msvc else "simdjson.o"
        subprocess.run([args.cxx, *common, *(["/c"] if msvc else ["-c"]),
                        str(headers / "simdjson/simdjson.cpp")], check=True, cwd=work)
        programs = {}
        for index, (name, (fields, arrays, defines)) in enumerate(variants.items()):
            # All variants use identical source files, library object and optimization flags.
            target = work / f"v{index}"
            target.mkdir()
            for file in ("main.cpp", "dae.hpp", "ElementTree.oh", "ElementTree.doh", "mapped_file.hpp",
                         "mapped_view.hpp", "mapped_writer.hpp", "mapped_checks.hpp"):
                shutil.copyfile(here / file, target / file)
            roots = "ElementTree.doh"
            if arrays:
                roots += ",visitors/fast_json_arrays.doh"
            if fields:
                roots += ",direct/fast_fields.doh"
            subprocess.run([str(args.opcpp.resolve()), "-d", str(dist / "dialects"), "-doh", roots,
                            "-oh", "ElementTree.oh", "-gd", "Generated", "-force", "-globmode", "-silent"],
                           check=True, cwd=target)
            generated = sum(p.stat().st_size for p in (target / "Generated").rglob("*")
                            if p.suffix in (".ooh", ".ocpp", ".oohindex", ".ocppindex"))
            exe = target / ("test.exe" if os.name == "nt" else "test")
            programs[name] = exe
            expected = (1 if fields and "OPCPP_NO_FAST_JSON" not in defines else 0)
            expected |= (2 if fields and "OPCPP_NO_FAST_XML" not in defines else 0)
            expected |= (4 if arrays else 0)
            flags = [("/D" if msvc else "-D") + macro
                     for macro in [*defines, f"OPCPP_EXPECT_PATHS={expected}"]]
            output = [f"/Fe:{exe}"] if msvc else ["-o", str(exe)]
            start = time.perf_counter()
            subprocess.run([args.cxx, *common, *flags, "main.cpp", str(work / obj), *output], check=True, cwd=target)
            elapsed = time.perf_counter() - start
            results[name] = {"generated_bytes": generated, "exe_bytes": exe.stat().st_size,
                             "text_bytes": text_size(exe), "build_s": elapsed, "samples": []}
            print(name, results[name], flush=True)
        # Warm up once per executable. Rotate first position to reduce order bias.
        expected = None
        order = list(variants)
        for run in range(args.runs + 1):
            for name in order:
                row = sample(programs[name], asset)
                values = {k: v for k, v in row.items() if not k.endswith("_ms")}
                if expected is None:
                    expected = values
                elif expected != values:
                    raise RuntimeError(f"changed totals or encoded sizes for {name}")
                if run:
                    results[name]["samples"].append(row)
            print(f"round {run} verified", flush=True)
            order = order[1:] + order[:1]
        for name, data in results.items():
            data["median_ms"] = {k: round(statistics.median(r[k] for r in data["samples"]), 4)
                                 for k in data["samples"][0] if k.endswith("_ms")}
            print(name, data["median_ms"])
        if args.report:
            with args.report.open("x", encoding="utf8") as out:
                json.dump({"asset": asset.name, "runs": args.runs, "compiler": args.cxx,
                           "flags": common, "variants": results}, out, indent=2)


if __name__ == "__main__":
    main()
