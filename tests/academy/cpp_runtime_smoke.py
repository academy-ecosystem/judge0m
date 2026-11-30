#!/usr/bin/env python3
"""Trusted C++ fixtures; optional local compiler substitution is a harness probe only."""
import argparse
import json
from pathlib import Path
import shlex
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", type=Path, required=True)
    parser.add_argument("--gcc", choices=["13", "15"], required=True)
    parser.add_argument("--probe-compiler", type=Path)
    args = parser.parse_args()
    profiles = json.loads(args.catalog.read_text(encoding="utf-8"))["profiles"]
    selected = [p for p in profiles if p["family"] == "cpp" and p["version"] == args.gcc]
    if {p["standard"] for p in selected} != {"c++17", "c++20", "c++23"} or len(selected) != 3:
        raise RuntimeError("Missing or duplicate C++ profiles")
    for profile in selected:
        compile_cmd = shlex.split(profile["compile_cmd"].replace("%s", ""))
        if args.probe_compiler:
            compile_cmd[0] = str(args.probe_compiler.resolve(strict=True))
        actual = subprocess.check_output([compile_cmd[0], "-dumpfullversion"], text=True).strip()
        if not args.probe_compiler and actual.split(".")[0] != args.gcc:
            raise RuntimeError(f"Unexpected compiler version: {actual}")
        standard = profile["standard"]
        print(f"{standard}: GCC {actual}" + (" (local harness probe)" if args.probe_compiler else ""), flush=True)
        with tempfile.TemporaryDirectory() as root:
            directory = Path(root)

            def invoke(cmd, stdin=""):
                return subprocess.run(cmd, cwd=directory, input=stdin, encoding="utf-8",
                                      capture_output=True, timeout=30, check=False)

            def fixture(name, source, expected=None, stdin="", compile_error=False, runtime_error=False):
                (directory / "main.cpp").write_text(source, encoding="utf-8")
                (directory / "main").unlink(missing_ok=True)
                result = invoke(compile_cmd)
                if compile_error:
                    if result.returncode == 0 or not result.stderr.strip():
                        raise RuntimeError(f"{name}: expected compiler diagnostic")
                else:
                    if result.returncode:
                        raise RuntimeError(f"{name}: {result.stderr}")
                    result = invoke(shlex.split(profile["run_cmd"]), stdin)
                    if runtime_error:
                        if result.returncode != 7:
                            raise RuntimeError(f"{name}: expected exit 7")
                    elif result.returncode or result.stdout != expected:
                        raise RuntimeError(f"{name}: {result.returncode=} {result.stdout=} {result.stderr=}")
                print(f"PASS: {name}", flush=True)

            fixture("stdin/stdout", '#include <iostream>\nint main(){ int a,b; std::cin>>a>>b; std::cout<<a+b<<"\\n"; }', "30\n", "10 20\n")
            fixture("Unicode", '#include <iostream>\nint main(){ std::cout<<"Привет\\n"; }', "Привет\n")
            fixture("STL, algorithms and references", '#include <algorithm>\n#include <vector>\n#include <iostream>\nint main(){ std::vector<int> v{3,1,2}; std::sort(v.begin(),v.end()); for(auto& x:v) x*=2; for(auto x:v) std::cout<<x; }', "246")
            fixture("RAII and pointers", '#include <memory>\n#include <iostream>\nint main(){ auto p=std::make_unique<int>(42); int* q=p.get(); std::cout<<*q; }', "42")
            (directory / "helper.hpp").write_text("inline int answer(){return 42;}\n", encoding="utf-8")
            fixture("trusted header", '#include "helper.hpp"\n#include <iostream>\nint main(){std::cout<<answer();}', "42")
            if standard == "c++17":
                fixture("C++17 optional and structured binding", '#include <optional>\n#include <utility>\n#include <iostream>\nint main(){ std::optional<std::pair<int,int>> v{{20,22}}; auto [a,b]=*v; std::cout<<a+b; }', "42")
            elif standard == "c++20":
                fixture("C++20 concepts and ranges", '#include <concepts>\n#include <ranges>\n#include <iostream>\ntemplate<std::integral T> T twice(T x){return x*2;}\nint main(){for(int x:std::views::iota(1,4)) std::cout<<twice(x);}', "246")
            else:
                fixture("C++23 expected", '#include <expected>\n#include <iostream>\nint main(){std::expected<int,int> x=42;std::cout<<x.value();}', "42")
            fixture("compiler error", "int main(){ int x = ; }", compile_error=True)
            fixture("nonzero exit", "int main(){return 7;}", runtime_error=True)
    print("PASS: 24 trusted C++ fixtures" + (" (harness probe only)" if args.probe_compiler else ""))


if __name__ == "__main__":
    main()
