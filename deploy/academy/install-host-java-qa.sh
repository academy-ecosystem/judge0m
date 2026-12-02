#!/usr/bin/env bash
# Run as root from a reviewed pinned checkout on the existing Rinzler QA VPS.
set -Eeuo pipefail
umask 077
DIR=/opt/rinzler-qa-live
API=rinzler-qa-api
BACKUP=rinzler-qa-api-before-java
BASE=rinzler-qa-api:host-live-alpha1
IMAGE=rinzler-qa-api:host-multi-alpha1
OLD=rinzler-host-live-qa-alpha1-fast
NEW=rinzler-host-live-qa-alpha1-multi
OLD_PATH="$DIR/host-live/f7b520403c7a012b8dbc2c7963ab5a76eedf6016"
SRC=$(git rev-parse --show-toplevel)
COMMIT=$(git -C "$SRC" rev-parse HEAD)
TARGET="$DIR/host-live/$COMMIT"
URL=http://127.0.0.1:2358
WORK=$(mktemp -d)
STOPPED=0
REPLACED=0
REGISTRY=0
NEW_STARTED=0
OLD_ENV="$DIR/backend-host-qa.env"
NEW_ENV="$DIR/backend-host-multi.env"

docker_rails() {
  local image="$1" env="$2"
  shift 2
  docker run --rm --network rinzler-qa-net --env-file "$env" \
    --cap-drop ALL --security-opt no-new-privileges \
    --memory 1g --cpus 1.5 --pids-limit 128 "$image" bundle exec rails "$@"
}
queue_empty() {
  curl --noproxy '*' -fsS --max-time 5 -H @"$DIR/api.header" "$URL/workers" |
    python3 -c 'import json,sys; r=json.load(sys.stdin); assert len(r)==1 and r[0]["size"]==r[0]["working"]==0'
}
start_old() {
  systemctl reset-failed "$OLD" 2>/dev/null || true
  if ! systemctl start "$OLD" 2>/dev/null; then
    systemd-run --unit="$OLD" --property=WorkingDirectory="$OLD_PATH" \
      --property=MemoryMax=256M --property=CPUQuota=100% --property=UMask=0077 \
      --property=KillMode=mixed --property=TimeoutStopSec=90s \
      /usr/bin/python3 "$OLD_PATH/host-live-qa-worker-v2.py"
  fi
}
wait_worker() {
  local unit="$1" inv
  for i in $(seq 1 60); do
    systemctl is-active --quiet "$unit" || { journalctl -u "$unit" -n 40 --no-pager; return 1; }
    inv=$(systemctl show -p InvocationID --value "$unit")
    if journalctl "_SYSTEMD_INVOCATION_ID=$inv" --no-pager -o cat |
       grep -Fx "RINZLER HOST LIVE QA FAST READY" >/dev/null; then
      return 0
    fi
    sleep 1
  done
  return 1
}
cleanup() {
  local rc=$?
  set +e
  if (( rc != 0 && STOPPED )); then
    echo "=== ROLLBACK / QUEUE SAFETY ==="
    if (( NEW_STARTED )); then
      journalctl -u "$NEW" -n 25 --no-pager
      systemctl stop "$NEW"
    fi
    if (( REPLACED )); then
      docker stop "$API" 2>/dev/null || true
    fi
    if [ ! -e /var/lib/rinzler-isolate-qa/0 ] &&
       docker_rails "$BASE" "$OLD_ENV" runner 'abort "Unfinished QA jobs" if Submission.unscoped.where(status_id: [1,2]).exists?'; then
      if (( REGISTRY )); then
        docker_rails "$BASE" "$OLD_ENV" db:seed &&
          docker_rails "$BASE" "$OLD_ENV" runner deploy/academy/verify-runtime-registry.rb
        if [ "$?" != 0 ]; then
          echo "Registry rollback failed; keep execution stopped."
          rm -rf -- "$WORK"
          exit 1
        fi
      fi
      if (( REPLACED )); then
        if docker container inspect "$BACKUP" >/dev/null 2>&1; then
          docker rm -f "$API" 2>/dev/null || true
          docker rename "$BACKUP" "$API" || { rm -rf -- "$WORK"; exit 1; }
        fi
        docker start "$API" || { rm -rf -- "$WORK"; exit 1; }
        for i in $(seq 1 60); do
          queue_empty && break
          sleep 1
        done
      fi
      if queue_empty && start_old && wait_worker "$OLD"; then
        echo "Previous Python API / worker restored."
      else
        echo "Automatic worker restart failed; inspect service logs."
      fi
    else
      echo "Unfinished job or sandbox: execution remains stopped for operator review. Database preserved."
    fi
  fi
  rm -rf -- "$WORK"
  exit "$rc"
}
trap cleanup EXIT

echo "=== 1. Preflight ==="
test "$(id -u)" = 0
systemctl is-active "$OLD"
systemctl is-active rinzler-isolate-qa
systemctl is-active joe-alpha1-live-7s82w6
test "$(docker inspect -f '{{.Config.Image}}' "$API")" = "$BASE"
test "$(docker exec "$API" printenv RINZLER_API_ONLY)" = 1
test "$(docker exec "$API" printenv RINZLER_HOST_QA)" = 1
test -f "$OLD_ENV"
test -f "$OLD_PATH/host-live-qa-worker-v2.py"
test ! -e "$TARGET"
if docker container inspect "$BACKUP" >/dev/null 2>&1; then
  echo "Backup container already exists"; exit 1
fi
if systemctl is-active --quiet "$NEW"; then exit 1; fi
queue_empty
df -h /
free -h

