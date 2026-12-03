#!/usr/bin/env bash
# Disposable GitHub-hosted VM only. Never run this rehearsal on a shared VPS.
set -euo pipefail
test "${GITHUB_ACTIONS:-}" = true
test "${RUNNER_ENVIRONMENT:-}" = github-hosted
test "$(id -u)" != 0
test "$(ps -p 1 -o comm=)" = systemd
test ! -e /opt/rinzler-acceptance
test ! -e /opt/rinzler-qa-live
test -z "$(ss -H -ltn 'sport = :2358 or sport = :2359 or sport = :5432 or sport = :6381')"
base=/opt/rinzler-acceptance
repo="$PWD"
stage="$RUNNER_TEMP/alpha1-package"
config="$RUNNER_TEMP/alpha1-rehearsal-config"
infra="$RUNNER_TEMP/alpha1-rehearsal-infra"
fixtures="$RUNNER_TEMP/alpha1-rehearsal-db"
api=rinzler-acceptance-api.service
worker=rinzler-acceptance-worker.service
cleanup() {
  local code=$?
  sudo systemctl stop "$api" "$worker" >/dev/null 2>&1 || true
  if [[ "$code" != 0 ]]; then
    sudo journalctl -u "$api" -u "$worker" -n 100 --no-pager || true
    # Independent fresh database connection; never print sources, tokens or passwords.
    if [[ -n "${POSTGRES_PASSWORD:-}" ]]; then
      docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" rinzler-rehearsal-pg psql -h 127.0.0.1 -U rinzler_acceptance -d rinzler_acceptance -v ON_ERROR_STOP=1 -c 'SELECT status_id, count(*) FROM submissions GROUP BY status_id ORDER BY status_id;' -c 'SELECT id, language_id, status_id FROM submissions WHERE status_id IN (1,2) ORDER BY id;' || true
    fi
    docker logs --tail 40 rinzler-rehearsal-pg 2>&1 || true
    docker logs --tail 40 rinzler-rehearsal-redis 2>&1 || true
  fi
  docker rm -fv rinzler-rehearsal-pg rinzler-rehearsal-redis >/dev/null 2>&1 || true
  docker volume rm rinzler-rehearsal-redis-data >/dev/null 2>&1 || true
}
trap cleanup EXIT
python3 deploy/academy/stage-alpha1.py --repo "$repo" --artifact "$RUNNER_TEMP/accepted-dependencies.zip" --output "$stage"
python3 deploy/academy/prepare-acceptance.py --output "$config"
python3 deploy/academy/render-alpha1-infra.py --env "$config/acceptance.env" --output "$infra"
set -a
source "$config/acceptance.env"
set +a
for secret in AUTHN_TOKEN AUTHZ_TOKEN SECRET_KEY_BASE POSTGRES_PASSWORD REDIS_PASSWORD; do
  echo "::add-mask::${!secret}"
done
mkdir -m 755 "$fixtures"
cp "$infra/"{postgresql.conf.fragment,pg_hba.conf,initialize-db.sql,redis.conf} "$fixtures/"
chmod 644 "$fixtures/"*
docker run -d --name rinzler-rehearsal-pg --network host \
  -e POSTGRES_PASSWORD="$SECRET_KEY_BASE" \
  -v "$fixtures/postgresql.conf.fragment:/etc/rinzler-postgres.conf:ro" \
  -v "$fixtures/pg_hba.conf:/etc/rinzler-pg-hba.conf:ro" \
  -v "$fixtures/initialize-db.sql:/docker-entrypoint-initdb.d/10-rinzler.sql:ro" \
  postgres:16 -c config_file=/etc/rinzler-postgres.conf -c hba_file=/etc/rinzler-pg-hba.conf
docker volume create rinzler-rehearsal-redis-data >/dev/null
docker run -d --name rinzler-rehearsal-redis --network host \
  --mount type=volume,source=rinzler-rehearsal-redis-data,target=/var/lib/rinzler-acceptance-redis \
  -w /var/lib/rinzler-acceptance-redis \
  -v "$fixtures/redis.conf:/etc/rinzler-redis.conf:ro" \
  redis:7.2 redis-server /etc/rinzler-redis.conf
ready=0
for i in {1..60}; do
  if docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" rinzler-rehearsal-pg psql -h 127.0.0.1 -U rinzler_acceptance -d rinzler_acceptance -Atqc 'SELECT 1' 2>/dev/null | grep -qx 1 &&
     [[ "$(docker exec -e REDISCLI_AUTH="$REDIS_PASSWORD" rinzler-rehearsal-redis redis-cli -p 6381 ping 2>/dev/null || true)" == PONG ]]; then
    ready=1
    break
  fi
  sleep 1
