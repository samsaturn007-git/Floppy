#!/usr/bin/env python3
"""Live loopback TLS checks using disposable Apache WebDAV and MinIO storage."""
from pathlib import Path
import os
import http.server
import ssl
import threading
import secrets
import shutil
import socket
import subprocess as sp
import tempfile
import time
import sys

repo = Path(__file__).resolve().parents[1]

def port():
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        return sock.getsockname()[1]

def create_tls(root):
    def openssl(*args):
        sp.run(['openssl', *args], cwd=root, check=True, stderr=sp.PIPE)
    ca = root / 'ca.der'
    certs = root / 'certs'
    certs.mkdir()
    openssl('req','-new','-x509','-newkey','rsa:2048','-nodes','-days','1',
            '-subj','/CN=Temporary Floppy Test CA','-keyout','ca.key','-out','ca.crt',
            '-addext','subjectKeyIdentifier=hash',
            '-addext','basicConstraints=critical,CA:TRUE','-addext','keyUsage=critical,keyCertSign,cRLSign')
    openssl('x509','-in','ca.crt','-outform','DER','-out',str(ca))
    openssl('req','-new','-newkey','rsa:2048','-nodes','-subj','/CN=127.0.0.1',
            '-keyout','certs/private.key','-out','server.csr')
    (root/'ext').write_text('subjectAltName=IP:127.0.0.1\n' +
        'authorityKeyIdentifier=keyid:always\nsubjectKeyIdentifier=hash\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\nkeyUsage=digitalSignature,keyEncipherment\n')
    openssl('x509','-req','-in','server.csr','-CA','ca.crt','-CAkey','ca.key',
            '-CAcreateserial','-days','1','-extfile','ext','-out','certs/public.crt')

