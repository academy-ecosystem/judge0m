#!/usr/bin/env python3
"""Read-only preflight for the dedicated acceptance VM; no service changes."""
import os
from pathlib import Path
import stat
import sys
import unittest

REQUIRED = {
    'RINZLER_VM_TEST_ONLY': '1',
    'RINZLER_USER_CODE_ENABLED': '0',
    'JUDGE0_RUNTIME_CATALOG': 'academy',
    'PORT': '2359',
    'POSTGRES_HOST': '127.0.0.1',
    'POSTGRES_DB': 'rinzler_acceptance',
    'POSTGRES_USER': 'rinzler_acceptance',
    'REDIS_HOST': '127.0.0.1',
    'REDIS_PORT': '6381',
    'JUDGE0_ENABLED_LANGUAGE_IDS': '1401,1501,1701',
    'MAX_QUEUE_SIZE': '16',
    'JUDGE0_BOX_COUNT': '1',
    'ENABLE_NETWORK': 'false',
    'ALLOW_ENABLE_NETWORK': 'false',
    'ENABLE_WAIT_RESULT': 'false',
    'ENABLE_CALLBACKS': 'false',
    'ENABLE_ADDITIONAL_FILES': 'false',
    'ENABLE_COMPILER_OPTIONS': 'false',
    'ENABLE_COMMAND_LINE_ARGUMENTS': 'false',
}
REVIEWED_SELECTIONS = ('1401,1501,1701', '1401,1501,1502,1701,1702,1703',
                       '1401,1501,1502,1601,1602,1603,1701,1702,1703')
GCC15_BINARIES = ('/usr/local/judge0m/gcc/15.3.0/bin/g++', '/usr/bin/as', '/usr/bin/ld')
JAVA25_BINARIES = ('/usr/lib/jvm/java-25-openjdk-amd64/bin/java',
                   '/usr/lib/jvm/java-25-openjdk-amd64/bin/javac')
SECRETS = ('AUTHN_TOKEN', 'AUTHZ_TOKEN', 'SECRET_KEY_BASE', 'POSTGRES_PASSWORD', 'REDIS_PASSWORD')
BINARIES = (
    '/usr/local/judge0m/python/3.14.10/bin/python3.14',
    '/usr/lib/jvm/java-21-openjdk-amd64/bin/java',
    '/usr/lib/jvm/java-21-openjdk-amd64/bin/javac',
    '/usr/bin/g++-13',
)

def validate(env):
    errors = [key + ': expected dedicated acceptance setting'
              for key, value in REQUIRED.items() if key != 'JUDGE0_ENABLED_LANGUAGE_IDS' and env.get(key) != value]
    if env.get('JUDGE0_ENABLED_LANGUAGE_IDS') not in REVIEWED_SELECTIONS:
        errors.append('JUDGE0_ENABLED_LANGUAGE_IDS: explicit reviewed selection required')
    expected_layout = 'vps-ubuntu24' if env.get('JUDGE0_ENABLED_LANGUAGE_IDS') == REVIEWED_SELECTIONS[2] else 'system'
    if env.get('RINZLER_TOOLCHAIN_LAYOUT', 'system') != expected_layout:
        errors.append('RINZLER_TOOLCHAIN_LAYOUT: unexpected compiler layout')
    for key in ('RINZLER_API_ONLY', 'RINZLER_HOST_QA', 'RINZLER_HOST_QA_GROUPS'):
        if env.get(key, '0') != '0':
            errors.append(key + ': existing QA mode forbidden')
    for key in SECRETS:
        value = env.get(key, '')
        if len(value) < (64 if key == 'SECRET_KEY_BASE' else 32) or any(c.isspace() for c in value):
            errors.append(key + ': strong single-value credential required')
    if len({env.get(key, '') for key in SECRETS}) != len(SECRETS):
        errors.append('credentials must be distinct')
    for key in ('JUDGE0_SLOT_DIR', 'JUDGE0_BOX_ROOT'):
        raw = env.get(key, '')
        p = Path(raw)
        if not p.is_absolute() or p == Path('/') or str(p) != raw or '..' in p.parts or p.is_relative_to(Path('/opt/rinzler-qa-live')):
            errors.append(key + ': dedicated absolute path required')
    slots = Path(env.get('JUDGE0_SLOT_DIR', ''))
    boxes = Path(env.get('JUDGE0_BOX_ROOT', ''))
    if slots.is_relative_to(boxes) or boxes.is_relative_to(slots):
        errors.append('slot and box directories must be distinct and non-nested')
    return errors

