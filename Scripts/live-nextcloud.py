#!/usr/bin/env python3
"""Exercise an unconfigured, official Nextcloud release on loopback. No real accounts."""
import base64
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import ssl
import subprocess as sp
import sys
import tempfile
import time
import urllib.request
import urllib.parse

repo = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("live", repo / "Scripts/live-local.py")
live = importlib.util.module_from_spec(spec)
sys.dont_write_bytecode = True
spec.loader.exec_module(live)


def approve():
    from playwright.sync_api import sync_playwright
    server = os.environ['FLOPPY_TEST_SERVER']
    link = sys.stdin.read()
    assert server.startswith("https://127.0.0.1:") and link.startswith(server + "/")
    with sync_playwright() as p:
        browser = p.chromium.launch(
            executable_path=os.getenv("FLOPPY_CHROMIUM"),
            args=['--ignore-certificate-errors-spki-list=' + os.environ['FLOPPY_TEST_SPKI']])
        page = browser.new_page()
        page.route("**/*", lambda route: route.continue_() if route.request.url.startswith(server + "/")
                   else route.abort())
        page.set_default_timeout(12000)
        page.goto(link, wait_until="domcontentloaded")
        for _ in range(100):
            if page.locator('input[type=password]:visible').count():
                page.locator('input[autocomplete="username"],input[name="user"]').first.fill(
                    os.environ['FLOPPY_TEST_ID'])
                page.locator('input[type=password]:visible').first.fill(os.environ['FLOPPY_TEST_PASSWORD'])
                page.locator('input[type=password]:visible').first.press("Enter")
                page.wait_for_timeout(1000)
                continue
            text = page.locator('body').inner_text()
            if 'Account connected' in text or 'successfully connected' in text:
                browser.close()
                return
            for action in ['Grant access', 'Log in', 'Sign in']:
                button = page.get_by_text(action, exact=True).first
                if button.is_visible():
                    button.click()
                    page.wait_for_timeout(600)
                    break
            else:
                page.wait_for_timeout(300)
        print("Consent page did not finish", page.locator("h1,h2,button").all_text_contents()[:6])
        raise RuntimeError("Browser consent failed")


