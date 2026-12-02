#!/usr/bin/env python3
"""Persistent queue bridge for fixed native Python QA. No arbitrary code."""
import fcntl
import json
import os
from pathlib import Path
import runpy
import select
import signal
import stat
import subprocess
import tempfile
import time

qa = runpy.run_path(str(Path(__file__).with_name("host-qa-worker.py")))
ROOT, ISO, BOX = qa["ROOT"], qa["ISO"], qa["BOX"]
command, execute = qa["command"], qa["execute"]
stopping = False


class RPC:
    def __init__(self, argv):
        self.proc = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=None, bufsize=0)
        self.buffer = b""
        self.seq = 0

    def call(self, action, payload, timeout=15):
        self.seq += 1
        request = json.dumps({"seq": self.seq, "action": action, "payload": payload}).encode() + b"\n"
        if len(request) > 8192:
            raise RuntimeError("RPC request too large")
        if self.proc.poll() is not None:
            raise RuntimeError("Rails bridge exited")
        self.proc.stdin.write(request)
        deadline = time.monotonic() + timeout
        consumed = 0
        while True:
            while b"\n" in self.buffer:
                line, self.buffer = self.buffer.split(b"\n", 1)
                consumed += len(line) + 1
                if consumed > 262144:
                    raise RuntimeError("Excessive bridge output")
                if not line.startswith(b"RINZLER_RPC="):
                    continue
                reply = json.loads(line[len(b"RINZLER_RPC="):])
                if reply.get("seq") != self.seq or "error" in reply or not isinstance(reply.get("result"), dict):
                    raise RuntimeError("Invalid or failed bridge response")
                return reply["result"]
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([self.proc.stdout], [], [], remaining)[0]:
                raise TimeoutError("Rails bridge response timeout")
            chunk = os.read(self.proc.stdout.fileno(), 8192)
            if not chunk:
                raise RuntimeError("Rails bridge disconnected")
            self.buffer += chunk
            if len(self.buffer) > 65536:
                raise RuntimeError("Oversized bridge response")

    def close(self):
        try:
            self.proc.stdin.close()
        except OSError:
            pass
        try:
            self.proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(timeout=3)
        finally:
            self.proc.stdout.close()


def stop(*_):
    global stopping
    stopping = True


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
        source = Path(__file__).with_name("host-live-qa-bridge.rb").read_text()
        # Code is a root-owned installed file, passed as a literal argument. STDIN is protocol only.
        rpc = RPC(["docker", "exec", "-i", "rinzler-qa-api", "bundle", "exec",
                   "rails", "runner", source])
        try:
            if rpc.call("ready", {}, timeout=60) != {"ready": True}:
                raise RuntimeError("Bridge startup failed")
            print("RINZLER HOST LIVE QA FAST READY", flush=True)
            while not stopping:
                started = time.monotonic()
                row = rpc.call("claim_next", {})
                job_id = row["id"]
                if job_id is None:
                    time.sleep(.15)
                    continue
                if type(job_id) is not int or job_id <= 0:
                    raise RuntimeError("Invalid job ID")
                try:
                    fixture = row["fixture"]
                    if fixture not in ("positive", "negative"):
                        raise RuntimeError("Unapproved fixture")
                    with tempfile.TemporaryDirectory(prefix="rinzler-host-fast-", dir=ROOT) as temp:
                        result = execute(fixture, Path(temp) / "meta")
                    ack = rpc.call("finish", {"id": job_id, **result})
                    if ack != {"id": job_id, "status": 3}:
                        raise RuntimeError("Unexpected result acknowledgement")
                    print(f"PASS: job {job_id}; fixture={fixture}; python={result['time']}s; worker={time.monotonic()-started:.3f}s", flush=True)
                except Exception:
                    try:
                        rpc.call("fail", {"id": job_id}, timeout=5)
                    except Exception:
                        print("Job state requires operator review", flush=True)
                    raise
        finally:
            rpc.close()
    print("RINZLER HOST LIVE QA FAST STOPPED", flush=True)


if __name__ == "__main__":
    main()
