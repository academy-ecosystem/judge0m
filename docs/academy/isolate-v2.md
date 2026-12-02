# Isolate 2.x migration (dev.2, experimental)

This change ports the worker source to aggregate cgroup accounting. It requires a modern Isolate, and is intentionally incompatible with the legacy runtime image. The root Compose file still uses the upstream 1.13.1 image as a baseline only; it does not contain these worker changes.

## Decisions

* Isolate 2.7 candidate: the upstream manual requires unified cgroups v2 and systemd delegation; --cg-timing and --no-cg-timing were removed in 2.0. All runs use --cg and --cg-mem; per-process limit options are rejected.
* Do not expose a writable host-wide cgroup mount or use production Academy Runner. Use a disposable dedicated VM, with systemd isolate.service and an appropriately configured box_root, before attempting worker deployment.
* One worker pool per box_root; all worker processes must share the same private persistent JUDGE0_SLOT_DIR (default /api/tmp/isolate-slots). JUDGE0_BOX_COUNT defaults to 32, must not exceed the actual configured Isolate box count. Slots are bounded, held by flock, and quarantined after failed initialization, interrupted jobs or failed cleanup. Do not remove lock files while any worker is running. Recovery requires stopping all workers, independently verifying and cleaning the affected boxes, then clearing only the corresponding dirty markers.
* Worker treats missing metrics, unexpected exit statuses and sandbox failures as internal errors. Cleanup delegates filesystem removal to Isolate.
* No API or runtime compatibility claim before integration testing. Registry and Ruby/Rails migration are separate steps. No deployment, release, or merge to Universal Trainer.

## Compile-only check

Resolve the official 2.7 release to a full commit SHA from upstream and review it first. Do not use an unverified moving ref. Run the following in a disposable build environment from repository root (no privileged flags needed):

```bash
export ISOLATE_REF=<verified-40-character-commit-sha>
docker build -f deploy/academy/Dockerfile.isolate-build --build-arg UBUNTU_VERSION=24.04 --build-arg ISOLATE_REF="$ISOLATE_REF" .
docker build -f deploy/academy/Dockerfile.isolate-build --build-arg UBUNTU_VERSION=26.04 --build-arg ISOLATE_REF="$ISOLATE_REF" .
ruby -c app/jobs/isolate_job.rb
ruby tests/academy/sandbox_slots_test.rb
```

The Dockerfile is a compilation probe only, not a deployable Judge0M image. Ubuntu image digests, package locks and exact upstream SHA still need to be recorded for a reproducible release.

## Pending acceptance

- Both compilation probes and slot unit tests.
- Verify official Isolate 2.7 installation on clean Ubuntu VMs, with delegate and controllers available.
- Verify actual box paths, cleanup behavior, init failures, metrics for timeout/OOM and compiler error, process termination and concurrent jobs.
- End-to-end API and Python/Java/C++ tests on a locally built worker image.
- Security review of remaining shell operations and worker permissions. Quarantined slot exhaustion must be observable and recovery documented.
- No production usage until independent security and load gates pass.

References: https://www.ucw.cz/isolate/isolate.1.html ; https://github.com/ioi/isolate/blob/master/NEWS .

## Evidence recorded 2026-11-30

The standalone Ruby slot tests ran locally on Ruby 3.3.8: 5 tests, 7 assertions, 0 failures, 0 errors, 0 skips. The two tested files were matched to GitHub blob IDs 3d82aec1f1e61f7c23043fffeeaf71dac0de6676 and 285fce83d97e43a953aa4c53bcafb0fb7e76db8d. Docker and external Git access were unavailable in that environment, so no Isolate build, worker integration or sandbox execution was tested.

## Hosted native worker candidate (2026-12-02)

The official upstream tag v2.7 resolves to commit `8f185bb37f3f23e29b33b0c7727c91c13429abe3`; the Makefile and NEWS identify version 2.7. The native worker smoke workflow builds that exact revision on a disposable GitHub-hosted Ubuntu 24.04 VM, starts the upstream systemd cgroup keeper, and uses the existing native worker with a new PostgreSQL/Redis environment and one slot. No API listener is started, admission remains closed, and a single repository-controlled C++ fixture is inserted into the empty disposable database. It checks output, terminal status, resource accounting, drained queue, graceful shutdown, and slot cleanup. No production credentials, shared Academy VPS, student code, or self-hosted runner are used. The CI runner account can have administrative access on the ephemeral VM; this does not establish a production privilege boundary. Record actual CI results before claiming acceptance. Python/Java native execution and independent isolation review remain pending.

## Native worker smoke evidence and multilanguage follow-up

GitHub-hosted CI run [46961446126](https://github.com/academy-ecosystem/rinzler/actions/runs/46961446126), revision `dbb8c8a20bed5b3270e5ca30a9119d5306d3da29`, completed successfully on 2026-12-02. The one trusted GCC 13 C++ fixture, resource accounting, queue drain, graceful shutdown, and clean single sandbox slot passed the scripted assertions. The separate closed-admission API smoke run [46959173692](https://github.com/academy-ecosystem/rinzler/actions/runs/46959173692) also passed. These are separate hosted VM tests; no production deployment or general API-to-worker acceptance is implied.

The next worker smoke revision extends the same disposable environment to checksum-pinned Python 3.14.10, OpenJDK 21, and GCC 13, with seven sequential trusted cases: three stdin/stdout tests, Python without stdin, C++ compile error, Python timeout, and incorrect output. The API remains closed and no student code is accepted. Actual multilanguage results remain pending. A separate integrated API-to-worker test, independent security review, recovery tests, and load tests remain necessary.
