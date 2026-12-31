#!/usr/bin/env python3
"""R2 loopback DAV. Serve a real >20 GB H.264 timeline without storing 20 GB."""
import http.server
import importlib.util
import os
from pathlib import Path
import re
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time

repo = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('live', repo/'Scripts/live-local.py')
live = importlib.util.module_from_spec(spec)
sys.dont_write_bytecode = True
spec.loader.exec_module(live)


def word(n):
    return struct.pack('>I', n)


def atoms(data):
    pos = 0
    while pos < len(data):
        length, kind = struct.unpack_from('>I4s', data, pos)
        assert length >= 8 and pos + length <= len(data)
        yield kind, data[pos+8:pos+length]
        pos += length


def atom(name, data):
    return word(len(data)+8) + name + data


def timeline(folder):
    # Each one-second chunk is an independent, closed GOP. Repeat the sample
    # sizes, offsets, keyframe table and durations, not a sparse free atom.
    file = folder/'source.mp4'
    subprocess.run(['ffmpeg', '-loglevel', 'error', '-f', 'lavfi', '-i',
                    'testsrc2=size=1280x720:rate=24:duration=1', '-an', '-c:v', 'libx264',
                    '-preset', 'ultrafast', '-threads', '2', '-g', '24', '-bf', '0',
                    '-b:v', '8M', '-maxrate', '8M', '-minrate', '8M', '-bufsize', '1M',
                    '-x264-params', 'nal-hrd=cbr:scenecut=0:vbv-init=1',
                    '-video_track_timescale', '24000', '-use_editlist', '0', file], check=True)
    boxes = dict(atoms(file.read_bytes()))
    body = boxes[b'mdat']
    repeats = 20_000_000_000 // len(body) + 1

    def expand(data, start):
        result = bytearray()
        for name, raw in atoms(data):
            if name in (b'trak', b'mdia', b'minf', b'stbl'):
                raw = expand(raw, start)
            elif name in (b'mvhd', b'mdhd', b'tkhd'):
                assert raw[0] == 0
                pos = 20 if name == b'tkhd' else 16
                duration = int.from_bytes(raw[pos:pos+4], 'big')
                raw = raw[:pos] + word(duration * repeats) + raw[pos+4:]
            elif name == b'stts':
                assert raw[4:] == word(1) + word(24) + word(1000)
                raw = raw[:8] + word(24 * repeats) + raw[12:]
            elif name == b'stss':
                assert raw[4:] == word(1) + word(1)
                raw = raw[:4] + word(repeats) + b''.join(word(i*24+1) for i in range(repeats))
            elif name == b'stsc':
                assert raw[4:] == word(1) + word(1) + word(24) + word(1)
            elif name == b'stsz':
                assert raw[4:12] == word(0) + word(24)
                raw = raw[:8] + word(24 * repeats) + raw[12:] * repeats
            elif name == b'stco':
                assert raw[4:8] == word(1)
                name = b'co64'
                raw = raw[:4] + word(repeats) + b''.join(
                    struct.pack('>Q', start+i*len(body)) for i in range(repeats))
            elif name in (b'ctts', b'edts'):
                raise ValueError('Unexpected sample timing')
            result.extend(atom(name, raw))
        return bytes(result)

    def header(offset):
        return (atom(b'ftyp', boxes[b'ftyp']) + atom(b'moov', expand(boxes[b'moov'], offset)) +
                struct.pack('>I4sQ', 1, b'mdat', repeats * len(body) + 16))

    head = header(len(header(0)))
    size = len(head) + repeats * len(body)
    print('H.264 bytes', size, 'seconds', repeats, 'Mbps', round(len(body)*8/1e6, 3), flush=True)
    assert 0.95e6 < len(body) < 1.05e6

    wrapped = body * 3

    def get(start, end):
        prefix = head[start:end]
        pos = (max(start, len(head)) - len(head)) % len(body)
        return prefix + wrapped[pos:pos+end-start-len(prefix)]
    return size, get


