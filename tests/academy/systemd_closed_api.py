#!/usr/bin/env python3
"""Verify the closed API across service restarts on a disposable hosted VM."""
import os
import sys
import time

from recovery_smoke import check, request, payload, queue
from user_code_acceptance import acceptance_client

def main():
    check(os.environ.get('GITHUB_ACTIONS') == 'true' and
          os.environ.get('RUNNER_ENVIRONMENT') == 'github-hosted',
          'disposable hosted VM required')
    check(len(sys.argv) == 2 and sys.argv[1] in ('empty', 'completed'), 'invalid phase')
    client = acceptance_client(os.environ)
    status, _ = client.request('GET', '/languages', authenticated=False)
    check(status == 401, 'authentication required')
    registry = request(client, 'GET', '/languages', 200)
    check(sorted(item['id'] for item in registry) == [1401, 1501, 1701], 'unexpected runtime registry')
    request(client, 'POST', '/submissions?base64_encoded=true&wait=false', 503,
            payload((1401, 'print(42)\n', '42\n')))
    queue(client, 0, 0)
    print('PASS: closed authenticated API, exact registry, rejected submission, empty queue', flush=True)

if __name__ == '__main__':
    main()
