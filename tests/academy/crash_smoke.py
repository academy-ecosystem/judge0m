#!/usr/bin/env python3
"""Crash containment acceptance on a disposable hosted VM, never production."""
import json
import os
from pathlib import Path
import signal
import sys
import time
import uuid

from recovery_smoke import check, request, payload, queue, fetch
from user_code_acceptance import acceptance_client, decode

CASES = (
    (1401, "import time\nprint('crash-ready', flush=True)\ntime.sleep(12)\n", "crash-ready\n"),
    (1401, "print(46)\n", "46\n"),
)

def main():
    check(os.environ.get('GITHUB_ACTIONS') == 'true' and
          os.environ.get('RUNNER_ENVIRONMENT') == 'github-hosted' and
          os.environ.get('POSTGRES_DB') == 'rinzler_acceptance',
          'disposable hosted VM required')
    check(len(sys.argv) in (2, 3) and sys.argv[1] in ('enqueue', 'kill', 'verify', 'resumed'), 'invalid phase')
    phase = sys.argv[1]
    client = acceptance_client(os.environ)
    state = Path(os.environ['RUNNER_TEMP']) / 'rinzler-crash-state.json'
    if phase == 'enqueue':
        queue(client, 0, 0)
        tokens = []
        for i, case in enumerate(CASES):
            body = payload(case)
            if i == 0:
                body['wall_time_limit'] = 15
            token = request(client, 'POST', '/submissions?base64_encoded=true&wait=false', 201, body)['token']
            check(str(uuid.UUID(token)) == token and token not in tokens, 'invalid token')
            tokens.append(token)
        queue(client, 2, 0)
        fd = os.open(state, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, 'w') as stream:
            json.dump(tokens, stream)
        print('PASS: crash fixture and independent pending job admitted', flush=True)
        return
    tokens = json.loads(state.read_text())
    check(len(tokens) == 2 and len(set(tokens)) == 2 and all(str(uuid.UUID(t)) == t for t in tokens), 'invalid state')
    marker = Path(os.environ['JUDGE0_SLOT_DIR']) / '0.lock'
    box = Path(os.environ['JUDGE0_BOX_ROOT']) / '0'
    if phase == 'kill':
        check(len(sys.argv) == 3, 'worker PID required')
        pid = int(sys.argv[2])
        check(pid > 1, 'invalid PID')
        # Confirm actual trusted program execution from its private control stdout.
        deadline = time.monotonic() + 40
        while time.monotonic() < deadline:
            os.kill(pid, 0)
            for output in Path('/tmp').glob('rinzler-job-*/stdout.txt'):
                try:
                    if (output.parent.stat().st_uid == os.geteuid() and
                            output.read_bytes() == b'crash-ready\n' and
                            marker.read_text() == 'dirty\n' and box.is_dir() and
                            fetch(client, tokens[0])['status']['id'] == 2):
                        check(fetch(client, tokens[1])['status']['id'] == 1, 'independent job not pending')
                        os.kill(pid, signal.SIGKILL)
                        print('PASS: worker killed during confirmed fixture execution', flush=True)
                        return
                except FileNotFoundError:
                    continue
            time.sleep(.1)
        raise RuntimeError('did not observe active trusted fixture before deadline')
    if phase == 'resumed':
        deadline = time.monotonic() + 60
        while True:
            result = fetch(client, tokens[1])
            if result['status']['id'] not in (1, 2):
                break
            check(time.monotonic() < deadline, 'resumed job timed out')
            time.sleep(.25)
        check(result['status']['id'] == 3 and result['exit_code'] == 0
              and decode(result, 'stdout') == CASES[1][2], 'resumed job failed')
        check(fetch(client, tokens[0])['status']['id'] == 13, 'interrupted job was replayed')
        queue(client, 0, 0)
        check(marker.read_text() == '' and not box.exists(), 'pool not clean after resumed job')
        print('PASS: original pending job completed; interrupted token retains terminal error', flush=True)
        return
    queue(client, 1, 1)
    check(fetch(client, tokens[0])['status']['id'] == 2, 'interrupted row was changed or retried')
    check(fetch(client, tokens[1])['status']['id'] == 1, 'pending row was consumed')
    check(marker.read_text() == 'dirty\n' and box.is_dir(), 'quarantined sandbox not retained')
    print('PASS: interrupted and pending rows preserved; dirty sandbox quarantined', flush=True)

if __name__ == '__main__':
    main()
