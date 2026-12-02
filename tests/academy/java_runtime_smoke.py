#!/usr/bin/env python3
"""Run trusted Java fixtures using the reviewed profile commands, outside Isolate."""
import argparse
import json
from pathlib import Path
import shlex
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", required=True, type=Path)
    parser.add_argument("--version", required=True, choices=["21", "25"])
    args = parser.parse_args()
    profiles = json.loads(args.catalog.read_text(encoding="utf-8"))["profiles"]
    profile, = [p for p in profiles if p["family"] == "java" and p["version"] == args.version]
    compile_cmd = shlex.split(profile["compile_cmd"].replace("%s", ""))
    run_cmd = shlex.split(profile["run_cmd"])
    with tempfile.TemporaryDirectory() as root:
        directory = Path(root)

        def invoke(command, stdin=""):
            return subprocess.run(command, cwd=directory, input=stdin, encoding="utf-8",
                                  capture_output=True, timeout=30, check=False)

        def fixture(name, source, expected=None, stdin="", compile_error=False, runtime_error=False):
            (directory / "Main.java").write_text(source, encoding="utf-8")
            for old in directory.glob("*.class"):
                old.unlink()
            result = invoke(compile_cmd)
            if compile_error:
                if result.returncode == 0 or not result.stderr.strip():
                    raise RuntimeError(f"{name}: expected compiler diagnostic")
            else:
                if result.returncode:
                    raise RuntimeError(f"{name}: {result.stderr}")
                result = invoke(run_cmd, stdin)
                if runtime_error:
                    if result.returncode == 0 or "IllegalStateException: fixture" not in result.stderr:
                        raise RuntimeError(f"{name}: expected exception diagnostic")
                elif result.returncode or result.stdout != expected:
                    raise RuntimeError(f"{name}: {result.returncode=} {result.stdout=} {result.stderr=}")
            print(f"PASS: {name}")

        fixture("version", 'class Main { public static void main(String[] args) { System.out.println(Runtime.version().feature()); } }', args.version + "\n")
        fixture("stdin/stdout", 'import java.util.Scanner; class Main { public static void main(String[] args) { var s = new Scanner(System.in); System.out.println(s.nextInt()+s.nextInt()); } }', "30\n", "10 20\n")
        fixture("Unicode", 'class Main { public static void main(String[] args) { System.out.println("Привет"); } }', "Привет\n")
        fixture("records, generics and pattern switch", 'import java.util.*; record Item(int value) {} class Main { public static void main(String[] args) { List<Object> items = List.of(new Item(42)); System.out.println(switch(items.get(0)) { case Item i -> i.value(); default -> 0; }); } }', "42\n")
        (directory / "Helper.java").write_text('class Helper { static int answer() { return 42; } }', encoding="utf-8")
        fixture("trusted local dependency", 'class Main { public static void main(String[] args) { System.out.println(Helper.answer()); } }', "42\n")
        fixture("JVM settings", 'class Main { public static void main(String[] args) { var r = Runtime.getRuntime(); if (r.maxMemory() > 64L*1024*1024 || r.availableProcessors()!=1) throw new AssertionError(); System.out.println("OK"); } }', "OK\n")
        fixture("compiler error", 'class Main { public static void main(String[] args) { int x = ; } }', compile_error=True)
        fixture("runtime error", 'class Main { public static void main(String[] args) { throw new IllegalStateException("fixture"); } }', runtime_error=True)
    print(f"PASS: 8 trusted Java {args.version} fixtures")


if __name__ == "__main__":
    main()
