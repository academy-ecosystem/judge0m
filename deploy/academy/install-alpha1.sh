#!/usr/bin/env bash
# Install only reviewed staged files. Never provision databases or start services.
set -euo pipefail
umask 022
[[ "$(id -u)" == 0 ]] || { echo "Run installation as root on the reviewed dedicated VM" >&2; exit 1; }
# The owner selected the cleaned existing VPS for controlled local testing.
# Both modes retain the old QA path/listener conflict guards.
if [[ "${RINZLER_DEDICATED_VM_APPROVED:-}" != 1 && "${RINZLER_SHARED_VPS_TEST_APPROVED:-}" != 1 ]]; then
  echo "Explicit deployment target approval required" >&2
  exit 1
fi
[[ "$(uname -m)" == x86_64 ]] || exit 1
[[ "$(ps -p 1 -o comm=)" == systemd ]] || exit 1
. /etc/os-release
[[ "$ID" == ubuntu && "$VERSION_ID" == 24.04 ]] || exit 1
[[ ! -e /opt/rinzler-qa-live && ! -L /opt/rinzler-qa-live ]] || { echo "Existing QA host forbidden" >&2; exit 1; }
[[ -z "$(ss -H -ltn 'sport = :2358')" ]] || { echo "Existing QA listener forbidden" >&2; exit 1; }
base=/opt/rinzler-acceptance
units=/etc/systemd/system
names=(rinzler-acceptance-api.service rinzler-acceptance-worker.service)
case "${1:-}" in
  install)
    [[ $# == 2 ]] || exit 2
    [[ -z "$(ss -H -ltn 'sport = :2359')" ]] || { echo "Target API port already occupied" >&2; exit 1; }
    package="$(realpath -e -- "$2")"
    [[ -d "$package" && "$package" == "$2" ]] || exit 1
    [[ -z "$(find "$package" \( -type f -o -type d \) \( ! -user root -o -perm /022 \) -print -quit)" ]] || { echo "Review and transfer staging package into root-owned read-only storage first" >&2; exit 1; }
    [[ "$(cat "$package/SOURCE_REVISION")" == 2c0e22905b4c54fbd47d3aa5c369368ee86ce460 ]] || exit 1
    for tree in api worker; do
      [[ -d "$package/$tree" && ! -L "$package/$tree" ]] || exit 1
      (cd "$package/$tree"; printf '%s\n' 'b97c4c223949bb1da4a57c6759ba29f5537d1cdb76a017ca222d8cebc323d526  Gemfile.academy' 'b7dbc8910043c3c71101d015a4820137cbb589c9b1ff5fa381672c3bc5c9e77b  Gemfile.academy.lock' | sha256sum -c -)
      [[ ! -e "$base/$tree" && ! -L "$base/$tree" ]] || { echo "Refusing to overwrite staged installation" >&2; exit 1; }
    done
    [[ -d "$base" && ! -L "$base" && "$(stat -c '%u' "$base")" == 0 ]] || exit 1
    [[ -z "$(find "$base" -maxdepth 0 -perm /022 -print)" ]] || exit 1
    for name in "${names[@]}"; do
      [[ -f "$package/systemd/$name" && ! -L "$package/systemd/$name" ]] || exit 1
      [[ ! -e "$units/$name" && ! -L "$units/$name" ]] || exit 1
      [[ "$(systemctl show -p LoadState --value "$name")" == not-found ]] || exit 1
    done
    [[ -x "$base/ruby/bin/ruby" && -d "$base/bundle" ]] || { echo "Reviewed Ruby and frozen bundle required" >&2; exit 1; }
    for account in rinzler-api rinzler-worker; do
      id "$account" >/dev/null
      [[ "$(id -u "$account")" != 0 ]] || exit 1
    done
    [[ -f /etc/rinzler-acceptance/acceptance.env && ! -L /etc/rinzler-acceptance/acceptance.env && "$(stat -c '%u:%a' /etc/rinzler-acceptance/acceptance.env)" == 0:600 ]] || exit 1
    [[ "$(grep -c '^RINZLER_USER_CODE_ENABLED=0$' /etc/rinzler-acceptance/acceptance.env)" == 1 ]] || exit 1
    [[ "$(grep -c '^RINZLER_USER_CODE_ENABLED=' /etc/rinzler-acceptance/acceptance.env)" == 1 ]] || exit 1
    cp -a -- "$package/api" "$base/api"
    cp -a -- "$package/worker" "$base/worker"
    for name in "${names[@]}"; do install -m 0644 -- "$package/systemd/$name" "$units/$name"; done
    systemd-analyze verify "${names[@]/#/$units/}"
    systemctl daemon-reload
    echo "PASS: staged application and unit files installed. No service started or enabled."
    echo "Complete state-path, dependency, database and isolation review before manual startup."
    ;;
  stop)
    [[ $# == 1 ]] || exit 2
    # Close API first. Preserve database, slot markers, source and logs.
    systemctl stop "${names[0]}"
    systemctl stop "${names[1]}"
    systemctl disable "${names[@]}"
    echo "PASS: new instance stopped and boot startup disabled; state retained."
    ;;
  *) echo "Usage: $0 install /absolute/root-owned-reviewed-package | stop" >&2; exit 2 ;;
esac
