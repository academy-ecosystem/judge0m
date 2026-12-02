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
profiles = json.loads(Path(__file__).with_name("host_qa_fixtures.json").read_text())
path = "/submissions?base64_encoded=true&wait=false"
assert req("/about", 200)["host_qa_profiles"] == [1401,1501,1502,1601,1602,1603,1701,1702,1703]
assert sorted(row["id"] for row in req("/languages",200)) == [1401,1501,1502,1601,1602,1603,1701,1702,1703]
req("/languages",401,auth=False)
for profile in profiles:
    pid = profile["id"]
    body = {"language_id":pid,"source_code":enc(profile["source"]),"stdin":enc(profile["cases"][0]["input"]),"enable_network":False}
    req(path,401,body,auth=False)
    req(path,422,dict(body,source_code=enc("print(999)")))
    req(path,422,dict(body,stdin=enc("1 2\n")))
    req(path,422,dict(body,language_id=1301))
    req("/submissions/batch?base64_encoded=true",503,{"submissions":[body]})
    total = 0
    for pair in profile["cases"]:
        start = time.monotonic()
        token = req(path,201,dict(body,stdin=enc(pair["input"])))["token"]
        assert str(uuid.UUID(token)) == token
        deadline = start+40
        while True:
            result = req("/submissions/"+token+"?base64_encoded=true&fields=status,stdout,exit_code,time,memory",200)
            status = result["status"]["id"]
            if status not in (1,2):
                assert status == 3 and result["exit_code"] == 0, f"profile {pid}: status {status}"
                assert base64.b64decode(result["stdout"]).decode() == pair["output"]
                elapsed = time.monotonic()-start
                total += elapsed
                print(f"PASS: profile={pid}, stdout={pair['output'].strip()}, end_to_end={elapsed:.3f}s, execution={result['time']}s, memory={result['memory']}KiB",flush=True)
                break
            if time.monotonic() >= deadline:
                raise RuntimeError(f"profile {pid}: timeout")
            time.sleep(.2)
    print(f"PROFILE {pid}: 2/2 PASS; pair={total:.3f}s",flush=True)
assert all(row["size"] == row["working"] == 0 for row in req("/workers",200))
print("RINZLER MULTILANG LIVE QA: 18/18 PASS",flush=True)
