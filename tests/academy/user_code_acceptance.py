#!/usr/bin/env python3
"""Exercise a configured local Rinzler instance with small controlled programs.

This test submits real code. Use only after the execution host has been reviewed.
The test does not certify isolation or authorize arbitrary student workloads.
"""
import base64
import json
import os
import stat
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class Client:
    def __init__(self, base, token, timeout=90):
        if base not in ('http://127.0.0.1:2358', 'http://127.0.0.1:2359'):
            raise ValueError('only the configured loopback test endpoints are supported')
        if not token or '\n' in token or '\r' in token:
            raise ValueError('invalid token')
        self.base, self.token, self.timeout = base, token, timeout
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())

    def request(self, method, path, body=None, authenticated=True):
        data = None if body is None else json.dumps(body).encode()
        headers = {'Accept': 'application/json'}
        if authenticated:
            headers['X-Auth-Token'] = self.token
        if data is not None:
            headers['Content-Type'] = 'application/json'
        request = urllib.request.Request(self.base + path, data=data, headers=headers, method=method)
        try:
            response = self.opener.open(request, timeout=10)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            raw = response.read(1024 * 1024 + 1)
            if len(raw) > 1024 * 1024:
                raise RuntimeError('oversized response')
            try:
                decoded = json.loads(raw) if raw else {}
            except (ValueError, UnicodeDecodeError) as error:
                raise RuntimeError('invalid JSON response') from error
            return response.status, decoded

    def submit(self, profile, source, stdin=None, cpu=3, wall=8, memory=393216, processes=48):
        encoded = lambda text: base64.b64encode(text.encode()).decode()
        body = {'language_id': profile, 'source_code': encoded(source),
                'cpu_time_limit': cpu, 'wall_time_limit': wall, 'memory_limit': memory,
                'max_processes_and_or_threads': processes, 'number_of_runs': 1,
                'enable_network': False}
        if stdin is not None:
            body['stdin'] = encoded(stdin)
        status, response = self.request('POST', '/submissions?base64_encoded=true&wait=false', body)
        if status != 201:
            raise RuntimeError(f'submission rejected: HTTP {status}')
        token = response.get('token')
        try:
            if str(uuid.UUID(token)) != token:
                raise ValueError('non-canonical token')
        except (ValueError, TypeError, AttributeError) as error:
            raise RuntimeError('invalid submission token') from error
        deadline = time.monotonic() + self.timeout
        while time.monotonic() < deadline:
            status, response = self.request('GET', f'/submissions/{token}?base64_encoded=true&fields=status,stdout,stderr,compile_output,exit_code')
            if status != 200:
                raise RuntimeError(f'poll failed: HTTP {status}')
            state = response.get('status', {}).get('id')
            if state not in (1, 2):
                if not isinstance(state, int) or not 3 <= state <= 14:
                    raise RuntimeError('invalid terminal status')
                return response
            time.sleep(.2)
        raise TimeoutError('poll timeout: the job may still be executing')


def decode(result, field):
    try:
        encoded = result.get(field) or ''
        # Judge0's Ruby Base64.encode64 emits line breaks; ignore only CR/LF.
        if not isinstance(encoded, str):
            raise ValueError('expected base64 string')
        return base64.b64decode(encoded.replace('\r', '').replace('\n', ''), validate=True).decode('utf-8')
    except (ValueError, UnicodeDecodeError) as error:
        raise RuntimeError(f'invalid {field}') from error


def acceptance_client(env):
    # The existing fixed-fixture QA instance occupies port 2358.
    # Require explicit selection of the separate acceptance instance.
    if env.get('RINZLER_ACCEPTANCE_URL') != 'http://127.0.0.1:2359':
        raise ValueError('explicit acceptance URL http://127.0.0.1:2359 required')
    token_name = env.get('RINZLER_ACCEPTANCE_TOKEN_FILE')
    if not token_name:
        raise ValueError('explicit acceptance token file required')
    token_path = Path(token_name)
    if not token_path.is_absolute() or token_path.resolve() != token_path:
        raise ValueError('absolute, non-symlink token path required')
    if token_path.is_relative_to(Path('/opt/rinzler-qa-live')):
        raise ValueError('existing Host QA credentials must not be used')
    fd = os.open(token_path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as token_file:
        info = os.fstat(token_file.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
            raise ValueError('token file must be regular, private and operator-owned')
        raw = token_file.read(4097)
        if len(raw) > 4096:
            raise ValueError('token file too large')
    return Client(env['RINZLER_ACCEPTANCE_URL'], raw.decode('utf-8').strip())


def main():
    if os.environ.get('RINZLER_EXECUTION_ACCEPTANCE') != 'controlled-programs':
        raise SystemExit('Set RINZLER_EXECUTION_ACCEPTANCE=controlled-programs for this explicit code execution test')
    client = acceptance_client(os.environ)
    status, _ = client.request('GET', '/languages', authenticated=False)
    if status != 401:
        raise RuntimeError(f'authentication check failed: HTTP {status}')
    print('PASS: authentication required', flush=True)
    cases = [
        ('Python', 1401, 'a, b = map(int, input().split())\nprint(a + b)\n'),
        ('Java', 1501, 'import java.util.*; class Main { public static void main(String[] args) { Scanner s = new Scanner(System.in); System.out.println(s.nextInt()+s.nextInt()); } }'),
        ('C++', 1701, '#include <iostream>\nint main(){ int a,b; std::cin >> a >> b; std::cout << a+b << "\\n"; }\n'),
    ]
    for name, profile, source in cases:
        result = client.submit(profile, source, '17 25\n')
        if result['status']['id'] != 3 or result.get('exit_code') != 0 or decode(result, 'stdout') != '42\n':
            raise RuntimeError(f'{name}: incorrect output or status')
        print(f'PASS: {name} submitted program', flush=True)
    result = client.submit(1401, 'print(42)\n')
    if result['status']['id'] != 3 or decode(result, 'stdout') != '42\n':
        raise RuntimeError('Python program without stdin failed')
    print('PASS: Python submission without stdin', flush=True)
    result = client.submit(1401, "import os\nprint(os.path.exists('/etc/shadow'))\n")
    if result['status']['id'] != 3 or decode(result, 'stdout') != 'False\n':
        raise RuntimeError('sandbox /etc/shadow visibility check failed')
    print('PASS: /etc/shadow unavailable', flush=True)
    api_port = int(client.base.rsplit(':', 1)[1])
    network_probe = ("import socket\ns = socket.socket()\ns.settimeout(0.5)\n"
                     f"try:\n s.connect(('127.0.0.1', {api_port}))\n"
                     "except OSError:\n print('blocked')\n"
                     "else:\n print('reachable')\nfinally:\n s.close()\n")
    result = client.submit(1401, network_probe)
    if result['status']['id'] != 3 or decode(result, 'stdout') != 'blocked\n':
        raise RuntimeError('sandbox host-loopback network check failed')
    print('PASS: host loopback connection blocked', flush=True)
    result = client.submit(1701, 'int main( { this is invalid; }')
    if result['status']['id'] != 6:
        raise RuntimeError('C++ compilation error did not return status 6')
    print('PASS: C++ compilation error', flush=True)
    result = client.submit(1401, 'while True:\n    pass\n', cpu=1, wall=5)
    if result['status']['id'] != 5:
        raise RuntimeError('Python time limit did not return status 5')
    print('PASS: Python time limit', flush=True)
    print('RINZLER USER CODE FUNCTIONAL ACCEPTANCE: 9/9 PASS', flush=True)


if __name__ == '__main__':
    main()
