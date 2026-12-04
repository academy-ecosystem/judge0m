# Persistent Rinzler execution instance

This document records the transition from the existing fixed-fixture Host QA service to a persistent instance that can execute submitted programs. The current Host QA service supports a fixed allowlist; passing its tests does not establish that arbitrary code is safe. Do not enable external or student submissions until the target deployment and isolation have been verified.

## Current evidence and gaps

- Host QA uses PostgreSQL admission, a single native worker, and Isolate. The fixed compile-once candidate passed 16/16 controlled cases on the VPS. This covers the tested programs and machine at the time of the test.
- Academy user-code admission now requires `RINZLER_USER_CODE_ENABLED=1`; it remains closed by default. This switch is an explicit operational gate, not evidence that the worker is safe. API-only and fixed-fixture Host QA restrictions remain in force.
- `IsolateJob` contains a candidate general-purpose execution path and checks reviewed runtime profiles, but the native entrypoint is gated for VM acceptance. Academy-mode file setup, reset, and removal now use the worker's own filesystem access without sudo. The worker uses a private host control directory and requires an explicit root-owned `JUDGE0_BOX_ROOT` matching the Isolate configuration. Existing boxes are quarantined instead of reinitialized. The Isolate binary must support a non-root caller, the worker must be able to traverse the box root, and the pool and lock directory must be exclusive. Actual access permissions, box ownership and sandbox lifecycle remain to be verified on the target host; failures remain closed.
- The default catalog uses `/usr/bin/g++-15`. The optional fixed `RINZLER_TOOLCHAIN_LAYOUT=vps-ubuntu24` selects `/usr/local/judge0m/gcc/15.3.0/bin/g++`, `/usr/bin` binutils and the same static runtime flags as the validated Host QA. API, seeding and worker must use the same setting. This selection does not accept a client-supplied path. Verify the installed compiler and its libraries before enabling it.
- Academy-mode compilation and execution no longer add the entire host `/etc` directory. Only the fixed Java configuration directory for the chosen supported JDK can be mounted read-only and noexec. The normal Isolate default mounts still require host-specific review; the functional `/etc/shadow` check alone is not a full isolation audit.
- An executable group API currently handles only two fixed reviewed cases. It is not a general-purpose compile-once API for user programs.
- The existing QA API container and worker are linked to an existing database and Trainer service. Preserve them and their configuration during any cutover. Use a distinct database and service credentials for a new persistent installation; plan migration and rollback before switching clients.

## Proposed dedicated acceptance topology

These are proposed settings for a reviewed isolated AMD64 Ubuntu VM, not deployed infrastructure. The existing VPS QA service and its Trainer connection must remain untouched. Do not copy its secrets, database, Redis instance or Isolate pool.

| Component | Candidate configuration |
| --- | --- |
| API | 127.0.0.1:2359; separate unprivileged service identity |
| Worker | one dedicated unprivileged worker; exclusive Isolate box root and private persistent slot directory |
| Database | new PostgreSQL database rinzler_acceptance, dedicated login rinzler_acceptance |
| Redis | separate authenticated loopback instance on port 6381; not the existing QA Redis |
| Initial profiles | 1401 (Python 3.14), 1501 (Java 21), 1701 (GCC 13 / C++17); verify exact binaries before seed |
| Admission | RINZLER_USER_CODE_ENABLED=0 initially; controlled programs only after host review |
| Queue | MAX_QUEUE_SIZE=4; one worker; JUDGE0_BOX_COUNT=1; review CPU, wall, memory, process and output limits against acceptance harness |
| Runtime | RINZLER_VM_TEST_ONLY=1, JUDGE0_RUNTIME_CATALOG=academy; API and worker use the same reviewed revision and resolved lockfile |