def serve(root, source, rounds=0, extra=False, round_logs=None):
    nc = root / 'nextcloud'
    conf_file = source/'config/config.php'
    if (conf_file.exists() and conf_file.stat().st_size) or (source/'data').exists():
        raise ValueError("Supply the fresh release directory, never a live server")
    sp.run(['cp', '-cR', str(source), str(nc)], check=True)
    port = live.port()
    server = f"https://127.0.0.1:{port}"
    live.create_tls(root)
    key = sp.check_output(['openssl','x509','-pubkey','-noout','-in',root/'certs/public.crt'])
    der = sp.check_output(['openssl','pkey','-pubin','-outform','DER'],input=key)
    fingerprint = base64.b64encode(hashlib.sha256(der).digest()).decode()
    user = 'fieldtest'
    password = secrets.token_hex(20)
    # Nextcloud permits Darwin only for automated CI runs. This is a disposable test installation.
    def occ(*args, secret=''):
        result = sp.run(['php','-d','memory_limit=768M','occ',*args],cwd=nc,stdout=sp.PIPE,
                               env=dict(os.environ,OC_PASS=secret,CI="true"),text=True,timeout=120)
        if result.returncode: raise RuntimeError(result.stdout[:900])
        return result.stdout
    (nc/'config/field.config.php').write_text(
        "<?php $CONFIG = ['appstoreenabled'=>false,'updatechecker'=>false,"
        "'has_internet_connection'=>false, 'skeletondirectory'=>'', 'default_language'=>'en'];")
    print(occ('maintenance:install', '--database=sqlite', '--disable-admin-user', '--data-dir='+str(root/'data')))
    print(occ('--version').strip())
    occ('config:system:set','trusted_domains','1','--value=127.0.0.1')
    occ('config:system:set','overwrite.cli.url','--value='+server)
    occ('user:add',user,'--password-from-env',secret=password)
    sock = root/'php.sock'
    (root/'pool.conf').write_text(f"""
[global]
error_log = {root}/php.log
[local]
listen = {sock}
env[CI] = true
pm = static
pm.max_children = 4
php_admin_value[memory_limit] = 768M
php_admin_value[session.save_path] = {root}
php_admin_value[upload_max_filesize] = 64M
php_admin_value[post_max_size] = 64M
""")
    conf = Path(shutil.which('nginx')).parent.parent/'etc/nginx'
    (root/'nginx.conf').write_text(rf"""
pid {root}/nginx.pid;
error_log {root}/error.log;
events {{ }}
http {{
  include {conf}/mime.types;
  types {{ application/javascript mjs; }}
  map $uri $fault {{ default {root}/none; ~/uploads/.*/00002$ {root}/pause; }}
  map $uri $chunk {{ default 0; ~/uploads/.*/0000[1-3]$ 1; }}
  log_format progress '$request_method $status $uri';
  access_log {root}/chunks.log progress if=$chunk;
  client_body_temp_path {root}/body;
  fastcgi_temp_path {root}/fcgi;
  server {{
    listen 127.0.0.1:{port} ssl;
    server_name 127.0.0.1;
    ssl_certificate {root}/certs/public.crt;
    ssl_certificate_key {root}/certs/private.key;
    root {nc};
    client_max_body_size 64m;
    if (-f $fault) {{ return 503; }}
    location ~ ^/(?:config|data|lib|3rdparty|templates|tests|build)(?:/|$) {{ return 404; }}
    location ~ ^/(?:index|remote|status|ocs/v[12]|public)\.php(?:$|/) {{
      fastcgi_split_path_info ^(.+?\.php)(/.*)$;
      include {conf}/fastcgi_params;
      fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
      fastcgi_param PATH_INFO $fastcgi_path_info;
      fastcgi_pass unix:{sock};
    }}
    location ~* \.(?:js|mjs|map|css|svg|png|ico|woff2?|jpe?g|webp|gif|ttf)$ {{
      try_files $uri /index.php$request_uri;
    }}
    location / {{ rewrite ^ /index.php$uri last; }}
  }}
}}
""")
    procs = []
    try:
        for cmd in [['php-fpm','-F','-y',str(root/'pool.conf')],
                    ['nginx','-c',str(root/'nginx.conf'),'-p',str(root),'-g','daemon off;']]:
            procs.append(sp.Popen(cmd, cwd=root, start_new_session=True))
        for _ in range(100):
            if sock.exists() and (root/'nginx.pid').exists():
                break
            time.sleep(.05)
        context = ssl.create_default_context(cafile=str(root/'ca.crt'))
        client = urllib.request.build_opener(urllib.request.ProxyHandler({}),
            urllib.request.HTTPSHandler(context=context))
        assert json.load(client.open(server+'/status.php',timeout=10))['installed']
        def dav(name, data=None):
            auth = base64.b64encode(f'{user}:{password}'.encode()).decode()
            path = urllib.parse.quote(name)
            request = urllib.request.Request(f'{server}/remote.php/dav/files/{user}/{path}',
                data=data, method='PUT' if data is not None else 'GET',
                headers={'Authorization':'Basic '+auth})
            with client.open(request, timeout=20) as reply:
                return reply.read()
        name = "Décembre 2026.txt"
        dav(name,b'From Nextcloud')
        assert dav(name) == b'From Nextcloud'
        (root/'pause').touch()
        env = dict(os.environ, FLOPPY_TEST_SERVER=server, FLOPPY_DRIVE_CA=str(root/'ca.crt'),
                   FLOPPY_TEST_PAUSE=str(root/'pause'),
                   FLOPPY_TEST_PYTHON=sys.executable,FLOPPY_TEST_SCRIPT=str(Path(__file__).resolve()),
                   FLOPPY_TEST_ID=user,FLOPPY_TEST_PASSWORD=password,FLOPPY_TEST_SPKI=fingerprint)
        sp.run([repo/'Scripts/test-cloud-drive.sh','--packaged','--nextcloud'],
               cwd=repo, env=env, check=True, timeout=155)
        assert dav(name) == b'Saved in Finder'
        assert dav('Project/Large.bin') == b'G'*2097325
        uploads = [line for line in (root/'chunks.log').read_text().splitlines() if line.startswith('PUT ')]
        assert [line[-5:] for line in uploads] == ['00001','00002','00002','00003']
        assert uploads[1].startswith('PUT 503 ')
        print("PASS Nextcloud reused the first 10 MiB after the failed second request")
        print("PASS independent Nextcloud DAV client matched edited text and uploaded binary")
        if rounds or extra:
            # Use the same type of grant as the shipping client. Do not
            # repeatedly authenticate every DAV request with the login password.
            grant = occ('user:auth-tokens:add', user, '--password-from-env',
                        '--name=Floppy field runner', secret=password).strip().splitlines()
            if len(grant) < 2 or grant[-2] != 'app password:' or not grant[-1].isalnum():
                raise RuntimeError('Nextcloud did not issue the test app password')
            env['FLOPPY_TEST_PASSWORD'] = grant[-1]
            env['FLOPPY_DAV'] = str(port)
            if round_logs is not None:
                # Finish and audit each isolated profile before starting the next.
                # A failed profile can never inherit another one's final readback.
                storage = root/'data'/user/'files'
                previous = {}
                for start in range(0, rounds, 5):
                    count = min(5, rounds - start)
                    log = round_logs/f'nextcloud-{start // 5 + 1:02}-{count}.log'
                    with log.open('x') as output:
                        live.run_field(env, storage, count, nextcloud=True, output=output)
                        if dav(name) != b'Saved in Finder' or dav('Project/Large.bin') != b'G'*2097325:
                            raise RuntimeError('Existing Nextcloud objects changed')
                        files = {path:hashlib.sha256(path.read_bytes()).digest()
                                 for path in storage.rglob('M2-*.bin') if path.is_file()}
                        if len(files) != 8 * (start + count) or not previous.items() <= files.items():
                            raise RuntimeError('Earlier Nextcloud profile contents changed')
                        previous = files
                        print('PASS earlier Nextcloud text and binary retained across restarts', file=output)
                    print('PASS completed Nextcloud rounds', start + count, 'of', rounds, flush=True)
            elif rounds:
                live.run_field(env, root/'data'/user/'files', rounds, nextcloud=True)
            if extra:
                other = occ('user:auth-tokens:add', user, '--password-from-env',
                            '--name=Floppy test renewal', secret=password).strip().splitlines()
                if len(other) < 2 or other[-2] != 'app password:' or not other[-1].isalnum():
                    raise RuntimeError('Nextcloud did not issue a replacement app password')
                live.check_extra_field(env, root/'data'/user/'files', nextcloud=True, replacement=other[-1])
            assert dav(name) == b'Saved in Finder'
            assert dav('Project/Large.bin') == b'G'*2097325
            print('PASS earlier Nextcloud text and binary retained across restarts')
    except Exception as exc:
        if isinstance(exc,urllib.error.HTTPError):
            print('HTTP error',exc.code,exc.read(330))
        for log in (root/'php.log',root/'data/nextcloud.log',root/'error.log'):
            if log.exists():
                print(log.name, log.read_text().splitlines()[-1][:320] if log.stat().st_size else '')
        raise
    finally:
        for proc in reversed(procs):
            if proc.poll() is None:
                os.killpg(proc.pid,signal.SIGTERM)
                proc.wait(timeout=10)


if __name__ == '__main__':
    if sys.argv[1:] == ['--approve']:
        approve()
    else:
        parser = argparse.ArgumentParser(description=__doc__)
        parser.add_argument('source', type=Path, help='Path to a fresh unpacked Nextcloud server')
        parser.add_argument('--rounds', type=int, default=0, help='Additional field interruption rounds')
        parser.add_argument('--extra-field', action='store_true', help='Also verify renewed sign-in, interrupted chunks and peer creates')
        parser.add_argument('--round-logs', type=Path, help='New directory for independent profiles of up to five rounds')
        options = parser.parse_args()
        if not 0 <= options.rounds <= 100:
            parser.error('Expected 0 to 100 rounds')
        if options.round_logs is not None:
            if not options.rounds or options.extra_field:
                parser.error('--round-logs requires --rounds and a separate run for --extra-field')
            options.round_logs.mkdir(mode=0o700)
        with tempfile.TemporaryDirectory(prefix="floppy-nc-",dir="/tmp") as tmp:
            serve(Path(tmp).resolve(), options.source.resolve(), options.rounds, options.extra_field, options.round_logs)
