#!/usr/bin/env bash
# Owner-operated acceptance on the freshly installed local Rinzler instance.
# Only fixed trusted database fixtures; no student HTTP admission.
set -euo pipefail
test "$(id -u)" = 0
test "${RINZLER_TARGET_ACCEPTANCE:-}" = controlled-fixtures
repo="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
test "$repo" = /opt/rinzler-source
base=/opt/rinzler-acceptance
api=rinzler-acceptance-api.service
worker=rinzler-acceptance-worker.service
config=/etc/rinzler-acceptance/acceptance.env
test "$(stat -c '%u:%a' "$config")" = 0:600
grep -qx RINZLER_USER_CODE_ENABLED=0 "$config"
test "$(grep -c '^RINZLER_USER_CODE_ENABLED=' "$config")" = 1
for unit in "$api" "$worker" isolate.service; do
  systemctl is-active --quiet "$unit"
done
test "$(cat "$base/SOURCE_REVISION")" = 2c0e22905b4c54fbd47d3aa5c369368ee86ce460
trap 'rc=$?; if ((rc)); then echo "STOP: acceptance interrupted; preserve database and slot state. Inspect before repeating."; fi' EXIT
rails_phase() {
  systemd-run --wait --pipe --collect --quiet     -p User=rinzler-api -p Group=rinzler-api     -p WorkingDirectory="$base/api" -p EnvironmentFile="$config"     --setenv=PATH="$base/ruby/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"     --setenv=HOME=/var/lib/rinzler-acceptance-api     --setenv=BUNDLE_PATH="$base/bundle" --setenv=BUNDLE_GEMFILE="$base/api/Gemfile.academy"     --setenv=BUNDLE_FROZEN=true --setenv=RAILS_ENV=production     --setenv=JUDGE0_VERSION=1.13.1-rinzler.dev.8     --setenv=RINZLER_TARGET_ACCEPTANCE=controlled-fixtures --setenv=RINZLER_TARGET_QUEUE_PHASE="$1"     "$base/ruby/bin/bundle" _2.6.9_ exec rails runner "$repo/tests/academy/target_queue_smoke.rb"
}
api_ready() {
  local ready=0
  for i in {1..60}; do
    if [[ "$(curl --noproxy '*' -s --max-time 2 -o /dev/null -w '%{http_code}' http://127.0.0.1:2359/languages || true)" == 401 ]]; then ready=1; break; fi
    if systemctl is-failed --quiet "$api"; then break; fi
    sleep 1
  done
  test "$ready" = 1
  test "$(ss -H -ltn 'sport = :2359' | awk '{print $4}' | sort -u)" = 127.0.0.1:2359
}
closed_api() {
  api_ready
  runuser -u rinzler-deploy -- env     RINZLER_ACCEPTANCE_URL=http://127.0.0.1:2359     RINZLER_ACCEPTANCE_TOKEN_FILE=/var/lib/rinzler-deploy/config/acceptance.token     PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$repo/tests/academy"     python3 - <<'PY'
import os
from user_code_acceptance import acceptance_client
from recovery_smoke import check, request, payload, queue
client = acceptance_client(os.environ)
status, _ = client.request('GET', '/languages', authenticated=False)
check(status == 401, 'authentication required')
registry = request(client, 'GET', '/languages', 200)
check(sorted(item['id'] for item in registry) == [1401, 1501, 1701], 'unexpected registry')
request(client, 'POST', '/submissions?base64_encoded=true&wait=false', 503,
        payload((1401, 'print(42)\n', '42\n')))
queue(client, 0, 0)
print('PASS: closed authenticated API, exact registry, empty queue')
PY
}
clean_slot() {
  runuser -u rinzler-worker -- bash -euo pipefail -c '
    slots=/var/lib/rinzler-acceptance/slots
    marker="$slots/0.lock"
    test "$(stat -c "%u:%a" "$slots")" = "$(id -u):700"
    test -r /var/lib/isolate-acceptance
    test -x /var/lib/isolate-acceptance
    test ! -e /var/lib/isolate-acceptance/0
    test ! -L /var/lib/isolate-acceptance/0
    test -f "$marker"
    test ! -L "$marker"
    test "$(stat -c "%u:%a:%s" "$marker")" = "$(id -u):600:0"
  '
  if runuser -u rinzler-api -- test -x /var/lib/rinzler-acceptance/slots; then
    echo "FAIL: API can traverse worker slots" >&2; return 1
  fi
  echo 'PASS: private worker slot clean and inaccessible to API'
}
closed_api
systemctl stop "$worker"
clean_slot
rails_phase enqueue
systemctl restart "$api"
api_ready
rails_phase pending
systemctl start "$worker"
rails_phase drain
closed_api
systemctl stop "$worker"
clean_slot
systemctl restart "$api"
api_ready
rails_phase verify
systemctl start "$worker"
systemctl is-active --quiet "$worker"
closed_api
echo 'RINZLER TARGET QUEUE ACCEPTANCE: PASS (16/16, restart persistence, 23 records; admission closed)'
