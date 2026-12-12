#!/usr/bin/env bash
# Gathers the build results of several runs of "build a stage" and keeps, for
# each package, the newest good one (see pick-results.py).
#
#   scripts/gather-results.sh OUT CHANNEL DOWNLOADS RUN...
#
# Each run's pkg-* artifacts go to DOWNLOADS/RUN, unless that folder is there
# already (the current run's, which its jobs download themselves). Run IDs may
# be separated by spaces or commas; newer runs (higher IDs) win.
# Needs gh (with GH_TOKEN), python3.
set -euo pipefail
out=$1 channel=$2 downloads=$3
shift 3
dirs=()
for id in $(printf '%s\n' "$@" | tr ', ' '\n\n' | grep . | sort -rn -u); do
    [[ $id =~ ^[0-9]+$ ]] || { echo "not a run ID: $id" >&2; exit 1; }
    if [ ! -d "$downloads/$id" ]; then
        gh run download "$id" -R "${GITHUB_REPOSITORY:?}" -p 'pkg-*' -D "$downloads/$id"
    fi
    dirs+=("$downloads/$id")
done
python3 -I "$(dirname "$0")/pick-results.py" "$out" "$channel" "${dirs[@]}"
