#!/usr/bin/env python3
"""Reads a stage file and prints its settings and build matrix for GitHub Actions.

    python3 -I scripts/stage.py stages/NAME.txt [ONLY]

A stage file has "key: value" settings, a line "---", then one source package
per line, optionally followed by words:
    copy   don't build; copy Debian's Architecture: all packages of the source
    big    free disk space on the runner first
ONLY, if given, is a space-separated list of packages to keep from the stage.
Output lines are KEY=VALUE, for $GITHUB_OUTPUT.
"""
import json
import sys

DEFAULTS = {"channel": "", "suite": "trixie", "base": "bookworm", "backports": "yes",
            "profiles": "nocheck nodoc", "upgrade": "", "publish": "no"}


def main():
    path = sys.argv[1]
    only = set(sys.argv[2].split()) if len(sys.argv) > 2 else set()
    settings, include, in_list = dict(DEFAULTS), [], False
    for raw in open(path, encoding="utf-8"):
        line = raw.split("#")[0].strip()
        if not line:
            continue
        if line == "---":
            in_list = True
        elif not in_list:
            key, _, value = line.partition(":")
            if key.strip() not in DEFAULTS:
                sys.exit(f"{path}: unknown setting {key!r}")
            settings[key.strip()] = value.strip()
        else:
            name, *words = line.split()
            if only and name not in only:
                continue
            include.append({"package": name, "mode": "copy" if "copy" in words else "build",
                            "big": "big" in words})
    if not settings["channel"]:
        sys.exit(f"{path}: no channel")
    if only - {i["package"] for i in include}:
        sys.exit(f"not in {path}: {' '.join(sorted(only - {i['package'] for i in include}))}")
    if not include:
        sys.exit(f"{path}: nothing to build")
    for k, v in settings.items():
        print(f"{k}={v}")
    print("count=%d" % len(include))
    print("matrix=" + json.dumps({"include": include}, separators=(",", ":")))


main()
