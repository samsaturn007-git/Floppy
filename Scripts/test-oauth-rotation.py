#!/usr/bin/env python3
"""Exercise the helper's real configuration and token lifecycle using local, synthetic grants."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
from threading import Thread
from urllib.parse import parse_qs, urlsplit


class OAuth(BaseHTTPRequestHandler):
    grants = []
    refreshes = set()
    revoked = set()
    unexpected = []

    def log_message(self, *args):
        pass

    def reply(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        host = self.headers['X-Floppy-Fixture']
        route = urlsplit(self.path).path.rstrip('/')
        body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if route.endswith('/token'):
            form = parse_qs(body.decode())
            if form.get('grant_type') == ['refresh_token'] and form.get('refresh_token') == ['fake-refresh-rotated']:
                self.revoked.add(host)
                return self.reply(dict(error='invalid_grant'), 400)
            if form.get('grant_type') == ['refresh_token'] and form.get('refresh_token') == ['fake-refresh-initial']:
                self.refreshes.add(host)
                return self.reply(dict(access_token='fake-access-refreshed', token_type='Bearer',
                                       refresh_token='fake-refresh-rotated', expires_in=16))
            code = form.get('code', [''])[0]
            verifier = form.get('code_verifier', [])
            if len(verifier) != 1 or not 43 <= len(verifier[0]) <= 128:
                self.unexpected.append((host, 'missing PKCE verifier'))
                return self.reply(dict(error='invalid_request'), 400)
            if code not in ('initial', 'replacement', 'unrelated'):
                return self.reply(dict(error='invalid_grant'), 400)
            self.grants.append((host, code))
            return self.reply(dict(access_token='fake-access-' + code, token_type='Bearer',
                                   refresh_token='fake-refresh-' + code, expires_in=1 if code == 'initial' else 3600))
        auth = self.headers.get('Authorization', '')
        if not auth.startswith('Bearer fake-access-'):
            return self.reply(dict(error='missing grant'), 401)
        identity = '2222' if auth.endswith('unrelated') else '1111'
        if route == '/drive/v3/files/root':
            return self.reply(dict(id='root-' + identity, mimeType='application/vnd.google-apps.folder'))
        if route == '/drive/v3/about':
            return self.reply(dict(user=dict(permissionId=identity)))
        if route == '/drive/v3/files':
            return self.reply(dict(files=[]))
        if route.endswith('/me/drive') or route == '/v1.0/drives/' + identity:
            return self.reply(dict(id=identity, driveType='personal'))
        if route.endswith('/root'):
            return self.reply(dict(id='root-' + identity, name='root', folder=dict(childCount=0)))
        if route.endswith('/children'):
            return self.reply(dict(value=[]))
        if route.endswith('/files/list_folder'):
            return self.reply(dict(entries=[], cursor='cursor', has_more=False))
        if route.endswith('/users/get_current_account'):
            return self.reply(dict(account_id='dbid:' + identity, name=dict(display_name='Sample'),
                                   root_info={'.tag': 'user', 'root_namespace_id': identity,
                                              'home_namespace_id': identity},
                                   account_type={'.tag': 'basic'}))
        if route.endswith('/folders/0/items'):
            return self.reply(dict(entries=[], total_count=0))
        if route.endswith('/users/me'):
            return self.reply(dict(id=identity))
        self.unexpected.append((host, route))
        return self.reply({}, 404)

    do_GET = do_POST


if __name__ == '__main__':
    with ThreadingHTTPServer(('127.0.0.1', 0), OAuth) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run([str(Path(__file__).with_name('test-cloud-drive.sh').resolve()),
                            '--auth-fixture', str(server.server_port)], check=True, timeout=240,
                           env=dict(os.environ, NSUnbufferedIO='YES'))
        finally:
            server.shutdown()
            print("Providers refreshed", len(OAuth.refreshes), "and revoked", len(OAuth.revoked))
            print("Local token responses", len(OAuth.grants), "unexpected routes", OAuth.unexpected[:4])
    assert OAuth.revoked == OAuth.refreshes and len(OAuth.refreshes) == 4 and len(OAuth.grants) == 12 and not OAuth.unexpected
