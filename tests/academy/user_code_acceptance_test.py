#!/usr/bin/env python3
import base64
import contextlib
import io
import pathlib
import runpy
import unittest
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[2]
ns = runpy.run_path(str(ROOT / 'tests/academy/user_code_acceptance.py'))
Client, decode = ns['Client'], ns['decode']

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

    def test_invalid_base64(self):
        with self.assertRaisesRegex(RuntimeError, 'invalid stdout'):
            decode({'stdout': '!!!'}, 'stdout')

if __name__ == '__main__':
    unittest.main()
