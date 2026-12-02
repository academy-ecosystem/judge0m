#!/usr/bin/env python3
"""Authenticated API smoke for fixed host QA, no arbitrary code execution."""
import base64
import json
from pathlib import Path
import time
import urllib.request
import urllib.error
import uuid

secret = Path("/opt/rinzler-qa-live/api.token").read_text().strip()
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
def req(path, expected, body=None, auth=True):
    headers = {"Accept":"application/json"}
    if auth:
        headers["X-Auth-Token"] = secret
    if body is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(body).encode()
    request = urllib.request.Request("http://127.0.0.1:2358"+path, data=body, headers=headers)
    try:
        response = opener.open(request, timeout=5)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        if response.code != expected:
            raise RuntimeError(f"{path.split('?')[0]}: HTTP {response.code}, expected {expected}")
        raw = response.read(1024*1024)
        return json.loads(raw) if expected in (200, 201) else None

enc = lambda s: base64.b64encode(s.encode()).decode()
source = "print(sum(map(int, input().split())))"
path = "/submissions?base64_encoded=true&wait=false"
assert req("/about", 200)["host_qa_mode"] == "fixed-python-1401-v1"
req("/languages", 401, auth=False)
body = {"language_id":1401, "source_code":enc(source), "stdin":enc("10 20\n"), "enable_network":False}
req(path, 401, body, auth=False)
req(path, 422, dict(body, source_code=enc("print(999)")))
req(path, 422, dict(body, stdin=enc("1 2\n")))
req(path, 422, dict(body, language_id=1301))
req("/submissions/batch?base64_encoded=true", 503, {"submissions":[body]})
print("Admission allowlist: PASS", flush=True)
samples = []
for input_, expected in (("10 20\n","30\n"),("-2 5\n","3\n")) * 3:
    started = time.monotonic()
    token = req(path, 201, dict(body, stdin=enc(input_)))["token"]
    assert str(uuid.UUID(token)) == token
    deadline = time.monotonic() + 40
    while True:
        row = req("/submissions/"+token+"?base64_encoded=true&fields=status,stdout,exit_code,time,memory",200)
        status = row["status"]["id"]
        if status not in (1,2):
            assert status == 3 and row["exit_code"] == 0
            assert base64.b64decode(row["stdout"]).decode() == expected
            elapsed = time.monotonic() - started
            samples.append(elapsed)
            print(f"PASS: actual stdout={expected.strip()}, time={row['time']}, memory={row['memory']}, end_to_end={elapsed:.3f}s",flush=True)
            break
        if time.monotonic() >= deadline:
            raise RuntimeError("QA result timeout")
        time.sleep(.2)
assert all(row["size"] == row["working"] == 0 for row in req("/workers",200))
import statistics
pairs = [sum(samples[i:i+2]) for i in range(0,len(samples),2)]
print(f"BENCHMARK: jobs={len(samples)}, median_job={statistics.median(samples):.3f}s, max_job={max(samples):.3f}s, median_pair={statistics.median(pairs):.3f}s, max_pair={max(pairs):.3f}s",flush=True)
print("Latency target: "+("PASS" if max(pairs)<=2 else "NOT MET (target <= 2s per pair)"),flush=True)
print("RINZLER HOST LIVE REST QA: PASS",flush=True)
