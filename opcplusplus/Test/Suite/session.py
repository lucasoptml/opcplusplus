"""Exercise the same opC++ stdio session on Windows and Linux."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

compiler = Path(sys.argv[1]).resolve()
dialects = Path(__file__).resolve().parents[2] / "Distribution/opcpp/dialects"
if len(sys.argv) > 2:
    dialects = Path(sys.argv[2]).resolve()


def response(process, state, code):
    if state != "cold":
        process.stdin.write(b"check\n")
        process.stdin.flush()
    header = process.stdout.readline().split()
    assert len(header) == 4 and header[0] == b"OPCPP/1", header
    body = process.stdout.read(int(header[3]))
    assert len(body) == int(header[3])
    assert header[1].decode() == state and int(header[2]) == code, (header, body[:1200])
    return body


def start():
    return subprocess.Popen([compiler, "-session", "-silent", "-force", "-gd", "out",
                             "-d", "fallback", "-d", dialects, "-doh", "Project.doh",
                             "-ohd", "Oh", "-sourcemap"], cwd=root,
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE)


with tempfile.TemporaryDirectory(prefix="opcpp-session-") as tmp:
    root = Path(tmp)
    (root / "Oh").mkdir()
    (root / "fallback").mkdir()
    (root / "Project.doh").write_text('opinclude "opc++dialect.doh"\nopinclude "Support.doh"\n')
    support = root / "fallback/Support.doh"
    support.write_text('category opclass { datamodifier tag("[A-Z]+"); };\n')
    source = root / "Oh/Subject.oh"
    source.write_text("opclass Original { tag(OK) int health; };\n")
    with start() as proc:
        response(proc, "cold", 0)
        assert b"Original" in (root / "out/Oh/Subject.oh.ooh").read_bytes()
        source.write_text("opclass Broken { tag(42) int health; };\n")
        assert b"Invalid tag" in response(proc, "warm", 1)
        source.write_text("opclass Updated { tag(OK) int health; };\n")
        added = root / "Oh/Added.oh"
        added.write_text("opstruct Added { int hp; };\n")
        assert b"error" not in response(proc, "warm", 0)
        assert b"Updated" in (root / "out/Oh/Subject.oh.ooh").read_bytes()
        assert b"Added" in (root / "out/Oh/Added.oh.ooh").read_bytes()
        added.unlink()
        response(proc, "warm", 0)
        times = support.stat()
        support.write_bytes(support.read_bytes().replace(b"[A-Z]", b"[a-z]"))
        os.utime(support, ns=(times.st_atime_ns, times.st_mtime_ns))
        response(proc, "stale", 2)
        assert proc.wait(timeout=5) == 0
    with start() as proc:
        assert b"Invalid tag" in response(proc, "cold", 1)
        (root / "Support.doh").write_text('category opclass { datamodifier tag("[A-Z]+"); };\n')
        response(proc, "stale", 2)
        assert proc.wait(timeout=5) == 0
    with start() as proc:
        response(proc, "cold", 0)
        proc.stdin.close()
        assert proc.wait(timeout=5) == 0
print("PASS cold/warm, errors and corrections, script membership, transitive edits, shadowing and EOF")
