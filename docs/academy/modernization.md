# Judge0M – modernization baseline (dev.1)

Status: experimental, not approved for deployment. Upstream baseline: d0632cffaaf4fcdbf83a83e7a55ed9baf8a86db6 (master), image version 1.13.1. GPL-3.0 remains unchanged.

## Scope

Internal execution dependency of Universal Trainer. Python, Java and C++ first. Keep REST API semantics and existing language IDs; register new versions with new IDs. No separate product/UI, student accounts, or changes to Trainer until the runtime is accepted.

## Source audit

| Finding | Evidence | Required action |
|---|---|---|
| cgroups v1 legacy | app/jobs/isolate_job.rb uses legacy timing flags and box metadata; upstream issue #543 | Verify current Isolate release and delegation, migrate flags, metadata and box lifecycle; test cgroups v2 on Ubuntu 24.04 and 26.04 |
| Old image and runtime | Dockerfile uses judge0/compilers:1.4.0, Ruby 2.7.0 and Bundler 2.1.4 | Own reproducible build with pinned source and base digests; preserve licenses |
| Old application stack | Gemfile.lock: Rails 6.1.7.7, Puma 5.6.8, Redis gem 4.5.1 | Upgrade in stages; regenerate lockfile with actual Bundler; run API regression and dependency scanner |
| Old language registry | db/languages/active.rb: Python 3.8.1 ID 71, Java 13 ID 62, GCC 9.2 ID 54 | Add versioned Python 3.13/3.14, JDK 21/25, GCC 15 C++17/20/23; keep legacy IDs intact |
| Excess privilege | docker-compose.yml originally privileged API and worker | API privilege removed in dev.1; replace worker privilege with least privilege where feasible; separate disposable VM mandatory for untrusted code |
| Optional attack surface | judge0.conf allows callbacks, custom args/options, archives and network overrides by default | Disabled in dev.1; restore features only after separate validation |
| Authentication | sessions_controller.rb accepts an empty configured token; token also accepted in request params | Fail closed for Academy deployment; require header token, reject query token after compatibility review |
| Secret handling | scripts/server and scripts/workers pipe export output through tee to /api/environment | Audit cron consumers; prevent secret values in logs and restrict file access |
| Initialization / cleanup | isolate_job.rb constructs paths from isolate init output and runs privileged cleanup; server seeds languages on startup | Validate init success and path invariants, cleanup only known allocated boxes, audit symlink handling, avoid destructive registry changes |
| CI | Public fork, untrusted PRs may contain arbitrary code | Never run public PRs on the production Academy runner; privileged tests only on disposable dedicated runners |

Upstream references:
- https://github.com/judge0/judge0/security/advisories
- https://github.com/judge0/judge0/issues/543
- https://github.com/ioi/isolate/blob/master/isolate.1.txt
- https://documentation.ubuntu.com/release-notes/26.04/changes-since-previous-interim/

## Release gates

dev.1: source audit, pinned baseline (legacy image only), restrictive config, smoke test scaffold.
dev.2: sandbox port and fail-closed initialization; no cgroup v1 fallback.
dev.3: isolated Ubuntu 24.04/26.04 integration matrix and modern image.
dev.4: supported Ruby/Rails/queue dependencies; SBOM and vulnerability review.
dev.5–7: Python, Java, C++ profiles and language registry regression.
alpha: API, queue, worker restart, limits, file/network isolation and concurrency.
beta: independent security review and 1/16/36/72-client load test.
Stable: acceptance and signed/pinned artifacts. Trainer integration only after stable.

## Baseline testing

Do not deploy the legacy image on the Academy VPS or expose port 2358. Use a disposable VM and a local-only port, generate AUTHN_TOKEN, REDIS_PASSWORD, POSTGRES_PASSWORD and SECRET_KEY_BASE in a local untracked config. Do not copy production data or secrets. The legacy baseline may require cgroups v1; the modern build must use v2. The smoke script is for a running test instance; it does not prove sandbox security. Do not mark any gate passed without recorded evidence.

This branch does not yet contain a modern runtime or an approved sandbox. Compose uses the upstream image to establish a comparison baseline; application changes require a separate locally built image in subsequent phases.
