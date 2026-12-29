"""Exercise a staged package SDK, including its compiler, from a clean directory."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def test(sdk, cxx):
    here = Path(__file__).resolve().parent
    compiler = sdk / "bin" / ("opcplusplus.exe" if os.name == "nt" else "opcplusplus")
    headers = sdk / "headers"
    with tempfile.TemporaryDirectory(prefix="opcpp-package-") as tmp:
        work = Path(tmp)
        for name in ("Example.oh", "Project.doh", "main.cpp"):
            shutil.copy2(here / name, work / name)

        def generate(directory=work, model="Example.oh"):
            subprocess.run([compiler, "-d", sdk / "dialects", "-doh", "Project.doh",
                            "-oh", model, "-gd", "Generated", "-globmode", "-force"],
                           cwd=directory, check=True)
            header = directory / "Generated" / f"{model}.ooh"
            return "".join(header.read_text(encoding="utf-8").split())

        generate()
        exe = work / ("check.exe" if os.name == "nt" else "check")
        if Path(cxx).stem.lower() in ("cl", "clang-cl"):
            flags = ["/std:c++20", "/EHsc", "/bigobj", "/utf-8", "/nologo", "/I.", "/IGenerated",
                     f"/I{headers}", f"/Fe:{exe}"]
        else:
            flags = ["-std=c++20", "-I.", "-IGenerated", f"-I{headers}", "-o", exe]
        subprocess.run([cxx, *flags, "main.cpp"], cwd=work, check=True)
        subprocess.run([exe, work / "mapped.opk"], cwd=work, check=True)

        def build_example(folder, model):
            target = work / folder
            shutil.copytree(sdk / "example" / folder, target)
            generate(target, model)
            subprocess.run([cxx, *flags, "main.cpp"], cwd=target, check=True)
            return target

        # Run the shipped graph example with no source objects alive in the reader.
        graph = build_example("GameGraph", "GameLevel.oh")
        subprocess.run([exe, "write", "ridge.opk"], cwd=graph, check=True)
        subprocess.run([exe, "verify", "ridge.opk"], cwd=graph, check=True)

        pointers = build_example("PointerGraph", "Pointers.oh")
        subprocess.run([exe, "team.opk"], cwd=pointers, check=True)

        # The standalone read-only feature preserves the source field types.
        shutil.copy2(here / "Readonly.doh", work / "Project.doh")
        shutil.copy2(here / "readonly.cpp", work / "readonly.cpp")
        generate()
        subprocess.run([cxx, *flags, "readonly.cpp"], cwd=work, check=True)
        subprocess.run([exe, work / "mapped.opr"], cwd=work, check=True)

        # Verify the generic membertype note independently from the package policy.
        (work / "Project.doh").write_text('''opinclude "opc++directdialect.doh"
category opstruct { datamodifier embedded; datamodifier limit(); }
note opstruct::membertype(data_type, embedded, limit) { choose<data_type, embedded, limits<limit>> }
''', encoding="utf-8")
        (work / "Example.oh").write_text('''opstruct Sample {
    embedded limit(42) int first;
    int second = 7;
    static int shared;
    void set(int input) { second = input; }
};
''', encoding="utf-8")
        generated = generate()
        for token in ("choose<int,true,limits<42>>first;", "choose<int,false,limits<>>second=7;",
                      "staticintshared;", "voidset(intinput)"):
            if token not in generated:
                raise RuntimeError(f"Missing generated declaration {token}")
        (work / "Project.doh").write_text('opinclude "opc++directdialect.doh"\n', encoding="utf-8")
        shutil.copy2(here / "Example.oh", work / "Example.oh")
        generated = generate()
        if "package_t<" in generated or "std::vector<float>positions;" not in generated:
            raise RuntimeError("ordinary Direct declarations changed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sdk", type=Path)
    parser.add_argument("--cxx", default=os.getenv("CXX", "cl" if os.name == "nt" else "c++"))
    args = parser.parse_args()
    test(args.sdk.resolve(), args.cxx)
