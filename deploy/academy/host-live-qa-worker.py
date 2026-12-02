#!/usr/bin/env python3
"""Temporary single-worker host live QA service. Only two compiled-in fixtures."""
import fcntl
import json
import os
from pathlib import Path
import runpy
import signal
import stat
import tempfile
import time
import urllib.request

qa = runpy.run_path(str(Path(__file__).with_name("host-qa-worker.py")))
ROOT, ISO, BOX = qa["ROOT"], qa["ISO"], qa["BOX"]
command, bridge, execute = qa["command"], qa["bridge"], qa["execute"]
stopping = False

def stop(*_):
    global stopping
    stopping = True

def pending():
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):
            return None
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    secret = (ROOT / "api.token").read_text().strip()
    req = urllib.request.Request("http://127.0.0.1:2358/workers", headers={"X-Auth-Token": secret})
    with opener.open(req, timeout=5) as response:
        rows = json.load(response)
    if len(rows) != 1 or rows[0]["backend"] != "postgresql":
        raise RuntimeError("Unexpected queue")
    if rows[0]["working"] != 0:
        raise RuntimeError("Unfinished job requires operator review")
    return rows[0]["size"] > 0

def main():
    os.umask(0o077)
    if os.geteuid() != 0:
        raise RuntimeError("Root operator service required")
    info = ISO.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != 0 or stat.S_IMODE(info.st_mode) != 0o700:
        raise RuntimeError("Expected root-only Isolate")
    for flag in ("RINZLER_API_ONLY", "RINZLER_HOST_QA"):
        if command(["docker", "exec", "rinzler-qa-api", "printenv", flag]).strip() != "1":
            raise RuntimeError("Host QA mode required")
    command(["systemctl", "is-active", "rinzler-isolate-qa"])
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    with (ROOT / "host-qa.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if BOX.exists() or BOX.is_symlink():
            raise RuntimeError("Existing sandbox requires operator review")
        print("RINZLER HOST LIVE QA READY", flush=True)
        while not stopping:
            if not pending():
                time.sleep(1)
                continue
            job_id = bridge("next", {})["id"]
            if job_id is None:
                continue
            if type(job_id) is not int or job_id <= 0:
                raise RuntimeError("Invalid job ID")
            try:
                row = bridge("claim", {"id": job_id})
                fixture = row["fixture"]
                if row["id"] != job_id or fixture not in ("positive", "negative"):
                    raise RuntimeError("Unapproved fixture")
                with tempfile.TemporaryDirectory(prefix="rinzler-host-live-", dir=ROOT) as temp:
                    result = execute(fixture, Path(temp) / "meta")
                bridge("finish", {"id": job_id, **result})
                print(f"PASS: job {job_id}; fixture={fixture}; time={result['time']}s", flush=True)
            except Exception:
                try:
                    bridge("fail", {"id": job_id})
                finally:
                    raise
    print("RINZLER HOST LIVE QA STOPPED", flush=True)

if __name__ == "__main__":
    main()
