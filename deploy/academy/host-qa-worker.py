#!/usr/bin/env python3
"""Root-operated one-shot QA, fixed code and two fixed input pairs only.
No service, no sudo rule, no arbitrary execution and no open submission API.
"""
import base64
import fcntl
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import urllib.request

ROOT = Path("/opt/rinzler-qa-live")
ISO = ROOT / "isolate-native/isolate"
BOX = Path("/var/lib/rinzler-isolate-qa/0")
PYTHON = "/usr/local/judge0m/python/3.14.10/bin/python3.14"
SOURCE = "print(sum(map(int, input().split())))"
FIXTURES = {"positive": ("10 20\n", "30\n"), "negative": ("-2 5\n", "3\n")}
BRIDGE = Path(__file__).with_name("host-qa-bridge.rb").read_text()


def command(args, **kw):
    return subprocess.run(args, check=True, text=True, capture_output=True, timeout=60, **kw).stdout


def bridge(action, payload):
    raw = command(["docker", "exec", "-i", "-e", "RINZLER_QA_ACTION="+action,
                   "-e", "RINZLER_QA_PAYLOAD="+json.dumps(payload),
                   "rinzler-qa-api", "bundle", "exec", "rails", "runner", "-"], input=BRIDGE)
    lines = [line.removeprefix("RINZLER_QA_RESULT=") for line in raw.splitlines()
             if line.startswith("RINZLER_QA_RESULT=")]
    if len(lines) != 1:
        raise RuntimeError("Unexpected Rails QA bridge response")
    return json.loads(lines[0])


def api(token):
    import uuid
    if str(uuid.UUID(token)) != token:
        raise RuntimeError("Invalid submission token")
    secret = (ROOT / "api.token").read_text().strip()
    url = "http://127.0.0.1:2358/submissions/" + token + "?base64_encoded=true&fields=status,stdout,exit_code,time,memory"
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):
            return None
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    with opener.open(urllib.request.Request(url, headers={"X-Auth-Token": secret}), timeout=5) as response:
        return json.load(response)


def execute(fixture, metadata):
    stdin, expected = FIXTURES[fixture]
    if BOX.exists() or BOX.is_symlink():
        raise RuntimeError("Box already exists: do not clean automatically")
    args = [str(ISO), "--cg", "-b", "0"]
    initialized = False
    try:
        box = command(args + ["--init"]).strip()
        initialized = True
        if box != str(BOX):
            raise RuntimeError("Unexpected sandbox path")
        output = command(args + ["-s", "-t", "2", "-w", "5", "-k", "8192", "-p1",
                                "-f", "128", "--cg-mem=131072", "-M", str(metadata),
                                "--run", "--", PYTHON, "-I", "-B", "-u", "-c", SOURCE], input=stdin)
        meta = dict(line.split(":", 1) for line in metadata.read_text().splitlines() if ":" in line)
        if output != expected or meta.get("exitcode") != "0" or "status" in meta:
            raise RuntimeError("Unexpected sandbox result")
        return {"stdout": output, "time": float(meta["time"]),
                "wall_time": float(meta["time-wall"]), "memory": int(meta["cg-mem"])}
    finally:
        if initialized:
            command(args + ["--cleanup"])
            if BOX.exists() or BOX.is_symlink():
                raise RuntimeError("Sandbox cleanup failed")


def main():
    if os.geteuid() != 0:
        raise RuntimeError("Operator root required")
    info = ISO.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != 0 or stat.S_IMODE(info.st_mode) != 0o700:
        raise RuntimeError("Expected root-only Isolate")
    command(["systemctl", "is-active", "rinzler-isolate-qa"])
    if command(["docker", "exec", "rinzler-qa-api", "printenv", "RINZLER_API_ONLY"]).strip() != "1":
        raise RuntimeError("API gate must be closed")
    with (ROOT / "host-qa.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for fixture, (_, expected) in FIXTURES.items():
            row = bridge("enqueue", {"fixture": fixture})
            job_id, token = row["id"], row["token"]
            try:
                if api(token)["status"]["id"] != 1:
                    raise RuntimeError("Expected pending status")
                claimed = bridge("claim", {"id": job_id})
                if claimed != {"id": job_id, "fixture": fixture} or api(token)["status"]["id"] != 2:
                    raise RuntimeError("Expected processing status")
                with tempfile.TemporaryDirectory(prefix="rinzler-host-qa-", dir=ROOT) as temp:
                    result = execute(fixture, Path(temp) / "meta")
                bridge("finish", {"id": job_id, **result})
                value = api(token)
                if value["status"]["id"] != 3 or value["exit_code"] != 0 or base64.b64decode(value["stdout"]).decode() != expected:
                    raise RuntimeError("API did not return the actual output")
                print(f"PASS: {fixture}: queue 1 -> 2 -> 3; stdout={expected.strip()}; time={result['time']}s; memory={result['memory']} KiB", flush=True)
            except Exception:
                try:
                    bridge("fail", {"id": job_id})
                except Exception:
                    print("Failure state requires manual inspection", flush=True)
                raise
    print("RINZLER HOST QUEUE QA: 2/2 PASS")


if __name__ == "__main__":
    os.umask(0o077)
    main()
