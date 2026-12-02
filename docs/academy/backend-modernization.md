# Judge0M dev.4 – backend modernization

Status: partial implementation, experimental. No VM, production deployment or Trainer integration.

## Changes

- API uses mandatory header-only AUTHN_TOKEN; optional administrative AUTHZ_TOKEN gates authorization. Empty token configuration rejects requests. Tokens can be rotated using a whitespace-delimited allowlist and fixed-length digest comparisons.
- Asynchronous submissions only: wait=true is rejected (HTTP 400); synchronous execution branch removed. This is an intentional change from optional upstream behavior, preventing the API from executing arbitrary submissions.
- Legacy startup no longer prints export output; /api/environment remains root-only for legacy cron compatibility. Native API entrypoint does not write environment dumps. Parameter filtering extended; worker log messages omit submission tokens. Proxy and external log configuration must still be reviewed.
- Language seed uses non-destructive upsert-by-ID with validation, preserving custom records. It does not activate new language profiles.
- Redis client no longer uses removed thread_safe option.
- Native API launch requires a reviewed candidate lockfile, required credentials, an unprivileged user, loopback bind and restrictive execution options. Database migrations must run separately.
- Gemfile.academy targets Ruby 3.4, Rails >= 8.1.4.1 within 8.1, Resque 3.2, scheduler 5.1, Redis gem 5.4, Puma 7, and related libraries. The original Gemfile/Gemfile.lock remain the legacy reference.

## Verified local tests

Ruby 3.3.8, tests/academy/api_auth_test.rb: 4 runs, 12 assertions, 0 failures, 0 errors, 0 skips.
Git blob hashes verified against remote:
- lib/academy/api_auth.rb: 12a5fdcfa9bd4cea2a57067ea4cad14fb73c45dc
- tests/academy/api_auth_test.rb: c2d939b51a0aa5135d5b7a5be802d5fb0b24f6d7
Ruby syntax check of auth helper: passed.

## Hosted CI candidate

The academy-development workflow now includes backend-candidate with Ruby 3.4, disposable PostgreSQL 16 and Redis 7.2 services, bundle lock/install, lockfile artifact, migration/seed, and API contract checks. The contract test verifies auth/authorization, language/status endpoints, rejection of synchronous execution, and preservation of custom language registrations. It does not execute submitted code.

No successful candidate CI run observed at the time of writing. Resolve dependency constraints, review transitive lockfile/security advisories and commit generated lockfile only after actual resolution. Do not copy or invent a lockfile. Full Rails boot, migration and controller contract tests are pending. PostgreSQL/Redis major server upgrades and worker native launch are pending; current service versions in CI are deliberate transitional baselines.

References: https://rubyonrails.org/2026/11/4/Rails-8.0.5.2-and-8.1.4.1-have-been-released ; https://rubygems.org/gems/active_model_serializers/versions/0.10.16/dependencies ; https://rubygems.org/gems/resque/versions/3.2.0 .

## Next

Continue versioned Python, Java, and C++ profile work independently of VM provisioning. Before native runtime acceptance, finish backend migration and provision an isolated Linux VM for Isolate/cgroup/resource and concurrency tests. No production Academy runner, no production secrets, no Trainer changes.
