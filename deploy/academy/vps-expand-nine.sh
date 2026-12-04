#!/usr/bin/env bash
# Owner-operated maintenance on the existing, accepted six-profile VPS.
# Only reviewed fixed programs; no general student-code admission.
set -Eeuo pipefail
umask 077
test "$(id -u)" = 0
test "${RINZLER_TARGET_ACCEPTANCE:-}" = controlled-fixtures
repo=/opt/rinzler-source
cd "$repo"
rev=fcbaac660e6bc68aa82c42c7fa46855e2f631aa5
base=/opt/rinzler-acceptance
config=/etc/rinzler-acceptance/acceptance.env
api=rinzler-acceptance-api.service
worker=rinzler-acceptance-worker.service
old=1401,1501,1502,1701,1702,1703
new=1401,1501,1502,1601,1602,1603,1701,1702,1703
uid=$(id -u utweb)
gridctl() {
  runuser -u utweb -- env XDG_RUNTIME_DIR="/run/user/$uid" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" systemctl --user "$@"
}
db() {
  runuser -u postgres -- psql -X -w -v ON_ERROR_STOP=1 -Atq -d rinzler_acceptance -c "$1"
}
rails() {
  systemd-run --wait --pipe --collect --quiet \
    -p User=rinzler-api -p Group=rinzler-api \
    -p WorkingDirectory="$base/api" -p EnvironmentFile="$config" \
    --setenv=PATH="$base/ruby/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    --setenv=HOME=/var/lib/rinzler-acceptance-api \
    --setenv=BUNDLE_PATH="$base/bundle" --setenv=BUNDLE_GEMFILE="$base/api/Gemfile.academy" \
    --setenv=BUNDLE_FROZEN=true --setenv=RAILS_ENV=production \
    --setenv=JUDGE0_VERSION=1.13.1-rinzler.dev.8 \
    "$base/ruby/bin/bundle" _2.6.9_ exec rails "$@"
}
test "$(stat -c '%u:%a' "$config")" = 0:600
grep -qx "JUDGE0_ENABLED_LANGUAGE_IDS=$old" "$config"
test "$(grep -c '^JUDGE0_ENABLED_LANGUAGE_IDS=' "$config")" = 1
grep -qx RINZLER_USER_CODE_ENABLED=0 "$config"
grep -qx RINZLER_TOOLCHAIN_LAYOUT=system "$config"
test "$(cat "$base/SOURCE_REVISION")" = 2c0e22905b4c54fbd47d3aa5c369368ee86ce460
git cat-file -e "$rev^{commit}"
git diff --quiet "$rev" -- tests/academy/target_grid_fixed_api_smoke.py tests/academy/recovery_smoke.py tests/academy/user_code_acceptance.py config/academy/host_qa_fixtures.json
test "$(cat "$base/GRID_API_REVISION")" = 0d51899782088bce4cc74e3c6ff9f8c8d5a82ee5
test "$(/usr/local/judge0m/gcc/15.3.0/bin/g++ -dumpfullversion)" = 15.3.0
for path in /usr/lib/jvm/java-25-openjdk-amd64/bin/{java,javac} /usr/bin/g++-13 /usr/local/judge0m/gcc/15.3.0/bin/g++ /usr/bin/as /usr/bin/ld; do
  runuser -u rinzler-worker -- test -x "$path"
done
for unit in "$api" "$worker" isolate.service; do systemctl is-active --quiet "$unit"; done
gridctl is-active --quiet grid-platform.service
test "$(db 'SELECT count(*) FROM submissions WHERE status_id IN (1,2)')" = 0
backup=$(mktemp -d /root/rinzler-nine-backup.XXXXXXXX)
echo "Backup: $backup"
files=(app/controllers/info_controller.rb app/controllers/submissions_controller.rb lib/academy/grid_fixed_admission.rb)
cp -a "$config" "$backup/acceptance.env"
cp -a "$base/GRID_API_REVISION" "$backup/GRID_API_REVISION"
install -d "$backup/api"
for path in "${files[@]}"; do
  (cd "$base/api"; cp --parents -a "$path" "$backup/api/")
done
for tree in api worker; do
  install -d "$backup/$tree/deploy/academy"
  cp -a "$base/$tree/deploy/academy/acceptance-preflight.py" "$backup/$tree/deploy/academy/"
