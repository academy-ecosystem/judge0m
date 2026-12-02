#!/usr/bin/env bash
# Read-only host validation. Does not install packages or modify system settings.
set -euo pipefail
failures=0
check() {
    local label=$1; shift
    if "$@" >/dev/null 2>&1; then
        printf 'PASS: %s\n' "$label"
    else
        printf 'FAIL: %s\n' "$label" >&2
        failures=$((failures+1))
    fi
}
os_supported() {
    local ID= VERSION_ID=
    . /etc/os-release
    [[ "$ID" == ubuntu && ( "$VERSION_ID" == 24.04 || "$VERSION_ID" == 26.04 ) ]]
}
cgroups_v2() { [[ "$(stat -fc '%T' /sys/fs/cgroup)" == cgroup2fs ]]; }
controllers_available() {
    local controllers
    controllers=$(cat /sys/fs/cgroup/cgroup.controllers) || return
    for controller in cpu memory pids; do
        [[ " $controllers " == *" $controller "* ]] || return 1
    done
}
isolate_version() { isolate --version 2>&1 | grep -Eq '(^|[^0-9])2\.7([.]|[^0-9]|$)'; }
isolate_cgroup() {
    local cg
    cg=$(isolate --print-cg-root) || return
    [[ "$cg" == /sys/fs/cgroup/* && -d "$cg" && -r "$cg/cgroup.controllers" ]] || return 1
    local controllers
    controllers=$(cat "$cg/cgroup.controllers") || return
    [[ " $controllers " == *" memory "* && " $controllers " == *" cpu "* ]]
}
check 'Ubuntu 24.04 or 26.04' os_supported
check 'AMD64 host' test "$(uname -m)" = x86_64
check 'systemd PID 1' test "$(ps -p 1 -o comm=)" = systemd
check 'unified cgroups v2' cgroups_v2
check 'CPU, memory and PIDs controllers' controllers_available
check 'Isolate 2.7' isolate_version
check 'Isolate systemd service' systemctl is-active --quiet isolate.service
check 'Isolate cgroup root' isolate_cgroup
check 'Ruby present' command -v ruby
check 'Python present' command -v python3
check 'Java present' command -v javac
check 'C++ present' command -v g++
printf 'Host checks failed: %s\n' "$failures"
printf 'Read-only preflight cannot certify sandbox security.\n'
(( failures == 0 ))
