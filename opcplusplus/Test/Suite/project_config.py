"""End-to-end checks for config lookup, CLI overrides and project isolation."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

EXE = Path(sys.argv[1]).resolve()
SDK = Path(__file__).resolve().parents[2] / "Distribution/opcpp/dialects"


def run(*args, fail=False, cwd=None):
    proc = subprocess.run([EXE, *args], cwd=cwd or root, capture_output=True, text=True)
    assert (proc.returncode != 0) == fail, (args, proc.stdout, proc.stderr)
    return proc.stdout


with tempfile.TemporaryDirectory(prefix="opcpp project ") as folder:
    root = Path(folder)
    prefix = "-" if os.name == "nt" else "--"
    help_text = run("--help")
    assert help_text == run("-help")
    for name in ("oh", "doh", "project", "available-features-json"):
        assert prefix + name in help_text.splitlines()
    assert run("-version") == run("--version")
    assert json.loads(run("--project-json"))["cppStandard"] == "c++latest"
    run("-init")
    file = root / "opcplusplus.json"
    original = file.read_bytes()
    run("--init", fail=True)
    assert original == file.read_bytes()
    config = json.loads(original)
    default = config["projects"]["default"]
    assert default["dialect"] == "opc++directdialect.doh"
    assert default["cppStandard"] == "c++latest" and default["features"] == []
    (root / "Oh").mkdir()
    (root / "Oh/Thing.oh").write_text("opstruct Thing { int n; };\n")
    (root / "Other").mkdir()
    (root / "Other/UI.oh").write_text("opstruct UI { int x; };\n")
    default["includeDirectories"].append(SDK.as_posix())
    default["features"] = ["features/ecs.doh"]
    config["projects"]["ui"] = {"dialect": "opc++dialect.doh", "cppStandard": "c++98",
        "includeDirectories": [SDK.as_posix()], "headerDirectories": ["Other"]}
    file.write_text(json.dumps(config))
    project = json.loads(run("-project-json"))
    assert project["dialects"] == [default["dialect"], *default["features"]]
    assert project["projects"] == ["default", "ui"]
    assert json.loads(run("--no-config", "--project-json"))["hasConfig"] is False
    cat = json.loads(run("-available-features-json", "--project", "default"))
    assert "ecs" in cat["capabilities"] and cat["targetCpp"] == "c++latest"
    assert any("ecs_proxy" in f["implements"] and f["compatible"] for f in cat["features"])
    views = [f for f in cat["features"] if "readonly" in f["implements"]]
    assert len(views) == 1 and views[0]["experimental"] and views[0]["compatible"]
    assert not (root / "Generated").exists()
    run()
    assert (root / "Generated/Oh/Thing.oh.ooh").exists()
    assert not (root / "Generated/Other").exists()
    run("--config", str(file), "-project", "ui", cwd=root / "Oh")
    index = root / "Generated-ui/Generated.oohindex"
    assert "UI.oh" in index.read_text() and "Thing.oh" not in index.read_text()
    assert "[[opcpp::" not in (root / "Generated-ui/Other/UI.oh.ooh").read_text()
    run("-cpp-standard", "c++17", fail=True)
    run("-project", "absent", fail=True)
    run("--cpp-standard", "c++17", "--doh", "opc++dialect.doh", "-gd", "Override")
    assert (root / "Override/Generated.oohindex").exists()
    for tool in ("gcc", "clang", "msvc", "make", "ninja", "cmake", "msbuild"):
        name = "default" if tool == "msvc" else "ui"
        assert "--project " + name in run("-integration", tool, "--project", name)
    run("--integration", "unknown", fail=True)
    run("-doh", "opc++directdialect.doh,features/readonly.doh", "--gd", "Legacy")
    for invalid in ("{", '{"projects":{"default":4}}', '{"projects":{"default":{"features":"ecs"}}}',
                    '{"projects":{"default":{"generatedDirectory":".."}}}', '{"projects":{"default":{},"default":{}}}',
                    '{"projects":{"default":{},"ui":{"generatedDirectory":"Generated"}}}'):
        file.write_text(invalid)
        run("--project-json", fail=True)
        run("--version")
        run("-no-config", "--project-json")
    print("PASS config, mixed CLI flags, targets, experimental discovery, overrides and separate projects")