done
stage="$backup/candidate"
install -d "$stage"
for path in "${files[@]}" deploy/academy/acceptance-preflight.py; do
  mkdir -p "$stage/$(dirname "$path")"
  git show "$rev:$path" > "$stage/$path"
done
for path in "${files[@]}"; do "$base/ruby/bin/ruby" -c "$stage/$path"; done
python3 "$stage/deploy/academy/acceptance-preflight.py" --self-test
grid_stopped=0
trap 'rc=$?; if ((rc)); then echo "STOP: update incomplete; backup=$backup. Preserve all records and inspect before repeating."; if ((grid_stopped)); then gridctl start grid-platform.service || true; fi; fi' EXIT
gridctl stop grid-platform.service
grid_stopped=1
systemctl stop "$api"
# Admission is now closed. Allow existing jobs to drain before changing registry.
for i in {1..60}; do
  if [[ "$(db 'SELECT count(*) FROM submissions WHERE status_id IN (1,2)')" = 0 ]]; then break; fi
  sleep 1
done
test "$(db 'SELECT count(*) FROM submissions WHERE status_id IN (1,2)')" = 0
systemctl stop "$worker"
test -f /var/lib/rinzler-acceptance/slots/0.lock
test ! -s /var/lib/rinzler-acceptance/slots/0.lock
test ! -e /var/lib/isolate-acceptance/0
before=$(db 'SELECT count(*) FROM submissions')
runuser -u postgres -- pg_dump -Fc rinzler_acceptance > "$backup/rinzler_acceptance.dump"
test -s "$backup/rinzler_acceptance.dump"
for path in "${files[@]}"; do
  install -o root -g root -m 0644 "$stage/$path" "$base/api/$path"
done
for tree in api worker; do
  install -o root -g root -m 0644 "$stage/deploy/academy/acceptance-preflight.py" "$base/$tree/deploy/academy/acceptance-preflight.py"
done
test "$(grep -c '^RINZLER_TOOLCHAIN_LAYOUT=' "$config")" = 1
sed -i -e "s/^JUDGE0_ENABLED_LANGUAGE_IDS=$old$/JUDGE0_ENABLED_LANGUAGE_IDS=$new/" -e "s/^RINZLER_TOOLCHAIN_LAYOUT=system$/RINZLER_TOOLCHAIN_LAYOUT=vps-ubuntu24/" "$config"
grep -qx RINZLER_TOOLCHAIN_LAYOUT=vps-ubuntu24 "$config"
test "$(stat -c '%u:%a' "$config")" = 0:600
grep -qx "JUDGE0_ENABLED_LANGUAGE_IDS=$new" "$config"
rails db:seed
rails runner deploy/academy/verify-runtime-registry.rb
test "$(db 'SELECT count(*) FROM submissions')" = "$before"
systemctl start "$worker"
systemctl start "$api"
ready=0
for i in {1..60}; do
  if [[ "$(curl --noproxy '*' -s --max-time 2 -o /dev/null -w '%{http_code}' http://127.0.0.1:2359/languages || true)" = 401 ]]; then ready=1; break; fi
  sleep 1
done
test "$ready" = 1
systemctl is-active --quiet "$worker"
runuser -u rinzler-deploy -- env \
  RINZLER_TARGET_ACCEPTANCE=controlled-fixtures \
  RINZLER_GRID_TEST_SELECTION=9 \
  RINZLER_ACCEPTANCE_URL=http://127.0.0.1:2359 \
  RINZLER_ACCEPTANCE_TOKEN_FILE=/var/lib/rinzler-deploy/config/acceptance.token \
  PYTHONDONTWRITEBYTECODE=1 python3 tests/academy/target_grid_fixed_api_smoke.py
after=$(db 'SELECT count(*) FROM submissions')
test "$after" -eq "$((before+18))"
echo "PASS: preserved $before records and added 18 fixtures ($after total)"
printf '%s\n' "$rev" > "$base/GRID_API_REVISION"
chmod 644 "$base/GRID_API_REVISION"
gridctl start grid-platform.service
grid_stopped=0
sleep 8
gridctl is-active --quiet grid-platform.service
echo 'RINZLER NINE PROFILE VPS: PASS'
journalctl "_UID=$uid" _SYSTEMD_USER_UNIT=grid-platform.service -n 12 --no-pager
echo "Backup: $backup"
