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
from argparse import ArgumentParser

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

def wait_for_capacity():
    """On a shared Mac, defer new work while other jobs are using most cores."""
    if os.getenv('FLOPPY_WAIT_FOR_IDLE') != '1':
        return
    while True:
        usage = sp.check_output(['/bin/ps', '-A', '-o', 'pcpu='], text=True,
                                env=dict(os.environ, LC_ALL='C'))
        if sum(map(float, usage.split())) < 55 * (os.cpu_count() or 1):
            return
        time.sleep(5)


def run_field(env, storage, rounds=1, nextcloud=False, *, folder=False, output=None):
    """Drive the shipping helper. Independently verify the generated destination."""
    assert 1 <= rounds <= 100
    script = str(repo/'Scripts/test-m2-field.sh')
    if folder and (storage is not None or nextcloud):
        raise ValueError('A folder test always creates its own isolated destination')
    target = 'local' if folder else 'loopbackNextcloud' if nextcloud else 'loopback'
    profile = sp.check_output([script, 'new', target], env=env, text=True, timeout=60)
    ident = next(line.split()[1] for line in profile.splitlines() if line.startswith('PROFILE '))
    if folder:
        from uuid import UUID
        storage = Path.home()/'Library/Application Support/Floppy M2 Field'/str(UUID(ident)).upper()/'Provider'
        if not storage.is_dir() or storage.is_symlink() or any(storage.iterdir()):
            raise RuntimeError("Expected an empty generated folder")
    print("Isolated folder profile" if folder else "Isolated DAV profile", ident, file=output, flush=True)
    states = ['finderSave', 'queued', 'uploading', 'lostReply', 'checking',
              'verified', 'retiring', 'complete']
    # The Nextcloud login and renewal suite may have already created files.
    # Ignore only the exact entries present before this suite started.
    def listing():
        return {p for p in storage.rglob('*') if p.is_file() and not p.name.startswith('.')}
    baseline = listing()
    prior = set()
    try:
        for state in states * rounds:
            # Never pause an armed observation, verification or its timer.
            wait_for_capacity()
            proc = sp.run([script, 'process', ident, state], env=env, stdout=output, timeout=90)
            if proc.returncode != 73:
                raise RuntimeError('Expected interruption at ' + state)
            verification = sp.run([script, 'verify', ident], env=env, stdout=output, timeout=130)
            remote = listing() - baseline
            # The local adapter must surface an uncertain upload for review.
            # The generated source survives, with no speculative second copy.
            expected_new = 0 if folder and state == 'uploading' else 1
            if not prior <= remote or len(remote) != len(prior) + expected_new:
                raise RuntimeError('A prior file changed or a commit is missing or duplicated')
            for path in remote if state == states[-1] else remote - prior:
                batch = path.parent.name
                if path.name != 'M2-' + batch + '.bin' or path.read_bytes() != batch.encode() + b'm' * (128 * 1024):
                    raise RuntimeError('Server bytes differ from the generated fixture')
            prior = remote
            if verification.returncode:
                print('Independent DAV server bytes and count matched on failure.', file=output, flush=True)
                raise RuntimeError('Failed client verification at ' + state)
            if state == states[-1]:
                print('Confirmed', len(prior), 'files across', len(prior) // (len(states) - int(folder)), 'rounds', file=output, flush=True)
    except BaseException:
        # Dispose only a stopped generated server fixture with no pending writes.
        # The runner rejects hosted accounts and holds on to any dirty cache.
        sp.run([script, 'discard-fixture', ident], env=env, stdout=output, timeout=60)
        raise
    sp.run([script, 'finish', ident], env=env, stdout=output, timeout=60, check=True)
    print("PASS", len(prior), "independent", "folder" if folder else "server", "confirmations with earlier versions intact", file=output, flush=True)


def check_extra_field(env, storage, nextcloud=False, replacement=None):
    """Use a separate journal so peer writes and chunk checks cannot inflate the eight-state counts."""
    script = str(repo/'Scripts/test-m2-field.sh')
    target = 'loopbackNextcloud' if nextcloud else 'loopback'
    def listing():
        return {p for p in storage.rglob('*') if p.is_file() and not p.name.startswith('.')}
    profile = sp.check_output([script, 'new', target], env=env, text=True, timeout=60)
    ident = next(line.split()[1] for line in profile.splitlines() if line.startswith('PROFILE '))
    print("Additional fixture", ident, flush=True)
    try:
        if replacement:
            assert nextcloud and replacement != env['FLOPPY_TEST_PASSWORD']
            env = dict(env, FLOPPY_TEST_PASSWORD=replacement)
            sp.run([script, 'renew-fixture', ident], env=env, timeout=60, check=True)
        for state in (['partial', 'competingCreate'] if nextcloud else ['competingCreate']):
            prior = listing()
            proc = sp.run([script, 'process', ident, state], env=env, timeout=150)
            if proc.returncode != 73:
                raise RuntimeError('Expected extra interruption at ' + state)
            sp.run([script, 'verify', ident], env=env, timeout=150, check=True)
            fresh = listing()
            added = fresh - prior
            if not prior <= fresh or len(added) != (1 if state == 'partial' else 2):
                raise RuntimeError('Unexpected extra fixture inventory')
            batch = next(iter(added)).parent.name
            name = 'M2-' + batch + '.bin'
            expected = {batch.encode() + b'm' * (21 * 1024 * 1024 if state == 'partial' else 128 * 1024)}
            if state == 'competingCreate':
                expected.add(batch.encode() + b'p' * (128 * 1024))
            if not any(path.name == name for path in added) or {p.read_bytes() for p in added} != expected:
                raise RuntimeError('Unexpected extra fixture bytes')
            print('PASS independent storage inspection', target, state, len(added), 'objects', flush=True)
    except BaseException:
        sp.run([script, 'discard-fixture', ident], env=env, timeout=60)
        raise
    sp.run([script, 'finish', ident], env=env, timeout=60, check=True)


def check_field_retry(root, env, disconnect, reconnect):
    """Exercise a provider hold and a closed loopback port after a committed upload."""
    status = 429 if '--throttle' in sys.argv else 503
    reason = 'throttled' if status == 429 else 'unavailable'
    script = str(repo/'Scripts/test-m2-field.sh')
    profile = sp.check_output([script, 'new', 'loopback'], env=env, text=True, timeout=60)
    ident = next(line.split()[1] for line in profile.splitlines() if line.startswith('PROFILE '))

    def invoke(verb, *args, expected=0):
        result = sp.run([script, verb, ident, *args], env=env, timeout=90, stdout=sp.PIPE, text=True)
        if result.returncode != expected:
            raise RuntimeError(f'{verb} returned {result.returncode}, expected {expected}: {result.stdout[:160]}')
        return result.stdout

    def requests():
        # Apache's %U can contain spaces, including the "Floppy Archive" folder.
        rows = []
        for line in (root/'requests.log').read_text().splitlines():
            method, rest = line.split(' ', 1)
            path, status, _, _ = rest.rsplit(' ', 3)
            if path.endswith('/' + files[0].name):
                rows.append((method, int(status)))
        return rows

    flag = root/'offline'
    try:
        invoke('process', 'checking', expected=73)
        files = list((root/'www/dav').rglob('M2-*.bin'))
        if len(files) != 1:
            raise RuntimeError('Expected one committed file before verification')
        original = files[0].read_bytes()
        if original != files[0].parent.name.encode() + b'm' * (128 * 1024):
            raise RuntimeError('Wrong file before interruption')
        writes = [row for row in requests() if row[0] == 'PUT']
        if len(writes) != 1 or writes[0][1] not in (200, 201, 204):
            raise RuntimeError(f'Unexpected initial PUT statuses: {writes}')
        flag.touch()
        start = time.time()
        if f'provider status {status}' not in invoke('verify', expected=1):
            raise RuntimeError('Missing transient status')
        flag.unlink()
        report = invoke('report')
        deadline = next(int(line.split()[-1]) for line in report.splitlines()
                        if line.startswith(f'PAUSED {reason} until '))
        if not start + 12 <= deadline <= time.time() + 14:
            raise RuntimeError('Missing persisted server deadline')
        previous = requests()
        if not any(code == status for _, code in previous):
            raise RuntimeError('Missing server-side rejection')
        if 'account is paused' not in invoke('verify', expected=1) or requests() != previous:
            raise RuntimeError('Made another file request during backoff')
        print(f'PASS {status} deadline survived restart and prevented early file retries', flush=True)
        time.sleep(max(0, deadline - time.time()))
        # Stop just this disposable Apache instance. Do not change any host
        # network settings. The second hold must survive another fresh process.
        disconnect()
        try:
            if 'provider status 0' not in invoke('verify', expected=1):
                raise RuntimeError('Expected a transport failure while the server is offline')
            deadline = next(int(line.split()[-1]) for line in invoke('report').splitlines()
                            if line.startswith('PAUSED unavailable until '))
            if deadline <= time.time() or deadline > time.time() + 8:
                raise RuntimeError('Missing bounded transport retry delay')
        finally:
            reconnect()
        print('PASS offline verification paused with its committed copy intact', flush=True)
        time.sleep(max(0, deadline - time.time()))
        print(invoke('verify').strip())
        if 'PAUSED ' in invoke('report'):
            raise RuntimeError('Successful recovery left an account hold')
        if [row for row in requests() if row[0] == 'PUT'] != writes or files[0].read_bytes() != original:
            raise RuntimeError('Verification replayed or modified the file')
        print('PASS fresh process verified the original commit after backoff with one PUT')
    except BaseException:
        invoke('discard-fixture')
        raise
    invoke('finish')


def run(root, rounds=1):
    create_tls(root)
    certs = root/'certs'
    ca = root / 'ca.der'
    account = 'floppy' + secrets.token_hex(5)
    password = secrets.token_hex(20)
    sp.run(['/usr/sbin/htpasswd','-iBc',str(root/'users'),account],check=True,
           input=(password+'\n').encode(),stderr=sp.PIPE)
    replacement = secrets.token_hex(20)
    if '--repair' in sys.argv:
        for flag, identity in [('-iBc', account), ('-iB', account + 'peer')]:
            sp.run(['/usr/sbin/htpasswd', flag, str(root/'rotated'), identity], check=True,
                   input=(replacement+'\n').encode(), stderr=sp.PIPE)
    dav, s3 = port(), port()
    (root/'www/dav').mkdir(parents=True)
    (root/'buckets/floppy-test').mkdir(parents=True)
    modules = 'mpm_prefork unixd authn_core authn_file authz_core authz_user auth_basic ssl dav dav_fs log_config alias headers'
    if '--retry-field' in sys.argv:
        modules += ' rewrite'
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
RedirectMatch 503 "^/dav/.*/floppy-retry-check[.]txt$"
<LocationMatch "^/dav/.*/floppy-retry-check[.]txt$">
  Header always set Retry-After "90"
</LocationMatch>
<Directory "{root}/www/dav">
  DAV On
  LimitRequestBody 0
  AuthType Basic
  AuthName "Floppy test"
  AuthUserFile "{root}/users"
  Require valid-user
</Directory>
"""
    if '--retry-field' in sys.argv:
        config += f"""
RewriteEngine On
RewriteCond "{root}/offline" -f
RewriteRule "^/dav/.*[.]bin$" "-" [R={429 if '--throttle' in sys.argv else 503},L]
Header always set Retry-After "12" "expr=%{{REQUEST_STATUS}} == 429"
Header always set Retry-After "12" "expr=%{{REQUEST_STATUS}} == 503"
"""
    (root/'httpd.conf').write_text(config)
    services = []
    service_env = dict(PATH=os.environ['PATH'], HOME=str(root), TMPDIR=str(root),
               MINIO_BROWSER='off', MINIO_UPDATE='off', MINIO_ROOT_USER=account,
               MINIO_ROOT_PASSWORD=password)
    try:
        servers = [(dav, ['/usr/sbin/httpd','-X','-f',str(root/'httpd.conf')])]
        if "--field" not in sys.argv:
            servers.append((s3, ['minio','server','--quiet','--anonymous','--address',f'127.0.0.1:{s3}',
                                '--certs-dir',str(certs),str(root/'buckets')]))
        def start(target, args):
            proc = sp.Popen(args,cwd=root,env=service_env,stdout=sp.DEVNULL)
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
        for target, args in servers:
            start(target, args)
        if "--field" in sys.argv:
            # Real DAV over HTTPS. Only generated credentials from this process
            # are passed to the loopback-only provider.
            env = dict(os.environ, FLOPPY_DRIVE_CA=str(root/'ca.crt'), FLOPPY_TEST_ID=account,
                       FLOPPY_TEST_PASSWORD=password, FLOPPY_DAV=str(dav))
            if '--extra-field' in sys.argv:
                check_extra_field(env, root/'www/dav')
            elif '--retry-field' in sys.argv:
                def stop_dav():
                    proc = services[0]
                    proc.terminate()
                    proc.wait(timeout=10)
                check_field_retry(root, env, stop_dav, lambda: start(*servers[0]))
            else:
                run_field(env, root/'www/dav', rounds)
            return
        if "--drive" in sys.argv:
            flags = ['--packaged'] if '--packaged' in sys.argv else []
            if '--repair' in sys.argv:
                flags.append('--repair')
            if '--stream' in sys.argv:
                flags.extend(flag for flag in ['--intel', '--stream', '--cached', '--game'] if flag in sys.argv)
            sp.run([str(repo/'Scripts/test-cloud-drive.sh'), *flags],cwd=repo,check=True,timeout=300,
                   env=dict(os.environ,FLOPPY_DRIVE_CA=str(root/'ca.crt'),FLOPPY_TEST_ID=account,
                            FLOPPY_TEST_PASSWORD=password,FLOPPY_DAV=str(dav),
                            FLOPPY_DAV_ROOT=str(root/'www/dav'), FLOPPY_DAV_PAUSE="1",
                            FLOPPY_TEST_REPLACEMENT=replacement))
            if '--repair' in sys.argv:
                assert (root/'www/dav/Unsent.txt').read_bytes() == b'kept during sign-in'
                records = list((root/'www/dav').rglob('Record.txt'))
                if len(records) != 1 or records[0].read_bytes() != b'kept during sign-in':
                    raise RuntimeError('Expected a single matching recovered archive')
                writes = []
                for line in (root/'requests.log').read_text().splitlines():
                    if line.startswith('PUT '):
                        path, status, _, _ = line[4:].rsplit(' ', 3)
                        if path.endswith('/Record.txt') and 200 <= int(status) < 300:
                            writes.append(status)
                if len(writes) != 1:
                    raise RuntimeError(f'Expected one successful archive upload, saw {len(writes)}')
                print("PASS independent server audit after missing Finder route, exactly one successful archive PUT")
                print("PASS independent server readback after credential rotation")
                return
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
    rounds = 1
    if any(flag in sys.argv for flag in ['--field', '--retry-field', '--extra-field', '--folder']):
        parser = ArgumentParser(description='Disposable HTTPS WebDAV or local folder interruption checks')
        parser.add_argument('--field', action='store_true', required=True)
        mode = parser.add_mutually_exclusive_group()
        mode.add_argument('--retry-field', action='store_true')
        mode.add_argument('--extra-field', action='store_true')
        mode.add_argument('--folder', action='store_true')
        parser.add_argument('--throttle', action='store_true')
        parser.add_argument('--rounds', type=int, default=1)
        args = parser.parse_args()
        if args.throttle and not args.retry_field:
            parser.error('--throttle requires --retry-field')
        rounds = args.rounds
        if not 1 <= rounds <= 100:
            parser.error('Expected 1 to 100 rounds')
        if args.folder:
            run_field(os.environ, None, rounds, folder=True)
            sys.exit(0)
    elif not shutil.which('minio'):
        raise SystemExit("MinIO is required for this optional check.")
    else:
        sp.run(['swift','build','-j',os.getenv('FLOPPY_BUILD_JOBS','2'),'--product','Checks'],cwd=repo,check=True)
    with tempfile.TemporaryDirectory(prefix='FloppyLive-') as name:
        run(Path(name), rounds)
