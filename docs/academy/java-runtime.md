# Judge0M dev.6 – Java Core

Status: implementation in draft PR, local trusted tests passed; end-to-end acceptance pending.

## Profiles

| ID | Language | Package |
| --- | --- | --- |
| 1501 | OpenJDK 21 LTS | openjdk-21-jdk-headless |
| 1502 | OpenJDK 25 LTS | openjdk-25-jdk-headless |

Both Ubuntu 24.04 and 26.04 archives provide these packages for AMD64. Major version and command paths are fixed; patch versions are recorded by the existing toolchain build package inventory. Before release, pin the actual package versions and repository snapshot/digests. Original ID 62 remains unchanged. New IDs are archived until explicit activation and successful runtime acceptance.

Java Core uses Main.java and Main as the entry point, UTF-8, --release matching the JDK, no annotation processing, explicit classpath, and a headless JVM. Maven/Gradle, external dependencies, Oracle JDBC and multi-file upload are outside this stage. Trusted local dependency compilation is exercised by a test fixture; upload remains disabled.

## Resource policy (initial estimates, subject to VM measurements)

- Compilation JVM heap: 128 MiB. Execution heap: initial 8 MiB, maximum 64 MiB.
- Execution metaspace cap: 48 MiB; code cache reservation: 32 MiB.
- Serial GC; JVM ergonomics see one processor.
- Minimum total sandbox memory: 262144 KiB (256 MiB); minimum process/thread quota: 32.
- Default submission resource values are raised to profile minimums; explicit lower limits are rejected by model validation and rechecked at the worker.
- JVM options are not the sandbox boundary. Isolate/cgroups must enforce CPU, aggregate memory, process and filesystem limits. No network, callbacks, compiler options, command-line options or archive uploads in Academy mode. External limits, compile-time memory and OOM behavior need measurement.

## Verified local evidence

Local environment: Ruby 3.3.8, OpenJDK 21.0.12.1 (Debian). 
- Runtime catalog tests: 7 runs, 26 assertions, 0 failures, 0 errors, 0 skips.
- Java 21 trusted fixture script: 8/8 passed with the actual reviewed catalog commands: version, stdin/stdout, Unicode, records/generics/pattern switch, local dependency, JVM settings, compiler error, runtime error.
- Git blob hashes of local test files matched repository: runtime_profiles.json c47b5a2fe5e189315d9f13adc8c406a9ad30ab48, runtime_catalog.rb 2704e6e82afaec506f8127ff08fec348261c4537, runtime_catalog_test.rb aaf33d879e63dda32fb0d17dde40712d01880f5c, java_runtime_smoke.py ec76eb44a85c22774a3300ad146f01a0a2aa09fe.

## Remaining acceptance

Existing Ubuntu toolchain CI now runs both reviewed Java commands on both LTS images, including container runs without network and capabilities. The Rails contract includes Java registry and resource-policy checks. No successful hosted CI result or Java 25 execution observed. No sandbox execution has been performed. Need full Rails dependency resolution, target Ubuntu builds, native worker launch, effective Isolate limits and Java OOM/timeout verification. No stable release or changes to Universal Trainer.

References: https://ubuntu.com/developers/docs/reference/availability/java/ ; https://docs.oracle.com/en/java/javase/25/docs/specs/man/java.html .

Next: C++17/20/23 with GCC 15; then queue/worker lifecycle and integrated VM acceptance.
