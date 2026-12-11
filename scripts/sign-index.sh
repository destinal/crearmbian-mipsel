#!/usr/bin/env bash
# Signs an apt index (DIR/Release -> DIR/InRelease and DIR/Release.gpg) with
# the archive's signing subkey, then checks both signatures with the public
# key in keys/.
#
#   scripts/sign-index.sh DIR
#
# Environment: SIGNING_KEY (the armored secret subkey), SIGNING_PASSPHRASE
# (only if the key has one), SIGNING_SUBKEY (its fingerprint). The key lives
# only in a temporary GNUPGHOME, which is removed at the end; nothing about
# it is printed.
set -euo pipefail
set +x
dir=$1
: "${SIGNING_KEY:?no signing key}" "${SIGNING_SUBKEY:?}"

GNUPGHOME=$(mktemp -d "${RUNNER_TEMP:-/tmp}/gnupg.XXXXXX")
export GNUPGHOME
trap 'gpgconf --kill all 2>/dev/null || true; rm -rf "$GNUPGHOME"' EXIT
printf '%s\n' "$SIGNING_KEY" | gpg --batch --quiet --import 2>/dev/null
unset SIGNING_KEY

sign=(gpg --batch --quiet --local-user "$SIGNING_SUBKEY!" --digest-algo SHA512)
if [ -n "${SIGNING_PASSPHRASE:-}" ]; then
    pass=$(mktemp "$GNUPGHOME/pass.XXXXXX")
    printf '%s' "$SIGNING_PASSPHRASE" > "$pass"
    unset SIGNING_PASSPHRASE
    sign+=(--pinentry-mode loopback --passphrase-file "$pass")
else
    sign+=(--pinentry-mode error)
fi
"${sign[@]}" --clearsign --output "$dir/InRelease" "$dir/Release"
"${sign[@]}" --armor --detach-sign --output "$dir/Release.gpg" "$dir/Release"

here=$(dirname "$(realpath "$0")")
gpg --dearmor < "$here/../keys/crearmbian-archive.asc" > "$GNUPGHOME/public.gpg"
gpgv --keyring "$GNUPGHOME/public.gpg" "$dir/InRelease"
gpgv --keyring "$GNUPGHOME/public.gpg" "$dir/Release.gpg" "$dir/Release"
echo "signed and checked: $dir/InRelease, $dir/Release.gpg"
