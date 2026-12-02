#!/usr/bin/env bash
# Build a pinned CPython source archive in a disposable build environment.
set -euo pipefail
version=${1:?Pass exact Python version}
manifest=${2:?Pass trusted runtime catalog path}
jobs=${3:-2}
[[ "$version" =~ ^3\.(13|14)\.[0-9]+$ && "$jobs" =~ ^[1-9][0-9]?$ ]] || exit 2
checksum=$(python3 - "$manifest" "$version" <<'PY'
import json
import re
import sys
with open(sys.argv[1], encoding="utf-8") as file:
    rows = json.load(file)["profiles"]
matching = [row for row in rows if row["family"] == "python" and row["version"] == sys.argv[2]]
if len(matching) != 1 or not re.fullmatch(r"[a-f0-9]{64}", matching[0]["source_sha256"]):
    raise SystemExit("Unreviewed or ambiguous Python source")
print(matching[0]["source_sha256"])
PY
)
prefix="/usr/local/judge0m/python/$version"
[[ ! -e "$prefix" ]] || { echo "Target prefix already exists" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
archive="Python-$version.tar.xz"
curl --fail --show-error --silent --location --proto '=https' --proto-redir '=https' --tlsv1.2 --retry 3 \
    "https://www.python.org/ftp/python/$version/$archive" -o "$archive"
printf '%s  %s\n' "$checksum" "$archive" | sha256sum --check --strict
tar -xJf "$archive"
cd "Python-$version"
./configure --prefix="$prefix" --without-ensurepip
make -j"$jobs"
make altinstall
"$prefix/bin/python${version%.*}" -c 'import sys; assert sys.version.split()[0] == sys.argv[1]; print(sys.version)' "$version"
mkdir -p "$prefix/share/judge0m"
printf '%s  %s\n' "$checksum" "$archive" > "$prefix/share/judge0m/source.sha256"
dpkg-query -W -f='${Package}\t${Version}\n' | sort > "$prefix/share/judge0m/build-packages.tsv"