def run(root):
    create_tls(root)
    certs = root/'certs'
    ca = root / 'ca.der'
    account = 'floppy' + secrets.token_hex(5)
    password = secrets.token_hex(20)
    sp.run(['/usr/sbin/htpasswd','-iBc',str(root/'users'),account],check=True,
           input=(password+'\n').encode(),stderr=sp.PIPE)
    dav, s3 = port(), port()
    (root/'www/dav').mkdir(parents=True)
    (root/'buckets/floppy-test').mkdir(parents=True)
    modules = 'mpm_prefork unixd authn_core authn_file authz_core authz_user auth_basic ssl dav dav_fs log_config'
    config = ''.join(f'LoadModule {m}_module /usr/libexec/apache2/mod_{m}.so\n' for m in modules.split())
    config += f"""
ServerRoot "{root}"
ServerName 127.0.0.1
KeepAlive Off
Listen 127.0.0.1:{dav}
PidFile "{root}/httpd.pid"
ErrorLog "{root}/apache.log"
CustomLog "{root}/requests.log" "%m %U %>s %B %{{Range}}i"
SSLEngine on
SSLCertificateFile "{certs}/public.crt"
SSLCertificateKeyFile "{certs}/private.key"
DocumentRoot "{root}/www"
DavLockDB "{root}/locks"
<Directory "{root}/www/dav">
  DAV On
  LimitRequestBody 0
  AuthType Basic
  AuthName "Floppy test"
  AuthUserFile "{root}/users"
  Require valid-user
</Directory>
"""
    (root/'httpd.conf').write_text(config)
    services = []
    env = dict(PATH=os.environ['PATH'], HOME=str(root), TMPDIR=str(root),
               MINIO_BROWSER='off', MINIO_UPDATE='off', MINIO_ROOT_USER=account,
               MINIO_ROOT_PASSWORD=password)
    try:
        for target, args in [
            (dav, ['/usr/sbin/httpd','-X','-f',str(root/'httpd.conf')]),
            (s3, ['minio','server','--quiet','--anonymous','--address',f'127.0.0.1:{s3}',
                  '--certs-dir',str(certs),str(root/'buckets')])]:
            proc = sp.Popen(args,cwd=root,env=env,stdout=sp.DEVNULL)
            services.append(proc)
            for _ in range(150):
                if proc.poll() is not None:
                    raise RuntimeError(f'{args[0]} exited during startup')
                try:
                    with socket.create_connection(('127.0.0.1',target),timeout=0.2):
                        break
                except OSError:
                    time.sleep(.1)
            else:
                raise TimeoutError(args[0])
        if "--drive" in sys.argv:
            flags = ['--packaged'] if '--packaged' in sys.argv else []
            if '--stream' in sys.argv:
                flags.extend(flag for flag in ['--intel', '--stream', '--cached', '--game'] if flag in sys.argv)
            sp.run([str(repo/'Scripts/test-cloud-drive.sh'), *flags],cwd=repo,check=True,timeout=300,
                   env=dict(os.environ,FLOPPY_DRIVE_CA=str(root/'ca.crt'),FLOPPY_TEST_ID=account,
                            FLOPPY_TEST_PASSWORD=password,FLOPPY_DAV=str(dav),
                            FLOPPY_DAV_ROOT=str(root/'www/dav')))
            if '--stream' in sys.argv:
                reads = [['GET', *line[4:].rsplit(' ', 3)]
                         for line in (root/'requests.log').read_text().splitlines()
                         if line.startswith('GET /dav/')]
                if any('unopened.dat' in row[1] for row in reads):
                    raise RuntimeError('Read an unused cloud file')
                ranges = [row for row in reads if row[1].endswith('/world.bin')]
                if not ranges or any(row[2] != '206' for row in ranges):
                    raise RuntimeError(f'Expected partial asset requests, got {ranges}')
                count = sum(int(row[3]) for row in ranges)
                if not 0 < count < (4 << 20):
                    raise RuntimeError('Read too much game data')
                print(f'PASS {count} game asset bytes served, two unused 512 MiB files untouched')
                if '--game' in flags:
                    game = [row for row in reads if row[1].startswith('/dav/Orbit Relay/')]
                    sectors = {row[1].split('/')[-1] for row in game if '/Levels/' in row[1]}
                    if sectors != {'sector1.txt', 'sector1.png', 'sector2.txt', 'sector2.png'}:
                        raise RuntimeError(f'Unexpected level downloads {sectors}')
                    launches = [row for row in game if row[1].endswith('/MacOS/OrbitRelay')]
                    if len(launches) != 1:
                        raise RuntimeError(f'Expected one executable read, got {len(launches)}')
                    assets = root/'www/dav/Orbit Relay'
                    size = sum(f.stat().st_size for f in assets.rglob('*') if f.is_file())
                    received = sum(int(row[3]) for row in game)
                    if not 0 < received < size:
                        raise RuntimeError(f'Expected fewer than {size} bytes, received {received} across {len(game)} GETs')
                    print(f'PASS Orbit Relay received {received} bytes including retries, game size {size}, levels 3–6 untouched')
                return
            requests = [line.split() for line in (root/'requests.log').read_text().splitlines()
                        if line.startswith("GET /dav/sparse-40GB.mov ")]
            total = 0
            for _, _, status, sent, header in requests:
                if status != '206' or not header.startswith("bytes="):
                    raise RuntimeError(f"Expected partial video reads, got {requests}")
                start, end = map(int, header[6:].split('-'))
                if not 0 < end - start + 1 <= 1 << 20 or int(sent) > 1 << 20:
                    raise RuntimeError(f"Oversized range {header}")
                total += int(sent)
            if not 0 < total < 16 << 20:
                raise RuntimeError(f"Unexpected movie transfer: {requests}")
            print(f"PASS {len(requests)} HTTPS ranges up to 1 MiB, {total} response bytes")
            return
        binary = repo/'.build/debug/Checks'
        class Interrupted(http.server.BaseHTTPRequestHandler):
            def pause_headers(self, resumed):
                self.send_response(206 if resumed else 200)
                self.send_header('ETag', '"pause-v1"')
                self.send_header('Content-Length', '1048576' if resumed else '2097152')
                if resumed:
                    self.send_header('Content-Range', 'bytes 1048576-2097151/2097152')
                self.end_headers()

            def do_HEAD(self):
                if self.path not in ('/pause.bin','/retry.bin','/changed.bin','/cut-again.bin','/cancel.bin','/denied.bin'):
                    return self.send_error(404)
                self.pause_headers(False)

            def do_GET(self):
                if self.path in ('/retry.bin','/changed.bin','/cut-again.bin','/cancel.bin','/denied.bin'):
                    if self.headers.get('If-Match') != '"pause-v1"':
                        return self.send_error(412)
                    name = self.path[1:].split('.')[0]
                    with (root/(name+'.log')).open('a') as log:
                        log.write(self.headers.get('Range','first')+'\n')
                    if name == 'denied':
                        return self.send_error(403)
                    raw = self.headers.get('Range')
                    try:
                        start = 0 if not raw else int(raw.removeprefix('bytes=').removesuffix('-'))
                    except ValueError:
                        return self.send_error(416)
                    if raw and (raw != f'bytes={start}-' or not 0 < start <= 1048576):
                        return self.send_error(416)
                    if start and name == 'changed':
                        return self.send_error(412)
                    self.send_response(206 if start else 200)
                    self.send_header('ETag','"pause-v1"')
                    self.send_header('Content-Length',str(2097152-start))
                    if start:
                        self.send_header('Content-Range','bytes %d-2097151/2097152' % start)
                    self.end_headers()
                    # Bytes delivered to URLSession can be fewer than bytes written to TLS.
                    if name == 'cut-again' or not start:
                        self.wfile.write(b'C'*262144 if name == 'cut-again' else b'A'*1048576)
                        self.wfile.flush()
                        time.sleep(0.2)
                        self.close_connection = True
                        return
                    self.wfile.write(b'A'*(1048576-start) + b'B'*1048576)
                    return
                if self.path == '/pause.bin':
                    if self.headers.get('If-Match') != '"pause-v1"':
                        return self.send_error(412)
                    start = self.headers.get('Range')
                    if start is None:
                        self.pause_headers(False)
                        self.wfile.write(b'A' * 1048576)
                        self.wfile.flush()
                        time.sleep(12)
                    elif start == 'bytes=1048576-':
                        self.pause_headers(True)
                        self.wfile.write(b'B' * 1048576)
                    else:
                        self.send_error(416)
                    return
                self.send_response(200)
                self.send_header('Content-Length', '1000000')
                self.end_headers()
                self.wfile.write(b'incomplete')
                if self.path == '/slow.bin':
                    (root/'started').touch()
                    time.sleep(12)

            def log_message(self, *args):
                pass

        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(certs/'public.crt', certs/'private.key')
        with http.server.ThreadingHTTPServer(('127.0.0.1', 0), Interrupted) as stub:
            stub.socket = tls.wrap_socket(stub.socket, server_side=True)
            threading.Thread(target=stub.serve_forever, daemon=True).start()
            try:
                sp.run([str(binary),'--local-cloud'],cwd=repo,check=True,timeout=900,
                       env=dict(os.environ,FLOPPY_CA=str(ca),FLOPPY_MULTI="1" if "--multi-gib" in sys.argv else "0",FLOPPY_TEST_ID=account,
                                FLOPPY_TEST_PASSWORD=password,FLOPPY_MINIO=str(s3),
                                FLOPPY_DAV=str(dav),FLOPPY_INTERRUPTION=str(stub.server_port)))
            finally:
                stub.shutdown()
    finally:
        for proc in services:
            proc.terminate()
            try:
                proc.wait(6)
            except sp.TimeoutExpired:
                proc.kill()
                proc.wait()

if __name__ == '__main__':
    if not shutil.which('minio'):
        raise SystemExit("MinIO is required for this optional check.")
    sp.run(['swift','build','--product','Checks'],cwd=repo,check=True)
    with tempfile.TemporaryDirectory(prefix='FloppyLive-') as name:
        run(Path(name))
