#!/usr/bin/env bash
# Experimental entrypoint: use only on a disposable, reviewed Ubuntu VM.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[[ "${RINZLER_VM_TEST_ONLY:-}" == 1 || "${RINZLER_DEPLOYMENT:-}" == grid-1.0 ]] || { echo "Native deployment mode required" >&2; exit 1; }
[[ "$(id -u)" != 0 ]] || { echo "Run as dedicated unprivileged worker" >&2; exit 1; }
for key in SECRET_KEY_BASE POSTGRES_PASSWORD REDIS_PASSWORD POSTGRES_HOST REDIS_HOST JUDGE0_ENABLED_LANGUAGE_IDS JUDGE0_SLOT_DIR JUDGE0_BOX_ROOT; do
    [[ -n "${!key:-}" ]] || { echo "Required environment variable missing: $key" >&2; exit 1; }
done
[[ "$JUDGE0_SLOT_DIR" == /* && -d "$JUDGE0_SLOT_DIR" && ! -L "$JUDGE0_SLOT_DIR" ]] || { echo "Private persistent slot directory required" >&2; exit 1; }
export JUDGE0_BOX_COUNT="${JUDGE0_BOX_COUNT:-32}"
export BUNDLE_GEMFILE="$PWD/Gemfile.academy"
[[ -s "${BUNDLE_GEMFILE}.lock" ]] || { echo "Reviewed lockfile required" >&2; exit 1; }
export BUNDLE_FROZEN=true RAILS_ENV=production JUDGE0_RUNTIME_CATALOG=academy
export JUDGE0_VERSION="${JUDGE0_VERSION:-1.0.0-rinzler}"
export RAILS_MAX_THREADS="${RAILS_MAX_THREADS:-4}" RAILS_SERVER_PROCESSES="${RAILS_SERVER_PROCESSES:-1}"
export ENABLE_WAIT_RESULT=false ENABLE_CALLBACKS=false ALLOW_ENABLE_NETWORK=false ENABLE_NETWORK=false
export ENABLE_ADDITIONAL_FILES=false ENABLE_COMPILER_OPTIONS=false ENABLE_COMMAND_LINE_ARGUMENTS=false
export ENABLE_PER_PROCESS_AND_THREAD_TIME_LIMIT=false ALLOW_ENABLE_PER_PROCESS_AND_THREAD_TIME_LIMIT=false
export ENABLE_PER_PROCESS_AND_THREAD_MEMORY_LIMIT=false ALLOW_ENABLE_PER_PROCESS_AND_THREAD_MEMORY_LIMIT=false
export RAILS_LOG_TO_STDOUT=true
bash deploy/academy/check-host.sh
bundle check
bundle exec rails runner deploy/academy/verify-runtime-registry.rb
exec bundle exec rails runner deploy/academy/worker-loop.rb
