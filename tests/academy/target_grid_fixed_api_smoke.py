#!/usr/bin/env python3
"""Operator-run target acceptance: canonical fixtures only, general admission closed."""
import base64
import json
import os
import pwd
from pathlib import Path
from recovery_smoke import check, queue, request
from user_code_acceptance import acceptance_client, decode

PATH = '/submissions?base64_encoded=true&wait=false'
SELECTIONS = {
    '3': [1401, 1501, 1701],
    '6': [1401, 1501, 1502, 1701, 1702, 1703],
    '9': [1401, 1501, 1502, 1601, 1602, 1603, 1701, 1702, 1703],
}

def main():
    check(os.environ.get('RINZLER_TARGET_ACCEPTANCE') == 'controlled-fixtures' and
          pwd.getpwuid(os.geteuid()).pw_name == 'rinzler-deploy' and
          os.environ.get('RINZLER_ACCEPTANCE_TOKEN_FILE') ==
          '/var/lib/rinzler-deploy/config/acceptance.token' and
          os.environ.get('RINZLER_ACCEPTANCE_URL') == 'http://127.0.0.1:2359',
          'explicit operator-controlled local fixture acceptance required')
    ids = SELECTIONS[os.environ.get('RINZLER_GRID_TEST_SELECTION', '3')]
    client = acceptance_client(os.environ)
    about = request(client, 'GET', '/about', 200)
    check(about['host_qa_mode'] == 'fixed-python-1401-v1' and
          about['host_qa_profiles'] == ids, 'incorrect compatibility marker')
    registry = request(client, 'GET', '/languages', 200)
    check(sorted(item['id'] for item in registry) == ids, 'unexpected language registry')
    profiles = json.loads((Path(__file__).resolve().parents[2] /
                           'config/academy/host_qa_fixtures.json').read_text())
    encode = lambda value: base64.b64encode(value.encode()).decode()
    first = next(p for p in profiles if p['id'] == 1401)
    body = dict(language_id=1401, source_code=encode(first['source']),
                stdin=encode(first['cases'][0]['input']))
    status, _ = client.request('POST', PATH, body, authenticated=False)
    check(status == 401, 'unauthenticated write accepted')
    for label, changes in (
        ('unknown profile', {'language_id': 999999}),
        *([('inactive profile', {'language_id': 1601})] if 1601 not in ids else []),
        ('modified source', {'source_code': encode('print(42)')}),
        ('unknown input', {'stdin': encode('1 2\n')}),
        ('invalid encoding', {'source_code': '!'}),
    ):
        request(client, 'POST', PATH, 422, dict(body, **changes))
        print('PASS: rejected ' + label, flush=True)
    request(client, 'POST', '/submissions/batch?base64_encoded=true', 503, {'submissions': [body]})
    request(client, 'POST', '/submissions?base64_encoded=true&wait=true', 400, body)
    queue(client, 0, 0)
    for profile in profiles:
        if profile['id'] not in ids:
            continue
        for case in profile['cases']:
            result = client.submit(profile['id'], profile['source'], case['input'])
            check(result['status']['id'] == 3 and result['exit_code'] == 0 and
                  decode(result, 'stdout') == case['output'], f'fixed profile {profile["id"]}: status={result["status"]["id"]}, exit={result.get("exit_code")}, stdout={decode(result, "stdout")!r}, stderr={decode(result, "stderr")!r}, compile={decode(result, "compile_output")!r}')
            print(f"PASS: fixed profile {profile['id']}", flush=True)
    queue(client, 0, 0)
    print(f'GRID FIXED API: {2*len(ids)}/{2*len(ids)} PASS; rejection checks PASS', flush=True)

if __name__ == '__main__':
    main()
