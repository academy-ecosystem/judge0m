#!/usr/bin/env python3
"""Generate a fresh offline acceptance configuration; never start services."""
import argparse
import importlib.util
import os
from pathlib import Path
import secrets
import stat
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('acceptance_preflight', HERE / 'acceptance-preflight.py')
preflight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preflight)

DEFAULTS = {
    'POSTGRES_PORT': '5432',
    'RINZLER_TOOLCHAIN_LAYOUT': 'system',
    'JUDGE0_SLOT_DIR': '/var/lib/rinzler-acceptance/slots',
    'JUDGE0_BOX_ROOT': '/var/lib/isolate-acceptance',
    'RINZLER_API_ONLY': '0',
    'RINZLER_HOST_QA': '0',
    'RINZLER_HOST_QA_GROUPS': '0',
    'AUTHN_HEADER': 'X-Auth-Token',
    'AUTHZ_HEADER': 'X-Auth-User',
    'RAILS_MAX_THREADS': '2',
    'RAILS_SERVER_PROCESSES': '1',
    'ENABLE_BATCHED_SUBMISSIONS': 'false',
    'ENABLE_SUBMISSION_DELETE': 'false',
    'ENABLE_PER_PROCESS_AND_THREAD_TIME_LIMIT': 'false',
    'ALLOW_ENABLE_PER_PROCESS_AND_THREAD_TIME_LIMIT': 'false',
    'ENABLE_PER_PROCESS_AND_THREAD_MEMORY_LIMIT': 'false',
    'ALLOW_ENABLE_PER_PROCESS_AND_THREAD_MEMORY_LIMIT': 'false',
    'CPU_TIME_LIMIT': '3',
    'MAX_CPU_TIME_LIMIT': '8',
    'WALL_TIME_LIMIT': '8',
    'MAX_WALL_TIME_LIMIT': '15',
    'MEMORY_LIMIT': '393216',
    'MAX_MEMORY_LIMIT': '393216',
    'MAX_PROCESSES_AND_OR_THREADS': '48',
    'MAX_MAX_PROCESSES_AND_OR_THREADS': '48',
    'MAX_FILE_SIZE': '2048',
    'MAX_MAX_FILE_SIZE': '2048',
    'NUMBER_OF_RUNS': '1',
    'MAX_NUMBER_OF_RUNS': '1',
}

def build_environment():
    env = dict(preflight.REQUIRED, **DEFAULTS)
    for key in preflight.SECRETS:
        env[key] = secrets.token_hex(48 if key == 'SECRET_KEY_BASE' else 32)
    if preflight.validate(env):
        raise RuntimeError('generated configuration failed validation')
    return env

def write_private(path, content):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, 'w', encoding='utf-8') as stream:
        stream.write(content)
        stream.flush()
        os.fsync(stream.fileno())

def prepare(directory):
    directory = Path(directory)
    if not directory.is_absolute() or directory == Path('/') or directory.resolve() != directory:
        raise ValueError('absolute canonical output path required')
    if directory.is_relative_to(Path('/opt/rinzler-qa-live')):
        raise ValueError('existing Host QA directory forbidden')
    parent = directory.parent.stat()
    if parent.st_uid != os.geteuid() or parent.st_mode & 0o022:
        raise ValueError('output parent must be owned by operator and not writable by others')
    env = build_environment()
    directory.mkdir(mode=0o700, exist_ok=False)
    write_private(directory / 'acceptance.env', ''.join(f'{k}={v}\n' for k, v in sorted(env.items())))
    write_private(directory / 'acceptance.token', env['AUTHN_TOKEN'] + '\n')
    return directory

class GeneratorTests(unittest.TestCase):
    def test_distinct_credentials(self):
        first, second = build_environment(), build_environment()
        self.assertEqual(preflight.validate(first), [])
        self.assertEqual(first['RINZLER_USER_CODE_ENABLED'], '0')
        self.assertEqual(first['MAX_QUEUE_SIZE'], '16')
        for key in preflight.SECRETS:
            self.assertNotEqual(first[key], second[key])
        self.assertEqual(len({first[key] for key in preflight.SECRETS}), 5)

    def test_private_output_and_no_overwrite(self):
        with tempfile.TemporaryDirectory() as root:
            directory = Path(root) / 'candidate'
            prepare(directory)
            self.assertEqual(stat.S_IMODE(directory.stat().st_mode), 0o700)
            config = directory / 'acceptance.env'
            token = directory / 'acceptance.token'
            for file in (config, token):
                self.assertEqual(stat.S_IMODE(file.stat().st_mode), 0o600)
            original = config.read_text()
            env = dict(line.split('=', 1) for line in original.splitlines())
            self.assertEqual(preflight.validate(env), [])
            self.assertEqual(token.read_text().strip(), env['AUTHN_TOKEN'])
            with self.assertRaises(FileExistsError):
                prepare(directory)
            self.assertEqual(config.read_text(), original)

    def test_reject_unsafe_paths(self):
        for path in ('relative', '/', '/opt/rinzler-qa-live/new'):
            with self.subTest(path=path), self.assertRaises(ValueError):
                prepare(path)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path)
    parser.add_argument('--self-test', action='store_true')
    args = parser.parse_args()
    if args.self_test:
        if args.output:
            parser.error('--self-test cannot be combined with --output')
        unittest.main(argv=[__file__])
        return
    if args.output is None:
        parser.error('--output is required')
    if os.geteuid() == 0:
        parser.error('run as the designated non-root operator')
    try:
        prepare(args.output)
    except (OSError, ValueError, RuntimeError) as error:
        parser.exit(1, f'Configuration generation failed: {error}\n')
    print('PASS: new private acceptance environment and API token generated')
    print('No services, databases or host settings were changed.')

if __name__ == '__main__':
    main()
