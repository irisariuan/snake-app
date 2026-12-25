#!/usr/bin/env python3
"""Gets the provisioning profiles for the app people download.

    profiles.py <certificate.der> <app id> <file> [<app id> <file> ...]

Asks Apple's App Store Connect API (key: ASC_KEY_PATH, ASC_KEY_ID,
ASC_ISSUER_ID) for a Developer ID profile (type MAC_APP_DIRECT) of each app
id with this certificate. One that is still valid is used again. Its output
is public: only app ids and Apple's error codes are shown, no names.
"""

import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def raw_signature(der):
    """The two 32-byte numbers of a DER ECDSA signature, as JWT wants them."""
    def number(at):
        if der[at] != 2:
            raise ValueError("not an ECDSA signature")
        end = at + 2 + der[at + 1]
        return int.from_bytes(der[at + 2:end], "big").to_bytes(32, "big"), end

    if der[0] != 0x30:
        raise ValueError("not an ECDSA signature")
    r, at = number(2)
    s, _ = number(at)
    return r + s


def token():
    now = int(time.time())
    head = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}
    body = {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    text = b64(json.dumps(head).encode()) + b"." + b64(json.dumps(body).encode())
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", os.environ["ASC_KEY_PATH"]],
                         input=text, capture_output=True, check=True).stdout
    return (text + b"." + b64(raw_signature(der))).decode()


def ask(method, path, body=None, **query):
    url = API + path + ("?" + urllib.parse.urlencode(query) if query else "")
    request = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None)
    request.add_header("Authorization", "Bearer " + ask.token)
    request.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(request, timeout=60) as answer:
            data = answer.read()
    except urllib.error.HTTPError as e:
        try:
            codes = sorted({x.get("code", "") for x in json.load(e).get("errors", [])})
        except ValueError:
            codes = []
        sys.exit(f"Apple refused {method} {path.split('/')[2]}: {e.code} {' '.join(codes)}")
    return json.loads(data) if data else {}


def every(path, **query):
    """All entries of a list, over its pages."""
    page = ask("GET", path, limit=200, **query)
    while True:
        yield from page["data"]
        following = page.get("links", {}).get("next")
        if not following:
            return
        parts = urllib.parse.urlsplit(following)
        page = ask("GET", parts.path, **dict(urllib.parse.parse_qsl(parts.query)))


def profile(app, certificate):
    # The filter also finds ids that only begin like this one.
    ids = [x["id"] for x in every("/v1/bundleIds", **{"filter[identifier]": app})
           if x["attributes"]["identifier"] == app]
    if not ids:
        sys.exit(f"the account has no app id {app}")
    # One profile per certificate: a new certificate gets a new one.
    name = f"Snake download {app} {certificate}"
    for old in every("/v1/profiles", **{"filter[name]": name}):
        a = old["attributes"]
        if a["name"] != name:
            continue
        if a["profileState"] == "ACTIVE" and a["profileType"] == "MAC_APP_DIRECT":
            return a["profileContent"], "used again"
        # Changed abilities of the app id make it invalid.
        ask("DELETE", "/v1/profiles/" + old["id"])
    made = ask("POST", "/v1/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": name, "profileType": "MAC_APP_DIRECT"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": ids[0]}},
            "certificates": {"data": [{"type": "certificates", "id": certificate}]},
        },
    }})
    return made["data"]["attributes"]["profileContent"], "made"


def main(der, *wanted):
    ask.token = token()
    with open(der, "rb") as f:
        mine = f.read()
    certificate = next((x["id"] for x in every("/v1/certificates")
                        if base64.b64decode(x["attributes"].get("certificateContent") or "") == mine), None)
    if not certificate:
        sys.exit("the account does not have this certificate (revoked, or of another team)")
    for app, path in zip(wanted[::2], wanted[1::2]):
        content, how = profile(app, certificate)
        with open(path, "wb") as f:
            f.write(base64.b64decode(content))
        print(f"profile of {app}: {how}")


if __name__ == "__main__":
    if len(sys.argv) < 4 or len(sys.argv) % 2:
        sys.exit(__doc__)
    main(*sys.argv[1:])
