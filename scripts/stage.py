#!/usr/bin/env python3
"""Reads a stage file and prints its settings and build matrix for GitHub Actions.

    python3 -I scripts/stage.py stages/NAME.txt [ONLY]

A stage file has "key: value" settings, a line "---", then one source package
per line, optionally followed by words:
    copy        don't build; copy Debian's Architecture: all packages of the source
    only=A,B    with copy: only these binary packages of it
    big         free disk space on the runner first
Settings: channel (required), suite, base, backports, profiles, upgrade,
publish (see DEFAULTS), and for pass 2:
    pass        1 or 2; the per-package configs read it as $PASS, so that
                pass 1's workarounds switch off in pass 2
    trixie_all  yes: the build system also sees trixie's Architecture: all
                packages (pinned below ours, above bookworm's)
ONLY, if given, is a space-separated list of packages to keep from the stage.
Output lines are KEY=VALUE, for $GITHUB_OUTPUT.
"""
import json
import sys

DEFAULTS = {"channel": "", "suite": "trixie", "base": "bookworm", "backports": "yes",
            "profiles": "nocheck nodoc", "upgrade": "", "publish": "no",
            "pass": "1", "trixie_all": "no"}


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
            bins = ",".join(w[5:] for w in words if w.startswith("only="))
            if bins and "copy" not in words:
                sys.exit(f"{path}: {name}: only= goes with copy")
            include.append({"package": name, "mode": "copy" if "copy" in words else "build",
                            "big": "big" in words, "only": bins})
    if not settings["channel"]:
        sys.exit(f"{path}: no channel")
    if settings["pass"] not in ("1", "2") or settings["trixie_all"] not in ("yes", "no"):
        sys.exit(f"{path}: pass is 1 or 2, trixie_all yes or no")
    if only - {i["package"] for i in include}:
        sys.exit(f"not in {path}: {' '.join(sorted(only - {i['package'] for i in include}))}")
    if not include:
        sys.exit(f"{path}: nothing to build")
    for k, v in settings.items():
        print(f"{k}={v}")
    print("count=%d" % len(include))
    print("matrix=" + json.dumps({"include": include}, separators=(",", ":")))


main()
