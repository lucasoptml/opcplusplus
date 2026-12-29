"""Check the declaration/tag pairs Clang sees in the generated C++ AST."""
import argparse
from collections import Counter
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
DIALECTS = HERE.parents[2] / "Distribution/opcpp/dialects"
ENABLE = "-DOPCPP_ENABLE_ANNOTATIONS"
HOOK = '-DOPCPP_BACKEND_ANNOTATE(s)=[[clang::annotate("test." s)]]'


def expected_tags():
    tags = {
        "Particle": "record", "Plain": "record", "Body": "record", "Color": "enum",
        "SoA": "soa_owner", "View": "soa", "ConstView": "soa_const",
        "Ref": "soa_ref", "ConstRef": "soa_const_ref",
        "accelerate": "stage", "damp": "stage", "move_particle": "stage", "advance": "pipeline",
    }
    for owner, role in (("SoA", "column_storage"), ("View", "column"), ("ConstView", "column"),
                        ("Ref", "column_ref"), ("ConstRef", "column_ref")):
        for name in ("x", "y", "vx", "vy", "ax", "ay"):
            tags[f"{owner}.{name}"] = role
    return tags


def record_name(node):
    return re.search(r"\b(?:struct|class) (\w+) definition\b", node).group(1)


def read_tags(dump):
    # This small test reads the filtered, uncolored Clang dump. A backend
    # should use declaration identities from Clang's AST API directly.
    stack = {}
    for line in dump.splitlines():
        node = line.lstrip(" |`-")
        depth = (len(line) - len(node)) // 2
        stack[depth] = node
        if not node.startswith("AnnotateAttr "):
            continue
        tag = re.search(r'"([^"]+)"', node).group(1)
        parent = stack[depth - 1]
        if parent.startswith("CXXRecordDecl "):
            name = record_name(parent)
        elif parent.startswith(("FieldDecl ", "FunctionDecl ")):
            name = re.search(r" (\w+) '", parent).group(1)
            if parent.startswith("FieldDecl "):
                name = record_name(stack[depth - 2]) + "." + name
        else:
            raise AssertionError(f"Unexpected parent for {tag}: {parent}")
        yield name, tag


def check(clang, folder, flags, prefix):
    command = [clang, "-std=c++20", "-fsyntax-only", "-fno-color-diagnostics",
               "-Wno-deprecated-volatile", "-I", folder, *flags, "-Xclang", "-ast-dump",
               "-Xclang", "-ast-dump-filter", "-Xclang", "attr_fixture", HERE / "fixture.cpp"]
    dump = subprocess.check_output(command, text=True)
    if "struct Particle definition" not in dump or " advance '" not in dump:
        raise AssertionError("Clang did not dump the test namespace")
    expected = Counter()
    if prefix is not None:
        expected.update((name, f"{prefix}opcpp.{role}.v1") for name, role in expected_tags().items())
    actual = Counter(read_tags(dump))
    if actual != expected:
        raise AssertionError(f"{folder} {flags}: missing {expected-actual}, extra {actual-expected}")


def check_pair(clang, normal, stripped):
    check(clang, normal, [], None)
    check(clang, normal, [ENABLE], "")
    check(clang, normal, [HOOK], "test.")
    check(clang, stripped, [ENABLE, HOOK], None)
    print(f"{normal.name}: default, Clang annotations, custom backend and -noattributes passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--opcpp", type=Path, help="opC++ executable to generate all three dialects")
    source.add_argument("--generated", nargs=2, type=Path, metavar=("NORMAL", "STRIPPED"),
                        help="reuse one pair of index directories generated on another host")
    parser.add_argument("--clang", default="clang++")
    args = parser.parse_args()
    if args.generated:
        check_pair(args.clang, *args.generated)
        return
    with tempfile.TemporaryDirectory(prefix="opcpp-annotations-") as tmp:
        work = Path(tmp)
        shutil.copyfile(HERE / "types.oh", work / "types.oh")
        for tier in ("", "compact", "direct"):
            name = tier or "standard"
            for mode in ("normal", "stripped"):
                flags = ["-noattributes"] if mode == "stripped" else []
                subprocess.run([args.opcpp.resolve(), "-d", DIALECTS, "-doh", f"opc++{tier}dialect.doh",
                                "-oh", "types.oh", "-gd", f"{name}-{mode}", "-globmode", "-force", *flags],
                               cwd=work, check=True)
            check_pair(args.clang, work / f"{name}-normal", work / f"{name}-stripped")


if __name__ == "__main__":
    main()
