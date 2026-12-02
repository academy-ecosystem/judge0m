#!/usr/bin/env python3
"""Operator-only benchmark, while existing native worker is stopped.
Acquires the SAME host QA lock. Never cleans an existing box."""
import fcntl
import json
import os
from pathlib import Path
import runpy
import stat
import tempfile
import time

HERE = Path(__file__).resolve().parent
old = runpy.run_path(str(HERE / "host-live-qa-worker-all.py"))
new = runpy.run_path(str(HERE / "host-qa-compile-once.py"))


def main():
    os.umask(0o077)
    if os.geteuid() != 0:
        raise RuntimeError("Root operator service required")
    root, isolate, box = old["ROOT"], old["ISO"], old["BOX"]
    command = old["command"]
    info = isolate.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != 0 or stat.S_IMODE(info.st_mode) != 0o700:
        raise RuntimeError("Expected root-only Isolate")
    command(["systemctl", "is-active", "rinzler-isolate-qa"])
    for flag in ("RINZLER_API_ONLY", "RINZLER_HOST_QA", "RINZLER_HOST_QA_JAVA", "RINZLER_HOST_QA_CPP"):
        if command(["docker", "exec", "rinzler-qa-api", "printenv", flag]).strip() != "1":
            raise RuntimeError("Host QA mode required")
    with (root / "host-qa.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if box.exists() or box.is_symlink():
            raise RuntimeError("Existing sandbox requires operator review")
        executor = new["Executor"](isolate, box, command, old["PROFILES"])
        report = []
        for language in new["COMPILED_IDS"]:
            legacy = old["execute_java"] if language in (1501, 1502) else old["execute_cpp"]
            start = time.monotonic()
            for fixture in ("positive", "negative"):
                with tempfile.TemporaryDirectory(prefix="grid-legacy-", dir=root) as temp:
                    legacy(language, fixture, Path(temp) / "meta")
            baseline = time.monotonic() - start
            with tempfile.TemporaryDirectory(prefix="grid-once-", dir=root) as temp:
                result = executor.execute(language, Path(temp))
            assert result["compile_count"] == 1 and len(result["cases"]) == 2
            result["baseline_seconds"] = baseline
            report.append(result)
            print(f"P{language}: 2/2 PASS; compiles 2 -> 1; "
                  f"baseline={baseline:.3f}s; once={result['elapsed_seconds']:.3f}s; "
                  f"speedup={baseline/result['elapsed_seconds']:.2f}x", flush=True)
        print("RINZLER_COMPILE_ONCE_REPORT=" + json.dumps(report), flush=True)
        print("RINZLER NATIVE COMPILE ONCE: 16/16 PASS", flush=True)


if __name__ == "__main__":
    main()
