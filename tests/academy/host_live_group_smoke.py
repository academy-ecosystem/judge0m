#!/usr/bin/env python3
"""Operator-only, loopback integration smoke for fixed-pair group QA."""
import json
from pathlib import Path
import time
import urllib.error
import urllib.request
import uuid

URL = 'http://127.0.0.1:2358'
TOKEN_PATH = Path('/opt/rinzler-qa-live/api.token')
IDS = [1501, 1502, 1601, 1602, 1603, 1701, 1702, 1703]

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())

def req(path, expected, body=None, authenticated=True):
    headers = {'Accept': 'application/json'}
    if authenticated:
        headers['X-Auth-Token'] = TOKEN_PATH.read_text().strip()
    if body is not None:
        headers['Content-Type'] = 'application/json'
        body = json.dumps(body).encode()
    request = urllib.request.Request(URL + path, data=body, headers=headers)
    try:
        response = opener.open(request, timeout=5)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        if response.code != expected:
            raise RuntimeError(f'{path}: HTTP {response.code}, expected {expected}')
        data = response.read(1024 * 1024 + 1)
        if len(data) > 1024 * 1024:
            raise RuntimeError('oversized response')
        return json.loads(data) if expected in (200, 201) else None

def main():
    caps = '/academy/v1/qa/groups/capabilities'
    groups = '/academy/v1/qa/groups'
    req(caps, 401, authenticated=False)
    capability = req(caps, 200)
    if capability.get('mode') != 'fixed-pair-v1' or sorted(capability.get('language_ids', [])) != IDS:
        raise RuntimeError('unexpected capabilities')
    req(groups, 401, {'language_id': 1501}, authenticated=False)
    req(groups, 422, {'language_id': 1401})
    req(groups, 422, {'language_id': 1501, 'source_code': 'untrusted'})
    for language_id in IDS:
        started = time.monotonic()
        created = req(groups, 201, {'language_id': language_id})
        token = created['token']
        if str(uuid.UUID(token)) != token:
            raise RuntimeError('invalid token')
        while True:
            result = req(groups + '/' + token, 200)
            status = result['status_id']
            if status not in (1, 2):
                if status != 3 or result['language_id'] != language_id:
                    raise RuntimeError(f'profile {language_id}: failed status {status}')
                outcome = result['result']
                if outcome['compile_count'] != 1 or [(c['fixture'], c['stdout']) for c in outcome['cases']] != [('positive', '30\n'), ('negative', '3\n')]:
                    raise RuntimeError(f'profile {language_id}: unexpected result')
                print(f'PASS: profile={language_id}; compile=1; cases=2/2; end_to_end={time.monotonic()-started:.3f}s', flush=True)
                break
            if time.monotonic() - started > 90:
                raise RuntimeError(f'profile {language_id}: timeout; job may still be running')
            time.sleep(.2)
    if any(row['size'] != 0 or row['working'] != 0 for row in req('/workers', 200)):
        raise RuntimeError('queue not empty after test')
    print('RINZLER GROUP LIVE QA: 16/16 PASS', flush=True)

if __name__ == '__main__':
    main()
