#!/usr/bin/env bash
# Run as root from a reviewed pinned checkout on the existing Rinzler QA VPS.
set -Eeuo pipefail
umask 077
DIR=/opt/rinzler-qa-live
API=rinzler-qa-api
BACKUP=rinzler-qa-api-before-cpp
BASE=rinzler-qa-api:host-multi-alpha1
IMAGE=rinzler-qa-api:host-all-alpha1
OLD=rinzler-host-live-qa-alpha1-multi
NEW=rinzler-host-live-qa-alpha1-all
OLD_PATH="$DIR/host-live/642a7be489d1d1cd071c13b6278336a9449c5634"
SRC=$(git rev-parse --show-toplevel)
COMMIT=$(git -C "$SRC" rev-parse HEAD)
TARGET="$DIR/host-live/$COMMIT"
URL=http://127.0.0.1:2358
WORK=$(mktemp -d)
STOPPED=0
REPLACED=0
REGISTRY=0
NEW_STARTED=0
BUILDER=""
OLD_ENV="$DIR/backend-host-multi.env"
NEW_ENV="$DIR/backend-host-all.env"
LOGDIR="$DIR/diagnostics/cpp-$(date +%Y%m%d-%H%M%S)-$"
install -d -m 700 "$LOGDIR"
NEW_CREATED=0

