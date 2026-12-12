#!/usr/bin/env python3
"""Makes flat apt repositories: Packages stanzas for .deb files, and the index.

    python3 -I scripts/aptindex.py stanzas PREFIX OUT DEB... [--names NAMES.json]
        Writes Packages stanzas for the .deb files to OUT. Each Filename is
        PREFIX/NAME, where NAME is the file's name, or the name given for it in
        NAMES.json ({"local name": "name on the server"}).
    python3 -I scripts/aptindex.py index DIR SUITE PARTS...
        Merges stanza files into DIR/Packages and Packages.xz, keeping the
        newest version of each package and architecture, and writes DIR/Release.
        At equal versions the later stanza wins: give the newer builds last.

Needs dpkg-deb and dpkg (for version comparison).
"""
import email.utils
import hashlib
import json
import lzma
import os
import subprocess
import sys


def control(deb):
    return subprocess.run(["dpkg-deb", "-f", deb], check=True, capture_output=True,
                          text=True).stdout.rstrip("\n")


def cmd_stanzas(prefix, out, debs, names):
    with open(out, "w", encoding="utf-8") as f:
        for deb in sorted(debs):
            data = open(deb, "rb").read()
            name = names.get(os.path.basename(deb), os.path.basename(deb))
            path = f"{prefix}/{name}" if prefix else name
            f.write(control(deb) + f"\nFilename: {path}\nSize: {len(data)}\n"
                    f"SHA256: {hashlib.sha256(data).hexdigest()}\n\n")


def parse(text):
    for block in text.split("\n\n"):
        block = block.strip("\n")
        if not block:
            continue
        fields = {}
        for line in block.split("\n"):
            if line[:1] not in (" ", "\t"):
                k, _, v = line.partition(":")
                fields[k] = v.strip()
        yield fields, block


def newer(a, b):
    return subprocess.run(["dpkg", "--compare-versions", a, "gt", b]).returncode == 0


def cmd_index(d, suite, parts):
    best = {}
    for p in parts:
        for fields, block in parse(open(p, encoding="utf-8").read()):
            key = (fields["Package"], fields["Architecture"])
            if key not in best or not newer(best[key][0], fields["Version"]):
                best[key] = (fields["Version"], block)
    os.makedirs(d, exist_ok=True)
    text = "".join(best[k][1] + "\n\n" for k in sorted(best))
    files = {"Packages": text.encode("utf-8")}
    files["Packages.xz"] = lzma.compress(files["Packages"], preset=9)
    for name, data in files.items():
        with open(os.path.join(d, name), "wb") as f:
            f.write(data)
    archs = sorted({k[1] for k in best} | {"mipsel"})
    lines = [
        "Origin: crearmbian",
        "Label: crearmbian mipsel",
        f"Suite: {suite}",
        f"Codename: {suite}",
        f"Date: {email.utils.formatdate(usegmt=True)}",
        f"Architectures: {' '.join(archs)}",
        "Description: Debian packages rebuilt for mipsel by crearmbian",
        "SHA256:",
    ]
    for name, data in sorted(files.items()):
        lines.append(f" {hashlib.sha256(data).hexdigest()} {len(data):>10} {name}")
    with open(os.path.join(d, "Release"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"{len(best)} packages in {d}/Packages", file=sys.stderr)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    if sys.argv[1] == "stanzas":
        args = sys.argv[2:]
        names = {}
        if "--names" in args:
            i = args.index("--names")
            names = json.load(open(args[i + 1]))
            del args[i:i + 2]
        cmd_stanzas(args[0], args[1], args[2:], names)
    elif sys.argv[1] == "index":
        cmd_index(sys.argv[2], sys.argv[3], sys.argv[4:])
    else:
        sys.exit(__doc__)


main()
