"""Stage the standalone package SDK. No fetches and no compiler build."""
import argparse
from pathlib import Path
from shutil import copy2, copytree

ROOT = Path(__file__).resolve().parents[1]
EA = ROOT / "third_party"
SDK = ROOT / "opcplusplus" / "Distribution" / "opcpp"


def stage(output, compiler):
    for name in ("EASTL", "EABase"):
        if not (EA / name / "LICENSE").is_file():
            raise SystemExit("Run git submodule update --init --depth 1 -- third_party/EASTL third_party/EABase")
    if compiler and not compiler.is_file():
        raise SystemExit(f"Missing compiler {compiler}")
    if output.exists() or SDK.resolve() in output.resolve().parents:
        raise SystemExit(f"Choose a new directory outside the source SDK tree. Cannot stage into {output}.")
    copytree(SDK, output)
    if compiler:
        (output / "bin").mkdir()
        name = "opcplusplus.exe" if compiler.suffix.lower() == ".exe" else "opcplusplus"
        copy2(compiler, output / "bin" / name)
    copy2(ROOT / "LICENSE", output)
    copy2(ROOT / "opcplusplus/Documentation/Packages.md", output / "README.md")
    example = output / "example"
    example.mkdir()
    tests = ROOT / "opcplusplus/Test/Package"
    for name in ("Example.oh", "Project.doh", "main.cpp", "Readonly.doh", "readonly.cpp"):
        copy2(tests / name, example)
    for folder, model in (("GameGraph", "GameLevel.oh"), ("PointerGraph", "Pointers.oh")):
        graph = example / folder
        graph.mkdir()
        copy2(tests / "Project.doh", graph)
        for name in (model, "main.cpp"):
            copy2(tests / folder / name, graph)
    for name, include in (("EASTL", "include"), ("EABase", "include/Common")):
        source = EA / name
        dest = output / "headers" / name
        copytree(source / include / name, dest)
        copy2(source / "LICENSE", dest)
    copy2(EA / "EASTL" / "3RDPARTYLICENSES.TXT", output / "headers" / "EASTL")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new SDK directory with dialects/ and headers/")
    parser.add_argument("--compiler", type=Path, help="include a matching opcplusplus executable")
    args = parser.parse_args()
    stage(args.output, args.compiler)