docker_rails() {
  local image="$1" env="$2"
  shift 2
  docker run --rm --network rinzler-qa-net --env-file "$env" \
    --cap-drop ALL --security-opt no-new-privileges \
    --memory 1g --cpus 1.5 --pids-limit 128 "$image" bundle exec rails "$@"
}
queue_empty() {
  local body
  body=$(curl --noproxy '*' -fsS --max-time 5 -H @"$DIR/api.header" "$URL/workers") || return 1
  python3 -c 'import json,sys
try:
    r=json.load(sys.stdin)
    sys.exit(0 if len(r)==1 and r[0]["size"]==r[0]["working"]==0 else 1)
except (ValueError, KeyError, TypeError):
    sys.exit(1)' <<< "$body"
}
start_old() {
  systemctl reset-failed "$OLD" 2>/dev/null || true
  if ! systemctl start "$OLD" 2>/dev/null; then
    systemd-run --unit="$OLD" --property=WorkingDirectory="$OLD_PATH" \
      --property=MemoryMax=256M --property=CPUQuota=100% --property=UMask=0077 \
      --property=KillMode=mixed --property=TimeoutStopSec=90s \
      /usr/bin/python3 "$OLD_PATH/host-live-qa-worker-multi.py"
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
  if [ -n "$BUILDER" ]; then docker rm -f "$BUILDER" >/dev/null 2>&1 || true; fi
  if (( rc != 0 )); then
    echo "Installation failed (exit $rc); diagnostics: $LOGDIR"
    if (( NEW_CREATED )); then
      docker logs --tail 200 "$API" > "$LOGDIR/api.log" 2>&1 || true
      docker inspect --format 'Status={{.State.Status}} ExitCode={{.State.ExitCode}} OOMKilled={{.State.OOMKilled}} Error={{.State.Error}} Ports={{json .NetworkSettings.Ports}}' "$API" > "$LOGDIR/api-state.txt" 2>&1 || true
    fi
    journalctl -u "$NEW" -n 80 --no-pager > "$LOGDIR/worker.log" 2>&1 || true
  fi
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
          queue_empty 2>/dev/null && break
          sleep 1
        done
      fi
      if queue_empty && start_old && wait_worker "$OLD"; then
        echo "Previous Python/Java API and worker restored."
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
test -f "$OLD_PATH/host-live-qa-worker-multi.py"
test ! -e "$TARGET"
if docker container inspect "$BACKUP" >/dev/null 2>&1; then
  echo "Backup container already exists"; exit 1
fi
if systemctl is-active --quiet "$NEW"; then exit 1; fi
queue_empty
df -h /
free -h

echo "=== 2. GCC 13 and private GCC 15.3.0 ==="
if [ ! -x /usr/bin/g++-13 ]; then
apt-get update
apt-get -s install --no-install-recommends g++-13 > "$WORK/apt-plan"
if grep -Eq '^Remv |^Inst [^ ]+ \[' "$WORK/apt-plan"; then
  cat "$WORK/apt-plan"
  echo "Existing package upgrade/removal detected; stop before changing services."
  exit 1
fi
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-remove --no-install-recommends g++-13
fi
test "$(/usr/bin/g++-13 -dumpversion | cut -d. -f1)" = 13
PREFIX=/usr/local/judge0m/gcc/15.3.0
if [ ! -e "$PREFIX" ] && [ ! -L "$PREFIX" ]; then
  DOCKER_ROOT=$(docker info --format '{{.DockerRootDir}}')
  test "$(df -Pk "$DOCKER_ROOT" | awk 'NR==2{print $4}')" -ge 15728640
  test "$(df -Pk /usr/local | awk 'NR==2{print $4}')" -ge 15728640
  docker build --platform linux/amd64 -t rinzler-gcc15-builder:15.3.0 -f "$SRC/deploy/academy/Dockerfile.gcc15-host" "$SRC"
  BUILDER="rinzler-gcc15-build-$$"
  docker run --name "$BUILDER" --network none --cap-drop ALL --security-opt no-new-privileges \
    --memory 3g --memory-swap 3g --cpus 1.5 --pids-limit 256 \
    rinzler-gcc15-builder:15.3.0 bash -ec '
      tar --no-same-owner -xf gcc.tar.xz
      mkdir obj && cd obj
      export CFLAGS="-O2 -g0" CXXFLAGS="-O2 -g0"
      ../gcc-15.3.0/configure --prefix=/usr/local/judge0m/gcc/15.3.0 \
        --enable-languages=c,c++ --disable-bootstrap --disable-multilib \
        --disable-nls --without-isl --disable-libsanitizer --disable-libquadmath \
        --disable-libgomp --disable-libssp --disable-libvtv
      make -j1
      make -j1 install
      /usr/local/judge0m/gcc/15.3.0/bin/g++ -dumpfullversion
      cd /build
      rm -rf obj gcc-15.3.0
    '
  docker cp "$BUILDER:$PREFIX" "$WORK/gcc15"
  docker rm "$BUILDER"
  BUILDER=""
  install -d -m 755 "$(dirname "$PREFIX")"
  chown -R root:root "$WORK/gcc15"
  chmod -R go-w "$WORK/gcc15"
  mv "$WORK/gcc15" "$PREFIX"
fi
test "$("$PREFIX/bin/g++" -dumpfullversion)" = 15.3.0
echo "=== Binutils preflight ==="
test -x /usr/bin/as
test -x /usr/bin/ld
/usr/bin/as --version | sed -n '1p'
/usr/bin/ld --version | sed -n '1p'
for compiler in /usr/bin/g++-13 "$PREFIX/bin/g++"; do
  for tool in as ld; do
    resolved=$(env -i PATH=/usr/bin:/bin "$compiler" -B/usr/bin/ -print-prog-name="$tool")
    case "$resolved" in /usr/bin/*) ;; *) echo "Unexpected tool path: $resolved"; exit 1 ;; esac
    test -x "$resolved"
    test "$(readlink -f "$resolved")" = "$(readlink -f "/usr/bin/$tool")"
    echo "$compiler: $tool => $resolved"
  done
done
for binary in "$PREFIX/bin/g++" "$("$PREFIX/bin/g++" -print-prog-name=cc1plus)" "$("$PREFIX/bin/g++" -print-prog-name=collect2)"; do
  ldd "$binary" > "$WORK/ldd"
  cat "$WORK/ldd"
  if grep -q 'not found' "$WORK/ldd"; then exit 1; fi
done
# Native fixed compiler sanity check before switching the live worker.
printf '#include <iostream>\nint main(){std::cout << 30 << "\\n";}\n' > "$WORK/probe.cpp"
env -i PATH=/usr/bin:/bin "$PREFIX/bin/g++" -B/usr/bin/ -std=c++23 -static-libstdc++ -static-libgcc "$WORK/probe.cpp" -o "$WORK/probe"
test "$("$WORK/probe")" = 30
echo "GCC 15 private runtime: PASS"

echo "=== 3. Prepare API and complete worker bundle ==="
cd "$SRC"
install -d -m 700 "$TARGET"
for f in deploy/academy/host-qa-worker.py deploy/academy/host-qa-bridge.rb \
  deploy/academy/host-live-qa-bridge.rb deploy/academy/host-live-qa-worker-all.py \
  config/academy/host_qa_fixtures.json tests/academy/host_live_all_smoke.py; do
  install -o root -g root -m 600 "$f" "$TARGET/$(basename "$f")"
done
for f in app/controllers/info_controller.rb app/controllers/submissions_controller.rb deploy/academy/host-live-qa-bridge.rb; do
  docker exec -i "$API" ruby -c < "$f"
done
python3 -m py_compile "$TARGET/"*.py
python3 - "$TARGET/host-live-qa-worker-all.py" <<'PY'
import runpy,sys
m=runpy.run_path(sys.argv[1])
assert set(m["PROFILES"])=={1401,1501,1502,1601,1602,1603,1701,1702,1703}
assert callable(m["execute_java"]) and callable(m["execute_cpp"])
print("Worker bundle imports: PASS")
PY
mkdir "$WORK/patch"
cp app/controllers/{info_controller,submissions_controller}.rb config/academy/host_qa_fixtures.json "$WORK/patch/"
cat > "$WORK/patch/Dockerfile" <<'DOCKER'
FROM rinzler-qa-api:host-multi-alpha1
COPY --chown=10001:10001 info_controller.rb /api/app/controllers/info_controller.rb
COPY --chown=10001:10001 submissions_controller.rb /api/app/controllers/submissions_controller.rb
COPY --chown=10001:10001 host_qa_fixtures.json /api/config/academy/host_qa_fixtures.json
DOCKER
docker build -t "$IMAGE" "$WORK/patch"
python3 - "$OLD_ENV" "$NEW_ENV" <<'PY'
import sys
from pathlib import Path
src,dst=map(Path,sys.argv[1:])
overrides={"JUDGE0_ENABLED_LANGUAGE_IDS":"1401,1501,1502,1601,1602,1603,1701,1702,1703","RINZLER_HOST_QA_JAVA":"1","RINZLER_HOST_QA_CPP":"1",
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
docker create --name "$API" --network rinzler-qa-access \
  --env-file "$NEW_ENV" --cap-drop ALL --security-opt no-new-privileges \
  --memory 768m --cpus 1 --pids-limit 128 -p 127.0.0.1:2358:2358 \
  "$IMAGE" bundle exec rails server -b 0.0.0.0 -p 2358
NEW_CREATED=1
docker network connect rinzler-qa-net "$API"
docker start "$API"
READY=0
for i in $(seq 1 90); do
  if [ "$(docker inspect -f '{{.State.Running}}' "$API")" != true ]; then
    echo "New API exited; see saved diagnostics."
    exit 1
  fi
  if curl --noproxy '*' -fsS --max-time 3 -H @"$DIR/api.header" "$URL/about" > "$LOGDIR/about.json" 2> "$LOGDIR/curl-error.txt"; then
    READY=1
    break
  fi
  sleep 1
done
test "$READY" = 1
docker port "$API"
python3 -c 'import json,sys; r=json.load(sys.stdin); assert r["host_qa_profiles"]==[1401,1501,1502,1601,1602,1603,1701,1702,1703]; print("Multilang API: PASS")' < "$LOGDIR/about.json"
queue_empty
NEW_STARTED=1
systemctl reset-failed "$NEW" 2>/dev/null || true
systemd-run --unit="$NEW" --property=WorkingDirectory="$TARGET" \
  --property=MemoryMax=256M --property=CPUQuota=100% --property=UMask=0077 \
  --property=KillMode=mixed --property=TimeoutStopSec=90s \
  /usr/bin/python3 "$TARGET/host-live-qa-worker-all.py"
wait_worker "$NEW"

echo "=== 5. Real REST regression: Python + Java + C++ ==="
python3 "$TARGET/host_live_all_smoke.py"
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
echo "RINZLER ALL-LANGUAGE WORKER V2: PASS"