Before deployment: verify the reviewed lockfile from the successful CI artifact, OS/runtime paths, separate service identities and credentials, exclusive Isolate pool, database ownership, available memory/disk and unused loopback port. Provision and migrate only the new database. Explicitly verify that the API rejects submissions while admission is closed. Review worker privilege boundaries before starting it. Record exact configuration and service logs without secrets. Do not install or start anything on the existing QA host automatically.

The configuration-only regression tests are run in CI with `python3 deploy/academy/acceptance-preflight.py --self-test`. On the dedicated VM, load the private operator-reviewed environment, keep `RINZLER_USER_CODE_ENABLED=0`, and invoke `python3 deploy/academy/acceptance-preflight.py` as the dedicated non-root worker. The script checks required settings, credential shape and separation, directory ownership, executable paths and lockfile presence without changing state or starting services. It does not validate credential entropy, actual database/Redis identity, open ports, lockfile provenance, exclusive Isolate ownership or isolation; those remain explicit operator checks. The lockfile artifact from CI run 46955130421 (artifact 15646815279) is available for review; do not assume it is approved or installed.

## Preparing the private configuration

Run the following on the designated isolated Ubuntu VM, as its non-root operator, from the reviewed checkout. Do not use the shared Academy VPS for this acceptance.

```bash
python3 deploy/academy/prepare-acceptance.py --output "$HOME/rinzler-acceptance-config"
```

This creates a new 0700 directory containing `acceptance.env` and `acceptance.token` (0600), with five independently generated service credentials. Existing directories are rejected; re-running the generator never rotates or overwrites credentials. The generator does not provision PostgreSQL, Redis, users, Isolate, systemd or the API. Review the environment and replace the candidate box-root path only with the verified root on the isolated VM. Provision a new database/role and dedicated authenticated Redis from the generated credentials, without passing secrets in command-line arguments or logs. Use the same reviewed configuration for the API, worker and database seeding. The operator must install the reviewed dependency bundle and validate the actual isolation setup.

Before opening admission, with the reviewed environment loaded into the process and the operator running as the dedicated non-root worker:

```bash
python3 deploy/academy/acceptance-preflight.py
bash deploy/academy/check-host.sh
```

Do not start the worker if a preflight check fails. Verify service identities, ports, database and Redis ownership, Isolate pool exclusivity and resource limits independently. The proposed defaults are for controlled acceptance only; the maximum resource settings are candidate limits, not measured safe production limits.

After the independent host isolation review, the operator may enable controlled acceptance on the separate instance and run:

```bash
RINZLER_EXECUTION_ACCEPTANCE=controlled-programs \
RINZLER_ACCEPTANCE_URL=http://127.0.0.1:2359 \
RINZLER_ACCEPTANCE_TOKEN_FILE=/absolute/private/acceptance.token \
python3 tests/academy/user_code_acceptance.py
```

The token file must be owned by the operator and mode 0600. The sample path is a placeholder. Close admission after testing, stop the acceptance worker gracefully, inspect queue and sandbox state, and retain evidence. Do not switch Trainer traffic or enable student access until independent isolation, recovery and load acceptance have passed. Rollback affects the new instance only.

## Acceptance sequence

1. Specify the service topology, exact runtime paths, persistent storage, credentials, restart policies, and operational resource budget. Provision a separate database and explicit loopback-only API. Preserve the existing working deployment.
2. Implement and review the worker's privilege boundary and its filesystem, process, and cgroup lifecycle. Review Isolate namespaces, mounts, network isolation, file and output bounds, cleanup, child processes, and recovery after interruption on the actual host. A successful functional smoke test alone is not proof of isolation.
3. Enable one worker with explicit queue and resource limits. Confirm that malformed requests, disabled options and overloads fail closed, and that failures leave no stale sandbox or inaccessible job. Test recovery without changing existing jobs or student data.
4. Run `tests/academy/user_code_acceptance.py` against the designated instance: authenticated program submission for Python 3.14, Java 21 and GCC 13 C++, compilation failure and timeout. This submits real code and must run only on a reviewed target with `RINZLER_EXECUTION_ACCEPTANCE=controlled-programs` and a private token file. The acceptance harness now requires the explicitly configured endpoint `http://127.0.0.1:2359` and an explicitly configured private, operator-owned regular token file outside the existing Host QA directory. Port 2358 is reserved for existing QA.
5. Test isolation, crash recovery, concurrency and realistic load independently; record the exact revision and server conditions. Afterwards integrate the Trainer and test end-to-end before migrating users.

