# Rinzler execution service for The Grid 1.0

Owner scope, 2026-12-05: ship working user-source/stdin execution in the unified
installer. Extended language debugging and resilience acceptance are deferred
to first uses. Existing hosted and fixed-mode evidence remains scoped to those
revisions and environments.

The installer configures RINZLER_DEPLOYMENT=grid-1.0 and
RINZLER_EXECUTION_API=grid-v1. The endpoint reports execution-v1 and uses the
existing strict bounded payload parser, shared durable queue and native worker.
Only the nine existing profiles are enabled. The legacy general submission
endpoint stays closed with RINZLER_USER_CODE_ENABLED=0. Deployment configuration
is an explicit execution mode and does not create an audit approval record.

The default installation uses loopback HTTP, a private service token and a
separate OS identity for each application component. Source and stdin travel
from The Grid server to Rinzler, while the browser accesses only The Grid.
Existing hosted-ci-v1, service-v1 and fixed program modes retain their contracts.

The pinned Gemfile.academy.lock matches the previously retained dependency
artifact: SHA256 b7dbc8910043c3c71101d015a4820137cbb589c9b1ff5fa381672c3bc5c9e77b.
The installer builds Ruby 3.4.13 and uses Bundler 2.6.9 with the frozen lockfile.
Build/download and short target smoke results must be recorded independently
from the deferred language and resilience checks.
