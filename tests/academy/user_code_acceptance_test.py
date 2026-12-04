#!/usr/bin/env python3
import base64
import contextlib
import io
import pathlib
import runpy
import tempfile
import unittest
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[2]
ns = runpy.run_path(str(ROOT / 'tests/academy/user_code_acceptance.py'))
Client, decode = ns['Client'], ns['decode']
acceptance_client = ns['acceptance_client']

class AcceptanceClientTest(unittest.TestCase):
    def test_rejects_non_loopback_endpoint(self):
        for url in ('http://example.org:2358', 'https://127.0.0.1:2358', 'http://127.0.0.1:8080', 'http://127.0.0.1:2358/path'):
            with self.subTest(url=url), self.assertRaises(ValueError):
                Client(url, 'token')

    def test_submission_and_poll(self):
        client = Client('http://127.0.0.1:2358', 'token')
        calls = []
        def request(method, path, body=None, authenticated=True):
            calls.append((method, path, body))
            if method == 'POST':
                return 201, {'token': '8f92a8d3-e46c-40d0-81d1-ece95e303856'}
            if len(calls) == 2:
                return 200, {'status': {'id': 1}}
            return 200, {'status': {'id': 3}, 'stdout': base64.b64encode(b'42\n').decode(), 'exit_code': 0}
        with patch.object(client, 'request', side_effect=request), patch('time.sleep'):
            result = client.submit(1401, 'print(42)')
        self.assertEqual(decode(result, 'stdout'), '42\n')
        self.assertEqual(base64.b64decode(calls[0][2]['source_code']), b'print(42)')
        self.assertFalse(calls[0][2]['enable_network'])
        self.assertNotIn('stdin', calls[0][2])
        self.assertEqual(len(calls), 3)

    def test_rejects_malformed_token(self):
        client = Client('http://127.0.0.1:2358', 'token')
        with patch.object(client, 'request', return_value=(201, {'token': '../unsafe'})):
            with self.assertRaisesRegex(RuntimeError, 'invalid submission token'):
                client.submit(1401, 'print(42)')

    def test_requires_explicit_separate_target(self):
        for env in ({}, {'RINZLER_ACCEPTANCE_URL': 'http://127.0.0.1:2358'},
                    {'RINZLER_ACCEPTANCE_URL': 'http://127.0.0.1:2359'}):
            with self.subTest(env=env), self.assertRaises(ValueError):
                acceptance_client(env)

    def test_private_token_required(self):
        with tempfile.TemporaryDirectory() as directory:
            token = pathlib.Path(directory) / 'token'
            token.write_text('test-only-token\n')
            env = {'RINZLER_ACCEPTANCE_URL': 'http://127.0.0.1:2359',
                   'RINZLER_ACCEPTANCE_TOKEN_FILE': str(token)}
            token.chmod(0o644)
            with self.assertRaises(ValueError):
                acceptance_client(env)
            token.chmod(0o600)
            client = acceptance_client(env)
            self.assertEqual(client.base, env['RINZLER_ACCEPTANCE_URL'])
            self.assertEqual(client.token, 'test-only-token')
            link = token.with_name('link')
            link.symlink_to(token)
            env['RINZLER_ACCEPTANCE_TOKEN_FILE'] = str(link)
            with self.assertRaises(ValueError):
                acceptance_client(env)

    def test_existing_qa_token_path_rejected(self):
        with self.assertRaises(ValueError):
            acceptance_client({'RINZLER_ACCEPTANCE_URL': 'http://127.0.0.1:2359',
                               'RINZLER_ACCEPTANCE_TOKEN_FILE': '/opt/rinzler-qa-live/api.token'})

    def test_judge0_wrapped_base64(self):
        output = ('42\n' * 40).encode()
        encoded = base64.encodebytes(output).decode()
        self.assertEqual(decode({'stdout': encoded}, 'stdout'), output.decode())
        self.assertEqual(decode({'stdout': encoded.replace('\n', '\r\n')}, 'stdout'), output.decode())
        with self.assertRaisesRegex(RuntimeError, 'invalid stdout'):
            decode({'stdout': 'NDI= '}, 'stdout')

    def test_invalid_base64(self):
        with self.assertRaisesRegex(RuntimeError, 'invalid stdout'):
            decode({'stdout': '!!!'}, 'stdout')

if __name__ == '__main__':
    unittest.main()
