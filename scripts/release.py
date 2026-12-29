"""Build a relocatable opC++ distribution from the checked-out release revision."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = re.search(r'VersionString\s*=\s*"(\d+\.\d+\.\d+)"',
                    (ROOT / "opcplusplus/Src/Version.cpp").read_bytes().decode("latin1"))[1]
WINDOWS = sys.platform == "win32"
HOST = "win32" if WINDOWS else "linux"
TARGET = HOST + "-x64"
EXECUTABLE = Path("bin") / HOST / "Release" / ("opcplusplus.exe" if WINDOWS else "opcplusplus")
SOURCE_PATHS = [
    "LICENSE", "README.md", "CMakeLists.txt", "scripts/release.py", "scripts/install.sh",
    "scripts/test-install.sh", "RELEASE.md", "examples/starter", "opcplusplus/Inc", "opcplusplus/Src", "opcplusplus/Test/Suite",
    "opcplusplus/Distribution/Css", "opcplusplus/Distribution/opcpp/dialects",
    "opcplusplus/Distribution/opcpp/headers/tinyxml/tiny*.h",
    "opcplusplus/Distribution/opcpp/headers/tinyxml/tiny*.cpp",
    "opcplusplus/Distribution/opcpp/headers/simdjson",
    "opcplusplus/Distribution/opcpp/headers/tinyxml2",
    "opcplusplus/Distribution/opcpp/headers/opcpp/ecs.hpp",
    "opcplusplus/Distribution/opcpp/headers/opcpp/readonly.hpp",
    "opcplusplus/Distribution/opcpp/headers/opcpp/readonly_file.hpp",
    "opcplusplus/Distribution/opcpp/headers/opcpp/package_mapping.hpp",
    "opcplusplus/Distribution/opcpp/headers/opcpp/package_checks.hpp",
    "opcplusplus/Distribution/opcpp/headers/opcpp/ecs/flow.hpp",
    "opcplusplus/Distribution/opcpp/headers/opcpp/ecs/proxy.hpp", "opcplusplus/Documentation/ECS.md",
    "opcplusplus/Documentation/DialectFeatures.md", "opcplusplus/Documentation/Projects.md",
]


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def check_binary(binary):
    with binary.open("rb") as f:
        header = f.read(64)
        if WINDOWS:
            f.seek(int.from_bytes(header[60:64], "little"))
            if f.read(6) != b"PE\0\0\x64\x86":
                raise ValueError("Expected Windows x64 PE")
            deps = subprocess.check_output(["dumpbin", "/dependents", binary], text=True)
            if re.search(r"\b(?:MSVCP|VCRUNTIME|CONCRT|api-ms-win-crt-|ucrtbase|MSVCR)[\w.-]*\.dll", deps, re.I):
                raise ValueError("Build with the static MSVC runtime")
        elif header[:6] != b"\x7fELF\x02\x01" or header[18:20] != b"\x3e\x00":
            raise ValueError("Expected Linux x64 ELF")
    output = subprocess.check_output([binary, "-version"], text=True)
    if "opC++ Compiler v. " + VERSION not in output or "demo" in output.lower():
        raise ValueError(output)


def stage(root, binary):
    revision = git("rev-parse", "HEAD")
    if git("status", "--porcelain", "--untracked-files=no", "--", *SOURCE_PATHS):
        raise ValueError("Commit release inputs before packaging")
    dest = root / EXECUTABLE
    dest.parent.mkdir(parents=True)
    shutil.copyfile(binary, dest)
    dest.chmod(0o755)
    archive = root / "opcplusplus-source.zip"
    git("archive", "--format=zip", "--output=" + str(archive), revision, "--", *SOURCE_PATHS)
    # Stage only files in the source archive. Ignore local builds and generated examples.
    with zipfile.ZipFile(archive) as z:
        for name in z.namelist():
            if name.endswith("/"):
                continue
            if name.startswith("opcplusplus/Distribution/"):
                rel = name.removeprefix("opcplusplus/Distribution/")
                if rel.startswith(("opcpp/dialects/features/package.", "opcpp/dialects/features/experimental/package.")):
                    continue  # Optional engine SDK
            elif name in ("opcplusplus/Documentation/Projects.md", "opcplusplus/Documentation/DialectFeatures.md"):
                rel = name.removeprefix("opcplusplus/")
            elif name == "LICENSE" or name.startswith("examples/starter/"):
                rel = name
            else:
                continue
            path = root / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(z.read(name))
    (root / "release.json").write_text(json.dumps({
        "version": VERSION, "revision": revision, "target": TARGET,
        "executable": EXECUTABLE.as_posix(),
    }, indent=2) + "\n", encoding="utf-8")
    (root / "README.md").write_text(
        f"# opC++ {VERSION} for {TARGET}\n\n"
        f"Keep this directory together. Add the directory containing `{EXECUTABLE.as_posix()}` "
        "to PATH. Copy examples/starter to a writable folder and follow its README. "
        "The compiler source, build scripts and notices are included in opcplusplus-source.zip. "
        "The optional engine package SDK is distributed separately.\n", encoding="utf-8")


def smoke(root, work):
    exe = root / EXECUTABLE
    check_binary(exe)
    catalog = json.loads(subprocess.check_output([
        exe, "--available-features-json", "-doh", "opc++directdialect.doh,features/ecs.doh"
    ], cwd=work))
    available = {name for item in catalog["features"] if item["compatible"] for name in item["implements"]}
    if catalog["minimumCpp"] != "c++20":
        raise ValueError("The Direct + ECS catalog should require C++20")
    views = [f for f in catalog["features"] if "readonly" in f["implements"]]
    if len(views) != 1 or not views[0]["experimental"] or not views[0]["compatible"]:
        raise ValueError("Expected one experimental readonly feature")
    if not {"ecs", "ecs_proxy"} <= set(catalog["capabilities"]):
        raise ValueError("The latest ECS should include systems and proxies")
    if not {"ecs_flow", "checked_access"} <= available:
        raise ValueError(f"Incomplete feature catalog: {available}")
    example = work / "Starter Project"
    shutil.copytree(root / "examples/starter", example)
    for name in ["opcpp/headers/simdjson/simdjson.cpp", "opcpp/headers/tinyxml2/tinyxml2.cpp",
                 "opcpp/dialects/features/ecs.doh", "opcpp/dialects/features/ecs1.doh",
                 "opcpp/dialects/features/ecs_flow.doh",
                 "opcpp/dialects/features/ecs2.doh", "opcpp/headers/opcpp/ecs/proxy.hpp",
                 "opcpp/headers/opcpp/ecs.hpp", "opcpp/headers/opcpp/readonly.hpp",
                 "opcpp/headers/opcpp/readonly_file.hpp", "opcpp/headers/opcpp/package_mapping.hpp",
                 "opcpp/headers/opcpp/ecs/flow.hpp", "opcpp/dialects/features/detail/field_walk.hpp", "Css/dialect.xsl"]:
        if not (root / name).is_file():
            raise ValueError(f"Missing {name}")
    for base in ("opc++dialect.doh", "opc++compactdialect.doh", "opc++directdialect.doh"):
        (example / "Archive.doh").write_text(
            f'opinclude "{base}"\nopinclude "visitors/json_archiver.doh"\n'
            'opinclude "visitors/xml_archiver.doh"\n', encoding="utf-8")
        subprocess.run([exe, "-silent", "-force", "-doh", "Archive.doh", "-oh", "Oh/Position.oh",
                        "-gd", "Archive", "-printxml", "-sourcemap", "-globmode"], check=True, cwd=example)
    build = work / "build"
    for command in (
        ["cmake", "-S", example, "-B", build, "-DOPCPP_EXECUTABLE=" + str(exe)],
        ["cmake", "--build", build, "--config", "Release"],
        ["ctest", "--test-dir", build, "-C", "Release", "--output-on-failure"],
    ):
        subprocess.run(command, check=True)
    for name in ("Generated.oohindex", "Generated.ocppindex", "Oh/Actor.oh.map.json", "Project.doh.xml"):
        if not (example / "Generated" / name).is_file():
            raise ValueError(f"Missing starter output {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path)
    parser.add_argument("--out", type=Path, default=Path("dist"))
    parser.add_argument("--version", action="version", version=VERSION)
    args = parser.parse_args()
    if not args.binary or not sys.platform.startswith(("linux", "win32")):
        parser.error("Supply --binary on Windows or Linux x64")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="opcpp-release-") as temp:
        work = Path(temp).resolve()
        root = work / "opcplusplus"
        stage(root, args.binary.resolve())
        stem = "opcplusplus-" + VERSION + "-" + TARGET
        archive = work / (stem + (".zip" if WINDOWS else ".tar.gz"))
        if WINDOWS:
            with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
                for file in sorted(root.rglob("*")):
                    if file.is_file():
                        z.write(file, file.relative_to(work).as_posix())
        else:
            with tarfile.open(archive, "w:gz") as tar:
                tar.add(root, arcname="opcplusplus")
        extracted = work / "relocated sdk"
        shutil.unpack_archive(archive, extracted)
        smoke(extracted / "opcplusplus", work)
        shutil.copyfile(archive, out / archive.name)
        print(out / archive.name)


if __name__ == "__main__":
    main()
