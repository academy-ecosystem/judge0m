#!/usr/bin/env python3
"""Wait for the local persistent Rinzler database and authenticated Redis."""
import os
import socket
import subprocess
import time

def redis_ready():
    def command(stream, *args):
        parts = [arg.encode() for arg in args]
        stream.write(b'*%d\r\n' % len(parts) + b''.join(
            b'$%d\r\n' % len(part) + part + b'\r\n' for part in parts))
        stream.flush()
        return stream.readline(256)
    with socket.create_connection(('127.0.0.1', 6381), timeout=3) as sock:
        with sock.makefile('rwb') as stream:
            return command(stream, 'AUTH', os.environ['REDIS_PASSWORD']) == b'+OK\r\n' and command(stream, 'PING') == b'+PONG\r\n'

def pg_ready():
    result = subprocess.run(['/usr/bin/psql', '-X', '-w', '-h', '127.0.0.1', '-p', '5432',
                             '-U', 'rinzler_acceptance', '-d', 'rinzler_acceptance',
                             '-Atqc', 'SELECT current_database(), current_user'],
                            env=dict(os.environ, PGPASSWORD=os.environ['POSTGRES_PASSWORD'],
                                     PGCONNECT_TIMEOUT='3'),
                            capture_output=True, text=True, timeout=5)
    return result.returncode == 0 and result.stdout.strip() == 'rinzler_acceptance|rinzler_acceptance'

def main():
    required = {'POSTGRES_HOST': '127.0.0.1', 'POSTGRES_PORT': '5432',
                'POSTGRES_DB': 'rinzler_acceptance', 'POSTGRES_USER': 'rinzler_acceptance',
                'REDIS_HOST': '127.0.0.1', 'REDIS_PORT': '6381',
                'RINZLER_USER_CODE_ENABLED': '0'}
    if any(os.environ.get(k) != v for k, v in required.items()):
        raise SystemExit('FAIL: unexpected local acceptance configuration')
    if not all(os.environ.get(k) for k in ('POSTGRES_PASSWORD', 'REDIS_PASSWORD')):
        raise SystemExit('FAIL: missing service credentials')
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        try:
            if pg_ready() and redis_ready():
                print('PASS: authenticated PostgreSQL and Redis ready', flush=True)
                return
        except (OSError, subprocess.SubprocessError):
            pass
        time.sleep(2)
    raise SystemExit('FAIL: PostgreSQL or Redis readiness deadline exceeded')

if __name__ == '__main__':
    main()
