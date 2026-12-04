# Rinzler Alpha 1 Candidate — deployment acceptance

Status: source candidate frozen; hosted baseline accepted; permanent host and Trainer integration not accepted.

## Frozen source evidence

- Candidate branch: `release/rinzler-alpha.1-candidate`.
- Exact accepted execution revision: `7f695efa3cfb79049b93368bdf3deed99f0cae6f`.
- [Hosted acceptance 47111307099](https://github.com/academy-ecosystem/rinzler/actions/runs/47111307099): PASS. Four capture unit tests, 19 API rejection checks, 11 security execution fixtures, 16 simultaneous clients, crash containment/reconciliation and all preceding regression scenarios. 56 persisted rows, empty queue, clean slot and service shutdown. Classroom wave 10.981 s, zero retries, admission p95 0.196 s, end-to-end p95 10.652 s.
- Native runtime version remains `1.13.1-rinzler.dev.8`; the Alpha 1 Candidate label identifies the reviewed source snapshot, not an already published release or deployed version.
- The accepted run retained logs and load report (artifact 15723386684), but not its resolved dependency lockfile. A follow-up integrated CI retains the exact lockfile on success. A deployable revision must be pinned to that successful follow-up commit and its own reviewed artifact, not assumed interchangeable with the frozen source snapshot.

## Dedicated host candidate

| Component | Selected starting configuration |
| --- | --- |
| Host | Separate reviewed AMD64 Ubuntu 24.04 VM, suggested 4 vCPU / 8 GiB / 50 GiB, subject to resource review |
| API | 127.0.0.1:2359, dedicated non-root service account |
| Worker | Single separate non-root account, exclusive Isolate 2.7 pool, one slot |
| PostgreSQL | Dedicated database and login rinzler_acceptance, loopback |
| Redis | Separate authenticated loopback instance, port 6381 |
| Runtime | Ruby 3.4, reviewed dependency lockfile, Python 3.14.10 / Java 21 / GCC 13 C++17 |
| Queue | 16 outstanding including running; one active execution |
| Admission | Closed, RINZLER_USER_CODE_ENABLED=0 |
| Limits | CPU 3 s default / 8 s maximum; wall 8 s default / 15 s maximum; memory 393216 KiB maximum; file maximum 2048 KiB; capture at most 64 KiB per stream |
| Existing QA | Port 2358, database, credentials, Isolate pool and Trainer routes unchanged |

Keep the native VM acceptance gate. Do not copy any existing QA credentials. Do not place an execution worker on the shared Academy host or expose its API to the public internet as part of this candidate. Service accounts must not have sudo; review Isolate's required privilege boundary separately.

## Gates for promotion

1. Confirm a successful follow-up integrated CI, obtain its exact lockfile artifact, review dependencies and hashes, pin source revision and lockfile. Preserve the frozen baseline branch. 
2. Select the separate target VM. Review resource budget, OS, runtimes, cgroup delegation, Isolate configuration, mount surface, account permissions, network policy and persistent storage.
3. Generate fresh credentials with deploy/academy/prepare-acceptance.py, review configuration and provision only the new instance. Preflight now expects queue 16 and five distinct credentials. The generator and validator do not provision services.
4. Prepare and verify dedicated service units, startup/stop policies and writable state paths. Keep admission closed; verify database identity, registry, API binding, rejected writes and worker startup/stop. No automatic replay of interrupted jobs.
5. On the reviewed target, repeat trusted functional, classroom and isolation checks. Record actual process limits, compiler resource bounds, filesystem and network isolation, request-body limits and recovery procedure; the hosted baseline alone does not establish these properties.
6. Only after target security approval, establish a private server-to-server Trainer bridge with credentials held server-side and explicit ownership/rate limits. Test with controlled packages, preserve the current Trainer deployment and rollback.
7. Promote to an actual alpha release when the intended scope passes. Student-code admission requires separate approval.

No host has been provisioned and no production services have been changed by creating this candidate.

## Pinned staging candidate (2026-12-03)

Integrated CI [47126205848](https://github.com/academy-ecosystem/rinzler/actions/runs/47126205848) and development CI [47126205728](https://github.com/academy-ecosystem/rinzler/actions/runs/47126205728) passed at revision `2c0e22905b4c54fbd47d3aa5c369368ee86ce460`. Systemd unit syntax passed; the units themselves were not started. Downloaded artifact 15732349667 was inspected: archive SHA-256 `b4cbe874cf3c6669bda67b3328ffaf521e11f7dae24a83f475e3c4b14799ac9b`, lockfile SHA-256 `b7dbc8910043c3c71101d015a4820137cbb589c9b1ff5fa381672c3bc5c9e77b`, revision and manifest match. Ruby 3.4.13, Bundler 2.6.9, Rails 8.1.4.1, Puma 7.2.4, pg 1.7.0 and Redis client gem 5.4.1 are resolved. Dependency advisory audit and package-level integrity/provenance review remain required. Preserve the artifact before its expiry on 2027-03-03.

The new staging tooling is on the development branch and exports only the pinned accepted source revision:

```bash
python3 deploy/academy/stage-alpha1.py --repo "$PWD" --artifact /absolute/path/accepted-dependencies.zip --output "$HOME/rinzler-alpha1-stage"
```

The staging operator must be non-root. A new private directory is created with identical API and worker source/lockfile, unit templates and checksum manifest. It rejects modified artifacts and an existing destination. No network downloads or privileged actions occur in staging itself. The separate CI validates staging using the exact artifact and checks rejection paths.

After independent host and source review, transfer the reviewed package into canonical root-owned storage on the dedicated VM. Provision the reviewed Ruby/bundle, accounts, private environment, database, Redis, Isolate and state paths as documented in deploy/academy/systemd/README.md. The installation helper copies only application and unit files, refuses existing QA host indicators or existing installation paths, and reloads systemd without starting/enabling units:

```bash
sudo env RINZLER_DEDICATED_VM_APPROVED=1 bash deploy/academy/install-alpha1.sh install /absolute/root-owned-reviewed-package
```

The explicit environment gate is an operator attestation, not automatic host isolation certification. The helper is not a full infrastructure installer; partial installation needs manual inspection before retry. The rollback operation stops the new API and worker and disables boot startup, retaining all state and quarantine evidence:

```bash
sudo env RINZLER_DEDICATED_VM_APPROVED=1 bash deploy/academy/install-alpha1.sh stop
```

The install/stop commands have not been run on a target VM. Admission remains closed; source archive and dependency checks do not replace security review, target-host acceptance, or rollback rehearsal.

## Dedicated infrastructure and advisory review

The infrastructure renderer consumes the private acceptance.env generated by the existing non-root operator tool and writes a new 0700 directory containing 0600 configuration files:

```bash
python3 deploy/academy/render-alpha1-infra.py --env "$HOME/rinzler-alpha1-config/acceptance.env" --output "$HOME/rinzler-alpha1-infra"
```

It requires closed admission, dedicated database and ports, distinct fresh hexadecimal credentials, and the expected private slot and box paths. It refuses overwrites. The PostgreSQL configuration is for a **new dedicated cluster only**, listening on 127.0.0.1:5432, SCRAM authentication, with a restricted non-superuser login. The initialization SQL contains the generated database password and must be treated as a secret; do not commit, print or publish generated files. Redis listens on 127.0.0.1:6381, requires authentication, enables AOF, and starts with a 128 MiB memory limit and noeviction. This initial resource budget is a proposal pending actual host review. The account manifest records non-login accounts and state directory ownership. No configuration is applied automatically.

The infrastructure CI tests the generated PostgreSQL 16 and Redis 7.2 configurations in disposable containers using synthetic credentials. The separate advisory job verifies the exact previously accepted lockfile and queries OSV for each unique resolved RubyGem/version pair. Advisory matches, malformed or incomplete responses and network failures block the audit. It does not cover OS packages, the Ruby runtime, bundled native libraries, or supply-chain integrity beyond the pinned archive/lockfile digests. Both jobs must pass before continuing with deployment review. Isolate configuration, actual non-root service execution, target network policy and recovery rehearsal still require an independently reviewed dedicated VM. Do not copy these configurations onto an existing shared server.

## Deployment rehearsal candidate

Infrastructure and dependency CI [47162219576](https://github.com/academy-ecosystem/rinzler/actions/runs/47162219576), revision `791fbc551672b3b4bc2cf1d222d2bb9888c4702a`: PASS, including PostgreSQL restricted login and loopback binding, Redis authenticated operations and loopback binding, and OSV audit of 91 unique gem/version pairs with zero advisory matches. This is a point-in-time RubyGems advisory result, not a full supply-chain or OS audit.

The new alpha1-rehearsal workflow uses the exact pinned accepted source and lockfile, generated disposable credentials, the tested PostgreSQL and Redis container configurations, and the pinned Isolate and Python builds. It creates separate non-login API and worker accounts, stages the frozen bundle and source, installs the actual service templates, creates account-owned Rails state paths, runs migrations through a separate unprivileged transient systemd service, and verifies actual process identities and the closed loopback API.

The rehearsal exercises seven native trusted fixtures (including compile error, timeout and wrong answer), a full durable queue of sixteen controlled mixed-language jobs, capacity rejection, API restart with pending rows preserved, worker restart and queue drain, then the documented stop/disable operation. It requires 23 persisted rows, exact expected outputs, a clean slot, closed listener, and preserved completed rows after stopping. HTTP admission remains closed throughout; the sixteen jobs are inserted by a trusted operator into the database queue, not sixteen concurrent HTTP clients. Earlier hosted integrated CI supplies the concurrent-client evidence. Results pending.

This test is limited to disposable GitHub-hosted Ubuntu 24.04. It rehearses API and Worker systemd units with containerized PostgreSQL/Redis, not a fully native installation of all infrastructure services. Permanent host selection, actual service privilege/mount and network review, process limit enforcement, compiler-stage bounds, target recovery and operator approval remain mandatory. No existing VPS is modified; no student admission or Trainer bridge is enabled.

### First systemd rehearsal and retest

Run [47163867045](https://github.com/academy-ecosystem/rinzler/actions/runs/47163867045) verified the pinned installation, actual separate non-root API and worker identities, closed HTTP admission, exact runtime registry, seven native fixtures (7/7), and successful systemd worker shutdown. The run failed immediately afterward, before enqueueing sixteen jobs. The old post-stop tests inspected the worker-owned 0700 slot directory as the CI operator; that identity cannot traverse the directory. No evidence of an actual dirty slot was obtained from the failed run.

The retest inspects the slot as rinzler-worker, explicitly checks directory ownership/access and mode 0700, box absence including dangling symlinks, marker ownership/mode 0600 and zero length. It independently verifies the API account cannot traverse the slot directory. No filesystem permissions are relaxed. The same check runs after the final stop/disable operation. Full rehearsal acceptance remains pending until all remaining queue/restart/rollback assertions pass.

### Second rehearsal and uncached queue observation

Run [47169211855](https://github.com/academy-ecosystem/rinzler/actions/runs/47169211855) passed 7/7 native cases, worker-owned clean slot inspection, denial of API access to private slots, capacity rejection of the seventeenth job, and preservation of sixteen pending rows across API restart. The worker log shows execution of submission IDs 8 through 23 after restarting; the observer timed out after 120 seconds. Terminal status and output verification did not complete. The evidence suggests stale Active Record query-cache results in the long-lived Rails runner; it does not yet prove that diagnosis or successful completion of all sixteen jobs.

The retest uses Submission.uncached for polling and final result verification, logs status counts on changes, reports outstanding row IDs/statuses at the unchanged deadline, and independently queries PostgreSQL on failure. It also checks the restarted worker identity and both inactive/disabled unit states after rollback. The pinned engine, closed admission and execution limits remain unchanged. Full rehearsal acceptance remains pending.

### Successful deployment rehearsal — 2026-12-03

Run [47183065704](https://github.com/academy-ecosystem/rinzler/actions/runs/47183065704), rehearsal tooling revision `e1afd3dd1d238e5bf74550341e108f6500d5e4c0`: PASS. Development checks [47183065564](https://github.com/academy-ecosystem/rinzler/actions/runs/47183065564): 8/8 PASS. The installed engine remains pinned to `2c0e22905b4c54fbd47d3aa5c369368ee86ce460` with its exact reviewed artifact. Seven native fixtures passed; sixteen pending jobs survived API restart, all sixteen finished with correct language, output, resource accounting and unique tokens. Fresh SQL observed the queue drain in 5.053 s (observer interval includes worker startup overlap; not a concurrent HTTP benchmark). Final database status counts: 20 accepted, one wrong answer, one timeout, one compile error, 23 total; zero pending or running. Both units were stopped and disabled, the listener closed, the private slot was clean and results were independently rechecked. This closes the hosted systemd rehearsal gate. It does not certify the permanent host.

## Permanent deployment handoff

The next step is a separate fresh AMD64 Ubuntu 24.04 VM, with suggested 4 vCPU, 8 GiB RAM and 50 GiB persistent disk. These are engineering starting estimates, not measured permanent-host capacity. No additional VPS has been selected, purchased, or accessed in this step. Do not use the shared Trainer/CI/QA host or the existing QA box pool.

Before provisioning, run the **read-only** collector from the current reviewed development tooling on the new VM:

```bash
sudo python3 deploy/academy/inspect-alpha1-target.py
```

It emits a JSON report, does not install packages or start services, does not read secrets or report IP addresses, and refuses to designate the host as approved. It checks Ubuntu 24.04 AMD64, virtualization rather than a container, systemd PID 1, cgroup v2 controllers, available logical CPUs (at least four), total RAM (at least 7 GiB as reported by Linux) and available RAM (at least 5 GiB), free space (at least 35 GiB on both /opt and /var filesystems), port conflicts, named installation paths, accounts and unit definitions. Resource thresholds are proposed conservative initial gates and may be reviewed based on the actual VM. A BLOCKED or ERROR report stops provisioning; review the conflict, do not delete any existing service or state. The collector does not enumerate every workload, certify VM isolation, or measure provider CPU quotas. Its CI uses a disposable hosted VM and policy fixtures; it is not evidence that a permanent VM exists.

Promotion sequence:
1. Review the target report and confirm separate host ownership, trust boundary, resource budget, persistent storage, backup plan, firewall rules, OS/native package advisories, and dependency provenance. Keep the public API closed; provider firewall must not expose 2359, 5432, or 6381.
2. Stage the pinned source and artifact; provision PostgreSQL 16, Redis 7.2, reviewed Isolate 2.7 and the pinned language toolchains. Keep actual service versions and configuration evidence. Generate distinct private credentials. Review account separation and state paths.
3. Install with the reviewed installer; run database migrations and registry checks as a dedicated non-root account. Start the new API and Worker with student admission closed; verify actual service identities, loopback listeners and closed admission.
4. Repeat the trusted execution, durable queue, stop/restart and recovery checks on the target using an explicitly reviewed target-specific acceptance procedure. Hosted-only fixture scripts must not be bypassed by spoofing CI environment variables. Independently validate compiler resource bounds, process limits, filesystem/mount restrictions, network policy, request limits and crash recovery.
5. Record signed-off target acceptance and rollback evidence, then publish the intended closed-admission Alpha 1 release. Enable boot startup only after reviewed restart/recovery acceptance. Opening student admission and the private Velox/The Grid bridge require their own approval.

No production services have been changed. The host-inventory tool is a preparation step; its PASS result alone never authorizes provisioning.

## Updated target decision — existing Velox VPS

The project owner selected the current VPS for controlled Alpha 1 testing and later local The Grid integration. This changes the earlier separate-VM deployment plan for this testing stage. The successful hosted rehearsal and pinned engine remain unchanged. The new compatibility inventory workflow checks available resources, named ports, installed runtimes and Isolate service/configuration on the existing self-hosted runner, without reading credentials or changing host services.

Use the existing host toolchains and infrastructure wherever compatible. Keep the existing fixed-fixture QA instance and Trainer routes operational. A new persistent database/login and a local authenticated API endpoint are required; do not overwrite existing data or reuse QA credentials. An existing Isolate pool cannot be concurrently shared by independently scheduled workers. Review actual pool/lock/cgroup ownership before deciding whether to reuse the existing worker in a controlled maintenance window or use a genuinely independent test execution environment. Do not bypass the dedicated-host installer's existing QA guard; a reviewed shared-host deployment path must be prepared from the inventory. Begin with controlled fixtures only, one worker and queue capacity sixteen. Student-provided arbitrary code remains outside this shared-host test scope until the isolation boundary is validated. No additional VM purchase is required for these controlled compatibility tests.

The compatibility inventory is the first step, not evidence of installed Alpha 1 or permission to interrupt running services. No host configuration has yet been changed.

## Clean reinstall on the current VPS — owner decision, 2026-12-03

This supersedes the earlier requirement to preserve the old Rinzler Host QA deployment on the VPS. The owner requests removal of the old Rinzler installation and its dedicated components, then a clean installation of the pinned Alpha 1 engine and renewed integration with The Grid. Academy Chat and Academy Meet (including Board and their dedicated deployment components) are to be removed from the VPS pending restructuring. Their repositories remain available. Velox The Grid, Circuits, the CI runner and shared system infrastructure must remain operational; Rinzler-backed exercises may be temporarily unavailable during the cutover.

Historical deployment source at revision `b6f0df14a9682fe2f4772d2c4854c49e5b0c2086` names /opt/rinzler-qa-live, rinzler-qa-api, rinzler-qa-api-before-cpp, rinzler-host-live-qa-alpha1-multi.service, rinzler-host-live-qa-alpha1-all.service, rinzler-isolate-qa.service, /var/lib/rinzler-isolate-qa and Docker networks rinzler-qa-net and rinzler-qa-access. Confirm current ownership and actual resource names on the host. Do not remove any shared network, database cluster, toolchain, storage or unit used by other Velox services. Remove old dedicated databases/roles and volumes only after confirming ownership. No global Docker prune or removal of PostgreSQL/Nginx/Docker/runner packages.

The private academy-ci repository contains scripts/velox-cleanup-inventory.sh, a root-operated read-only SSH inventory, for the current host state. The earlier self-hosted inventory is still queued; direct root VPS access has not been established here. No services or data have yet been deleted. Follow the verified cleanup scope with clean Alpha 1 installation, closed API and trusted fixtures, then explicitly reconfigure the Trainer adapter to the new endpoint and credentials and repeat integration tests. Use the existing host toolchains and shared PostgreSQL where compatible. A permanent dedicated VM is no longer a prerequisite to this controlled development stage.

### First native acceptance on the existing VPS

Owner-provided terminal evidence dated 2026-12-03 UTC confirms successful installation of the pinned engine on the existing VPS, fresh PostgreSQL database/login rinzler_acceptance, loopback Redis 6381 (PONG), and HTTP 401 on unauthenticated /languages. The native worker smoke at tooling revision c23870dbeb9970b83aaa45ed894733238357d295 passed 7/7 controlled cases, verified the installed revision marker and both Gemfile/lockfile hashes, and exited 0 with service runtime 8.150 seconds. The runtime includes the test process startup and is not an isolated throughput benchmark. This evidence is operator-supplied; no direct SSH session was established by the assistant. Student admission remains closed.

Next: run the operator-controlled queue acceptance with `RINZLER_TARGET_ACCEPTANCE=controlled-fixtures bash tests/academy/target_queue_acceptance.sh` from /opt/rinzler-source as root, once the seven fixture records exist. It verifies authenticated closed API, 16 durable pending fixtures and rejection of the seventeenth, restart persistence, all outputs and resource accounting, clean private slot and final service restart. It leaves the services running with admission closed; any failure stops the sequence without deleting records. Target queue acceptance has not yet been executed. This is a fixed-fixture functional test, not authorization for arbitrary student programs or a completed isolation review.

### VPS durable queue acceptance — PASS

Operator-supplied terminal screenshot from the run at tooling revision `43680f7a04757e41c1260d73d812d43d41a21f7a` confirms `RINZLER TARGET QUEUE ACCEPTANCE: PASS (16/16, restart persistence, 23 records; admission closed)`. All sixteen fixed fixtures survived API restart, the seventeenth was rejected at capacity, all sixteen finished with the expected language, output, resource accounting and unique tokens. Fresh SQL observed the queue drain in 10.624 seconds; subsequent persisted-result verification took 0.025 seconds. Final database counts: status 3 = 20, status 4 = 1, status 5 = 1, status 6 = 1; zero pending or running. Private worker slot verified clean and inaccessible to the API account. Services were restarted, authenticated registry checked, HTTP admission remained closed. Combined with the preceding 7/7 native cases, this confirms all 23 controlled functional cases on the current VPS. The elapsed time is fixture-specific observer duration, not a simultaneous HTTP client benchmark. Evidence is operator-supplied, not direct SSH observation.

Next: verify boot enablement and dependencies, review the actual target isolation and the current The Grid adapter contract, then implement controlled local API integration. Existing fixed-group Host QA endpoints and nine-profile packages are not automatically compatible with the new three-profile closed-admission engine. Preserve Trainer state; do not switch live student submissions before the appropriate adapter and isolation gates pass. No automatic replay, public API exposure or general student-code admission is authorized by this result.

### VPS startup dependencies and boot enablement — 2026-12-04

Operator-provided terminal evidence confirms a successful service restart with the authenticated PostgreSQL/Redis readiness probe (tooling commit d698459), zero host prerequisite failures, matching language registry, and HTTP 401 on unauthenticated API access. Isolate, acceptance API and acceptance worker are all enabled in systemd. Redis previously reported restart policy unless-stopped. Puma reports a non-fatal single-worker cluster-mode warning; retain the accepted configuration for now. Full host reboot and abrupt power-loss recovery are not yet tested. Worker admission remains closed, Restart=no and dirty-slot recovery guards remain unchanged. The next stage is the controlled The Grid integration contract; the old fixed-group Host QA integration must not be assumed compatible with the new API.

### Grid recovery and fixed API compatibility candidate — 2026-12-04

Operator terminal evidence confirms the independent Grid startup fix (Universal Trainer revision 92283b6, CI 47264168832) was deployed on the VPS: HTTPS /trainer-admin/ returned HTTP 401, the new platform process listened on 18701, and logs reported zero of nine Host QA profiles connected with the release registry still readable. Existing live student session recovery has not been reverified. The old backend address remains 2358.

The Rinzler compatibility candidate (native CI source revision 8c6e59b7ffbbbf3830305d7416eefb8984eba76c) introduces an opt-in RINZLER_GRID_FIXED=1 mode on the new 2359 API, only with exact local acceptance configuration and general user-code admission disabled. It exposes the existing fixed QA compatibility marker with three IDs (1401, 1501, 1701), canonicalizes source and stdin through the existing reviewed fixture registry, uses server-defined limits, preserves the persistent queue and rejects batch/delete writes. No change to worker execution, database schema or existing dependency lock is intended. New hosted test covers six real fixed executions, authentication and rejection of altered source, inputs, profile, encoding, synchronous and batch requests, and persistence. Acceptance pending. Do not copy the candidate controllers onto the VPS or set the opt-in flag until the new regression results have been reviewed. The Grid will require the new endpoint and private service token; the remaining six profiles and arbitrary student programs remain unavailable. Existing deployed revision and database must be retained for rollback.

### Fixed Grid API compatibility — hosted acceptance PASS (2026-12-04)

Native CI run 47267228778 at ea464f4b8887d341f857246cf5358b9501dd702a completed successfully. The earlier attempt failed on its first fixed execution; the corrected candidate uses the previously accepted native fixture resource budget (3 s CPU, 8 s wall, 393216 KiB, 48 processes, 2048 KiB file limit) while retaining the legacy Host QA budget. CI confirms two real executions per profile 1401/1501/1701 (6/6 PASS), rejection of unknown profile, changed source, unknown input, invalid encoding, unauthenticated, batch and synchronous writes. Existing native, recovery, load (16/16 in 7.401 s on hosted CI), and security baseline regressions passed. Only three runtime files differ from installed source revision 2c0e22905b4c54fbd47d3aa5c369368ee86ce460: app/controllers/info_controller.rb, app/controllers/submissions_controller.rb and lib/academy/grid_fixed_admission.rb. Next deployment step: back up and update the API tree only, enable the explicit fixed-mode flag in the API unit, verify authenticated capability and real target fixtures, then repoint Grid to port 2359 using its private service token. No target deployment or student-code admission confirmed by this hosted result.

### Fixed Grid API compatibility — VPS acceptance PASS (2026-12-04)

Operator screenshot confirms the API-only update from ea464f4b8887d341f857246cf5358b9501dd702a, backup /root/rinzler-api-backup-20261204-074334, API and worker both active, listener 127.0.0.1:2359, and the target smoke script introduced in 7c21d518aca4e59edc3f55bf3ddd036003b52e93 completing GRID FIXED API: 6/6 PASS; rejection checks PASS. The fixed profile registry and altered source/input/profile/encoding rejection were verified. General user-code admission stays closed. Grid configuration switch and actual browser checks remain to be performed. Installed worker/source marker still refers to the original accepted revision; the API has the three-file compatibility patch and should be tracked separately.

### The Grid reconnection — 2026-12-04

Operator-provided terminal screenshot confirms grid-platform.service restarted successfully after a user-systemd drop-in set UT_RINZLER_URL=http://127.0.0.1:2359 and selected the new private token file. The Grid log at 07:50:46 UTC reports 3/9 Host QA profiles connected; the platform listens on 127.0.0.1:18701 and HTTPS /trainer-admin/ returns HTTP 401 without authentication. This confirms service connectivity for 1401, 1501 and 1701. Browser execution, existing student workspace recovery, the other six profiles and arbitrary student-code admission remain unverified. No direct SSH access was used.

### VPS GCC 15 toolchain smoke — 2026-12-04

Operator screenshot confirms GCC 15.3.0 at /usr/local/judge0m/gcc/15.3.0/bin/g++, and 24/24 trusted C++ fixture checks with the catalog resolved using vps-ubuntu24 layout: eight each for C++17, C++20 and C++23, including Unicode, STL, RAII, header inclusion, standard-specific features, compiler diagnostics and nonzero exit. These checks ran as rinzler-deploy outside Isolate; native sandbox compilation and execution of 1601/1602/1603 remain to be accepted. Java 25 javac 25.0.5.1 and GCC 13.3.0 were also confirmed present. Six-profile candidate CI 47297810619 at 0d51899782088bce4cc74e3c6ff9f8c8d5a82ee5 was still in progress at the time of this note. The deployed three-profile registry and Grid connection remain unchanged.

### Six-profile registry expansion — VPS PASS (2026-12-04)

Hosted native CI 47297810619 at 0d51899782088bce4cc74e3c6ff9f8c8d5a82ee5 passed 12/12 fixed executions across six profiles and registry rollback preserving 74 historical submissions. Operator terminal evidence from vps-expand-six.sh (6dfe0aeb90a7e0c5b63ec2fcf764ab9c76b821cb) confirms 12/12 fixed API executions, rejection checks, 29 previous submissions preserved and 12 added (41 total), and RINZLER SIX PROFILE VPS: PASS. The Grid log at 08:51:42 UTC reports 6/9 profiles connected. Remaining profiles 1601/1602/1603 require native Isolate acceptance with vps-ubuntu24 GCC 15 layout. Browser checks and arbitrary student code are not established by this result. Evidence supplied by operator; no direct SSH access.

### Nine-profile registry expansion — VPS PASS (2026-12-04)

Operator-provided terminal screenshots confirm successful execution of vps-expand-nine.sh from tooling revision a971c05385ee54023d9c66a7cd573e975becd8dc. Seven preflight unit tests passed, runtime registry verification passed, all 18 fixed API executions across nine profiles passed, and rejection checks passed. The previous 41 submission records were retained and 18 added (59 total). The Grid log at 10:41:14 UTC reports 9/9 profiles connected. GCC 15.3.0 profiles 1601, 1602 and 1603 have now executed canonical fixtures via the native Isolate worker using the vps-ubuntu24 layout. A backup was created under /root/rinzler-nine-backup.*. The target update is confirmed by operator evidence; no direct SSH access was used. General student-code admission remains closed. Browser end-to-end execution, previously saved student sessions, real class workloads across all nine profiles, full host reboot and broader isolation review remain outstanding. The 59 records represent cumulative controlled cases, including expected error outcomes and repeated regressions, not 59 distinct successful student programs.