def inspect_host(env):
    errors = []
    if os.geteuid() == 0:
        errors.append('run as the dedicated non-root worker account')
    for key, owner, forbidden in (
        ('JUDGE0_SLOT_DIR', os.geteuid(), 0o077),
        ('JUDGE0_BOX_ROOT', 0, 0o022),
    ):
        p = Path(env[key])
        try:
            s = p.lstat()
            if p.resolve() != p or not stat.S_ISDIR(s.st_mode) or s.st_uid != owner or s.st_mode & forbidden:
                errors.append(key + ': ownership, canonical path or permissions invalid')
            elif not os.access(p, os.X_OK | os.R_OK):
                errors.append(key + ': worker cannot inspect directory')
            elif key == 'JUDGE0_SLOT_DIR' and not os.access(p, os.W_OK):
                errors.append(key + ': worker cannot write private slots')
        except OSError:
            errors.append(key + ': directory unavailable')
    binaries = BINARIES + (JAVA25_BINARIES if env.get('JUDGE0_ENABLED_LANGUAGE_IDS') in REVIEWED_SELECTIONS[1:] else ())
    if env.get('JUDGE0_ENABLED_LANGUAGE_IDS') == REVIEWED_SELECTIONS[2]:
        binaries += GCC15_BINARIES
    for path in binaries:
        if not Path(path).is_file() or not os.access(path, os.X_OK):
            errors.append('missing executable: ' + path)
    lock = Path(__file__).resolve().parents[2] / 'Gemfile.academy.lock'
    if not lock.is_file() or not lock.stat().st_size:
        errors.append('reviewed dependency lockfile missing')
    return errors

class ConfigTests(unittest.TestCase):
    def fixture(self):
        return dict(REQUIRED, AUTHN_TOKEN='a'*32, AUTHZ_TOKEN='e'*32, SECRET_KEY_BASE='b'*64,
                    POSTGRES_PASSWORD='c'*32, REDIS_PASSWORD='d'*32,
                    JUDGE0_SLOT_DIR='/var/lib/rinzler-acceptance/slots',
                    JUDGE0_BOX_ROOT='/var/lib/isolate-acceptance')
    def test_candidate(self):
        self.assertEqual(validate(self.fixture()), [])
    def test_six_profiles(self):
        env = self.fixture()
        env['JUDGE0_ENABLED_LANGUAGE_IDS'] = REVIEWED_SELECTIONS[1]
        self.assertEqual(validate(env), [])
        for selection in ('1401,1501,1502,1701', '1401,1501,1701,1701', '1401,1501,1601,1701'):
            env['JUDGE0_ENABLED_LANGUAGE_IDS'] = selection
            self.assertTrue(validate(env))
    def test_nine_profiles(self):
        env = self.fixture()
        env['JUDGE0_ENABLED_LANGUAGE_IDS'] = REVIEWED_SELECTIONS[2]
        self.assertTrue(validate(env))
        env['RINZLER_TOOLCHAIN_LAYOUT'] = 'vps-ubuntu24'
        self.assertEqual(validate(env), [])
        env['JUDGE0_ENABLED_LANGUAGE_IDS'] = REVIEWED_SELECTIONS[1]
        self.assertTrue(validate(env))
    def test_required_settings(self):
        for key in REQUIRED:
            with self.subTest(key=key):
                env = self.fixture()
                env[key] = 'unexpected'
                self.assertTrue(validate(env))
    def test_qa_settings(self):
        for key, value in [('PORT', '2358'), ('POSTGRES_DB', 'rinzler_qa'),
                           ('REDIS_PORT', '6379'), ('RINZLER_HOST_QA', '1'),
                           ('RINZLER_API_ONLY', '1'),
                           ('JUDGE0_SLOT_DIR', '/opt/rinzler-qa-live/slots')]:
            with self.subTest(key=key):
                env = self.fixture()
                env[key] = value
                self.assertTrue(validate(env))
    def test_credentials(self):
        env = self.fixture()
        env['REDIS_PASSWORD'] = env['POSTGRES_PASSWORD']
        self.assertTrue(validate(env))
        env = self.fixture()
        env['AUTHN_TOKEN'] = 'short'
        self.assertTrue(validate(env))
    def test_missing_and_paths(self):
        self.assertTrue(validate({}))
        env = self.fixture()
        env['JUDGE0_BOX_ROOT'] = env['JUDGE0_SLOT_DIR']
        self.assertTrue(validate(env))

def main():
    if sys.argv[1:] == ['--self-test']:
        unittest.main(argv=[sys.argv[0]])
        return
    config_only = sys.argv[1:] == ['--config-only']
    if sys.argv[1:] and not config_only:
        raise SystemExit('usage: acceptance-preflight.py [--self-test | --config-only]')
    errors = validate(os.environ)
    if not errors and not config_only:
        errors = inspect_host(os.environ)
    for error in errors:
        print('FAIL: ' + error, file=sys.stderr)
    if errors:
        raise SystemExit(1)
    print('PASS: dedicated acceptance configuration' + ('' if config_only else ' and basic host prerequisites'))
    print('Independent isolation review and service checks remain mandatory.')

if __name__ == '__main__':
    main()
