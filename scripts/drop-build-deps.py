#!/usr/bin/env python3
"""Drops build dependencies from a debian/control file.

    python3 -I scripts/drop-build-deps.py CONTROL NAME...

Removes every alternative naming one of the packages NAME (with or without
an architecture qualifier such as :native) from the Build-Depends fields;
a dependency left with no alternatives goes too. For build options that make
those packages unnecessary (gcc-14 without Ada, D or Rust, for example).
"""
import re
import sys

path, names = sys.argv[1], set(sys.argv[2:])
text = open(path, encoding="utf-8").read()
source, sep, rest = text.partition("\n\n")
lines, out, i = source.split("\n"), [], 0
while i < len(lines):
    line = lines[i]
    m = re.match(r"(Build-Depends(?:-Arch|-Indep)?):(.*)", line)
    if not m:
        out.append(line)
        i += 1
        continue
    value = m.group(2)
    i += 1
    while i < len(lines) and lines[i][:1] in (" ", "\t"):
        value += "\n" + lines[i]
        i += 1
    kept = []
    for group in value.replace("\n", " ").split(","):
        alts = [a.strip() for a in group.split("|") if a.strip()]
        left = [a for a in alts if re.split(r"[\s:(\[<]", a, maxsplit=1)[0] not in names]
        if alts and not left:
            print(f"dropped: {group.strip()}", file=sys.stderr)
        if left:
            kept.append(" | ".join(left))
    out.append(f"{m.group(1)}: " + ",\n ".join(kept))
open(path, "w", encoding="utf-8").write("\n".join(out) + sep + rest)
