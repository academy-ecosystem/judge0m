#!/usr/bin/env python3
"""Fixed Host QA compile-once primitive. No API inputs or cross-job cache.

Compile in one box, capture the single reviewed artifact, destroy the box.
Each case gets a newly initialized box containing a fresh copy. Only the
root-owned canonical two-case fixtures are eligible for this primitive.
"""
import contextlib
import json
import math
import os
from pathlib import Path
import stat
import time

COMPILED_IDS = (1501, 1502, 1601, 1602, 1603, 1701, 1702, 1703)
MAX_ARTIFACT = 2 * 1024 * 1024


def toolchain(language):
    if language in (1501, 1502):
        version = {1501: "21", 1502: "25"}[language]
        jdk = "/usr/lib/jvm/java-" + version + "-openjdk-amd64/bin/"
        config = Path("/etc/java-" + version + "-openjdk")
        return {
            "source": "Main.java", "artifact": "Main.class",
            "magic": b"\xca\xfe\xba\xbe", "mode": 0o644,
            "compile": [jdk+"javac", "-J-Xmx128m", "-J-XX:+UseSerialGC",
                        "-J-XX:ActiveProcessorCount=1", "-encoding", "UTF-8",
                        "-proc:none", "--release", version, "Main.java"],
            "run": [jdk+"java", "-Xms8m", "-Xmx64m", "-XX:+UseSerialGC",
                    "-XX:ActiveProcessorCount=1", "-XX:MaxMetaspaceSize=48m",
                    "-XX:ReservedCodeCacheSize=32m", "-Dfile.encoding=UTF-8",
                    "-Djava.awt.headless=true", "-cp", ".", "Main"],
            "extra": ["-d", str(config)] if config.is_dir() else [],
            "compile_extra": [],
        }
    if language not in COMPILED_IDS:
        raise ValueError("Unsupported compiled Host QA profile")
    version = 15 if language < 1700 else 13
    standard = {1: "c++17", 2: "c++20", 3: "c++23"}[language % 100]
    compiler = ("/usr/local/judge0m/gcc/15.3.0/bin/g++"
                if version == 15 else "/usr/bin/g++-13")
    flags = ["-static-libstdc++", "-static-libgcc"] if version == 15 else []
    return {
        "source": "main.cpp", "artifact": "main", "magic": b"\x7fELF",
        "mode": 0o755,
        "compile": [compiler, "-B/usr/bin/", "-std="+standard, "-O2",
                    "-Wall", "-Wextra", "-pedantic-errors",
                    "-finput-charset=UTF-8", "-fexec-charset=UTF-8"]
                   + flags + ["main.cpp", "-o", "main"],
        "run": ["./main"], "extra": [],
        "compile_extra": ["--env=PATH=/usr/bin:/bin"],
    }


class Executor:
    def __init__(self, isolate, box, command, profiles):
        self.isolate, self.box, self.command = Path(isolate), Path(box), command
        self.profiles = profiles
        self.args = [str(self.isolate), "--cg", "-b", "0"]

    @contextlib.contextmanager
    def fresh_box(self):
        if self.box.exists() or self.box.is_symlink():
            raise RuntimeError("Existing sandbox requires operator review")
        initialized = False
        try:
            actual = self.command(self.args + ["--init"]).strip()
            initialized = True
            if actual != str(self.box):
                raise RuntimeError("Unexpected sandbox path")
            yield
        finally:
            if initialized:
                self.command(self.args + ["--cleanup"])
                if self.box.exists() or self.box.is_symlink():
                    raise RuntimeError("Sandbox cleanup failed")

    def box_fd(self):
        parent = os.open(self.box, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            return os.open("box", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW,
                           dir_fd=parent)
        finally:
            os.close(parent)

    def put(self, name, data, mode):
        directory = self.box_fd()
        try:
            fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                         mode, dir_fd=directory)
            with os.fdopen(fd, "wb") as stream:
                stream.write(data)
                stream.flush()
                os.fchmod(stream.fileno(), mode)
        finally:
            os.close(directory)

    def capture(self, name, magic):
        directory = self.box_fd()
        try:
            fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK,
                         dir_fd=directory)
            with os.fdopen(fd, "rb") as stream:
                info = os.fstat(stream.fileno())
                if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1
                        or not 0 < info.st_size <= MAX_ARTIFACT):
                    raise RuntimeError("Invalid compiled artifact")
                data = stream.read(MAX_ARTIFACT + 1)
                if len(data) != info.st_size or not data.startswith(magic):
                    raise RuntimeError("Unexpected compiled artifact")
                return data
        finally:
            os.close(directory)

    def phase(self, metadata, argv, extra, stdin=""):
        if metadata.exists() or metadata.is_symlink():
            raise RuntimeError("Metadata path already exists")
        options = ["-s", "-t", "8", "-w", "15", "-k", "8192",
                   "-p48", "-f", "2048", "--cg-mem=393216"]
        stdout = self.command(self.args + options + extra +
                              ["-M", str(metadata), "--run", "--"] + argv,
                              input=stdin)
        values = dict(line.split(":", 1) for line in
                      metadata.read_text().splitlines() if ":" in line)
        if "status" in values or values.get("exitcode") != "0":
            raise RuntimeError("Invalid sandbox result")
        cpu = float(values["time"])
        wall = float(values["time-wall"])
        memory = int(values["cg-mem"])
        if (not math.isfinite(cpu) or not math.isfinite(wall)
                or not 0 <= cpu <= 10 or not 0 <= wall <= 16
                or not 0 <= memory <= 393216):
            raise RuntimeError("Invalid sandbox metrics")
        return stdout, {"time": cpu, "wall_time": wall, "memory": memory}

    def execute(self, language, metadata_dir):
        if type(language) is not int or language not in COMPILED_IDS:
            raise ValueError("Only fixed compiled QA profiles are supported")
        profile = self.profiles[language]
        pairs = profile["cases"]
        if profile["id"] != language or pairs != [
            {"input": "10 20\n", "output": "30\n"},
            {"input": "-2 5\n", "output": "3\n"},
        ]:
            raise RuntimeError("Unreviewed case catalog")
        tc = toolchain(language)
        metadata_dir = Path(metadata_dir)
        started = time.monotonic()
        with self.fresh_box():
            self.put(tc["source"], profile["source"].encode("utf-8"), 0o644)
            _, compile_metrics = self.phase(metadata_dir / "compile.meta",
                                            tc["compile"], tc["extra"] + tc["compile_extra"])
            artifact = self.capture(tc["artifact"], tc["magic"])

        cases = []
        for i, pair in enumerate(pairs):
            with self.fresh_box():
                self.put(tc["artifact"], artifact, tc["mode"])
                stdout, metrics = self.phase(metadata_dir / f"case-{i}.meta",
                                             tc["run"], tc["extra"], pair["input"])
                if stdout != pair["output"]:
                    raise RuntimeError("Unexpected fixed fixture output")
                cases.append({"fixture": ("positive", "negative")[i],
                              "stdout": stdout, **metrics})
        return {"language_id": language, "compile_count": 1,
                "compile": compile_metrics, "cases": cases,
                "elapsed_seconds": time.monotonic() - started}
