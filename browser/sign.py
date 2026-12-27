#!/usr/bin/env python3
"""Has Mozilla sign the extension for Firefox, which keeps no other.

    AMO_KEY=user:… AMO_SECRET=… python3 browser/sign.py unsigned.zip signed.xpi

It is "unlisted": Mozilla checks and signs it, but does not show it on
addons.mozilla.org. A version is signed once. Run again, this takes the one
that is there already, so a check that took too long is no loss.

Only Python's own library, as it holds the key. The calls are those of
Mozilla's web-ext (src/util/submit-addon.js):
https://mozilla.github.io/addons-server/topics/api/addons.html
"""

import base64
import hashlib
import hmac
import http.client
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import zipfile

SITE = "https://addons.mozilla.org"
WAIT = 20 * 60  # for Mozilla's check, in seconds


class Problem(Exception):
    pass


class KeepsKey(urllib.request.HTTPRedirectHandler):
    """Does not hand the key to another server that an answer leads to."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new and origin(newurl) != origin(req.full_url):
            new.remove_header("Authorization")
        return new


def origin(url):
    u = urllib.parse.urlsplit(url)
    return u.scheme, u.netloc


class Mozilla:
    def __init__(self, key, secret, site=SITE, pause=5):
        self.key, self.secret, self.site, self.pause = key, secret, site, pause
        self.opener = urllib.request.build_opener(KeepsKey)

    def token(self):
        def part(b):
            return base64.urlsafe_b64encode(b).rstrip(b"=")

        now = int(time.time())
        body = part(b'{"alg":"HS256","typ":"JWT"}') + b"." + part(json.dumps({"iss": self.key, "jti": uuid.uuid4().hex, "iat": now, "exp": now + 240}).encode())
        return (body + b"." + part(hmac.new(self.secret.encode(), body, hashlib.sha256).digest())).decode()

    def call(self, method, url, data=None, kind=None):
        url = urllib.parse.urljoin(self.site + "/api/v5/addons/", url)
        if origin(url) != origin(self.site):
            raise Problem("Mozilla's answer leads to another server")
        req = urllib.request.Request(url, data=data, method=method)
        req.add_header("Authorization", "JWT " + self.token())
        req.add_header("User-Agent", "extension-signing")
        if kind:
            req.add_header("Content-Type", kind)
        try:
            with self.opener.open(req, timeout=60) as answer:
                return answer.read()
        except urllib.error.HTTPError as e:
            e.said = e.read(2000).decode("utf-8", "replace")
            raise

    def json(self, *args):
        return json.loads(self.call(*args))

    def until(self, what, ask):
        end = time.monotonic() + WAIT
        while True:
            try:
                if (done := ask()) is not None:
                    return done
            except urllib.error.HTTPError as e:
                if e.code < 500 and e.code != 429:
                    raise
            except (OSError, http.client.HTTPException, json.JSONDecodeError):
                pass
            if time.monotonic() > end:
                raise Problem(f"Mozilla is not done with {what} yet. Run this job again later: it goes on from there.")
            time.sleep(self.pause)

    def version(self, guid, number):
        """The version as Mozilla has it, None when it has none."""
        try:
            return self.json("GET", f"addon/{guid}/versions/v{number}/")
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            raise

    def submit(self, guid, data):
        form = uuid.uuid4().hex
        body = (f'--{form}\r\nContent-Disposition: form-data; name="channel"\r\n\r\nunlisted\r\n'
                f'--{form}\r\nContent-Disposition: form-data; name="upload"; filename="snake.zip"\r\n'
                "Content-Type: application/zip\r\n\r\n").encode() + data + f"\r\n--{form}--\r\n".encode()
        upload = self.json("POST", "upload/", body, "multipart/form-data; boundary=" + form)["uuid"]

        def checked():
            u = self.json("GET", f"upload/{upload}/")
            return u if u["processed"] else None

        u = self.until("reading it", checked)
        if not u["valid"]:
            found = (u.get("validation") or {}).get("messages", [])
            raise Problem("Mozilla refuses it: " + "; ".join(str(m.get("message")) for m in found if m.get("type") == "error"))
        self.json("PUT", f"addon/{guid}/", json.dumps({"version": {"upload": upload}}).encode(), "application/json")

    def sign(self, data, guid, number):
        if self.version(guid, number) is None:
            self.submit(guid, data)

        def signed():
            file = (self.version(guid, number) or {}).get("file") or {}
            if file.get("status") == "disabled":
                raise Problem("Mozilla has turned this version down. The reason is on addons.mozilla.org, in the Developer Hub.")
            return file["url"] if file.get("status") == "public" else None

        return self.call("GET", self.until("its check", signed))


def about(path):
    with zipfile.ZipFile(path) as z:
        m = json.loads(z.read("manifest.json"))
        return m["browser_specific_settings"]["gecko"]["id"], m["version"], z.namelist()


def main(unsigned, signed, mozilla):
    guid, number, _ = about(unsigned)
    with open(unsigned, "rb") as f:
        data = mozilla.sign(f.read(), guid, number)
    with open(signed, "wb") as f:
        f.write(data)
    got = about(signed)
    if got[:2] != (guid, number) or not any(n.startswith("META-INF/") for n in got[2]):
        os.remove(signed)
        raise Problem("what Mozilla gave back is not this version, signed")
    print(f"signed: version {number}")


if __name__ == "__main__":
    try:
        main(sys.argv[1], sys.argv[2], Mozilla(os.environ["AMO_KEY"].strip(), os.environ["AMO_SECRET"].strip()))
    except urllib.error.HTTPError as e:
        # The path only: what Mozilla says is about the key or the extension.
        sys.exit(f"Mozilla answered {e.code}: {getattr(e, 'said', '')}" + (" (is the key right?)" if e.code in (401, 403) else ""))
    except Problem as e:
        sys.exit(str(e))
