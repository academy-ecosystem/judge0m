#!/usr/bin/env python3
"""Render private infrastructure configuration; never install or start services."""
import argparse
import importlib.util
import os
from pathlib import Path
import re
import stat
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('acceptance_preflight', HERE / 'acceptance-preflight.py')
preflight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preflight)

def load_env(path):
    if not path.is_absolute() or path.resolve() != path:
        raise ValueError('canonical private environment path required')
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'r', encoding='utf-8') as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
            raise ValueError('environment must be private and operator-owned')
        raw = stream.read(16385)
    if len(raw) > 16384:
        raise ValueError('oversized environment')
    env = {}
    for line in raw.splitlines():
        key, sep, value = line.partition('=')
        if not sep or not re.fullmatch(r'[A-Z][A-Z0-9_]*', key) or key in env:
            raise ValueError('invalid or duplicate environment key')
        env[key] = value
    return env

def render(env):
    if preflight.validate(env):
        raise ValueError('dedicated closed-admission configuration required')
    for key in preflight.SECRETS:
        if not re.fullmatch(r'[0-9a-f]{64,96}', env[key]):
            raise ValueError('use freshly generated hexadecimal credentials')
    for key, expected in {
        'POSTGRES_PORT': '5432',
        'JUDGE0_SLOT_DIR': '/var/lib/rinzler-acceptance/slots',
        'JUDGE0_BOX_ROOT': '/var/lib/isolate-acceptance',
    }.items():
        if env.get(key) != expected:
            raise ValueError('unexpected dedicated infrastructure setting: ' + key)
    return {
        'postgresql.conf.fragment': """listen_addresses = '127.0.0.1'
port = 5432
password_encryption = 'scram-sha-256'
max_connections = 30
shared_buffers = '128MB'
""",
        'pg_hba.conf': """# Dedicated new PostgreSQL cluster only
local all postgres peer
host rinzler_acceptance rinzler_acceptance 127.0.0.1/32 scram-sha-256
local all all reject
host all all 0.0.0.0/0 reject
host all all ::/0 reject
""",
        'initialize-db.sql': """\\set ON_ERROR_STOP on
SET password_encryption = 'scram-sha-256';
SET log_statement = 'none';
CREATE ROLE rinzler_acceptance LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 12 PASSWORD '""" + env['POSTGRES_PASSWORD'] + """';
CREATE DATABASE rinzler_acceptance OWNER rinzler_acceptance;
REVOKE CONNECT ON DATABASE rinzler_acceptance FROM PUBLIC;
""",
        'redis.conf': """bind 127.0.0.1
protected-mode yes
port 6381
daemonize no
supervised no
dir /var/lib/rinzler-acceptance-redis
requirepass """ + env['REDIS_PASSWORD'] + """
maxmemory 128mb
maxmemory-policy noeviction
appendonly yes
appendfsync everysec
""",
        'accounts.txt': """rinzler-api: separate system account, nologin, no privileged supplementary groups
rinzler-worker: separate system account, nologin, no privileged supplementary groups
rinzler-redis: separate system account, nologin, no privileged supplementary groups
postgres: dedicated cluster administrator, no application use
/var/lib/rinzler-acceptance-api: rinzler-api 0700
/var/lib/rinzler-acceptance-worker: rinzler-worker 0700
/var/lib/rinzler-acceptance/slots: rinzler-worker 0700
/var/lib/rinzler-acceptance-redis: rinzler-redis 0700
/var/lib/isolate-acceptance: root 0755, exclusive reviewed Isolate pool
""",
    }

def write_configs(env, output):
    files = render(env)
    if not output.is_absolute() or output.resolve() != output or output == Path('/'):
        raise ValueError('canonical absolute output required')
    parent = output.parent.stat()
    if parent.st_uid != os.geteuid() or parent.st_mode & 0o022:
        raise ValueError('private operator-owned output parent required')
    output.mkdir(mode=0o700, exist_ok=False)
    for name, content in files.items():
        fd = os.open(output / name, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, 'w', encoding='utf-8') as stream:
            stream.write(content)
    return files.keys()

class Tests(unittest.TestCase):
    def env(self):
        env = dict(preflight.REQUIRED, POSTGRES_PORT='5432', JUDGE0_SLOT_DIR='/var/lib/rinzler-acceptance/slots', JUDGE0_BOX_ROOT='/var/lib/isolate-acceptance')
        env.update({k: str(i+1)*64 for i,k in enumerate(preflight.SECRETS)})
        return env
    def test_templates(self):
        env = self.env()
        files = render(env)
        self.assertIn("listen_addresses = '127.0.0.1'", files['postgresql.conf.fragment'])
        self.assertIn('scram-sha-256', files['pg_hba.conf'])
        self.assertIn('NOSUPERUSER NOCREATEDB NOCREATEROLE', files['initialize-db.sql'])
        self.assertIn('bind 127.0.0.1', files['redis.conf'])
        self.assertIn(env['REDIS_PASSWORD'], files['redis.conf'])
        self.assertNotIn(env['AUTHN_TOKEN'], ''.join(files.values()))
    def test_closed_and_credentials(self):
        for key, value in [('RINZLER_USER_CODE_ENABLED','1'), ('POSTGRES_PORT','5433'), ('POSTGRES_PASSWORD',"'"*64)]:
            env = self.env()
            env[key] = value
            with self.assertRaises(ValueError):
                render(env)
    def test_private_and_no_overwrite(self):
        with tempfile.TemporaryDirectory() as root:
            output = Path(root) / 'config'
            files = write_configs(self.env(), output)
            self.assertEqual(stat.S_IMODE(output.stat().st_mode), 0o700)
            for name in files:
                self.assertEqual(stat.S_IMODE((output/name).stat().st_mode), 0o600)
            with self.assertRaises(FileExistsError):
                write_configs(self.env(), output)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--env', type=Path)
    parser.add_argument('--output', type=Path)
    parser.add_argument('--self-test', action='store_true')
    args = parser.parse_args()
    if args.self_test:
        unittest.main(argv=[__file__])
        return
    if not args.env or not args.output or os.geteuid() == 0:
        parser.error('non-root operator and --env/--output required')
    write_configs(load_env(args.env), args.output)
    print('PASS: private infrastructure configuration rendered; no host services changed')

if __name__ == '__main__':
    main()