done
test "$ready" = 1
for account in rinzler-api rinzler-worker; do
  if getent passwd "$account" >/dev/null; then exit 1; fi
  sudo useradd --system --user-group --no-create-home --shell /usr/sbin/nologin "$account"
  test "$(id -nG "$account")" = "$account"
done
sudo install -d -m 0755 "$base" /var/lib/isolate-acceptance /var/lib/rinzler-acceptance
sudo install -d -m 0700 -o rinzler-worker -g rinzler-worker /var/lib/rinzler-acceptance/slots
sudo install -d -m 0700 /etc/rinzler-acceptance
sudo install -m 0600 "$config/acceptance.env" /etc/rinzler-acceptance/acceptance.env
# The pinned Isolate installation was built on this disposable VM in the
# preceding step. Change only the default box_root and verify the config.
isolate_config=/usr/local/etc/isolate
sudo test -f "$isolate_config"
sudo grep -Eq '^box_root[[:space:]]*=[[:space:]]*/var/local/lib/isolate[[:space:]]*$' "$isolate_config"
sudo systemctl stop isolate.service
sudo sed -i -E 's@^box_root[[:space:]]*=.*$@box_root = /var/lib/isolate-acceptance@' "$isolate_config"
sudo systemctl start isolate.service
isolate --check-config
ruby_home="$(dirname "$(dirname "$(command -v ruby)")")"
test "$(ruby -e 'print RUBY_VERSION')" = 3.4.13
sudo ln -s "$ruby_home" "$base/ruby"
gem install bundler --version 2.6.9 --no-document
(
  cd "$stage/api"
  BUNDLE_GEMFILE="$PWD/Gemfile.academy" BUNDLE_PATH="$RUNNER_TEMP/alpha1-bundle" BUNDLE_FROZEN=true bundle _2.6.9_ install
)
sudo cp -a "$RUNNER_TEMP/alpha1-bundle" "$base/bundle"
sudo chown -R root:root "$base/bundle"
sudo chmod -R go-w "$base/bundle"
sudo cp -a "$stage" /opt/rinzler-reviewed-stage
sudo chown -R root:root /opt/rinzler-reviewed-stage
sudo chmod -R go-w /opt/rinzler-reviewed-stage
sudo env RINZLER_DEDICATED_VM_APPROVED=1 bash deploy/academy/install-alpha1.sh install /opt/rinzler-reviewed-stage
# State directories are the only writable Rails paths.
for tree in api worker; do
  account="rinzler-$tree"
  state="/var/lib/rinzler-acceptance-$tree"
  sudo install -d -m 0700 -o "$account" -g "$account" "$state" "$state/tmp" "$state/log"
  for dir in tmp log; do
    if sudo test -d "$base/$tree/$dir"; then
      sudo mv "$base/$tree/$dir" "$state/staged-$dir"
    fi
    sudo ln -s "$state/$dir" "$base/$tree/$dir"
  done
  sudo -u "$account" test -r "$base/$tree/Gemfile.academy.lock"
  if sudo -u "$account" test -w "$base/$tree/Gemfile.academy"; then exit 1; fi
