#!/usr/bin/env bash
# Runs only trusted, repository-owned fixtures, without Isolate.
set -euo pipefail
release=${1:-$(. /etc/os-release; printf '%s' "$VERSION_ID")}
case "$release" in
  26.04) expected_python=3.14; expected_gcc=15 ;;
  24.04) expected_python=3.12; expected_gcc=13 ;;
  *) echo "Unsupported release $release" >&2; exit 1 ;;
esac
root=${JUDGE0M_TOOLCHAIN_ROOT:-/opt/judge0m}
python="$root/bin/python"
cxx="$root/bin/g++"
java_root=${JUDGE0M_JAVA_ROOT:-/usr/lib/jvm}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
"$python" -c 'import sys; assert ".".join(map(str,sys.version_info[:2])) == sys.argv[1]; print(sys.version)' "$expected_python"
[[ "$("$python" -c 'print(sum(map(int,input().split())))' <<< '10 20')" == 30 ]]
[[ "$("$cxx" -dumpversion | cut -d. -f1)" == "$expected_gcc" ]]
"$cxx" --version | head -n 1
cat > main.cpp <<'CPP'
#include <iostream>
int main() { int a, b; std::cin >> a >> b; std::cout << a+b << '\n'; }
CPP
for std in c++17 c++20 c++23; do
  "$cxx" -std="$std" -Wall -Wextra -Werror main.cpp -o main
  [[ "$(./main <<< '10 20')" == 30 ]]
  printf 'PASS: %s\n' "$std"
done
cat > Main.java <<'JAVA'
import java.util.Scanner;
public class Main {
    public static void main(String[] args) {
        Scanner input = new Scanner(System.in);
        System.out.println(input.nextInt() + input.nextInt());
    }
}
JAVA
for version in 21 25; do
  jdk="$java_root/java-$version-openjdk-amd64/bin"
  [[ "$("$jdk/javac" -version 2>&1)" =~ ^javac\ $version([.]|$) ]]
  "$jdk/javac" --release "$version" Main.java
  [[ "$("$jdk/java" Main <<< '10 20')" == 30 ]]
  printf 'PASS: Java %s\n' "$version"
done
ruby --version
bundle --version
printf 'PASS: trusted toolchain fixtures on Ubuntu %s\n' "$release"