def serve(root):
    size, get = timeline(root)
    live.create_tls(root)
    ledger = root/'bytes'
    ledger.write_text('0')
    lock = threading.Lock()
    refusal = []
    ranges = []
    sent = 0
    free = 0.0

    class DAV(http.server.BaseHTTPRequestHandler):
        protocol_version = 'HTTP/1.1'

        def handle(self):
            try:
                super().handle()
            except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
                # A player can cancel a range before the next TLS read.
                pass

        def log_message(self, *args):
            pass

        def do_PROPFIND(self):
            if self.headers.get('Content-Length'):
                self.rfile.read(int(self.headers['Content-Length']))
            def prop(name):
                kind = '' if name else '<d:collection/>'
                return (f'<d:response><d:href>/dav/{name}</d:href><d:propstat><d:prop>'
                        f'<d:resourcetype>{kind}</d:resourcetype><d:getetag>"r1"</d:getetag>'
                        '<d:getlastmodified>Tue, 01 Dec 2026 12:00:00 GMT</d:getlastmodified>'
                        f'<d:getcontentlength>{size if name else 0}</d:getcontentlength></d:prop>'
                        '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>')
            name = self.path.removeprefix('/dav/').strip('/')
            if name not in ('', 'Movie.mp4', 'Full.mp4'):
                return self.send_error(404)
            xml = prop(name)
            if not name and self.headers.get('Depth') == '1':
                xml += prop('Movie.mp4') + prop('Full.mp4')
            body = ('<d:multistatus xmlns:d="DAV:">' + xml + '</d:multistatus>').encode()
            self.send_response(207)
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Content-Type', 'application/xml')
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            nonlocal sent, free
            arrived = time.monotonic()
            match = re.fullmatch(r'bytes=(\d+)-(\d*)', self.headers.get('Range', ''))
            if not match or self.path.endswith('Full.mp4'):
                time.sleep(0.040)
                refusal.append((self.path, bool(match)))
                self.send_response(200)
                self.send_header('Content-Length', str(size))
                self.send_header('Connection', 'close')
                self.end_headers()
                # Send a prefix to catch a client that accepts it as a range.
                try:
                    self.wfile.write(get(0, 65536))
                except OSError:
                    pass
                self.close_connection = True
                return
            start = int(match[1])
            end = min(size, int(match[2])+1 if match[2] else size)
            ranges.append((start, end))
            if not 0 < end-start <= 1 << 20:
                return self.send_error(416)
            # Pace a response as a single bounded window. A background macOS
            # process may coalesce a 5 ms sleep into 200 ms. Charge the full
            # window, even for an abandoned GET, before delivering its first
            # byte. Only the RTT can overlap with another request's payload.
            with lock:
                free = max(free, arrived + 0.040) + (end-start)/12_500_000
                deadline = free
            remaining = deadline - time.monotonic()
            if remaining > 0:
                time.sleep(remaining)
            self.send_response(206)
            self.send_header('Content-Range', f'bytes {start}-{end-1}/{size}')
            self.send_header('ETag', '"r1"')
            self.send_header('Content-Length', str(end-start))
            self.end_headers()
            for pos in range(start, end, 65536):
                data = get(pos, min(pos+65536, end))
                try:
                    self.wfile.write(data)
                except OSError:
                    return
                with lock:
                    sent += len(data)
                    tmp = root/'count'
                    tmp.write_text(str(sent))
                    tmp.replace(ledger)

    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(root/'certs/public.crt', root/'certs/private.key')
    with http.server.ThreadingHTTPServer(('127.0.0.1', 0), DAV) as server:
        server.socket = context.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run([repo/'Scripts/test-cloud-drive.sh', '--packaged', '--finder-media'],
                           env=dict(os.environ, FLOPPY_MEDIA_ROOT=str(root),
                                    FLOPPY_MEDIA_PORT=str(server.server_port)), timeout=600, check=True)
        finally:
            server.shutdown()
            print('DAV 206 requests', len(ranges), 'payload bytes', sent, '200 responses', len(refusal))
        assert ranges and all(0 < b-a <= 1 << 20 for a,b in ranges)
        assert max(a for a,b in ranges) > 18_000_000_000
        assert len(refusal) == 1 and all(name == '/dav/Full.mp4' and partial for name,partial in refusal)


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as work:
        serve(Path(work))