done
sudo install -d -m 0755 /opt/rinzler-rehearsal-fixtures
sudo install -m 0644 tests/academy/systemd_queue_rehearsal.rb /opt/rinzler-rehearsal-fixtures/
# Rails operator processes use the same credentials as the API, read by
# systemd from the protected env file, with no passwords in command arguments.
rails_operator() {
  local phase="$1"; shift
  sudo systemd-run --wait --pipe --collect --quiet \
    -p User=rinzler-api -p Group=rinzler-api \
    -p WorkingDirectory="$base/api" -p EnvironmentFile=/etc/rinzler-acceptance/acceptance.env \
    --setenv=PATH="$base/ruby/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    --setenv=HOME=/var/lib/rinzler-acceptance-api --setenv=BUNDLE_PATH="$base/bundle" \
    --setenv=BUNDLE_GEMFILE="$base/api/Gemfile.academy" --setenv=BUNDLE_FROZEN=true \
    --setenv=RAILS_ENV=production --setenv=JUDGE0_VERSION=1.13.1-rinzler.dev.8 \
    --setenv=RAILS_LOG_TO_STDOUT=true --setenv=GITHUB_ACTIONS=true --setenv=RUNNER_ENVIRONMENT=github-hosted \
    --setenv=RINZLER_REHEARSAL_PHASE="$phase" \
    "$base/ruby/bin/bundle" _2.6.9_ exec rails "$@"
}
rails_operator setup db:migrate db:seed
export RINZLER_ACCEPTANCE_URL=http://127.0.0.1:2359
export RINZLER_ACCEPTANCE_TOKEN_FILE="$config/acceptance.token"
start_api() {
  sudo systemctl start "$api"
  local ready=0
  for i in {1..60}; do
    if [[ "$(curl --noproxy '*' -s --max-time 2 -o /dev/null -w '%{http_code}' http://127.0.0.1:2359/languages || true)" == 401 ]]; then ready=1; break; fi
    if sudo systemctl is-failed --quiet "$api"; then break; fi
    sleep 1
  done
  test "$ready" = 1
  test "$(ss -H -ltn 'sport = :2359' | awk '{print $4}' | sort -u)" = 127.0.0.1:2359
}
identity() {
  local pid
  pid="$(systemctl show -p MainPID --value "$1")"
  test "$pid" -gt 1
  test "$(ps -o uid= -p "$pid" | tr -d ' ')" = "$(id -u "$2")"
}
verify_clean_slot() {
  # Inspect as the actual worker. The operator cannot traverse the 0700 slot
  # directory, and a negative test under that identity could silently pass.
  sudo -u rinzler-worker -- /bin/bash -euo pipefail -c '
    slots=/var/lib/rinzler-acceptance/slots
    boxroot=/var/lib/isolate-acceptance
    marker="$slots/0.lock"
    fail() { printf "FAIL: %s\n" "$1" >&2; exit 1; }
    [[ -d "$slots" && ! -L "$slots" && -r "$slots" && -w "$slots" && -x "$slots" ]] || fail "worker slot directory inaccessible"
    [[ "$(stat -c "%u:%a" "$slots")" == "$(id -u):700" ]] || fail "slot directory ownership or mode"
    [[ -d "$boxroot" && ! -L "$boxroot" && -r "$boxroot" && -x "$boxroot" ]] || fail "box root inaccessible"
    [[ ! -e "$boxroot/0" && ! -L "$boxroot/0" ]] || fail "sandbox remains after shutdown"
    [[ -f "$marker" && ! -L "$marker" && -r "$marker" ]] || fail "slot marker missing or inaccessible"
    [[ "$(stat -c "%u:%a" "$marker")" == "$(id -u):600" ]] || fail "slot marker ownership or mode"
    [[ "$(stat -c "%s" "$marker")" == 0 ]] || fail "slot marker remains dirty"
    printf "PASS: worker-owned private slot verified clean, sandbox absent\n"
  '
  # Independently confirm the directory really is private to the worker.
  if sudo -u rinzler-api -- test -x /var/lib/rinzler-acceptance/slots; then
    echo "FAIL: API account can traverse private worker slots" >&2
    return 1
  fi
  echo "PASS: API account cannot traverse worker slot directory"
}
start_api
identity "$api" rinzler-api
python3 tests/academy/systemd_closed_api.py empty
sudo systemctl start "$worker"
sudo systemctl is-active --quiet "$worker"
identity "$worker" rinzler-worker
rails_operator native runner tests/academy/native_worker_smoke.rb
sudo systemctl stop "$worker"
verify_clean_slot
rails_operator enqueue runner /opt/rinzler-rehearsal-fixtures/systemd_queue_rehearsal.rb
sudo systemctl stop "$api"
start_api
rails_operator pending runner /opt/rinzler-rehearsal-fixtures/systemd_queue_rehearsal.rb
sudo systemctl start "$worker"
identity "$worker" rinzler-worker
rails_operator drain runner /opt/rinzler-rehearsal-fixtures/systemd_queue_rehearsal.rb
python3 tests/academy/systemd_closed_api.py completed
sudo env RINZLER_DEDICATED_VM_APPROVED=1 bash deploy/academy/install-alpha1.sh stop
test -z "$(ss -H -ltn 'sport = :2359')"
for unit in "$api" "$worker"; do
  test "$(systemctl show -p ActiveState --value "$unit")" = inactive
  test "$(systemctl show -p UnitFileState --value "$unit")" = disabled
done
verify_clean_slot
rails_operator verify runner /opt/rinzler-rehearsal-fixtures/systemd_queue_rehearsal.rb
echo 'RINZLER SYSTEMD DEPLOYMENT REHEARSAL: PASS (7 native fixtures, 16 durable jobs, closed API, rollback)'
