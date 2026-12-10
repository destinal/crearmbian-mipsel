#!/usr/bin/env bash
# Builds one Debian source package for another processor in an emulated Debian
# system, and records how long it took.
#
#   sudo scripts/build-package.sh PACKAGE SUITE OUTDIR
#
# PACKAGE is a source package; SUITE is where its source comes from (trixie or
# bookworm). OUTDIR gets the .deb files, build.log and result.json.
# Environment: ARCH (mipsel), BASE (bookworm), JOBS (all cores), MIRROR.
set -euo pipefail

if [ $# -ne 3 ]; then sed -n '5p' "$0" | cut -c3- >&2; exit 2; fi
package=$1 suite=$2 out=$3
ARCH=${ARCH:-mipsel} BASE=${BASE:-bookworm} JOBS=${JOBS:-$(nproc)}
MIRROR=${MIRROR:-http://deb.debian.org/debian}

[[ $package =~ ^[a-z0-9][a-z0-9+.-]+$ ]] || { echo "not a package name: $package" >&2; exit 2; }
[[ $suite =~ ^[a-z-]+$ ]] || { echo "not a suite: $suite" >&2; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run this as root (it makes a chroot)" >&2; exit 2; }

mkdir -p "$out"
out=$(realpath "$out")
work=$(mktemp -d /var/tmp/build-package.XXXXXX)
root=$work/root
# Runs a command in the chroot, with mounts and processes that end with it.
# "offline" as the first argument also takes the network away.
in_root() {
    local net=()
    if [ "$1" = offline ]; then net=(--net); shift; fi
    # shellcheck disable=SC2016  # the inner shell expands these
    unshare --mount --pid --fork --kill-child "${net[@]}" bash -c '
        set -e
        root=$1; shift
        mount -t proc proc "$root/proc"
        mount --rbind /dev "$root/dev"
        exec chroot "$root" env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/build \
            LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive "$@"' in_root "$root" "$@"
}

state=failed step=setup version="" t_setup=0 t_deps=0 t_build=0 started=$SECONDS
record() {
    local debs=0 bytes=0 f
    for f in "$out"/*.deb; do
        [ -e "$f" ] || continue
        debs=$((debs + 1)); bytes=$((bytes + $(stat -c %s "$f")))
    done
    printf '{"package":"%s","suite":"%s","version":"%s","arch":"%s","state":"%s","step":"%s","jobs":%d,"setup_s":%d,"deps_s":%d,"build_s":%d,"debs":%d,"bytes":%d}\n' \
        "$package" "$suite" "$version" "$ARCH" "$state" "$step" "$JOBS" \
        "$t_setup" "$t_deps" "$t_build" "$debs" "$bytes" > "$out/result.json"
}
trap 'record; rm -rf --one-file-system "$work"' EXIT

echo "== a $BASE system for $ARCH"
mmdebstrap --quiet --arch="$ARCH" --variant=buildd --components=main \
    --keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
    --include=ca-certificates,debian-archive-keyring,fakeroot \
    "$BASE" "$root" "$MIRROR"
cat > "$root/etc/apt/sources.list" <<SOURCES
deb $MIRROR $BASE main
deb $MIRROR $BASE-backports main
deb-src $MIRROR $suite main
SOURCES
cp /etc/resolv.conf "$root/etc/resolv.conf"
in_root useradd --create-home --home-dir /build builder
in_root apt-get -q update
t_setup=$((SECONDS - started))

echo "== what $package needs to build"
step=deps started=$SECONDS
in_root apt-get -q -y --no-install-recommends --arch-only -P nocheck \
    -t "$BASE-backports" build-dep "$package/$suite"
in_root su builder -s /bin/bash -c "cd /build && apt-get -q source '$package/$suite'"
t_deps=$((SECONDS - started))

dsc=$(find "$root/build" -maxdepth 1 -name '*.dsc' -printf '%f\n' | head -n 1)
version=$(sed -n 's/^Version: //p' "$root/build/$dsc" | head -n 1)

echo "== building $package $version with $JOBS jobs"
step=build started=$SECONDS
set +e
in_root offline su builder -s /bin/bash -c "
    cd /build/*/ &&
    DEB_BUILD_PROFILES=nocheck DEB_BUILD_OPTIONS='nocheck noautodbgsym parallel=$JOBS' \
        dpkg-buildpackage -B -us -uc -rfakeroot" > "$out/build.log" 2>&1
rc=$?
set -e
t_build=$((SECONDS - started))
find "$root/build" -maxdepth 1 -name '*.deb' -exec cp -t "$out" {} +

if [ $rc -ne 0 ]; then
    echo "the build failed ($rc); the end of its log:"
    tail -n 60 "$out/build.log"
    exit 1
fi
for f in "$out"/*.deb; do
    got=$(dpkg-deb -f "$f" Architecture)
    [ "$got" = "$ARCH" ] || { echo "$(basename "$f") is for $got, not $ARCH" >&2; exit 1; }
done
state=built step=finished
echo "== built $package $version in $((t_build / 60)) min $((t_build % 60)) s"
