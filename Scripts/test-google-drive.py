#!/usr/bin/env python3
"""Use the real Google Drive backend with a loopback API and a synthetic token."""
from email.parser import BytesParser
from hashlib import md5
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
from time import sleep
from urllib.parse import parse_qs, unquote, urlsplit


class Drive(BaseHTTPRequestHandler):
    content = b'first'
    changed = False
    updated = False
    interrupted = False
    created = {}
    errors = []

    def log_request(self, code, size=None):
        if int(code) >= 400:
            self.errors.append((self.command, urlsplit(self.path).path, code))

    def reply(self, value):
        data = json.dumps(value).encode() if isinstance(value, dict) else value
        self.send_response(200)
        self.send_header('Content-Type', 'application/json' if isinstance(value, dict) else 'text/plain')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def metadata(self):
        return dict(id='original', name='example.txt', parents=['root-id'], mimeType='text/plain',
                    headRevisionId='last' if self.updated else 'base',
                    # Two Drive revisions can have identical size and millisecond timestamps.
                    modifiedTime='2025-12-01T12:00:0%d.000Z' % (1 + int(self.updated)),
                    size=str(len(self.content)), md5Checksum=md5(self.content).hexdigest())

    def do_GET(self):
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        path = unquote(url.path.removeprefix('/drive/v3/'))
        if self.headers.get('Authorization') != 'Bearer fixture':
            return self.send_error(401)
        if path == 'files/original/revisions':
            if not self.updated:
                return self.reply(dict(revisions=[dict(id='base', md5Checksum=md5(b'rival').hexdigest())]))
            return self.reply(dict(revisions=[
                dict(id='overlap', size='12', modifiedTime='2025-12-01T12:00:01Z',
                     md5Checksum=md5(b'another edit').hexdigest()),
                dict(id='base', md5Checksum=md5(b'rival').hexdigest()),
                dict(id='last', md5Checksum=md5(self.content).hexdigest())]))
        if path == 'files/original/revisions/overlap' and query.get('alt') == ['media']:
            return self.reply(b'another edit')
        if path == 'files/root':
            return self.reply(dict(id='root-id', mimeType='application/vnd.google-apps.folder'))
        if path == 'about':
            return self.reply(dict(storageQuota=dict(limit='10000000000', usage='4000000000',
                                                       usageInDrive='3000000000')))
        if path == 'changes/startPageToken':
            return self.reply(dict(startPageToken='1'))
        if path == 'changes':
            events = []
            if not self.changed and query.get('pageToken') == ['1']:
                Drive.content = b'other'
                Drive.changed = True
                events.append(dict(fileId='original', file=self.metadata()))
            return self.reply(dict(changes=events, newStartPageToken='2'))
        if path == 'files':
            if self.offline.exists():
                Drive.content = b'rival'
                # Reproduce a stalled connection (including a queued token
                # renewal) rather than immediately returning a network error.
                if not Drive.interrupted:
                    Drive.interrupted = True
                    sleep(12)
                self.close_connection = True
                return
            files = [self.metadata()] + [record for record, _ in self.created.values()]
            term = query.get('q', [''])[0]
            if 'name=' in term:
                files = [f for f in files if "name='%s'" % f['name'] in term]
            return self.reply(dict(files=files))
        if path == 'files/original':
            return self.reply(self.content if query.get('alt') == ['media'] else self.metadata())
        if path.startswith('files/new-'):
            record, data = self.created[path.removeprefix('files/new-')]
            return self.reply(data if query.get('alt') == ['media'] else record)
        self.send_error(404)

    def body(self):
        if self.headers.get('Transfer-Encoding') != 'chunked':
            return self.rfile.read(int(self.headers.get('Content-Length', '0')))
        data = bytearray()
        while size := int(self.rfile.readline().split(b';')[0], 16):
            data.extend(self.rfile.read(size))
            self.rfile.read(2)
        self.rfile.readline()
        return bytes(data)

    def multipart(self, data):
        mime = b'Content-Type: ' + self.headers['Content-Type'].encode() + b'\r\n\r\n' + data
        parts = BytesParser().parsebytes(mime)
        return json.loads(parts.get_payload(0).get_payload(decode=True)), parts.get_payload(1).get_payload(decode=True)

    def do_POST(self):
        if self.headers.get('Authorization') != 'Bearer fixture':
            return self.send_error(401)
        if urlsplit(self.path).path != '/upload/drive/v3/files':
            return self.send_error(404)
        record, data = self.multipart(self.body())
        name = record['name']
        if name == 'example.txt' or name in self.created:
            return self.send_error(409)
        record.update(id='new-' + name, size=str(len(data)), md5Checksum=md5(data).hexdigest())
        self.created[name] = record, data
        self.reply(record)

    def do_PATCH(self):
        if self.headers.get('Authorization') != 'Bearer fixture':
            return self.send_error(401)
        path = unquote(urlsplit(self.path).path)
        data = self.body()
        if path == '/upload/drive/v3/files/original':
            _, Drive.content = self.multipart(data)
            Drive.updated = True
        elif path.startswith('/drive/v3/files/new-'):
            record, _ = self.created[path.removeprefix('/drive/v3/files/new-')]
            record.update(json.loads(data))
            return self.reply(record)
        elif path != '/drive/v3/files/original':
            return self.send_error(404)
        self.reply(self.metadata())


if __name__ == '__main__':
    with TemporaryDirectory() as tmp, ThreadingHTTPServer(('127.0.0.1', 0), Drive) as server:
        Drive.offline = Path(tmp) / 'offline'
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run([str(Path(__file__).with_name('test-cloud-drive.sh').resolve()),
                            '--google-fixture', str(server.server_port)], check=True, timeout=180,
                           env=dict(os.environ, FLOPPY_FIXTURE_OFFLINE=str(Drive.offline)))
        finally:
            server.shutdown()
    if Drive.errors:
        raise RuntimeError(Drive.errors)
    if not Drive.interrupted:
        raise RuntimeError('Missing transport interruption during directory refresh')
    if not (Drive.changed and Drive.updated and Drive.content == b'from Finder'):
        raise RuntimeError('Missing change poll or wrong bytes on original Drive file ID')
    if Drive.created['created.txt'][1] != b'new document':
        raise RuntimeError('New Drive file is incomplete')
    if Drive.created['late.txt'][1] != b'late save':
        raise RuntimeError('Save made during the stalled listing was not recovered')
    conflicts = [data for name, (_, data) in Drive.created.items()
                 if name.startswith('example (Floppy conflict ') and name.endswith(').txt')]
    if sorted(conflicts) != [b'another edit', b'offline draft']:
        raise RuntimeError('Wrong or duplicated conflict copy')
    concurrent = [data for name, (_, data) in Drive.created.items()
                  if name == 'concurrent.txt' or name.startswith('concurrent (Floppy conflict ')]
    if sorted(concurrent) != [b'client one', b'client two']:
        raise RuntimeError('Simultaneous creates must retain exactly two edits')
    print('PASS independent Drive API fixture confirmed the original ID, edited bytes and new file')
