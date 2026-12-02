# Judge0M dev.5 – versioned Python Core

Status: implementation in draft PR, not approved for deployment. No changes to Universal Trainer.

## Profiles

| ID | Version | Mode |
| --- | --- | --- |
| 1301 | CPython 3.13.18 | Core, compatibility |
| 1401 | CPython 3.14.10 | Core, preferred |

Official release pages and archive hashes:
- https://www.python.org/downloads/release/python-31318/
- https://www.python.org/downloads/release/python-31410/

Both archives have their XZ SHA-256 recorded in config/academy/runtime_profiles.json. The build downloads from python.org over HTTPS and checks the pinned SHA-256 before extraction. It records source checksum and installed build package versions. The Ubuntu base digest, package repository snapshot, Sigstore verification and release artifact checksum must still be reviewed before stable. No direct build or installation was performed on the Academy VPS.

The exact version is part of each installation prefix. Future version changes must add new catalog IDs or an explicitly reviewed migration; never silently repurpose historical IDs. IDs 71 and 70 retain their original upstream meanings. The Core build omits ensurepip, uses the standard library, ignores PYTHON* environment overrides, disables user site packages and bytecode caches, and allows local imports. Interpreter flags are not a security boundary: Isolate must enforce isolation and limits. Network, callbacks and arbitrary options remain disabled in Academy mode. Multi-file uploads remain disabled until their security review.

## Registry lifecycle

Legacy seed mode archives the new profiles. Academy mode requires JUDGE0_RUNTIME_CATALOG=academy and an explicit JUDGE0_ENABLED_LANGUAGE_IDS selection. Only reviewed IDs are activated; historical and custom rows are preserved but archived. A colliding ID with a different name aborts seeding. Use matching configuration on API and all workers. The native API startup validates active registry rows against the catalog and the worker validates the commands before allocating a sandbox. Never enable profiles before installed runtime and Isolate acceptance. The legacy root Compose remains a reference.

## Validation

Local verified evidence (Ruby 3.3.8):
- runtime_catalog_test.rb: 5 tests, 18 assertions, 0 failures, 0 errors, 0 skips.
- Matching Git blobs: config/academy/runtime_profiles.json 9f138c87efdbcf8e6b6eff8e756cb22991d2f7d8; lib/academy/runtime_catalog.rb 83d77e145ec76b91334a1c7b53f59552dd1d9f34; tests/academy/runtime_catalog_test.rb bb5884c2e292f3e1353c54ceaf97cb57163aa157.
- Python smoke harness executed all seven trusted fixtures on locally available CPython 3.13.5. Git blob e3402e323c93bd927f72daa3fc0b5494260a609b matches the tested file. This is a harness check only, not evidence that target CPython versions were built.

CI has a four-cell build matrix for Ubuntu 24.04/26.04 x CPython 3.13.18/3.14.10. Dockerfile.python is a development build probe; it does not contain Judge0 API or Isolate. CI also runs standalone catalog tests and extended Rails DB contract checks. Actual target source builds, dependency lock, full Rails boot, DB registry acceptance and Isolate integration remain unconfirmed.

## Data Science

Reserve later profiles for NumPy, pandas, matplotlib and scikit-learn, with a reviewed version-specific wheel lock and hashes, installed during trusted build only. No package installation from student code, no external dependencies at execution, and no new active Data Science IDs in this stage. Defer scientific dependency pinning to alpha.2, after Core runtime acceptance.

## Next

Java 21/25 and C++17/20/23 with GCC 15. Extend the catalog schema validators for each family and add explicit IDs and tests. The dedicated VM is needed when starting native Isolate/worker integration, not for writing these profiles. All earlier release gates still apply.
