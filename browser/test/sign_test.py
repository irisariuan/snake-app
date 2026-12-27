"""python3 browser/test/sign_test.py: browser/sign.py against a made-up Mozilla."""

import io
import json
import sys
import tempfile
import threading
import unittest
import zipfile
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import sign  # noqa: E402

MANIFEST = {"version": "1.2.3.4", "browser_specific_settings": {"gecko": {"id": "a@b.example"}}}


def packed(**more):
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z:
        z.writestr("manifest.json", json.dumps(MANIFEST))
        for name, text in more.items():
            z.writestr(name.replace("__", "/"), text)
    return b.getvalue()


class Fake(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do(self):
        s = self.server
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        s.asked.append(f"{self.command} {self.path}")
        key = self.headers.get("Authorization")
        path = self.path.removeprefix("/api/v5/addons/")
        code, out = 404, {}
        if self.path == "/elsewhere":
            s.leaked = key
            code, out = 200, packed(**{"META-INF__cose.sig": "x"})
        elif not (key or "").startswith("JWT ") or key.count(".") != 2:
            code = 401
        elif path == "upload/":
            s.sent = body
            code, out = 201, {"uuid": "u1"}
        elif path == "upload/u1/":
            s.looks += 1
            code, out = 200, {"processed": s.looks > 1, "valid": s.valid, "validation": {"messages": [{"type": "error", "message": "bad"}, {"type": "warning", "message": "meh"}]}}
        elif path == "addon/a@b.example/" and self.command == "PUT":
            s.there = json.loads(body) == {"version": {"upload": "u1"}}
            code, out = 200, {}
        elif path == "addon/a@b.example/versions/v1.2.3.4/" and s.there:
            s.waits += 1
            if s.waits == 2:
                code = 502
            elif s.waits == 3:
                return  # hangs up without an answer
            elif s.waits == 4:
                code, out = 200, b"<html>"
            else:
                code, out = 200, {"file": {"status": s.status if s.waits > 4 else "unreviewed", "url": s.file or f"{s.url}/file.xpi"}}
        elif self.path == "/file.xpi":
            self.send_response(302)
            self.send_header("Location", s.other + "/elsewhere")
            self.end_headers()
            return
        self.send_response(code)
        self.end_headers()
        self.wfile.write(out if isinstance(out, bytes) else json.dumps(out).encode())

    do_GET = do_POST = do_PUT = do


class SignTest(unittest.TestCase):
    def setUp(self):
        self.s = HTTPServer(("127.0.0.1", 0), Fake)
        port = self.s.server_port
        self.s.url, self.s.other = f"http://127.0.0.1:{port}", f"http://localhost:{port}"
        self.s.__dict__.update(asked=[], looks=0, waits=0, there=False, valid=True, status="public", file=None, leaked="not asked")
        threading.Thread(target=self.s.serve_forever, daemon=True).start()
        self.dir = tempfile.TemporaryDirectory()
        self.old, self.new = Path(self.dir.name, "a.zip"), Path(self.dir.name, "a.xpi")
        self.old.write_bytes(packed())

    def tearDown(self):
        self.s.shutdown()
        self.s.server_close()
        self.dir.cleanup()

    def sign(self):
        sign.main(self.old, self.new, sign.Mozilla("user:1", "s", self.s.url, pause=0))

    def test_new_version(self):
        self.sign()
        self.assertIn("META-INF/cose.sig", zipfile.ZipFile(self.new).namelist())
        self.assertIn(b"\r\n\r\nunlisted\r\n", self.s.sent)
        self.assertIn(self.old.read_bytes(), self.s.sent)
        self.assertIsNone(self.s.leaked)  # the key stays with Mozilla

    def test_again(self):
        self.s.there = True
        self.sign()
        self.assertFalse([a for a in self.s.asked if not a.startswith("GET")])

    def test_refused(self):
        self.s.valid = False
        with self.assertRaisesRegex(sign.Problem, "refuses it: bad$"):
            self.sign()

    def test_turned_down(self):
        self.s.status = "disabled"
        with self.assertRaisesRegex(sign.Problem, "turned this version down"):
            self.sign()

    def test_file_elsewhere(self):
        self.s.file = self.s.other + "/elsewhere"
        with self.assertRaisesRegex(sign.Problem, "another server"):
            self.sign()
        self.assertEqual(self.s.leaked, "not asked")


if __name__ == "__main__":
    unittest.main()
