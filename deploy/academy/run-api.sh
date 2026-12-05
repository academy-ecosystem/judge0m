#!/usr/bin/env bash
# Native API entrypoint candidate. Database setup is a separate operator action.
set -euo pipefail
umask 077
[[ "${RINZLER_VM_TEST_ONLY:-}" == 1 || "${RINZLER_DEPLOYMENT:-}" == grid-1.0 ]] || { echo "Native deployment mode required" >&2; exit 1; }
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
[[ "$(id -u)" != 0 ]] || { echo "Run the API as a dedicated unprivileged user." >&2; exit 1; }
for key in AUTHN_TOKEN SECRET_KEY_BASE POSTGRES_PASSWORD REDIS_PASSWORD POSTGRES_HOST REDIS_HOST; do
    [[ -n "${!key:-}" ]] || { echo "Required environment variable missing: $key" >&2; exit 1; }
done
export BUNDLE_GEMFILE="$PWD/Gemfile.academy"
[[ -s "${BUNDLE_GEMFILE}.lock" ]] || { echo "Candidate lockfile is required." >&2; exit 1; }
export BUNDLE_FROZEN=true RAILS_ENV=production
export JUDGE0_RUNTIME_CATALOG=academy
: "${JUDGE0_ENABLED_LANGUAGE_IDS:?Explicit approved runtime IDs required}"
ruby -r ./lib/academy/runtime_catalog -e 'c = Academy::RuntimeCatalog; c.enabled_ids(c.load_profiles, mode: "academy", selection: ENV.fetch("JUDGE0_ENABLED_LANGUAGE_IDS"))'
export AUTHN_HEADER="${AUTHN_HEADER:-X-Auth-Token}" AUTHZ_HEADER="${AUTHZ_HEADER:-X-Auth-User}"
export JUDGE0_VERSION="${JUDGE0_VERSION:-1.0.0-rinzler}"
export JUDGE0_SOURCE_CODE="https://github.com/academy-ecosystem/rinzler"
export JUDGE0_HOMEPAGE="https://github.com/academy-ecosystem/rinzler"
export PORT="${PORT:-2358}" RAILS_MAX_THREADS="${RAILS_MAX_THREADS:-4}" RAILS_SERVER_PROCESSES="${RAILS_SERVER_PROCESSES:-1}"
export ENABLE_WAIT_RESULT=false ENABLE_CALLBACKS=false ALLOW_ENABLE_NETWORK=false ENABLE_NETWORK=false
export ENABLE_ADDITIONAL_FILES=false ENABLE_COMPILER_OPTIONS=false ENABLE_COMMAND_LINE_ARGUMENTS=false
export ENABLE_PER_PROCESS_AND_THREAD_TIME_LIMIT=false ALLOW_ENABLE_PER_PROCESS_AND_THREAD_TIME_LIMIT=false
export ENABLE_PER_PROCESS_AND_THREAD_MEMORY_LIMIT=false ALLOW_ENABLE_PER_PROCESS_AND_THREAD_MEMORY_LIMIT=false
export RAILS_LOG_TO_STDOUT=true
bundle check
bundle exec rails runner deploy/academy/verify-runtime-registry.rb
exec bundle exec rails server -b 127.0.0.1 -p "$PORT"
