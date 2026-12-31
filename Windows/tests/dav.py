"""Exercise the real range helper against a temporary, loopback-only DAV origin."""
import json
import hashlib
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import ssl
import subprocess
import tempfile
import threading

helper = Path("build/floppy-drive.exe" if os.name == "nt" else "build/test-drive").resolve()
payload = bytes(range(256)) * 8192


class Origin(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_PROPFIND(self):
        if self.path != '/remote.php/dav/files/disposable/document.txt':
            return self.send_error(404)
        data = f"""<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:"><d:response><d:href>{self.path}</d:href>
<d:propstat><d:prop><d:getetag>{self.server.tag}</d:getetag>
<d:getcontentlength>{len(payload)}</d:getcontentlength>
<d:getlastmodified>Mon, 02 Jan 2023 00:00:00 GMT</d:getlastmodified>
<d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
</d:response></d:multistatus>""".encode()
        self.send_response(207)
        self.send_header('Content-Type', 'application/xml')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.server.gets += 1
        if self.path=='/remote.php/dav/files/disposable/document.txt' and not self.headers.get('Range'):
            self.send_response(200)
            value=payload[:-1] if self.server.mode=='short' else payload
            self.send_header('ETag',self.server.tag)
            self.send_header('Content-Length',str(len(value)))
            self.end_headers()
            if self.server.mode=='race':
                self.server.tag='"new"'
            self.wfile.write(value)
            return
        if self.path != '/remote.php/dav/files/disposable/document.txt' or self.headers.get('Range') != 'bytes=4096-8191':
            return self.send_error(400)
        self.send_response(200 if self.server.mode == 'ignored' else 206)
        self.send_header('Content-Length', '4096')
        self.send_header('Content-Range', f'bytes 4096-8191/{len(payload)}')
        self.send_header('ETag', '"other"' if self.server.mode == 'wrong' else self.server.tag)
        self.end_headers()
        if self.server.mode == 'race':
            self.server.tag = '"new"'
        self.wfile.write(payload[4096:8192])


with tempfile.TemporaryDirectory() as directory, ThreadingHTTPServer(('127.0.0.1', 0), Origin) as server:
    root = Path(directory)
    crt, key, config = root / 'test.crt', root / 'tls.key', root / 'test.conf'
    tls = root / 'tls.cfg'
    tls.write_text('[req]\nprompt=no\ndistinguished_name=dn\nx509_extensions=ex\n'
                   '[dn]\nCN=127.0.0.1\n[ex]\nsubjectAltName=IP:127.0.0.1\nbasicConstraints=CA:TRUE\n')
    subprocess.run(['openssl', 'req', '-newkey', 'rsa:2048', '-nodes', '-x509', '-days', '1',
                    '-config', tls, '-keyout', key, '-out', crt], check=True, stderr=subprocess.PIPE)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(crt, key)
    server.socket = ctx.wrap_socket(server.socket, server_side=True)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        def run(command, expected=True, **request):
            result = subprocess.run([helper, command, 'trial:', '--config', config, '--ca-cert', crt,
                                     '--retries', '1', '--low-level-retries', '1'],
                                    input=json.dumps(request).encode(), capture_output=True, timeout=15)
            assert (result.returncode == 0) == expected, (command, result.stderr.decode()[-900:])
            if not expected:
                assert not result.stdout
            return result.stdout

        for vendor in ['other', 'nextcloud']:
            base = f'https://127.0.0.1:{server.server_port}/remote.php/dav/files/disposable/'
            config.write_text(f'[trial]\ntype = webdav\nurl = {base}\nvendor = {vendor}\nuser = disposable\n')
            server.mode, server.gets, server.tag = 'normal', 0, '"original"'
            fields = dict(Subject=run('floppy-identity').decode().strip(), Path='document.txt')
            assert len(fields['Subject']) == 64
            meta = json.loads(run('floppy-range', **fields))
            assert meta['size'] == len(payload) and not server.gets
            params = dict(fields, Version=meta['version'], Offset=4096, Length=4096)
            run('floppy-range', False, **dict(params, Subject='0' * 64))
            run('floppy-range', False, **dict(params, Version='f' * 64))
            assert not server.gets
            assert run('floppy-range', **params) == payload[4096:8192]
            full=dict(fields,Digest=True,Version=meta['version'])
            assert json.loads(run('floppy-range',**full))['digest']==hashlib.sha256(payload).hexdigest()
            for server.mode in ['short','race']:
                run('floppy-range',False,**full)
            server.tag='"original"'
            for server.mode in ['ignored', 'wrong', 'race']:
                run('floppy-range', False, **params)
            server.tag = 'W/"unstable"'
            run('floppy-range', False, **fields)
            print('PASS', vendor, 'metadata, identity, revision, exact range, ignored range, ETag, concurrent edit')
    finally:
        server.shutdown()
        thread.join()
