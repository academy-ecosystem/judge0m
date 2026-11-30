# Judge0M dev.3 – Ubuntu build foundation

Status: build preparation, not a released or deployable Judge0M service.

## Architecture decision

Use a dedicated AMD64 Ubuntu 26.04 LTS VM with native systemd/cgroups v2 for the worker and Isolate. Keep Ubuntu 24.04 LTS as a compatibility target. The API and queue may be containerized separately once the application stack is migrated. The toolchain image in this change is a compile-and-test environment, not the final worker or API image.

| Component | Ubuntu 26.04 | Ubuntu 24.04 |
| --- | --- | --- |
| Python from distro | 3.14 | 3.12 (compatibility baseline) |
| GCC from distro | 15 | 13 (compatibility baseline) |
| Java | OpenJDK 21 and 25 | OpenJDK 21 and 25 |
| Ruby/Bundler | distro packages for probes | distro packages for probes |
| Isolate candidate | 2.7 | 2.7 |

Python 3.13 and GCC 15 on 24.04 are still planned; portable version-specific builds and application integration will be addressed in language milestones. Do not silently change existing Judge0 language IDs. Package patches may change; each successful toolchain build records exact installed versions in /opt/judge0m/evidence/packages.tsv. Before stable release, lock the image digest, package repository snapshot, source SHA and artifact checksums.

References:
- https://packages.ubuntu.com/resolute/python3.14
- https://packages.ubuntu.com/resolute/g++-15
- https://ubuntu.com/developers/docs/reference/availability/java/
- https://github.com/ioi/isolate/blob/master/NEWS

## Checks possible without a dedicated VM

The academy-development workflow uses only GitHub-hosted runners and has read-only contents permission. It runs syntax checks, standalone Ruby tests, and both toolchain images' trusted fixtures. It does not execute submitted code, use host cgroup mounts, or run privileged containers. Fork Actions may need enabling by the repository owner. Workflow result remains unverified until a successful run is observed.

Manual build checks after reviewing Isolate 2.7 source and resolving its full 40-character commit SHA:

```bash
export ISOLATE_REF=<reviewed-sha>
bash deploy/academy/build-matrix.sh
```

The Isolate compile probe does not execute a sandbox. The toolchain test runs only fixed repository-owned Python/Java/C++ fixtures. This is not a security or capacity test.

## Dedicated VM acceptance

Suggested starting configuration (engineering estimate, not a benchmark): AMD64 KVM VM, 4 vCPU, 8 GB RAM, 50 GB SSD, Ubuntu Server 26.04 LTS, systemd as PID 1, no production secrets, database replicas or Academy runner. Ubuntu 24.04 verification may use a second disposable VM or a reimage after evidence has been saved. Keep API loopback-only and no public database ports. Verify host-level egress policy before any untrusted workloads. Do not install on the existing Academy VPS.

After installing verified Isolate and toolchains on the disposable VM, run:

```bash
bash deploy/academy/check-host.sh
```

The script is read-only and returns nonzero if any check fails. Real sandbox invocation is intentionally omitted until native deployment, least privilege and secrets handling are reviewed. Capacity testing for 16/36/72 students is postponed until API, queue, resource bounds, restart and isolation tests pass.

## Local evidence

On 2026-11-30, the three shell scripts were reconstructed locally and verified against GitHub blob IDs:
- build-matrix.sh: d1621225c05eb14dd40954166b164cfd26db35eb
- check-host.sh: f649219bfb448cb50b855981a4d6e1f602f36598
- toolchain_smoke.sh: e50adf9d4e853e23dac0aadd87fbc19aad21de54

All passed bash -n. Preflight correctly returned exit 1 on the non-target environment (5 missing requirements: target OS, systemd, Isolate, service and cgroup root). Unsupported Ubuntu 22.04 returned exit 1 before running any toolchain. Docker is unavailable locally. No Ubuntu image, modern Isolate sandbox or API was executed locally.

## Remaining work

dev.4: supported Ruby/Rails migration, regenerated lockfile, header-only mandatory auth, secret-safe startup, persistent registry migrations and API regression. dev.5–7: versioned language profiles, language IDs and full sandbox verification. The existing root Compose remains a legacy reference and must not be used to claim dev.3 support. Universal Trainer is unchanged.