The functional acceptance harness is an implementation aid. Its success is neither a production-readiness claim nor approval to execute arbitrary programs.

## Hosted VM execution evidence (2026-12-02)

- Closed-admission Rails API, PostgreSQL and Redis: [46959173692](https://github.com/academy-ecosystem/rinzler/actions/runs/46959173692), PASS.
- Native worker, pinned Isolate 2.7 and one C++ fixture: [46961446126](https://github.com/academy-ecosystem/rinzler/actions/runs/46961446126), PASS.
- Native worker, seven trusted cases across Python 3.14.10, Java 21 and GCC 13, including compilation failure, timeout and wrong answer: [46962692284](https://github.com/academy-ecosystem/rinzler/actions/runs/46962692284), PASS. All used a single disposable hosted VM, no API admission, clean slot and drained queue.
- Integrated acceptance candidate: after the seven database fixtures, the same ephemeral VM starts the actual API bound to 127.0.0.1:2359 with a fresh private token and explicitly enabled admission only for the API process. The existing controlled-program acceptance harness runs nine assertions (eight submissions and authentication); the API is then stopped, the port is checked closed, submission count and queue are verified, and the worker is stopped with slot cleanup checks. This candidate uses no production credentials, external listener, self-hosted runner or student submissions. Results pending. Hosted CI does not certify target-host isolation, privilege boundaries, recovery or production capacity.

## Integrated and recovery acceptance (2026-12-03)

- Hosted integrated acceptance [47038505201](https://github.com/academy-ecosystem/rinzler/actions/runs/47038505201), revision `f6882a2720231dbfa12cce89c0563446420e2d57`: PASS, including seven native fixtures, nine HTTP acceptance assertions, 15 persisted submissions, drained queue, closed API listener, worker shutdown and clean sandbox slot.
- Recovery candidate: with the worker stopped, the same ephemeral VM opens only its loopback API and enqueues four fixed trusted submissions (Python/Java/C++). The fifth must be rejected at the queue capacity. The API is stopped and restarted with admission closed; all four original submission tokens must still identify pending jobs. Starting the worker must finish all four with the expected output while admission stays closed. Verify 19 total rows, no remaining pending/running rows, clean slot and service shutdown. No shared server, student submissions or production credentials are used.
- These new checks cover orderly service restart and bounded durable queue recovery. They do not prove recovery of an interrupted running job, database crash durability, host reboot behavior, security isolation or production throughput. Abrupt termination and orphaned running jobs require separate acceptance and an explicit reconciliation policy; no automatic retry is authorized. Results of the restart candidate are pending.

## Orderly restart evidence and crash containment candidate

- Hosted restart/backpressure acceptance [47055923174](https://github.com/academy-ecosystem/rinzler/actions/runs/47055923174), revision `b9dbae36cb341cfd2c0a59103bb2b7c316e6d125`: PASS, including previous 16 functional checks, four durable queued submissions, admission rejection at capacity, restart with admission closed, all original jobs completed and clean shutdown (19 persisted rows).
- The native worker now takes a single-process pool lock and checks sandbox directory/slot state before claiming work and after each job. Startup refuses interrupted running rows or existing/dirty/locked sandbox slots. Pending jobs are preserved if recovery is required. This is scoped to the exclusive native acceptance pool, not a distributed worker lease or shared-host coordinator.
- Hosted crash candidate queues two fixed Python programs, starts the worker with admission closed, observes the first program's private stdout sentinel and dirty sandbox, then sends SIGKILL to the known CI worker PID. The interrupted job must remain running for operator review; the independent pending job must stay queued. Restart must fail with an explicit recovery-required diagnostic. The VM is discarded with the quarantined box intact. No automatic replay, marker clearing or cleanup of an interrupted sandbox is attempted. This demonstrates containment only if the new CI passes. Operator-assisted reconciliation, verification of child process termination, and resumption after safe cleanup remain separate acceptance work.

## Crash containment evidence and explicit reconciliation candidate

- Hosted crash containment [47059985526](https://github.com/academy-ecosystem/rinzler/actions/runs/47059985526), revision `99b3c1acf26a2b27c29b413967652e66558ecc56`: PASS, including a confirmed active fixture, SIGKILL, preserved running/pending rows and refusal to restart the worker with a quarantined pool.
- The next hosted CI candidate explicitly reconciles that same controlled crash under the exclusive pool lock and with admission closed. It requires the exact two saved tokens, one running row, one pending row, one dirty slot and the expected Isolate box. It waits for the bounded fixture's cgroup to report no live processes, calls official Isolate cleanup, verifies removal of the box and cgroup, marks only the interrupted row as status 13, and clears the locked marker after the database transaction commits. The original pending token must complete after worker restart; the interrupted token must remain terminal. The full three-language API acceptance runs again and 29 persisted rows, one interrupted error and an empty queue are checked. Results pending.
- This is a deliberately narrow hosted CI reconciliation harness, not a production operator command. It refuses ambiguous or partial crash states and does not retry interrupted programs. A failure during reconciliation may require additional manual review; the guard remains fail-closed. Private orphaned control-directory cleanup, arbitrary crash-state handling, actual target-host privilege review and load acceptance remain outstanding. No production service or Trainer connection is modified.

## Crash reconciliation evidence and classroom load baseline (2026-12-03)

- Hosted crash reconciliation [47080391514](https://github.com/academy-ecosystem/rinzler/actions/runs/47080391514), revision `ebe99c6c78ae00d1d45ebcb5389c367036ade07a`: PASS, including verified empty cgroup, official cleanup, preserved interrupted token with status 13, resumed pending token, repeated three-language acceptance, 29 persisted rows and clean shutdown. This remains a controlled hosted fixture, not a generic production recovery utility.
- Classroom baseline candidate: four successive waves of 5, 10, 20 and 30 simultaneous clients (65 fixed mixed-language jobs), one native worker, one Isolate slot, PostgreSQL capacity four including running jobs. Clients retry only explicit queue-full HTTP 503 responses with bounded backoff; ambiguous failures fail the test. Each accepted token must be unique and yield the exact expected output. Queue sampling checks configured bounds and final drain; the database must contain exactly 94 rows after all earlier scenarios and 65 successful load jobs. A JSON artifact records admission latency, end-to-end p50/p95/max, throughput, retry counts, sampled queue depth and per-job sandbox CPU/wall/memory. Results pending.
- Measurements reflect tiny controlled programs and GitHub-hosted Ubuntu 24.04 with two Rails threads. They do not measure actual VPS resource budgets, larger programs, fairness across users, or multiple workers. Sandbox memory is reported per execution, not total host RSS or compiler peak. Establish this baseline before changing queue capacity or worker architecture. Production admission remains closed.

## Classroom acceptance target: 16 clients

Baseline [47091888973](https://github.com/academy-ecosystem/rinzler/actions/runs/47091888973), revision `0d7fdc3d2364f7e29a263f993594ab4cebee30dc`: 65/65 PASS, all prior regression scenarios passed, 94 persisted rows and drained queue. The 30-client wave took 10.341 s with end-to-end p95 9.601 s and 234 explicit capacity rejections followed by successful retries.

The selected next classroom target is one wave of 16 simultaneous clients and capacity 16 (including the active job), retaining one native worker and one Isolate slot. All 16 must finish successfully with distinct tokens and zero admission retries; verify 45 total rows including preceding regression scenarios, queue drain and clean shutdown. Earlier recovery tests retain capacity four. This setting is applied only in hosted CI for the classroom wave; no target VPS configuration or production default has changed. Results pending. After acceptance, move to expanded security tests instead of increasing the classroom concurrency target.

## Classroom acceptance evidence and security baseline candidate

- Selected 16-client classroom acceptance [47095202549](https://github.com/academy-ecosystem/rinzler/actions/runs/47095202549), revision `f4827608f9c764461ffbd3735054b45ccb8fc462`: 16/16 PASS, capacity 16, one worker and slot, zero admission retries, 45 persisted rows, clean shutdown. Elapsed 9.454 s, admission p50/p95 0.122/0.173 s, end-to-end p50/p95 6.825/9.079 s, throughput 1.692 jobs/s, maximum reported sandbox memory 58304 KiB. These are hosted VM observations, not target-VPS performance guarantees.
- Security baseline candidate: after the existing functional, recovery and classroom acceptance scenarios, the hosted loopback API rejects unauthenticated writes, unknown languages, optional execution capabilities, requests above configured limits, insufficient Java resource budgets, synchronous and batch submissions. Nineteen rejection checks must create no jobs. Eight bounded Python fixtures check synthetic environment isolation, per-job scratch-file isolation, wall-clock timeout, bounded memory allocation, file/output size limits and subsequent normal execution. The existing suite also checks CPU timeout and host-loopback network isolation. Require 53 persisted rows, no new infrastructure errors, an empty queue, clean slot and service shutdown. Results pending.
- This suite is a baseline for controlled fixtures. It does not certify the full filesystem/mount surface, actual process-count enforcement, compiler-stage resource bounds, external network isolation, request-body size limits, tenant authorization or the dedicated target host. These require additional review and controlled acceptance before untrusted student access. No production service, secret or Trainer connection is modified.

## Host-side bounded output capture

Security run [47097551930](https://github.com/academy-ecosystem/rinzler/actions/runs/47097551930) failed after 25 of 27 checks. The fixed stdout probe wrote 8192 bytes with max_file_size=4 KiB and returned accepted; the test stopped before measuring returned bytes. The existing host-side redirected output is outside the sandbox file-size boundary.

Academy worker now drains stdout and stderr through bounded host-side pipes, retaining at most min(max_file_size * 1024, 65536) bytes per stream. The remaining bytes are discarded while the sandbox continues under existing CPU and wall limits. Overflow yields runtime-error status 11 and an explicit message, including when the actual process exit code is zero. Compiler diagnostics use the same bounded capture with the configured maximum file limit and a 64 KiB ceiling; diagnostic overflow yields compilation error. Legacy execution retains its previous redirection path. Capture files remain private and the existing Isolate cleanup path is preserved.

The extended regression tests require exact 4 KiB retained prefixes for stdout, stderr and merged output overflow, acceptance at the exact limit, subsequent normal execution, 56 total persisted rows and clean shutdown. Results pending. The 64 KiB per-stream hard cap is a proposed Academy execution contract, not a change to the live QA service. This bounds retained output storage and in-memory reads; it does not eliminate the cost of draining discarded bytes, prove a total filesystem quota, or certify arbitrary-code execution on a permanent host.

Output capture regression [47108669686](https://github.com/academy-ecosystem/rinzler/actions/runs/47108669686) failed in the fifth native fixture (C++ compile error). Downloaded worker log artifact 15718674360 identified Encoding::UndefinedConversionError. Capture files and pipes now use binary mode and Academy reads retained output as raw bytes for Base64 serialization. Four byte-level unit tests cover non-ASCII diagnostics with a nonzero exit, truncation within a multibyte character, separate streams, exact and zero limits. CI runs them before building the VM toolchains. Integrated retest pending; security acceptance remains open.
