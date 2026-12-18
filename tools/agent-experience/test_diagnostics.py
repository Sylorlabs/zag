"""Exercise the compiler's structured diagnostic output using real invalid programs."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

compiler = str(Path(os.environ.get("ZNC", "./znc")).resolve())

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / "zag.mod").write_text('name = "diagnostics"\nversion = "0"\nedition = "2026"\n')

    def compile_source(name, source, mode):
        path = root / name
        path.write_text(source)
        env = dict(os.environ, ZAG_NO_ZAGD="1")
        if mode is None:
            env.pop("ZAG_DIAGNOSTICS", None)
        else:
            env["ZAG_DIAGNOSTICS"] = mode
        result = subprocess.run(
            [compiler, str(path), "--no-zagd", "--no-foreground-cache", "-o", str(root / "out")],
            cwd=root, env=env, capture_output=True, text=True, timeout=60,
        )
        assert result.returncode != 0, result
        assert not (root / "out").exists()
        return result

    for name, source, code, line in [
        ("duplicate.zag", "script;\nscript;\n", "E0013", 2),
        ('effect "quoted".zag', 'fn f(x:i32) i32 @pure { _zag_println("hello"); return x; }\n'
         'fn main() i32 { return f(1); }\n', "E0002", 1),
    ]:
        human = compile_source(name, source, None)
        assert f"error[{code}]" in human.stdout + human.stderr, human
        machine = compile_source(name, source, "jsonl")
        records = [json.loads(s) for s in machine.stderr.splitlines() if s.startswith("{")]
        record = next((r for r in records if r["code"] == code), None)
        assert record is not None, machine
        assert record["schema_version"] == 1 and record["severity"] == "error"
        assert record["line"] == line and record["column"] >= 1 and record["length"] >= 1
        assert record["message"] and record["hint"] and record["note"]
        if code == "E0002":
            assert record["file"].endswith(name), record
        assert f"error[{code}]" not in machine.stdout + machine.stderr
    # Exercise the renderer with arbitrary bytes, including all JSON controls,
    # quotes, backslashes, multibyte UTF-8 and a long message.
    diag = Path(__file__).resolve().parents[2] / "zag-poc" / "selfhost" / "diag.zag"
    fixture = root / "fixture.zag"
    fixture.write_text(
        "@import(" + json.dumps(str(diag)) + ")\n"
        'fn main() i32 { let msg: []u8 = _zag_read_file(_zag_arg(1)); '
        'diag_emit("ETEST", msg, "file", 1, 2, 3, "", "", ""); return 0; }\n'
    )
    subprocess.run(
        [compiler, str(fixture), "--no-zagd", "--no-analyze", "--no-foreground-cache",
         "-o", str(root / "fixture")],
        cwd=root, check=True, capture_output=True, timeout=60,
    )
    message = '東京 "quoted" \\ path' + "".join(map(chr, range(32))) + "a" * 8192
    (root / "message").write_bytes(message.encode())
    result = subprocess.run(
        [str(root / "fixture"), str(root / "message")],
        cwd=root, env=dict(os.environ, ZAG_DIAGNOSTICS="jsonl"),
        check=True, capture_output=True, timeout=60,
    )
    assert json.loads(result.stderr)["message"] == message
    print("PASS structured parser and effect diagnostics, default text and failure status")
