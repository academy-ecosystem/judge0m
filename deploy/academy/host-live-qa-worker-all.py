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
command, execute_python = qa["command"], qa["execute"]
PROFILES = {p["id"]: p for p in json.loads(Path(__file__).with_name("host_qa_fixtures.json").read_text())}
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



def execute_java(language, fixture, metadata):
    version = {1501: "21", 1502: "25"}[language]
    profile = PROFILES[language]
    pair = profile["cases"][{"positive": 0, "negative": 1}[fixture]]
    jdk = "/usr/lib/jvm/java-"+version+"-openjdk-amd64/bin/"
    args = [str(ISO), "--cg", "-b", "0"]
    if BOX.exists() or BOX.is_symlink():
        raise RuntimeError("Existing sandbox requires operator review")
    initialized = False
    def phase(name, argv, stdin=""):
        meta = metadata.with_name(name+".meta")
        options = ["-s", "-t", "8", "-w", "15", "-k", "8192", "-p48", "-f", "2048", "--cg-mem=393216"]
        config = "/etc/java-"+version+"-openjdk"
        if Path(config).is_dir():
            options += ["-d", config]
        try:
            out = command(args + options + ["-M", str(meta), "--run", "--"] + argv, input=stdin)
        except subprocess.CalledProcessError as error:
            print(f"Java {version} {name} failed: {error.stderr[-2000:]}", flush=True)
            if meta.is_file():
                print(meta.read_text()[:4096], flush=True)
            raise
        values = dict(line.split(":",1) for line in meta.read_text().splitlines() if ":" in line)
        if "status" in values or values.get("exitcode") != "0":
            raise RuntimeError("Invalid Java sandbox result")
        return out, {"time":float(values["time"]), "wall_time":float(values["time-wall"]), "memory":int(values["cg-mem"])}
    try:
        box = command(args + ["--init"]).strip()
        initialized = True
        if box != str(BOX):
            raise RuntimeError("Unexpected sandbox path")
        src = BOX/"box"/"Main.java"
        with src.open("x", encoding="utf-8") as file:
            file.write(profile["source"])
        src.chmod(0o644)
        _, compile_metrics = phase("compile", [jdk+"javac","-J-Xmx128m","-J-XX:+UseSerialGC","-J-XX:ActiveProcessorCount=1","-encoding","UTF-8","-proc:none","--release",version,"Main.java"])
        stdout, metrics = phase("run", [jdk+"java","-Xms8m","-Xmx64m","-XX:+UseSerialGC","-XX:ActiveProcessorCount=1","-XX:MaxMetaspaceSize=48m","-XX:ReservedCodeCacheSize=32m","-Dfile.encoding=UTF-8","-Djava.awt.headless=true","-cp",".","Main"], pair["input"])
        if stdout != pair["output"]:
            raise RuntimeError("Unexpected Java output")
        return {"stdout":stdout,"time":metrics["time"]+compile_metrics["time"],"wall_time":metrics["wall_time"]+compile_metrics["wall_time"],"memory":max(metrics["memory"],compile_metrics["memory"])}
    finally:
        if initialized:
            command(args + ["--cleanup"])
            if BOX.exists() or BOX.is_symlink():
                raise RuntimeError("Sandbox cleanup failed")



def execute_cpp(language, fixture, metadata):
    version = 15 if language < 1700 else 13
    standard = {1:"c++17",2:"c++20",3:"c++23"}[language % 100]
    compiler = "/usr/local/judge0m/gcc/15.3.0/bin/g++" if version == 15 else "/usr/bin/g++-13"
    profile = PROFILES[language]
    pair = profile["cases"][{"positive": 0, "negative": 1}[fixture]]
    args = [str(ISO), "--cg", "-b", "0"]
    if BOX.exists() or BOX.is_symlink():
        raise RuntimeError("Existing sandbox requires operator review")
    initialized = False
    def phase(name, argv, stdin=""):
        meta = metadata.with_name(name+".meta")
        options = ["-s", "-t", "8", "-w", "15", "-k", "8192", "-p48", "-f", "2048", "--cg-mem=393216"]
        # Isolate starts with a minimal environment. Expose only fixed system tool paths during compilation.
        if name == "compile":
            options += ["--env=PATH=/usr/bin:/bin"]
        try:
            out = command(args + options + ["-M", str(meta), "--run", "--"] + argv, input=stdin)
        except subprocess.CalledProcessError as error:
            print(f"C++ {version}/{standard} {name} failed: {error.stderr[-2000:]}", flush=True)
            if meta.is_file():
                print(meta.read_text()[:4096], flush=True)
            raise
        values = dict(line.split(":",1) for line in meta.read_text().splitlines() if ":" in line)
        if "status" in values or values.get("exitcode") != "0":
            raise RuntimeError("Invalid C++ sandbox result")
        return out, {"time":float(values["time"]), "wall_time":float(values["time-wall"]), "memory":int(values["cg-mem"])}
    try:
        box = command(args + ["--init"]).strip()
        initialized = True
        if box != str(BOX):
            raise RuntimeError("Unexpected sandbox path")
        src = BOX/"box"/"main.cpp"
        with src.open("x", encoding="utf-8") as file:
            file.write(profile["source"])
        src.chmod(0o644)
        flags = ["-static-libstdc++","-static-libgcc"] if version == 15 else []
        _, cm = phase("compile", [compiler,"-B/usr/bin/","-std="+standard,"-O2","-Wall","-Wextra","-pedantic-errors","-finput-charset=UTF-8","-fexec-charset=UTF-8"]+flags+["main.cpp","-o","main"])
        stdout, rm = phase("run", ["./main"], pair["input"])
        if stdout != pair["output"]:
            raise RuntimeError("Unexpected C++ output")
        return {"stdout":stdout,"time":cm["time"]+rm["time"],"wall_time":cm["wall_time"]+rm["wall_time"],"memory":max(cm["memory"],rm["memory"])}
    finally:
        if initialized:
            command(args + ["--cleanup"])
            if BOX.exists() or BOX.is_symlink():
                raise RuntimeError("Sandbox cleanup failed")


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
    for flag in ("RINZLER_API_ONLY", "RINZLER_HOST_QA", "RINZLER_HOST_QA_JAVA", "RINZLER_HOST_QA_CPP"):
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
                    language = row["language_id"]
                    if language not in (1401,1501,1502,1601,1602,1603,1701,1702,1703) or fixture not in ("positive", "negative", "group") or (fixture == "group" and language == 1401):
                        raise RuntimeError("Unapproved fixture")
                    with tempfile.TemporaryDirectory(prefix="rinzler-host-fast-", dir=ROOT) as temp:
                        if fixture == "group":
                            executor_module = runpy.run_path(str(Path(__file__).with_name("host-qa-compile-once.py")))
                            executor = executor_module["Executor"](ISO, BOX, command, PROFILES)
                            result = executor.execute(language, Path(temp))
                            payload = {"id": job_id, "result": result}
                        else:
                            result = (execute_python(fixture, Path(temp) / "meta") if language == 1401 else execute_java(language, fixture, Path(temp) / "meta") if language in (1501,1502) else execute_cpp(language, fixture, Path(temp) / "meta"))
                            payload = {"id": job_id, **result}
                    ack = rpc.call("finish", payload)
                    if ack != {"id": job_id, "status": 3}:
                        raise RuntimeError("Unexpected result acknowledgement")
                    print(f"PASS: job {job_id}; language={language}; fixture={fixture}; execution={result.get('time', result.get('elapsed_seconds'))}s; worker={time.monotonic()-started:.3f}s", flush=True)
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
