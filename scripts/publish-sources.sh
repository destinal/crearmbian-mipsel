#!/usr/bin/env bash
# Publishes each built (or copied) source package as a GitHub release of its
# own: its .deb files, its source, the build's records, and Packages.part (the
# apt index stanzas for its .deb files, with the names GitHub gave them).
#
#   scripts/publish-sources.sh RESULTS CHANNEL
#
# RESULTS holds one folder per package, as the build jobs leave them. A
# release that already exists is left as it is. Needs gh (with GH_TOKEN), jq.
set -euo pipefail
results=$1 channel=$2
repo=${GITHUB_REPOSITORY:?}

# Tags can't hold ":" or "~": the epoch goes, "~" becomes "_".
tag_version() { echo "${1#*:}" | tr '~' '_'; }

# gh, tried again after a pause if GitHub turns a request away
retry() {
    local n
    for n in 1 2 3 4; do
        "$@" && return 0
        echo "retrying in $((n * 30)) s: $*" >&2
        sleep $((n * 30))
    done
    return 1
}

# (with a single package, its files may sit straight in RESULTS)
for r in $(find "$results" -name result.json | sort); do
    dir=$(dirname "$r")
    state=$(jq -r .state "$r")
    case $state in built|copied) ;; *) continue ;; esac
    pkg=$(jq -r .package "$r") ver=$(jq -r .version "$r") suite=$(jq -r .suite "$r")
    tag="$channel-src-$pkg-$(tag_version "$ver")"
    if gh release view "$tag" >/dev/null 2>&1; then
        echo "== $tag: already published"
        continue
    fi
    echo "== $tag"
    files=("$dir"/*.deb)
    if [ "$state" = built ]; then
        files+=("$dir"/*.buildinfo "$dir"/*.changes)
        xz -k -9 "$dir/build.log"
        files+=("$dir/build.log.xz")
        what="Rebuilt for mipsel from Debian's source package $pkg $ver ($suite), in an emulated mipsel system ($(jq -r '.system // "Debian bookworm"' "$r")), with the build profiles \`$(jq -r .profiles "$r")\`."
        if [ "$(jq -r .patched "$r")" = true ]; then
            what="$what The source was changed for crearmbian: see the .patch files and crearmbian-config."
        fi
        what="$what Debian's own Architecture: all packages of the same version are included unchanged."
    else
        what="Debian's own Architecture: all packages of $pkg $ver ($suite), byte for byte, copied here so that the archive is complete."
    fi
    files+=("$dir"/source/*)
    debs=$(for f in "$dir"/*.deb; do basename "$f"; done | sed 's/^/- /')
    cat > notes.md <<NOTES
$what

Part of crearmbian's apt archive for mipsel, channel \`$channel\`; the signed index is in the release \`$channel\`. Not yet tested on a printer.

Packages:
$debs

The exact source is attached (the .dsc and the files it names$( [ "$state" = built ] && echo ", plus any crearmbian patches" )). Built by commit ${GITHUB_SHA:-unknown} of this repository.
NOTES
    retry gh release create "$tag" --prerelease --latest=false --title "$pkg $ver for mipsel ($channel)" \
        --notes-file notes.md "${files[@]}"

    # GitHub renames some files (for example "~" becomes "."); find each .deb by its hash.
    retry gh api "repos/$repo/releases/tags/$tag" --jq '[.assets[] | {name, size, digest}]' > assets.json
    echo '{}' > names.json
    for f in "$dir"/*.deb; do
        h=$(sha256sum "$f" | cut -d' ' -f1) base=$(basename "$f")
        name=$(jq -r --arg d "sha256:$h" '[.[] | select(.digest == $d) | .name][0] // empty' assets.json)
        if [ -z "$name" ]; then  # no digest from the API: the name GitHub would give it, and the size
            guess=$(echo "$base" | tr '~' '.')
            name=$(jq -r --arg n "$guess" --argjson s "$(stat -c %s "$f")" \
                '[.[] | select(.name == $n and .size == $s) | .name][0] // empty' assets.json)
        fi
        [ -n "$name" ] || { echo "can't find $base among the uploaded files" >&2; exit 1; }
        jq --arg k "$base" --arg v "$name" '. + {($k): $v}' names.json > names.tmp && mv names.tmp names.json
    done
    python3 -I scripts/aptindex.py stanzas "$tag" "$dir/Packages.part" "$dir"/*.deb --names names.json
    retry gh release upload "$tag" "$dir/Packages.part"
    sleep 5  # GitHub limits how fast content can be created
done
