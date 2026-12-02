#!/usr/bin/env python3
"""Unit tests of the exact native orchestration using a fake Isolate command."""
import json
from pathlib import Path
import runpy
import shutil
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
MODULE = runpy.run_path(str(ROOT / "deploy/academy/host-qa-compile-once.py"))
Executor = MODULE["Executor"]
PROFILES = {p["id"]: p for p in json.loads(
    (ROOT / "config/academy/host_qa_fixtures.json").read_text())}


class FakeIsolate:
    def __init__(self, box, language, fault=None):
        self.box, self.tc, self.fault = box, MODULE["toolchain"](language), fault
        self.events = []
        self.original = self.tc["magic"] + b"reviewed artifact"
        self.inits = 0

    def __call__(self, args, input=""):
        if "--init" in args:
            assert not self.box.exists()
            (self.box / "box").mkdir(parents=True)
            self.inits += 1
            self.events.append("init")
            return str(self.box) + "\n"
        if "--cleanup" in args:
            self.events.append("cleanup")
            shutil.rmtree(self.box)
            return ""
        assert "--run" in args
        assert "-p48" in args and "--cg-mem=393216" in args
        assert "--share-net" not in args
        work = self.box / "box"
        command = args[args.index("--run") + 2:]
        meta = Path(args[args.index("-M") + 1])
        meta.write_text("exitcode:0\ntime:0.1\ntime-wall:0.2\ncg-mem:1024\n")
        if command == self.tc["compile"]:
            self.events.append("compile")
            assert (work / self.tc["source"]).is_file()
            artifact = work / self.tc["artifact"]
            if self.fault == "symlink":
                artifact.symlink_to(work / self.tc["source"])
            elif self.fault == "oversized":
                artifact.write_bytes(self.original + b"x" * MODULE["MAX_ARTIFACT"])
            else:
                artifact.write_bytes(self.original)
            return ""
        assert command == self.tc["run"]
        self.events.append("run")
        assert not (work / self.tc["source"]).exists()
        artifact = work / self.tc["artifact"]
        assert artifact.read_bytes() == self.original
        # Simulate one run modifying its own file: the next box must be clean.
        artifact.write_bytes(b"modified")
        if self.fault == "wrong-output":
            return "wrong"
        return {"10 20\n": "30\n", "-2 5\n": "3\n"}[input]


class CompileOnceTest(unittest.TestCase):
    def test_all_profiles(self):
        for language in MODULE["COMPILED_IDS"]:
            with self.subTest(language=language), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                fake = FakeIsolate(root/"sandbox", language)
                runner = Executor("/isolate", fake.box, fake, PROFILES)
                result = runner.execute(language, root)
                self.assertEqual(result["compile_count"], 1)
                self.assertEqual([x["stdout"] for x in result["cases"]], ["30\n", "3\n"])
                self.assertEqual(fake.events, [
                    "init", "compile", "cleanup",
                    "init", "run", "cleanup",
                    "init", "run", "cleanup"])
                self.assertFalse(fake.box.exists())

    def test_failures_cleanup(self):
        for fault in ("symlink", "oversized", "wrong-output"):
            with self.subTest(fault=fault), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                fake = FakeIsolate(root/"sandbox", 1501, fault)
                runner = Executor("/isolate", fake.box, fake, PROFILES)
                with self.assertRaises((RuntimeError, OSError)):
                    runner.execute(1501, root)
                self.assertFalse(fake.box.exists())
                self.assertEqual(fake.events[-1], "cleanup")
                self.assertEqual(fake.events.count("compile"), 1)

    def test_existing_box_preserved(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            fake = FakeIsolate(root/"sandbox", 1501)
            fake.box.mkdir()
            runner = Executor("/isolate", fake.box, fake, PROFILES)
            with self.assertRaises(RuntimeError):
                runner.execute(1501, root)
            self.assertTrue(fake.box.exists())
            self.assertEqual(fake.events, [])

    def test_unsupported_profile(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            fake = FakeIsolate(root/"sandbox", 1501)
            runner = Executor("/isolate", fake.box, fake, PROFILES)
            with self.assertRaises(ValueError):
                runner.execute(1401, root)
            self.assertEqual(fake.events, [])


if __name__ == "__main__":
    unittest.main()
