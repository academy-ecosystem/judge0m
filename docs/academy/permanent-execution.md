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

## Acceptance sequence

1. Specify the service topology, exact runtime paths, persistent storage, credentials, restart policies, and operational resource budget. Provision a separate database and explicit loopback-only API. Preserve the existing working deployment.
2. Implement and review the worker's privilege boundary and its filesystem, process, and cgroup lifecycle. Review Isolate namespaces, mounts, network isolation, file and output bounds, cleanup, child processes, and recovery after interruption on the actual host. A successful functional smoke test alone is not proof of isolation.
3. Enable one worker with explicit queue and resource limits. Confirm that malformed requests, disabled options and overloads fail closed, and that failures leave no stale sandbox or inaccessible job. Test recovery without changing existing jobs or student data.
4. Run `tests/academy/user_code_acceptance.py` against the designated instance: authenticated program submission for Python 3.14, Java 21 and GCC 13 C++, compilation failure and timeout. This submits real code and must run only on a reviewed target with `RINZLER_EXECUTION_ACCEPTANCE=controlled-programs` and a private token file. The default endpoint is `http://127.0.0.1:2358`; configure the actual designated loopback endpoint explicitly.
5. Test isolation, crash recovery, concurrency and realistic load independently; record the exact revision and server conditions. Afterwards integrate the Trainer and test end-to-end before migrating users.

The functional acceptance harness is an implementation aid. Its success is neither a production-readiness claim nor approval to execute arbitrary programs.
