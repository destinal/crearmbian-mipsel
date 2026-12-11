#!/usr/bin/env bash
# Builds a channel's apt index (Packages, Packages.xz, Release) from the
# Packages.part of every one of its per-source releases.
#
#   scripts/gather-index.sh DIR CHANNEL
#
# Needs gh (with GH_TOKEN), dpkg.
set -euo pipefail
dir=$1 channel=$2
parts=$(mktemp -d)
gh release list --limit 1000 --json tagName --jq '.[].tagName' | grep "^$channel-src-" | while read -r t; do
    gh release download "$t" --pattern Packages.part --output "$parts/$t.part"
done
echo "$(ls "$parts" | wc -l) source releases in $channel"
python3 -I "$(dirname "$0")/aptindex.py" index "$dir" "$channel" "$parts"/*.part
rm -rf "$parts"
