#!/usr/bin/python3
"""Exercise the real stdio client with isolated, synthetic peers. No browser or user data."""
from pathlib import Path
import json
import socket
import subprocess
import tempfile
import threading
import unittest

CLIENT = Path(__file__).with_name('via-agent')


class ClientTests(unittest.TestCase):
    def start(self, *args, messages=()):
        stream = ''.join(json.dumps(x) + '\n' for x in messages)
        with tempfile.TemporaryDirectory(dir='/tmp', prefix='via-test-') as directory:
            endpoint = Path(directory)/'test.sock'
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as server:
                server.bind(str(endpoint))
                endpoint.chmod(0o600)
                server.listen(1)
                server.settimeout(.5)
                received = []
                def reply():
                    try:
                        peer, _ = server.accept()
                    except (TimeoutError, socket.timeout):
                        return
                    with peer, peer.makefile('rb') as reader:
                        peer.settimeout(2)
                        peer.sendall(b'{"pair":123456}\n{"ok":true,"history":false,"bookmarks":true}\n')
                        for line in reader:
                            request = json.loads(line)
                            received.append(request)
                            if request['op'] in ['spaces','bookmarks','tabs']:
                                response = {"rows":[{"site":"https://local.test"}]}
                            else:
                                response = {"error":"denied"}
                            peer.sendall(json.dumps(response).encode() + b'\n')
                thread = threading.Thread(target=reply)
                thread.start()
                proc = subprocess.run([CLIENT, '--socket', endpoint, *args], input=stream,
                                      text=True, capture_output=True, timeout=5, check=True)
                thread.join(timeout=3)
                self.assertFalse(thread.is_alive())
        return proc, received

    def test_probe(self):
        proc, received = self.start('--probe')
        self.assertIn('123456', proc.stderr)
        self.assertNotIn('123456', proc.stdout)
        self.assertNotIn('local.test', proc.stdout)
        self.assertIn('"rows":"denied"', proc.stdout)
        self.assertEqual([q['op'] for q in received[:4]], ['spaces','tabs','history','bookmarks'])

    def test_mcp(self):
        proc, received = self.start('--mcp', messages=[
            dict(id=0,method='initialize',params={}),
            dict(method='notifications/initialized'),
            dict(id=1,method='tools/list'),
            dict(id=2,method='tools/call',params=dict(name='evaluate')),
            dict(id=3,method='tools/call',params=dict(name='tabs',arguments={'profile':'*'})),
            dict(id=4,method='tools/call',params=dict(name='tabs',arguments={'query':'local'}))])
        rows = [json.loads(line) for line in proc.stdout.splitlines()]
        self.assertEqual([x['id'] for x in rows], list(range(5)))
        self.assertEqual({t["name"] for t in rows[1]["result"]["tools"]},
                         {'spaces','tabs','history','bookmarks','propose'})
        self.assertEqual([x['error']['code'] for x in rows[2:4]], [-32602,-32602])
        self.assertEqual(received, [{'op':'tabs','query':'local'}])
        self.assertIn('local.test',rows[4]['result']['content'][0]['text'])

    def test_unpaired(self):
        proc, received = self.start('--mcp',messages=[
            dict(id=1,method='tools/call',params=dict(name='tabs'))])
        self.assertEqual(received, [])
        self.assertIn("error", json.loads(proc.stdout))

if __name__ == "__main__":
    unittest.main()
