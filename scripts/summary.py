#!/usr/bin/env python3
"""Prints the results of the builds (result.json files under a folder) as a table."""
import json
import pathlib
import sys


def minutes(seconds):
    return f"{seconds // 60} min {seconds % 60:02d} s"


rows = [json.loads(p.read_text()) for p in sorted(pathlib.Path(sys.argv[1]).rglob("result.json"))]
print("| Package | Version | Result | Setup | Source and build needs | Build | .deb files | Size |")
print("|---|---|---|---|---|---|---|---|")
for r in rows:
    if r["state"] == "copied":
        print(f"| {r['package']} | {r['version']} | copied from Debian | | | | {r.get('debs', 0)} | |")
        continue
    result = r["state"] if r["state"] in ("built", "probed") else f"failed ({r['step']})"
    print(
        f"| {r['package']} | {r['version'] or '-'} | {result} | {minutes(r['setup_s'])} | {minutes(r['deps_s'])} "
        f"| {minutes(r['build_s'])} | {r['debs']} | {r['bytes'] / 1e6:.1f} MB |"
    )
built = sum(r["state"] in ("built", "copied") for r in rows)
print(f"\n{built} of {len(rows)} done.")
if not rows:
    print("\nNo results: every job stopped before it could record one.")
