#!/usr/bin/env python3
"""Disposable CI acceptance of the versioned API using small trusted programs."""
import base64
import os
import time
import uuid
from recovery_smoke import check, queue, request
from user_code_acceptance import acceptance_client, decode

BASE = '/academy/v1/execution'
POST = BASE + '/submissions'

def main():
    check(os.environ.get('RUNNER_ENVIRONMENT') == 'github-hosted' and
          os.environ.get('GITHUB_ACTIONS') == 'true' and
          os.environ.get('POSTGRES_DB') == 'rinzler_acceptance',
          'disposable hosted VM required')
    client = acceptance_client(os.environ)
    if os.environ.get('RINZLER_EXECUTION_API') != 'hosted-ci-v1':
        request(client, 'GET', BASE + '/capabilities', 404)
        request(client, 'POST', POST, 404, {'language_id': 1401, 'source_code': 'eA=='})
        print('PASS: versioned execution route disabled by default', flush=True)
        return
    capabilities = request(client, 'GET', BASE + '/capabilities', 200)
    check(capabilities['mode'] == 'execution-v1-test' and
          capabilities['language_ids'] == [1401, 1501, 1701] and
          capabilities['source_limit_bytes'] == 100000 and
          capabilities['stdin_limit_bytes'] == 100000, 'incorrect execution capabilities')
    enc = lambda text: base64.b64encode(text.encode()).decode()
    valid = {'language_id': 1401, 'source_code': enc('print(42)')}
    status, _ = client.request('POST', POST, valid, authenticated=False)
    check(status == 401, 'unauthenticated write')
    request(client, 'POST', '/submissions?base64_encoded=true&wait=false', 503, valid)
    request(client, 'POST', POST + '?wait=true', 400, valid)
    request(client, 'POST', POST, 413, dict(valid, source_code='A'*280001))
    for changes in ({'language_id': 1502}, {'source_code': '!'}, {'source_code': enc('x'*100001)},
                    {'stdin': enc('x'*100001)}, {'enable_network': True}, {'cpu_time_limit': 8},
                    {'expected_output': enc('42')}, {'additional_files': 'eA=='},
                    {'callback_url': 'https://example.invalid'}, {'source_code': enc(' ')}):
        request(client, 'POST', POST, 422, dict(valid, **changes))
    queue(client, 0, 0)
    print('PASS: versioned admission rejection checks', flush=True)
    fixtures = [
        (1401, 'print(int(input()) * 2)', '21\n', '42\n'),
        (1501, 'class Main { public static void main(String[] args) { System.out.println(6*7); } }', '', '42\n'),
        (1701, '#include <iostream>\nint main(){ std::cout << 6*7 << "\\n"; }', '', '42\n'),
    ]
    def execute(profile, source, stdin):
        row = request(client, 'POST', POST, 201, {'language_id': profile, 'source_code': enc(source), 'stdin': enc(stdin)})
        token = row['token']
        check(str(uuid.UUID(token)) == token, 'invalid token')
        deadline = time.monotonic() + 90
        while time.monotonic() < deadline:
            result = request(client, 'GET', '/submissions/' + token + '?base64_encoded=true&fields=status,exit_code,stdout,stderr,compile_output', 200)
            if result['status']['id'] not in (1, 2):
                break
            time.sleep(.2)
        else:
            raise TimeoutError('execution polling timed out')
        return result
    for profile, source, stdin, expected in fixtures:
        result = execute(profile, source, stdin)
        check(result['status']['id'] == 3 and result['exit_code'] == 0 and
              decode(result, 'stdout') == expected, 'incorrect execution result: ' + str(profile))
        print(f'PASS: execution v1 profile {profile}', flush=True)

    # Additional bounded functional/cleanup regressions on the same disposable
    # worker. No host files or real credentials are accessed.
    checks = [
        ('unicode', 1401, "print(input())", 'Привет\n', 3, 'Привет\n'),
        ('private scratch', 1401, "from pathlib import Path\nPath('fixture.txt').write_text('test')\nprint('ok')", '', 3, 'ok\n'),
        ('scratch cleared', 1401, "from pathlib import Path\nprint(Path('fixture.txt').exists())", '', 3, 'False\n'),
        ('compilation diagnostics', 1701, 'int main( {', '', 6, None),
        ('nonzero exit', 1401, 'raise SystemExit(7)', '', 11, None),
        ('wall timeout', 1401, 'import time\ntime.sleep(10)', '', 5, None),
        ('bounded output', 1401, "print('x' * 70000, end='')", '', 11, 'x' * 65536),
        ('worker after errors', 1401, 'print(42)', '', 3, '42\n'),
    ]
    for label, profile, source, stdin, status, expected in checks:
        result = execute(profile, source, stdin)
        check(result['status']['id'] == status, label + ': unexpected status')
        if expected is not None:
            check(decode(result, 'stdout') == expected, label + ': incorrect output')
        if label == 'compilation diagnostics':
            check(bool(decode(result, 'compile_output')), 'missing compiler diagnostics')
        if label == 'nonzero exit':
            check(result['exit_code'] == 7, 'incorrect exit code')
        print('PASS: execution v1 ' + label, flush=True)
    print('EXECUTION V1 EXTENDED REGRESSION: 8/8 PASS', flush=True)
    queue(client, 0, 0)
    print('EXECUTION API V1: 3/3 PASS', flush=True)

if __name__ == '__main__':
    main()
