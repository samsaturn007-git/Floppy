#!/usr/bin/env python3
"""Exercise the pinned providers, CLI and session store against disposable HTTP endpoints."""
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
from urllib.parse import parse_qs, unquote, urlsplit

MIB = 1 << 20
DATA = bytes(range(256)) * (21 * MIB // 256) + b'final'
DESTINATION = 'Floppy Archive/test/clip.bin'
ROOT = Path(__file__).resolve().parents[1]


class Server(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, data=None, status=200, **headers):
        body = json.dumps(data).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        for key, value in headers.items():
            self.send_header(key.replace('_', '-'), value)
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        url = urlsplit(self.path)
        route = unquote(url.path).rstrip('/')
        host = self.headers['X-Floppy-Fixture']
        auth = self.headers.get('Authorization')
        data = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        server = self.server
        server.calls.append((self.command, host, route))
        if host == 'upload.example':
            assert not auth, 'access token sent to a preauthorized URL'
        else:
            assert auth == 'Bearer fake-token', 'missing test token'
        # The cleanup command resolves the name through the actual backend,
        # independently rechecks provider metadata, then binds the mutation.
        label = "Review.bin"
        etag = '"' + server.revision + '"'
        if self.command in ('DELETE', 'PATCH') or route.endswith('/files/delete_v2'):
            if route.endswith('/files/delete_v2'):
                assert json.loads(data) == {'path': 'id:review', 'parent_rev': 'c1'}
            else:
                assert self.headers.get('If-Match') == ('c1' if host == 'api.box.com' else '"c1"')
                assert route.endswith('/files/review') or route.endswith('/items/review')
                if self.command == 'PATCH':
                    assert json.loads(data) == {'trashed': True}
            server.removed += 1
            return self.reply({})
        if route == '/drive/v3/about':
            return self.reply(dict(user=dict(permissionId='user')))
        if route == '/drive/v3/files/review' or (route == '/drive/v3/files' and label in parse_qs(url.query)['q'][0]):
            file = dict(id='review', name=label, size='7', md5Checksum='0'*32, parents=['root-id'], shared=False, ownedByMe=True,
                        mimeType='application/octet-stream', capabilities=dict(canTrash=True))
            return self.reply(file if route.endswith('/review') else dict(files=[file]), ETag=etag)
        if route == '/v1.0/drives/1111':
            return self.reply(dict(id='1111'))
        if route.startswith('/v1.0/drives/') and (route.rstrip(':').endswith('/' + label) or route.endswith('/items/review')):
            return self.reply(dict(id='review', name=label, size=7, eTag=etag, file=dict(mimeType='application/octet-stream'),
                                   parentReference=dict(driveId='1111', id='root')))
        if route.endswith('/users/me'):
            return self.reply(dict(id='user'))
        if route.endswith('/files/review'):
            return self.reply(dict(id='review', type='file', name=label, size=7, item_status='active',
                                   etag=server.revision, owned_by=dict(id='user'), parent=dict(id='0')))
        if route == '/drive/v3/files/root':
            return self.reply(dict(id='root-id', mimeType='application/vnd.google-apps.folder'))
        if route == '/drive/v3/files':
            query = parse_qs(url.query)['q'][0]
            files = []
            for name, key in [('Floppy Archive', 'base'), ('test', 'job')]:
                if "'" + name + "'" in query:
                    files.append(dict(id=key, name=name, mimeType='application/vnd.google-apps.folder'))
            return self.reply(dict(files=files))
        if route.endswith('/generateIds'):
            return self.reply(dict(ids=['reserved']))
        if route == '/upload/drive/v3/files':
            assert json.loads(data)['parents'] == ['job'] and json.loads(data)['id'] == 'reserved'
            server.starts += 1
            return self.reply({}, Location='https://www.googleapis.com/session')
        if route.endswith('/createUploadSession'):
            assert route.endswith('/root:/' + DESTINATION + ':/createUploadSession')
            server.starts += 1
            return self.reply(dict(uploadUrl='https://upload.example/session'))
        if route == '/session':
            if data:
                pos = len(server.content)
                assert self.headers['Content-Range'] == f'bytes {pos}-{pos+len(data)-1}/{len(DATA)}'
                if self.pause():
                    return
                server.content.extend(data)
                if len(server.content) == len(DATA):
                    server.commits += 1
                    return self.reply(dict(id='reserved'), 201)
            else:
                server.probes += 1
            if host == 'upload.example':
                return self.reply(dict(nextExpectedRanges=[f'{len(server.content)}-']), 202 if data else 200)
            return self.reply({}, 308, Range=f'bytes=0-{len(server.content)-1}')
        if route.startswith('/v1.0/drives/'):
            if route.rstrip(':').endswith('/clip.bin'):
                return self.reply(dict(error=dict(code='itemNotFound', message='missing')), 404)
            name = route.rstrip(':').split('/')[-1]
            return self.reply(dict(id='folder-' + name, name=name, folder=dict(childCount=0)))
        if route.endswith('/users/get_current_account'):
            return self.reply(dict(account_id='dbid:1111', name=dict(display_name='Sample'),
                                   root_info={'.tag': 'user', 'root_namespace_id': '1111',
                                              'home_namespace_id': '1111'},
                                   account_type={'.tag': 'basic'}))
        if route.endswith('/files/get_metadata'):
            path = json.loads(data)['path']
            if path.lower() == '/review.bin':
                return self.reply({'.tag': 'file', 'path_lower': path.lower(), 'path_display': '/' + label,
                                   'name': label, 'id': 'id:review', 'is_downloadable': True, 'size': 7, 'rev': server.revision,
                                   'client_modified': '2026-01-01T00:00:00Z', 'server_modified': '2026-01-01T00:00:00Z'})
            if path.endswith('/clip.bin'):
                return self.reply(dict(error_summary='path/not_found/', error={
                    '.tag': 'path', 'path': {'.tag': 'not_found'}}), 409)
            return self.reply({'.tag': 'folder', 'path_lower': path.lower(), 'path_display': path,
                               'name': path.split('/')[-1], 'id': 'id:fixture'})
        if '/files/upload_session/' in route:
            arg = json.loads(self.headers['Dropbox-API-Arg'])
            if route.endswith('/start'):
                server.starts += 1
                return self.reply(dict(session_id='session'))
            assert arg['cursor']['offset'] == len(server.content)
            if route.endswith('/finish'):
                assert arg['commit']['path'] == '/' + DESTINATION
                server.commits += 1
            elif not data:
                server.probes += 1
            elif self.pause():
                return
            server.content.extend(data)
            return self.reply()
        if '/folders/' in route and route.endswith('/items'):
            parent = route.split('/')[-2]
            entries = [dict(id='review', type='file', name=label, size=7, item_status='active',
                            etag=server.revision, parent=dict(id='0'))] if parent == '0' else []
            for key, child, name in [('0', '101', 'Floppy Archive'), ('101', '102', 'test')]:
                if parent == key:
                    entries.append(dict(id=child, name=name, type='folder', item_status='active'))
            return self.reply(dict(entries=entries, total_count=len(entries), offset=0, limit=100))
        if route.endswith('/files/content') and self.command == 'OPTIONS':
            if json.loads(data)['name'] == label:
                existing = dict(type='file', id='review', name=label, etag=server.revision)
                return self.reply(dict(type='error', status=409, code='item_name_in_use',
                                       context_info=dict(conflicts=existing)), 409)
            assert json.loads(data)['name'] == 'clip.bin'
            return self.reply({})
        if route.endswith('/upload_sessions'):
            assert json.loads(data)['folder_id'] == '102'
            server.starts += 1
            return self.reply(dict(id='session', part_size=8 * MIB), 201)
        if route.endswith('/session/parts'):
            if server.parts:
                server.probes += 1
            return self.reply(dict(total_count=len(server.parts), entries=server.parts))
        if route.endswith('/upload_sessions/session'):
            if self.pause():
                return
            part = dict(offset=len(server.content), size=len(data), sha1=hashlib.sha1(data).hexdigest(),
                        part_id=str(len(server.parts)))
            server.content.extend(data)
            server.parts.append(part)
            return self.reply(dict(part=part))
        if route.endswith('/session/commit'):
            assert json.loads(data)['parts'] == server.parts
            assert self.headers['Digest'] == 'sha=' + base64.b64encode(hashlib.sha1(DATA).digest()).decode()
            server.commits += 1
            return self.reply({}, 201)
        server.unexpected.append((host, route))
        return self.reply({}, 404)

    def pause(self):
        if self.server.content and not self.server.paused:
            self.server.paused = True
            self.reply({}, 503, Retry_After='1')
            return True
        return False

    do_GET = do_PUT = do_OPTIONS = do_DELETE = do_PATCH = do_POST


def exercise(helper, server, kind, temp):
    server.content = bytearray()
    server.paused = False
    server.revision, server.removed = "c1", 0
    server.calls, server.unexpected, server.parts = [], [], []
    server.starts = server.probes = server.commits = 0
    conf = temp / 'fixture.conf'
    source = temp / 'clip.bin'
    source.write_bytes(DATA)
    token = json.dumps(dict(access_token='fake-token', token_type='Bearer', expiry='2099-01-01T00:00:00Z'))
    conf.write_text(f'[provider]\ntype = {kind}\ntoken = {token}\nclient_id = fixture\n' +
                    ('drive_id = 1111\ndrive_type = personal\n' if kind == 'onedrive' else ''))
    args = [str(helper), '--config', str(conf), '--cache-dir', str(temp/'cache'),
            '--retries', '1', '--low-level-retries', '1', 'floppy-upload', 'provider:', DESTINATION, str(source)]
    env = dict(os.environ, FLOPPY_UPLOAD_DIGEST=hashlib.sha256(DATA).hexdigest(), FLOPPY_KEY='local-test-configuration',
               FLOPPY_UPLOAD_STATE=str(temp/'session'), FLOPPY_UPLOAD_BINDING=kind + '/fixture')
    try:
        first = subprocess.run(args, env=env, timeout=35, capture_output=True)
        assert first.returncode and server.paused and 0 < len(server.content) < len(DATA), 'missing interruption'
        second = subprocess.run(args, env=dict(env, FLOPPY_RESUME_ONLY='1'), timeout=35, capture_output=True)
        assert second.returncode == 0 and server.content == DATA, 'incorrect recovery'
        assert server.starts == server.commits == 1 and server.probes >= 1 and not server.unexpected
        print('PASS real helper, interrupted transfer, existing session and exact bytes', kind, flush=True)
        def cleanup(action='review', fingerprint='', path='Review.bin'):
            request = json.dumps(dict(Path=path, Action=action, Fingerprint=fingerprint)).encode()
            return subprocess.run(args[:-4] + ['floppy-cleanup', 'provider:'], input=request, env=env,
                                  timeout=35, capture_output=True)
        assert cleanup(path=DESTINATION, action='delete', fingerprint='0'*64).returncode
        result = cleanup()
        assert not result.returncode, result.stderr.decode()[:250]
        review = json.loads(result.stdout)
        assert review['Size'] == 7 and review['Action'] == ('delete' if kind == 'box' else 'trash')
        assert len(review['Object']) == len(review['Fingerprint']) == 64 and not server.removed
        server.revision = 'c2'
        assert cleanup(review['Action'], review['Fingerprint']).returncode and not server.removed
        server.revision = 'c1'
        confirmed = cleanup(review['Action'], review['Fingerprint'])
        assert not confirmed.returncode and json.loads(confirmed.stdout) == review
        assert server.removed == 1 and not server.unexpected
        print('PASS protected archive, provider metadata, stale approval and one conditional removal', kind, flush=True)
    except AssertionError:
        print(kind, 'synthetic request trace', server.calls[-14:], flush=True)
        raise


if __name__ == '__main__':
    with ThreadingHTTPServer(('127.0.0.1', 0), Server) as endpoint:
        Thread(target=endpoint.serve_forever, daemon=True).start()
        helper = Path(subprocess.check_output([str(ROOT/'Scripts/cloud-helper.sh'), '--auth-fixture',
                                               str(endpoint.server_port)], text=True).strip())
        assert helper.parent.name.startswith('fixture.') and helper.name == 'rclone'
        try:
            for provider in ['drive', 'onedrive', 'dropbox', 'box']:
                with TemporaryDirectory() as folder:
                    exercise(helper, endpoint, provider, Path(folder))
        finally:
            endpoint.shutdown()
            helper.unlink()
            helper.parent.rmdir()
