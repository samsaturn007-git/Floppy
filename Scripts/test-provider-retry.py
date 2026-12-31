#!/usr/bin/env python3
"""Use only a disposable loopback DAV endpoint and an isolated helper process."""
import email.utils
import http.server
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time


class Reply(http.server.BaseHTTPRequestHandler):
    def do_PROPFIND(self):
        self.server.requests += 1
        self.send_response(self.server.code)
        self.send_header("Retry-After", self.server.delay)
        self.send_header("X-Private", "redaction-test")
        self.end_headers()
        self.wfile.write(b"redaction-test")

    def log_message(self, *args):
        pass


def run(helper):
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Reply) as server, \
            tempfile.TemporaryDirectory(prefix=".transfer-") as directory:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        reply = Path(directory) / "reply.json"
        try:
            for code, delay in [(429, "75"), (503, "date"), (503, "bad"), (401, "0"),
                                (403, "0"), (507, "0"), (412, "0")]:
                server.code, server.requests = code, 0
                now = int(time.time())
                server.delay = email.utils.formatdate(now + 75, usegmt=True) if delay == "date" else delay
                cmd = [helper, "--config", os.devnull, "--retries", "1", "--low-level-retries", "1",
                       "lsjson", ":webdav:private-path", "--stat", "--webdav-url",
                       f"http://127.0.0.1:{server.server_port}/"]
                proc = subprocess.run(cmd, capture_output=True, timeout=14,
                                      env=dict(os.environ, FLOPPY_TRANSFER_REPLY=directory))
                assert proc.returncode != 0 and server.requests >= 1, (code, server.requests)
                data = json.loads(reply.read_text())
                assert set(data) == {"status", "until"} and data["status"] == code, data
                if delay in ("75", "date"):
                    assert (now + 75) * 1000 <= data["until"] <= (time.time() + 75) * 1000
                    assert server.requests == 1
                else:
                    assert data["until"] == 0
                assert reply.stat().st_mode & 0o077 == 0
                reply.unlink()
                print("PASS redacted helper signal", code, delay, flush=True)
        finally:
            server.shutdown()


if __name__ == "__main__":
    run(sys.argv[1])
