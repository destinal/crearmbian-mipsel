#!/usr/bin/env python3
"""Picks, for each package, the newest good result among several runs.

    python3 -I scripts/pick-results.py OUT CHANNEL DIR...

Each DIR holds one run's build results (a folder per package, with
result.json), and the DIRs come newest run first. For each package the first
built or copied result wins; its folder is moved to OUT/PACKAGE. A failed
result never hides an earlier good one. Writes OUT/manifest.md: what a
publication of OUT would contain (sources, versions, .deb files, sizes, tags).
"""
import json
import os
import pathlib
import shutil
import sys


def tag_version(v):  # as publish-sources.sh makes it
    return v.split(":", 1)[-1].replace("~", "_")


def main():
    out, channel, dirs = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3:]
    out.mkdir(parents=True, exist_ok=True)
    picked = {}
    for d in dirs:
        for r in sorted(pathlib.Path(d).rglob("result.json")):
            res = json.loads(r.read_text())
            if res["state"] not in ("built", "copied") or res["package"] in picked:
                continue
            shutil.move(str(r.parent), str(out / res["package"]))
            res["run"] = os.path.basename(os.path.normpath(d))
            picked[res["package"]] = res
    rows, debs, size = [], 0, 0
    for name in sorted(picked):
        res = picked[name]
        files = sorted((out / name).glob("*.deb"))
        n, b = len(files), sum(f.stat().st_size for f in files)
        src = sum(f.stat().st_size for f in (out / name / "source").glob("*") if f.is_file())
        debs, size = debs + n, size + b + src
        rows.append(f"| {name} | {res['version']} | {res['state']} | {res['run']} | {n} | "
                    f"{b / 1e6:.1f} MB | {src / 1e6:.1f} MB | {channel}-src-{name}-{tag_version(res['version'])} |")
    with open(out / "manifest.md", "w", encoding="utf-8") as f:
        f.write(f"{len(picked)} source packages, {debs} .deb files, {size / 1e6:.0f} MB with their sources\n\n")
        f.write("| Source | Version | How | Run | .debs | .deb size | Source size | Release tag |\n")
        f.write("|---|---|---|---|---|---|---|---|\n")
        f.write("\n".join(rows) + "\n")
    print(f"{len(picked)} source packages, {debs} .deb files, {size / 1e6:.0f} MB", file=sys.stderr)


main()
