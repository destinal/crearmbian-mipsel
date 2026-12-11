#!/usr/bin/env python3
"""Copies a source package's Architecture: all binaries from Debian, checked.

    python3 -I scripts/debian-all.py SUITE SOURCE VERSION OUTDIR

SUITE is trixie (with trixie-updates and trixie-security), bookworm or
bookworm-security. VERSION is the source version, or "newest". Each InRelease
must carry a good signature from a key in Debian's archive keyring (checked
with gpgv), and each file its hash from the signed index. Prints the version
copied. Exits 1 if nothing matched and VERSION was "newest".
"""
import hashlib
import lzma
import os
import re
import subprocess
import sys
import tempfile
import urllib.request

KEYRING = "/usr/share/keyrings/debian-archive-keyring.gpg"
DEB = "https://deb.debian.org/debian"
SEC = "https://security.debian.org/debian-security"
SUITES = {
    "trixie": [(DEB, "trixie"), (DEB, "trixie-updates"), (SEC, "trixie-security")],
    "bookworm": [(DEB, "bookworm"), (DEB, "bookworm-updates")],
    "bookworm-security": [(SEC, "bookworm-security")],
}


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "crearmbian-mipsel-builder"})
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def verified_release(base, suite):
    """-> the signed text of InRelease, after gpgv has checked it."""
    data = fetch(f"{base}/dists/{suite}/InRelease")
    with tempfile.TemporaryDirectory() as tmp:
        src, body = os.path.join(tmp, "InRelease"), os.path.join(tmp, "body")
        with open(src, "wb") as f:
            f.write(data)
        p = subprocess.run(["gpgv", "--status-fd", "1", "--keyring", KEYRING, "--output", body, src],
                           capture_output=True, text=True)
        # InRelease carries signatures from two keys; one we don't have (ERRSIG,
        # NO_PUBKEY) is fine, as long as another one is good and none is bad.
        status = p.stdout.split("\n")
        if any(s.startswith("[GNUPG:] BADSIG") for s in status):
            sys.exit(f"{base} {suite}: bad signature\n{p.stdout}")
        if not any(s.startswith("[GNUPG:] VALIDSIG") for s in status) or not os.path.exists(body):
            sys.exit(f"{base} {suite}: no good signature\n{p.stdout}{p.stderr}")
        with open(body, encoding="utf-8") as f:
            return f.read()


def sha256_of(release, path):
    m = re.search(r"^SHA256:\n((?: .*\n)+)", release, re.M)
    for line in m.group(1).splitlines():
        h, size, name = line.split()
        if name == path:
            return h, int(size)
    return None, None


def stanzas(text):
    for block in text.split("\n\n"):
        fields, key = {}, None
        for line in block.split("\n"):
            if line[:1] in (" ", "\t") and key:
                fields[key] += "\n" + line
            elif ":" in line:
                key, _, val = line.partition(":")
                fields[key] = val.strip()
        if "Package" in fields:
            yield fields


def vercmp(a, b):
    return 0 if a == b else (1 if subprocess.run(["dpkg", "--compare-versions", a, "gt", b]).returncode == 0 else -1)


def main():
    suite, source, version, out = sys.argv[1:5]
    found = []  # (base, stanza)
    for base, name in SUITES[suite]:
        release = verified_release(base, name)
        want, size = sha256_of(release, "main/binary-all/Packages.xz")
        if not want:
            continue
        data = fetch(f"{base}/dists/{name}/main/binary-all/Packages.xz")
        if hashlib.sha256(data).hexdigest() != want or len(data) != size:
            sys.exit(f"{base} {name}: Packages.xz does not match its signed hash")
        for s in stanzas(lzma.decompress(data).decode("utf-8")):
            m = re.match(r"(\S+)(?:\s*\((\S+)\))?", s.get("Source", s["Package"]))
            if m.group(1) == source:
                found.append((base, s, m.group(2) or s["Version"]))
    if version == "newest":
        if not found:
            sys.exit(f"no Architecture: all packages from {source} in {suite}")
        version = found[0][2]
        for _, _, v in found:
            if vercmp(v, version) > 0:
                version = v
    os.makedirs(out, exist_ok=True)
    seen = set()
    for base, s, v in found:
        if v != version or s["Package"] in seen:
            continue
        seen.add(s["Package"])
        data = fetch(f"{base}/{s['Filename']}")
        if hashlib.sha256(data).hexdigest() != s["SHA256"]:
            sys.exit(f"{s['Filename']}: hash mismatch")
        with open(os.path.join(out, os.path.basename(s["Filename"])), "wb") as f:
            f.write(data)
        print(f"copied {os.path.basename(s['Filename'])}", file=sys.stderr)
    print(version)


main()
