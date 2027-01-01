"""Exercise the app's real helper options without contacting a provider."""
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import select
import subprocess
import sys
import zipfile
import tempfile
import time
import urllib.parse

client_id = "test-fixture-public-client"
callback = re.compile(rb"http://(?:127\.0\.0\.1|localhost):(\d+)(/auth\?state=[A-Za-z0-9_%=-]+)")


def check_redirect(provider, args, env):
    opts = ["config_is_local", "true", "config_auth_no_browser", "true"]
    if provider == 'drive':
        if '--packaged' in sys.argv:
            with zipfile.ZipFile('../dist/Windows/Floppy-Windows-x64.zip') as archive:
                desktop = json.loads(archive.read('Floppy/resources/app/app/assets/GoogleDesktop.json'))['installed']
        else:
            desktop = {'client_id': 'test.apps.googleusercontent.com', 'client_secret': 'fixture'}
        opts.extend(['scope','drive','client_id',desktop['client_id'],'client_secret',desktop['client_secret']])
    if provider == "drime":
        opts.extend(["client_id", client_id])
    with subprocess.Popen(args, env={**env, "FLOPPY_OPTIONS": json.dumps(opts)},
                          stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                          stderr=subprocess.PIPE) as proc:
        try:
            deadline = time.monotonic() + 10
            output = b""
            while time.monotonic() < deadline:
                if not select.select([proc.stderr], [], [], 1)[0]:
                    continue
                data = os.read(proc.stderr.fileno(), 8192)
                if not data:
                    break
                output = (output + data)[-32768:]
                match = callback.search(output)
                if not match:
                    continue
                assert int(match[1]) == 53682
                conn = http.client.HTTPConnection("127.0.0.1", 53682, timeout=3)
                try:
                    conn.request("GET", match[2].decode())
                    response = conn.getresponse()
                    assert response.status in (302, 303, 307)
                    location = urllib.parse.urlsplit(response.getheader("Location"))
                finally:
                    conn.close()
                query = urllib.parse.parse_qs(location.query)
                assert location.scheme == "https" and query["state"]
                if provider == 'drive':
                    assert location.hostname=='accounts.google.com'
                    assert query['access_type']==['offline']
                    assert query['client_id']==[desktop['client_id']]
                    assert query['redirect_uri']==['http://127.0.0.1:53682/']
                    assert query['scope']==['https://www.googleapis.com/auth/drive']
                    assert query['code_challenge_method']==['S256']
                    assert len(query['code_challenge'][0])==43
                    assert not ('client_secret' in query or 'code_verifier' in query)
                elif provider == "drime":
                    assert (location.hostname, location.path) == ("app.drime.cloud", "/oauth/authorize")
                    assert query["redirect_uri"] == ["http://127.0.0.1:53682/"]
                    assert query["client_id"] == [client_id]
                    assert query["code_challenge_method"] == ["S256"]
                    assert len(query["code_challenge"][0]) == 43
                    assert set(query["scope"][0].split()) == {
                        "files.read", "files.write", "folders.read", "folders.write", "analytics.read"
                    }
                else:
                    assert (location.hostname, location.path) == ("my.pcloud.com", "/oauth2/authorize")
                    assert query["redirect_uri"] == ["http://localhost:53682/"]
                print("PASS", provider, "browser redirect", location.hostname)
                return
            raise RuntimeError(provider + " did not offer local sign-in")
        finally:
            proc.terminate()
            proc.wait(timeout=5)


for provider in ("drive", "drime", "pcloud"):
    with tempfile.TemporaryDirectory(dir="build") as d:
        path = Path(d) / "test.conf"
        env = {k: v for k, v in os.environ.items() if not k.upper().startswith(("RCLONE_", "FLOPPY_"))}
        env["FLOPPY_KEY"] = secrets.token_hex(32)
        args = ["build/test-drive", "--config", str(path), "--ask-password=false",
                "config", "create", "fixture", provider, "--no-output", "--"]
        check_redirect(provider, args, env)
        if provider == "drime":
            token = secrets.token_hex(24)
            env["FLOPPY_OPTIONS"] = json.dumps(["access_token", token, "workspace_id", "78"])
            result = subprocess.run(args, env=env, stdin=subprocess.DEVNULL, capture_output=True,
                                    timeout=10, check=True)
            data = path.read_bytes()
            assert b"RCLONE_ENCRYPT_V0:" in data
            assert token.encode() not in data + result.stdout + result.stderr
            print("PASS drime encrypted workspace configuration")
