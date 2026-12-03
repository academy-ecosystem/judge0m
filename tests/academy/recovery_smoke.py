#!/usr/bin/env python3
"""Exercise durable queue recovery using only trusted fixtures on hosted CI."""
import base64
import json
import os
from pathlib import Path
import sys
import time
import uuid

from user_code_acceptance import acceptance_client, decode

CASES = (
    (1401, "print(42)\n", "42\n"),
    (1501, "class Main { public static void main(String[] args) { System.out.println(43); } }", "43\n"),
    (1701, '#include <iostream>\nint main(){ std::cout << 44 << std::endl; }\n', "44\n"),
    (1401, "print(45)\n", "45\n"),
)

def check(condition, message):
    if not condition:
        raise RuntimeError(message)

def request(client, method, path, expected, body=None):
    status, data = client.request(method, path, body)
    check(status == expected, f'{path}: expected HTTP {expected}, got {status}')
    return data

def payload(case):
    profile, source, output = case
    encode = lambda value: base64.b64encode(value.encode()).decode()
    return dict(language_id=profile, source_code=encode(source),
                expected_output=encode(output), cpu_time_limit=3,
                wall_time_limit=8, memory_limit=393216,
                max_processes_and_or_threads=48, number_of_runs=1,
                enable_network=False)

def queue(client, pending, running):
    result = request(client, 'GET', '/workers', 200)
    check(len(result) == 1 and result[0]['backend'] == 'postgresql'
          and result[0]['size'] == pending and result[0]['working'] == running,
          'unexpected queue state')

def fetch(client, token):
    return request(client, 'GET', f'/submissions/{token}?base64_encoded=true&fields=status,stdout,exit_code', 200)

def main():
    check(os.environ.get('GITHUB_ACTIONS') == 'true' and
          os.environ.get('RUNNER_ENVIRONMENT') == 'github-hosted' and
          os.environ.get('POSTGRES_DB') == 'rinzler_acceptance',
          'disposable hosted acceptance VM required')
    check(len(sys.argv) == 2 and sys.argv[1] in ('enqueue', 'pending', 'drain'), 'invalid phase')
    phase = sys.argv[1]
    client = acceptance_client(os.environ)
    state = Path(os.environ['RUNNER_TEMP']) / 'rinzler-recovery-state.json'
    if phase == 'enqueue':
        queue(client, 0, 0)
        tokens = []
        for case in CASES:
            result = request(client, 'POST', '/submissions?base64_encoded=true&wait=false', 201, payload(case))
            token = result['token']
            check(str(uuid.UUID(token)) == token and token not in tokens, 'invalid or duplicate token')
            tokens.append(token)
        queue(client, 4, 0)
        request(client, 'POST', '/submissions?base64_encoded=true&wait=false', 503, payload(CASES[0]))
        fd = os.open(state, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, 'w') as stream:
            json.dump(tokens, stream)
        print('PASS: four durable pending submissions; fifth rejected at capacity', flush=True)
        return
    tokens = json.loads(state.read_text())
    check(len(tokens) == len(CASES) and len(set(tokens)) == len(CASES)
          and all(str(uuid.UUID(t)) == t for t in tokens), 'invalid saved tokens')
    if phase == 'pending':
        queue(client, 4, 0)
        for token in tokens:
            check(fetch(client, token)['status']['id'] == 1, 'pending submission lost after API restart')
        request(client, 'POST', '/submissions?base64_encoded=true&wait=false', 503, payload(CASES[0]))
        print('PASS: same four pending tokens survive API restart with admission closed', flush=True)
        return
    deadline = time.monotonic() + 90
    for token, case in zip(tokens, CASES):
        while True:
            result = fetch(client, token)
            if result['status']['id'] not in (1, 2):
                break
            check(time.monotonic() < deadline, 'queue recovery deadline exceeded')
            time.sleep(.25)
        check(result['status']['id'] == 3 and result['exit_code'] == 0
              and decode(result, 'stdout') == case[2], 'recovered submission failed')
    queue(client, 0, 0)
    print('PASS: restarted worker drained all four original submissions with correct results', flush=True)

if __name__ == '__main__':
    main()
