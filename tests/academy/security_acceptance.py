#!/usr/bin/env python3
"""Bounded defensive acceptance fixtures for a disposable hosted VM."""
import os
import time
import uuid

from recovery_smoke import check, payload, queue, request
from user_code_acceptance import acceptance_client, decode

PATH = '/submissions?base64_encoded=true&wait=false'
CASE = (1401, 'print(42)\n', '42\n')

def reject(client, label, changes, status=422):
    body = payload(CASE)
    body.update(changes)
    request(client, 'POST', PATH, status, body)
    queue(client, 0, 0)
    print(f'PASS: API rejects {label}', flush=True)

def execute(client, label, source, expected=None, allowed=(3,), **limits):
    body = payload((1401, source, expected or ''))
    if expected is None:
        del body['expected_output']
    body.update(limits)
    result = request(client, 'POST', PATH, 201, body)
    token = result['token']
    check(str(uuid.UUID(token)) == token, 'invalid token')
    deadline = time.monotonic() + 40
    while True:
        result = request(client, 'GET', f'/submissions/{token}?base64_encoded=true&fields=status,stdout,stderr,exit_code,memory', 200)
        if result['status']['id'] not in (1, 2):
            break
        check(time.monotonic() < deadline, 'security fixture timed out')
        time.sleep(.2)
    check(result['status']['id'] in allowed, f'{label}: unexpected status {result["status"]["id"]}')
    if expected is not None:
        check(result['exit_code'] == 0 and decode(result, 'stdout') == expected, f'{label}: unexpected output')
    queue(client, 0, 0)
    print(f'PASS: {label} (status {result["status"]["id"]})', flush=True)
    return result

def main():
    check(os.environ.get('GITHUB_ACTIONS') == 'true' and
          os.environ.get('RUNNER_ENVIRONMENT') == 'github-hosted' and
          os.environ.get('POSTGRES_DB') == 'rinzler_acceptance' and
          os.environ.get('JUDGE0_BOX_COUNT') == '1' and
          os.environ.get('RINZLER_SECURITY_ACCEPTANCE') == 'controlled-fixtures',
          'explicit disposable security acceptance required')
    client = acceptance_client(os.environ)
    queue(client, 0, 0)
    request_status, _ = client.request('POST', PATH, payload(CASE), authenticated=False)
    check(request_status == 401, 'unauthenticated write accepted')
    print('PASS: unauthenticated write rejected', flush=True)
    cases = (
        ('unknown language', {'language_id': 999999}),
        ('network enablement', {'enable_network': True}),
        ('callback', {'callback_url': 'http://127.0.0.1:2359/'}),
        ('additional files', {'additional_files': 'YQ=='}),
        ('compiler options', {'language_id': 1701, 'compiler_options': '-O0'}),
        ('command arguments', {'command_line_arguments': 'test'}),
        ('multiple runs', {'number_of_runs': 2}),
        ('CPU limit overflow', {'cpu_time_limit': 9}),
        ('wall limit overflow', {'wall_time_limit': 16}),
        ('memory limit overflow', {'memory_limit': 393217}),
        ('process limit overflow', {'max_processes_and_or_threads': 49}),
        ('file limit overflow', {'max_file_size': 2049}),
        ('per-process time limits', {'enable_per_process_and_thread_time_limit': True}),
        ('per-process memory limits', {'enable_per_process_and_thread_memory_limit': True}),
        ('Java below minimum memory', {'language_id': 1501, 'memory_limit': 65536}),
        ('Java below minimum processes', {'language_id': 1501, 'max_processes_and_or_threads': 1}),
    )
    for label, changes in cases:
        reject(client, label, changes)
    request(client, 'POST', '/submissions?base64_encoded=true&wait=true', 400, payload(CASE))
    request(client, 'POST', '/submissions/batch?base64_encoded=true', 400, {'submissions': [payload(CASE)]})
    queue(client, 0, 0)
    print('PASS: synchronous and batch submissions disabled', flush=True)

    # All probes use tiny, fixed data; no real host secrets or external network.
    execute(client, 'synthetic worker environment hidden',
            "import os\nprint('RINZLER_SECURITY_CANARY' not in os.environ)\n", 'True\n')
    execute(client, 'private scratch file writable',
            "from pathlib import Path\nPath('rinzler-test-marker.txt').write_text('fixture')\nprint('ok')\n", 'ok\n')
    execute(client, 'previous submission scratch file absent',
            "from pathlib import Path\nprint(Path('rinzler-test-marker.txt').exists())\n", 'False\n')
    execute(client, 'wall time limit',
            "import time\ntime.sleep(3)\n", allowed=(5,), wall_time_limit=1)
    # A bounded 48 MiB allocation under a 32 MiB cgroup budget. Isolate may
    # report SIGKILL or a runtime error depending on allocator/kernel behavior.
    execute(client, 'memory limit enforced',
            "data = bytearray(48 * 1024 * 1024)\nprint(len(data))\n",
            allowed=(7, 8, 9, 10, 11, 12), memory_limit=32768)
    execute(client, 'file size limit enforced',
            "with open('small-test.bin', 'wb') as f:\n    f.write(b'x' * 8192)\n",
            allowed=(7, 8, 9, 10, 11, 12), max_file_size=4)
    output = execute(client, 'stdout size bounded',
                     "import sys\nsys.stdout.write('x' * 8192)\nsys.stdout.flush()\n",
                     allowed=(11,), max_file_size=4)
    check(len(decode(output, 'stdout').encode()) == 4096, 'stdout prefix size incorrect')
    output = execute(client, 'stderr size bounded',
                     "import sys\nsys.stderr.write('x' * 8192)\nsys.stderr.flush()\n",
                     allowed=(11,), max_file_size=4)
    check(len(decode(output, 'stderr').encode()) == 4096, 'stderr prefix size incorrect')
    execute(client, 'exact output limit accepted', "import sys\nsys.stdout.write('x' * 4096)\n", 'x' * 4096, max_file_size=4)
    output = execute(client, 'merged output bounded',
                     "import sys\nsys.stdout.write('a' * 3000)\nsys.stderr.write('b' * 3000)\n",
                     allowed=(11,), max_file_size=4, redirect_stderr_to_stdout=True)
    check(len(decode(output, 'stdout').encode()) == 4096, 'merged output prefix size incorrect')
    execute(client, 'worker remains healthy after limits', CASE[1], CASE[2])
    print('RINZLER SECURITY BASELINE: PASS (19 rejection checks, 11 executed fixtures)', flush=True)

if __name__ == '__main__':
    main()
