#!/usr/bin/env python3
"""Exercise persistent JSON protocol without Docker or a database."""
import pathlib
import runpy
import sys
import unittest

root = pathlib.Path(__file__).resolve().parents[2]
RPC = runpy.run_path(str(root / "deploy/academy/host-live-qa-worker-v2.py"))["RPC"]
echo = """
import json, sys, os, time
print('boot log', flush=True)
for line in sys.stdin:
    r = json.loads(line)
    if r['action'] == 'timeout':
        time.sleep(2)
        continue
    seq = r['seq'] + (r['action'] == 'wrong')
    reply = 'RINZLER_RPC=' + json.dumps({'seq':seq, 'result':{'pid':os.getpid()}})
    print(reply, flush=True)
"""

class TestRPC(unittest.TestCase):
    def setUp(self):
        self.rpc = RPC([sys.executable, "-u", "-c", echo])
        self.addCleanup(self.rpc.close)

    def test_persistent(self):
        first = self.rpc.call("ready", {})
        for _ in range(5):
            self.assertEqual(self.rpc.call("claim_next", {}), first)

    def test_wrong_sequence(self):
        with self.assertRaises(RuntimeError):
            self.rpc.call("wrong", {})

    def test_timeout(self):
        with self.assertRaises(TimeoutError):
            self.rpc.call("timeout", {}, timeout=.1)

if __name__ == "__main__":
    unittest.main()
