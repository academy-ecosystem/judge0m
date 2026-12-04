# Student execution contract — draft, admission closed

Baseline: the existing VPS has nine connected fixed-program profiles and 59 cumulative controlled submission records (2026-12-04). Preserve that installation and the current Grid fixed-program mode until a separately accepted student execution mode exists.

## Payload v1 (proposed)

One asynchronous submission contains exactly the JSON fields language_id (integer, active reviewed profile), source_code (strict Base64 UTF-8), and optional stdin (strict Base64 UTF-8; empty if omitted). Maximum decoded size 100,000 bytes for each text field. NUL, malformed encoding, missing/blank source and unknown fields are rejected. The backend sets CPU 3 s, wall 8 s, memory 393216 KiB, process/thread quota 48, file limit 2048 KiB and one run. Network access is disabled. Clients cannot supply compiler flags, command arguments, archives, callbacks, expected answers or resource overrides. These initial limits reuse accepted fixed fixtures; broader classroom workloads require measurement.

The new pure parser is intentionally not wired to an HTTP endpoint. The deployed legacy and fixed API contracts are unchanged. Expected answers stay in The Grid; a backend execution outcome and a pedagogical verdict are distinct.

## Integration gates

1. Parser unit tests, request body limits before JSON parsing, request schema and authenticated service-only endpoint contract.
2. Dedicated disposable test environment: isolation review including mount exposure, credentials, network denial, process and resource limits, cleanup, and failure recovery. Do not send unreviewed student programs to the current shared VPS as part of this test.
3. Explicit capability negotiation and separate Grid student adapter, preserving fixed QA releases and existing session data. No implicit fallback from student mode to fixed fixture simulation. Validate package schema, source file, test count, input/output sizes and bounded queue behavior; preserve existing release identifiers.
4. Integration tests in disposable environment across all nine profiles; correct/incorrect answers, compiler diagnostics, runtime errors, timeouts, Unicode, concurrent sessions and honest cancellation semantics. Current Grid capacity defaults to ten outstanding requests and one active Rinzler check; a sixteen-student pilot needs end-to-end admission and latency verification.
5. Controlled rollout only after the actual target isolation and service authorization have been reviewed. Retain the previous deployment and a clear rollback path. Full browser regression and saved-session recovery are still required.
6. Compile Once is a later protocol change; the initial adapter uses one execution per test.

No change to live admission, API routes, service environment, database schema, worker, or Grid runtime is made by this contract draft.

## SE.2 — versioned API candidate (2026-12-04)

Implemented GET /academy/v1/execution/capabilities and POST /academy/v1/execution/submissions. The candidate is explicitly restricted to the disposable hosted CI mode (RINZLER_EXECUTION_API=hosted-ci-v1); existing fixed mode and general admission remain closed during this test. The existing authenticated token polling endpoint returns the result. A 280,000-byte request body budget applies to the new POST route before Rails parameter parsing; the body must use JSON and a valid Content-Length, with no query parameters. The strict payload parser owns the execution limits. Unit CI 47324966175 passed. Native integrated regression 47325056436 at 4ccab5557ee7682e4bf6db53631f6c3b9bb93a27 is in progress, covering default route closure, authorization, body and payload rejection, three controlled programs and preserved durable records. No shared VPS changes or general student admission. Before deployment, complete request logging/privacy review, result authorization and service credential review, transport-level request size limits, isolation checks, and Grid integration tests. The capabilities marker is a protocol identifier, not an isolation certification.
