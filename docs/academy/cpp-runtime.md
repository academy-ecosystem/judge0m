# Judge0M dev.7 – C++ Core

Status: implementation in draft PR, local catalog tests and compiler harness probe passed. Target compiler and integrated sandbox acceptance remain pending.

## Profiles

| IDs | Toolchain | Standard modes | Target |
| --- | --- | --- | --- |
| 1601 / 1602 / 1603 | GCC 15 | C++17 / C++20 / C++23 | Ubuntu 26.04 |
| 1701 / 1702 / 1703 | GCC 13 | C++17 / C++20 / C++23 | Ubuntu 24.04 compatibility |

The GCC 13 compatibility profiles have distinct IDs so a selected GCC 15 profile is never silently downgraded. The original Judge0 IDs 52–54 are preserved and archived in Academy mode. GCC 15 on Ubuntu 24.04 remains a planned optional portable toolchain, not implemented here.

The commands use the version-specific /usr/bin/g++ executable, explicit ISO dialect, -O2, -Wall, -Wextra, -pedantic-errors, UTF-8 input/execution character sets, main.cpp and ./main. Warnings are diagnostic; ISO constraint errors are rejected. GNU extensions are intentionally outside these teaching profiles. C++23 support depends on actual GCC/libstdc++ feature coverage; no claim of complete C++23 conformance. Package patches are recorded in the toolchain package inventory; release requires pinned package versions, base digest and repository snapshot. No compiler flags from submissions in Academy mode.

## Resources

Initial minimum execution memory: 65536 KiB (64 MiB); minimum process/thread quota: 8. Existing profile validation applies these bounds to submission defaults and rechecks them before execution. Compile-time limits are the common configured maxima. Limits are engineering starting values pending Isolate and workload measurements. Archive upload remains disabled; the trusted local header fixture does not authorize multi-file student projects.

## Verified local tests

Local environment: Ruby 3.3.8, GCC 14.2.0 (Debian).
- Runtime catalog tests: 9 runs, 41 assertions, zero failures, errors or skips.
- C++ smoke harness: 24/24 trusted fixtures passed using the explicit --probe-compiler /usr/bin/g++-14 override against GCC 15 profile definitions. Each standard exercised stdin/stdout, Unicode, STL/algorithms/references, RAII/pointers, trusted local header, standard-specific feature, compiler error and nonzero exit.
- This proves the harness works on local GCC 14; it is not acceptance of GCC 13, GCC 15 or Isolate.
- Reconstructed local files were verified against remote Git blob hashes: config/academy/runtime_profiles.json ee0e7e81327948bfe1bac5d90b621cec984aa712; lib/academy/runtime_catalog.rb a0fd79c8645683768cff411d9573dfe915f977fa; tests/academy/runtime_catalog_test.rb d613441cc8351cd4d4088824556eaacf8b2dd692; tests/academy/cpp_runtime_smoke.py e4bd1f564f25ff1813685e3d14bd39eed0d4bc4a.

## CI / remaining gates

The Ubuntu matrix builds and tests exact installed major versions with no compiler substitution. Trusted fixtures run again in network-disabled containers. The Rails contract covers a mixed language registry, historical C++ ID, resource validation and inactive compiler rejection. No successful hosted CI result has been confirmed. Docker is unavailable in the local test environment. Full backend dependency resolution and native worker integration are pending.

Next dev.8: queue admission, durable submission lifecycle, worker startup/shutdown, consistent runtime selection, and isolated VM acceptance runbook. First real sandbox/host integration requires a dedicated disposable Ubuntu 26.04 VM. No stable release, deployment or Universal Trainer changes.

References: https://gcc.gnu.org/projects/cxx-status.html ; https://gcc.gnu.org/gcc-15/changes.html ; https://packages.ubuntu.com/resolute/g++-15 ; https://packages.ubuntu.com/noble/g++-13 .
