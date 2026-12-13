#!/usr/bin/env bash
# Publishes a signed apt index: to the release named after the channel (which
# printers follow), and to a dated snapshot release that never changes.
#
#   scripts/publish-index.sh DIR CHANNEL
#
# DIR holds Packages, Packages.xz, Release, InRelease and Release.gpg.
# Needs gh (with GH_TOKEN).
set -euo pipefail
dir=$1 channel=$2
repo=${GITHUB_REPOSITORY:?}
url="https://github.com/$repo/releases/download/"
fpr="1D37 9CE2 4AF5 4832 16DD  F5C6 A833 6E06 3AE5 6332"

snapshot="$channel-$(date -u +%Y%m%d)"
n=1 suffix=""
while gh release view "$snapshot" >/dev/null 2>&1; do n=$((n + 1)); snapshot="$channel-$(date -u +%Y%m%d)-$n" suffix=" ($n)"; done

# bookworm-security adds to Debian's own bookworm; trixie is a whole system
case $channel in
    trixie) where="as the system's only source (Debian has no trixie for mipsel; this channel holds the whole system)" ;;
    *) where="next to Debian's own sources" ;;
esac

notes() {  # $1: the tag the notes are for
    cat <<NOTES
The apt index of crearmbian's packages for mipsel, channel \`$channel\`. Signed with crearmbian's archive key (main key $fpr; its public half is attached as crearmbian-archive.asc and in keys/ of this repository). Earlier test releases of this repository were unsigned; the indexes from here on are signed.

The packages themselves are in the releases named \`$channel-src-...\`. Not yet tested on a printer.

To use it on a mipsel system, $where:

    deb [signed-by=/usr/share/keyrings/crearmbian-archive.gpg] $url $1/

where /usr/share/keyrings/crearmbian-archive.gpg is crearmbian-archive.asc, dearmored (\`gpg --dearmor\`).
NOTES
}

files=("$dir/Packages" "$dir/Packages.xz" "$dir/Release" "$dir/Release.gpg" "$dir/InRelease" keys/crearmbian-archive.asc)

notes "$snapshot" > notes.md
gh release create "$snapshot" --prerelease --latest=false --title "$channel index, snapshot $(date -u +%Y-%m-%d)$suffix" \
    --notes-file notes.md "${files[@]}"

if gh release view "$channel" >/dev/null 2>&1; then
    # the index files first, then the Release files that name their hashes
    gh release upload "$channel" --clobber "$dir/Packages" "$dir/Packages.xz" keys/crearmbian-archive.asc
    gh release upload "$channel" --clobber "$dir/Release" "$dir/Release.gpg" "$dir/InRelease"
else
    notes "$channel" > notes.md
    gh release create "$channel" --prerelease --latest=false --title "$channel index (follows the newest packages)" \
        --notes-file notes.md "${files[@]}"
fi
echo "published $channel and $snapshot"
