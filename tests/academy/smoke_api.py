#!/usr/bin/env python3
"""Local-only API smoke tests for the pinned Judge0 baseline. No security certification."""
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request

BASE = os.environ.get("JUDGE0_URL", "http://127.0.0.1:2358").rstrip("/")
TOKEN = os.environ.get("JUDGE0_AUTH_TOKEN", "")
parsed = urllib.parse.urlsplit(BASE)
if parsed.scheme != "http" or parsed.hostname not in ("127.0.0.1", "localhost") or parsed.username or parsed.password or parsed.path or parsed.query or parsed.fragment:
    raise SystemExit("Use a local disposable test instance or local SSH tunnel.")
if not TOKEN:
    raise SystemExit("Set JUDGE0_AUTH_TOKEN to the test instance token.")

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())

def request(path, data=None, authenticated=True):
    headers = {"Accept": "application/json"}
    if authenticated:
        headers["X-Auth-Token"] = TOKEN
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(BASE + path, headers=headers,
        data=None if data is None else json.dumps(data).encode())
    with OPENER.open(req, timeout=10) as response:
        return json.load(response)

def submit(language, code, stdin, expected):
    result = request("/submissions?base64_encoded=false&wait=false", {
        "language_id": language, "source_code": code, "stdin": stdin,
        "expected_output": expected, "cpu_time_limit": 3,
        "wall_time_limit": 10, "memory_limit": 256000,
        "enable_network": False,
    })
    token = urllib.parse.quote(result["token"], safe="")
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        status = request("/submissions/" + token + "?base64_encoded=false")
        if status["status"]["id"] not in (1, 2):
            return status
        time.sleep(0.5)
    raise RuntimeError("Submission did not finish in 60 seconds.")

def check(name, actual, expected):
    if actual != expected:
        raise RuntimeError(f"{name}: expected {expected!r}, got {actual!r}")
    print("PASS:", name)

def main():
    try:
        request("/languages", authenticated=False)
    except urllib.error.HTTPError as error:
        check("unauthenticated request", error.code, 401)
    else:
        raise RuntimeError("API accepts requests without an authentication token")
    languages = {x["id"]: x["name"] for x in request("/languages")}
    cases = [
        (71, "Python", "a,b=map(int,input().split()); print(a+b)"),
        (62, "Java", "import java.util.Scanner; class Main { public static void main(String[] args) { Scanner s=new Scanner(System.in); System.out.println(s.nextInt()+s.nextInt()); } }"),
        (54, "C++", "#include <iostream>\nint main(){ int a,b; std::cin>>a>>b; std::cout<<a+b<<'\\n'; }"),
    ]
    for language_id, name, code in cases:
        if not languages.get(language_id, "").startswith(name + " "):
            raise RuntimeError(f"Unexpected legacy language registry entry: {language_id}")
        result = submit(language_id, code, "10 20\n", "30\n")
        check(name + " accepted", result["status"]["id"], 3)
        check(name + " output", (result.get("stdout") or "").strip(), "30")
    check("wrong answer", submit(71, "print(2)", "", "3")["status"]["id"], 4)
    check("Python runtime error", submit(71, "raise ValueError('test')", "", "")["status"]["id"], 11)
    check("C++ compile error", submit(54, "int main( {", "", "")["status"]["id"], 6)
    check("time limit", submit(71, "while True: pass", "", "")["status"]["id"], 5)

if __name__ == "__main__":
    main()
