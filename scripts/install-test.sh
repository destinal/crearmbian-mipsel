#!/usr/bin/env bash
# The install test before a publication: a mipsel system (under QEMU) made
# from nothing but the packages under RESULTS, which is what the channel will
# hold, with every package in LIST installed; then a few checks that the main
# programs run.
#
#   sudo scripts/install-test.sh RESULTS LIST
#
# Needs mmdebstrap, qemu-user-static, python3, dpkg.
set -euo pipefail
results=$1 list=$2
[ "$(id -u)" = 0 ] || { echo "run this as root (it makes a chroot)" >&2; exit 2; }
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d /var/tmp/install-test.XXXXXX)
repo=$work/repo root=$work/root server=""
cleanup() {
    [ -n "$server" ] && kill "$server" 2>/dev/null
    mountpoint -q "$root/proc" && umount "$root/proc"
    rm -rf --one-file-system "$work"
}
trap cleanup EXIT

mkdir -p "$repo"
find "$results" -name '*.deb' -exec cp -t "$repo" {} +
python3 -I "$here/aptindex.py" stanzas "" "$work/stanzas" "$repo"/*.deb
# (named trixie: mmdebstrap picks the Essential packages of the suite it's given)
python3 -I "$here/aptindex.py" index "$repo" trixie "$work/stanzas"
python3 -I -m http.server 8765 --bind 127.0.0.1 --directory "$repo" >/dev/null 2>&1 &
server=$!
sleep 2

if command -v dose-debcheck >/dev/null; then
    echo "== dose-debcheck: packages of the channel that can't be installed from it alone"
    dose-debcheck --deb-native-arch=mipsel --failures --explain "$repo/Packages" > "$work/dose.txt" 2>&1 || true
    sed -n 's/^ *package: //p' "$work/dose.txt" | sort -u > "$results/uninstallable.txt"
    echo "$(wc -l < "$results/uninstallable.txt") binary packages (the image's own are checked below):"
    paste -sd ' ' "$results/uninstallable.txt" | fold -s -w 150
fi

pkgs=$(grep -v '^#' "$list" | grep . | paste -sd, -)
echo "== a mipsel system from the channel alone, with the $(echo "$pkgs" | tr ',' '\n' | wc -l) packages of $list"
mmdebstrap --arch=mipsel --variant=minbase --include="$pkgs" \
    --aptopt='APT::Install-Recommends "false"' \
    trixie "$root" "deb [trusted=yes] http://127.0.0.1:8765/ ./"

mount -t proc proc "$root/proc"
run() { chroot "$root" env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LC_ALL=C.UTF-8 "$@"; }
echo "== dpkg's view"
run dpkg --audit
bad=$(run dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' | grep -v '^ii ' || true)
[ -z "$bad" ] || { echo "not fully installed:"; echo "$bad"; exit 1; }
missing=$(grep -v '^#' "$list" | grep . | while read -r p; do
    run dpkg-query -W -f '${db:Status-Abbrev}' "$p" 2>/dev/null | grep -q '^ii' || echo "$p"; done)
[ -z "$missing" ] || { echo "not installed: $missing"; exit 1; }
echo "$(run dpkg-query -W | wc -l) packages installed"

echo "== the programs"
cat > "$root/tmp/t.c" <<'C'
#include <stdio.h>
#include <time.h>
int main(void) { printf("hello from gcc, time_t is %u bytes\n", (unsigned) sizeof(time_t)); return 0; }
C
run gcc -O2 -o /tmp/t /tmp/t.c
run /tmp/t | tee "$work/t.out"
grep -q 'time_t is 4 bytes' "$work/t.out" || { echo "time_t isn't 32-bit"; exit 1; }
run python3 -c 'import sys, ssl, sqlite3, lzma, ctypes
import numpy, tornado, PIL, yaml, jinja2, serial, can, dbus_fast, zeroconf, lmdb, msgpack, greenlet, wrapt
import markupsafe, cffi, ldap3, libnacl, paho.mqtt, periphery, netplan, serial_asyncio, distro, ifaddr
print("python", sys.version.split()[0], "numpy", numpy.__version__, "tornado", tornado.version, ssl.OPENSSL_VERSION)'
run perl -MLocale::gettext -MText::CharWidth -e 'print "perl $^V\n"'
# the first line of a program's version output (hostapd -v exits 1 by design)
ver() {
    local o rc=0
    o=$(run "$@" 2>&1) || rc=$?
    if [ $rc -ne 0 ] && [ "$1" != hostapd ]; then echo "$o"; return 1; fi
    echo "${o%%$'\n'*}"
}
for cmd in "openssl version" "git --version" "nginx -v" "systemctl --version" "apt-get --version" \
    "avahi-daemon --version" "dnsmasq --version" "hostapd -v" "ustreamer --version"; do
    # shellcheck disable=SC2086
    ver $cmd
done
echo "== install test passed"
