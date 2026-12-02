# Project Rinzler – dev.8

Version candidate: 1.13.1-rinzler.dev.8 (formerly Judge0M).
Status: experimental development, no release or deployment. GPL-3.0 and upstream attribution retained.

## Queue architecture

Academy mode uses PostgreSQL as the authoritative submission queue. Legacy mode keeps the original Resque dispatch. Redis remains in the application stack pending full Rails migration; Academy admission and worker polling do not rely on a separate Redis enqueue.

- Admission transaction takes one PostgreSQL transaction advisory lock, counts queued (1) and running (2) records and enforces MAX_QUEUE_SIZE. This includes active jobs. A full batch is rejected with HTTP 503; valid items of an admitted batch retain per-item success/error semantics.
- A saved submission is durable immediately after commit. Worker polling obtains pending IDs ordered by queued_at and id. Claim uses a row lock with SKIP LOCKED and changes state to processing in the same transaction. Concurrent workers can finish out of order.
- Duplicate claims are ignored. Automatic job retries were removed; a worker crash leaves processing records visible for recovery. A normal stop finishes the current job before exiting the loop; stop signals do not launch new work. VM tests must confirm the complete process/sandbox lifecycle.
- Queue depth and running count are reported by /workers. Availability, idle and paused counts are unknown in this implementation. API result polling bypasses the legacy result cache in Academy mode.
- Migration adds a queue index. Run migrations before API/worker startup. Do not mix Academy and legacy workers on the same DB or reuse production records. Use a clean test database.
- Interrupted processing jobs are inspected with deploy/academy/queue-report.rb (read-only). Never blindly retry an interrupted submission or clear dirty slot files. Stop all workers, verify sandbox cleanup and independently review interrupted jobs before marking them failed. Automatic crash reconciliation, worker heartbeats, and per-student quotas remain future work.

## Verified local evidence

Ruby 3.3.8, standalone tests/academy/submission_queue_test.rb:
6 runs, 20 assertions, 0 failures, 0 errors, 0 skips.
Local reconstructed files matched remote Git blobs:
- lib/academy/submission_queue.rb 597525a66c11ae30c2bebcefe5dc368545b60d3d
- tests/academy/submission_queue_test.rb 491c726c8632a0d7407b714e7627f3e081c32f26

These tests use an in-memory adapter double; they do not prove PostgreSQL transaction or lock behavior. The hosted backend contract now includes real PostgreSQL admission/claim/capacity checks. Hosted CI success, full Rails boot, dependency lock, concurrent PostgreSQL behavior and native sandbox tests are not confirmed.

## VM acceptance plan (next stage)

Prepare one disposable AMD64 Ubuntu Server 26.04 LTS virtual machine (Hyper-V or VirtualBox), suggested 4 vCPU, 8 GiB RAM, 50 GiB disk. Use NAT, no forwarded public API ports, no shared host folders, no production secrets, no production runner, and take a clean snapshot. This is a starting configuration, not a measured capacity requirement.

1. Record OS, cgroups v2, systemd and architecture. Review exact Isolate upstream commit and build packages. Resolve Ruby 3.4/Rails 8.1 dependency bundle and record lockfile.
2. Build target runtimes and run trusted fixtures. Prepare clean local PostgreSQL/Redis services and apply migrations. Enable only tested language IDs; use consistent environment variables on both processes.
3. Review worker filesystem operations and least-privilege requirements before running Isolate. Do not grant blanket sudo access, expose host cgroup root or run student submissions. Use deploy/academy/check-host.sh and reviewed native setup. Current entrypoints are explicitly gated with RINZLER_VM_TEST_ONLY=1; this flag alone is not a security guarantee.
4. Verify single worker, trusted Python/Java/C++ API round trips, terminal statuses, cleanup, timeout/memory accounting and queue transitions. Then verify multiple workers, concurrent admission, graceful shutdown, crash inspection and quarantine/recovery. Record results with exact commit, OS and dependency versions.
5. Review network/filesystem isolation independently before enabling any untrusted student code. Capacity tests and stable release gates follow. Do not deploy to Academy infrastructure or integrate Universal Trainer until acceptance.

No VM has been accessed or provisioned yet. Rinzler remains an internal execution dependency of Universal Trainer. Existing directory/env names are retained for compatibility; legacy Dockerfiles are reference-only. Current source metadata, README, CI name and native version defaults use Rinzler.