echo "=== 2. OpenJDK installation ==="
apt-get update
apt-get -s install --no-install-recommends openjdk-21-jdk-headless openjdk-25-jdk-headless > "$WORK/apt-plan"
if grep -Eq '^Remv |^Inst [^ ]+ \[' "$WORK/apt-plan"; then
  cat "$WORK/apt-plan"
  echo "Existing package upgrade/removal detected; stop before changing services."
  exit 1
fi
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-remove --no-install-recommends openjdk-21-jdk-headless openjdk-25-jdk-headless
for v in 21 25; do
  "/usr/lib/jvm/java-$v-openjdk-amd64/bin/java" -version
  "/usr/lib/jvm/java-$v-openjdk-amd64/bin/javac" -version
done

echo "=== 3. Prepare API and complete worker bundle ==="
cd "$SRC"
install -d -m 700 "$TARGET"
for f in deploy/academy/host-qa-worker.py deploy/academy/host-qa-bridge.rb \
  deploy/academy/host-live-qa-bridge.rb deploy/academy/host-live-qa-worker-multi.py \
  config/academy/host_qa_fixtures.json tests/academy/host_live_multilang_smoke.py; do
  install -o root -g root -m 600 "$f" "$TARGET/$(basename "$f")"
done
for f in app/controllers/info_controller.rb app/controllers/submissions_controller.rb deploy/academy/host-live-qa-bridge.rb; do
  docker exec -i "$API" ruby -c < "$f"
done
python3 -m py_compile "$TARGET/"*.py
python3 - "$TARGET/host-live-qa-worker-multi.py" <<'PY'
import runpy,sys
m=runpy.run_path(sys.argv[1])
assert set(m["PROFILES"])=={1401,1501,1502}
assert callable(m["execute_java"])
print("Worker bundle imports: PASS")
PY
mkdir "$WORK/patch"
cp app/controllers/{info_controller,submissions_controller}.rb config/academy/host_qa_fixtures.json "$WORK/patch/"
cat > "$WORK/patch/Dockerfile" <<'DOCKER'
FROM rinzler-qa-api:host-live-alpha1
COPY --chown=10001:10001 info_controller.rb /api/app/controllers/info_controller.rb
COPY --chown=10001:10001 submissions_controller.rb /api/app/controllers/submissions_controller.rb
COPY --chown=10001:10001 host_qa_fixtures.json /api/config/academy/host_qa_fixtures.json
DOCKER
docker build -t "$IMAGE" "$WORK/patch"
python3 - "$OLD_ENV" "$NEW_ENV" <<'PY'
import sys
from pathlib import Path
src,dst=map(Path,sys.argv[1:])
overrides={"JUDGE0_ENABLED_LANGUAGE_IDS":"1401,1501,1502","RINZLER_HOST_QA_JAVA":"1",
"MAX_CPU_TIME_LIMIT":"8","MAX_WALL_TIME_LIMIT":"15","MAX_MEMORY_LIMIT":"393216",
"MAX_MAX_PROCESSES_AND_OR_THREADS":"48","MAX_MAX_FILE_SIZE":"2048"}
lines=[s for s in src.read_text().splitlines() if s.split("=",1)[0] not in overrides]
dst.write_text("\n".join(lines+[f"{k}={v}" for k,v in overrides.items()])+"\n")
dst.chmod(0o600)
PY

echo "=== 4. Switch API / worker and activate registry ==="
queue_empty
STOPPED=1
systemctl stop "$OLD"
queue_empty
test ! -e /var/lib/rinzler-isolate-qa/0
REPLACED=1
docker stop "$API"
docker rename "$API" "$BACKUP"
REGISTRY=1
docker_rails "$IMAGE" "$NEW_ENV" db:seed
docker_rails "$IMAGE" "$NEW_ENV" runner deploy/academy/verify-runtime-registry.rb
docker run -d --name "$API" --network rinzler-qa-net \
  --env-file "$NEW_ENV" --cap-drop ALL --security-opt no-new-privileges \
  --memory 768m --cpus 1 --pids-limit 128 -p 127.0.0.1:2358:2358 \
  "$IMAGE" bundle exec rails server -b 0.0.0.0 -p 2358
docker network connect rinzler-qa-access "$API"
for i in $(seq 1 60); do
  if curl --noproxy '*' -fsS --max-time 3 -H @"$DIR/api.header" "$URL/about" >/dev/null 2>&1; then break; fi
  sleep 1
done
curl --noproxy '*' -fsS -H @"$DIR/api.header" "$URL/about" |
  python3 -c 'import json,sys; r=json.load(sys.stdin); assert r["host_qa_profiles"]==[1401,1501,1502]; print("Multilang API: PASS")'
queue_empty
NEW_STARTED=1
systemctl reset-failed "$NEW" 2>/dev/null || true
systemd-run --unit="$NEW" --property=WorkingDirectory="$TARGET" \
  --property=MemoryMax=256M --property=CPUQuota=100% --property=UMask=0077 \
  --property=KillMode=mixed --property=TimeoutStopSec=90s \
  /usr/bin/python3 "$TARGET/host-live-qa-worker-multi.py"
wait_worker "$NEW"

echo "=== 5. Real REST regression: Python + Java 21/25 ==="
python3 "$TARGET/host_live_multilang_smoke.py"
queue_empty
test ! -e /var/lib/rinzler-isolate-qa/0
systemctl is-active "$NEW"
systemctl is-active joe-alpha1-live-7s82w6
systemctl is-active joe-alpha1-aosqov
systemctl is-active rinzler-isolate-qa
journalctl -u "$NEW" -n 15 --no-pager
free -h
df -h /
STOPPED=0
echo "RINZLER MULTILANG WORKER V2: PASS"
