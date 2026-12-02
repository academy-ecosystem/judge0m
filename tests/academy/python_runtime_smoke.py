#!/usr/bin/env python3
"""Trusted fixtures only; this does not test the security of Isolate."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--python", required=True)
    parser.add_argument("--version", required=True)
    args = parser.parse_args()
    executable = str(Path(args.python).resolve(strict=True))
    with tempfile.TemporaryDirectory() as root:
        directory = Path(root)
        env = dict(os.environ, PYTHONPATH=str(directory / "missing"), PYTHONHOME=str(directory / "missing"))

        def run(source, stdin="", expected=None, exit_code=0):
            (directory / "script.py").write_text(source, encoding="utf-8")
            result = subprocess.run([executable, "-E", "-s", "-B", "-u", "script.py"],
                                    cwd=directory, env=env, input=stdin, text=True,
                                    capture_output=True, timeout=15, check=False)
            if result.returncode != exit_code or (expected is not None and result.stdout != expected):
                raise RuntimeError(f"Fixture failed: {result.returncode=} {result.stdout=} {result.stderr=}")
            return result

        run("import sys; print(sys.version.split()[0])", expected=args.version + "\n")
        run("print(sum(map(int, input().split())))", "10 20\n", "30\n")
        run("print(input().upper())", "Привет\n", "ПРИВЕТ\n")
        run("import ssl, sqlite3, decimal, bz2, lzma, zlib, ctypes, hashlib, json, zipfile, pathlib; print('stdlib OK')", expected="stdlib OK\n")
        run("from pathlib import Path; Path('data.txt').write_text('42'); print(Path('data.txt').read_text())", expected="42\n")
        (directory / "helper.py").write_text("def answer(): return 42\n", encoding="utf-8")
        run("from helper import answer; print(answer())", expected="42\n")
        if list(directory.rglob("*.pyc")):
            raise RuntimeError("Unexpected bytecode cache")
        result = run("raise ValueError('fixture')", exit_code=1)
        if "ValueError: fixture" not in result.stderr:
            raise RuntimeError("Missing exception diagnostics")
        print(f"PASS: 7 trusted fixtures on CPython {args.version}")


if __name__ == "__main__":
    main()
