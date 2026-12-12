#!/usr/bin/env bash
# Builds one Debian source package for another processor in an emulated Debian
# system, and records how long it took.
#
#   sudo scripts/build-package.sh PACKAGE SUITE OUTDIR
#
# PACKAGE is a source package. SUITE is where its source comes from: trixie
# (with trixie-updates and trixie-security), bookworm or bookworm-security; the
# newest version there is built. OUTDIR gets the .deb files, build.log,
# result.json, and the exact source that was built (OUTDIR/source).
#
# Environment:
#   BASE        the system the build runs in (bookworm)
#   BACKPORTS   yes: add BASE-backports and prefer it for build dependencies (yes)
#   LOCAL_REPO  a folder holding a flat apt repository of our own packages, which
#               is preferred to Debian's wherever it has a newer version
#   UPGRADE     packages to install from LOCAL_REPO before anything else
#   PROFILES    build profiles (nocheck nodoc)
#   PROBE       yes: only show what would be built and what it needs
#   PASS        1 or 2 (1); the per-package configs read it
#   TRIXIE_ALL  yes: let the build system see trixie's Architecture: all
#               packages too, preferred to bookworm's and bookworm-backports'
#               but not to ours (no)
#   ARCH (mipsel), JOBS (all cores), MIRROR, SECURITY_MIRROR
#
# packages/SUITE/PACKAGE/config, if there is one, may set SUFFIX (appended to the
# version, for patched sources), INDEP (yes: build the Architecture: all
# packages too), OPTIONS and EXTRA_PROFILES (added to DEB_BUILD_OPTIONS and
# the profiles), PREP_PKGS and PREP_CMD (installed, then run in the source tree
# before the build dependencies are worked out), DROP_BUILD_DEPS (build
# dependencies that the options make unnecessary), UPGRADE_EXTRA (more packages
# to install from LOCAL_REPO first), CHANGES (changelog text) and STUBS
# (packages that a build dependency names but the build doesn't use, and that
# can't be installed here: empty stand-ins are installed in their place, in
# the build system only), and ROOT_CMD (run as root in the build system once
# the build dependencies are in, to adjust it; it doesn't touch the source).
# packages/SUITE/PACKAGE/*.patch are applied to the source in name order.
set -euo pipefail

if [ $# -ne 3 ]; then sed -n '5p' "$0" | cut -c3- >&2; exit 2; fi
package=$1 suite=$2 out=$3
ARCH=${ARCH:-mipsel} BASE=${BASE:-bookworm} JOBS=${JOBS:-$(nproc)}
BACKPORTS=${BACKPORTS:-yes} PROFILES=${PROFILES:-nocheck nodoc} PROBE=${PROBE:-no}
LOCAL_REPO=${LOCAL_REPO:-} UPGRADE=${UPGRADE:-} PASS=${PASS:-1} TRIXIE_ALL=${TRIXIE_ALL:-no}
MIRROR=${MIRROR:-http://deb.debian.org/debian}
SECURITY_MIRROR=${SECURITY_MIRROR:-http://security.debian.org/debian-security}
MAINT="crearmbian mipsel builds <509630+destinal@users.noreply.github.com>"

[[ $package =~ ^[a-z0-9][a-z0-9+.-]+$ ]] || { echo "not a package name: $package" >&2; exit 2; }
[[ $suite =~ ^(trixie|bookworm|bookworm-security)$ ]] || { echo "not a suite: $suite" >&2; exit 2; }
[[ $PASS =~ ^[12]$ ]] || { echo "PASS is 1 or 2, not $PASS" >&2; exit 2; }
export PASS
[ "$(id -u)" = 0 ] || { echo "run this as root (it makes a chroot)" >&2; exit 2; }

here=$(dirname "$(realpath "$0")")
pkgdir=$here/../packages/$suite/$package
SUFFIX="" INDEP=no OPTIONS="" EXTRA_PROFILES="" PREP_PKGS="" PREP_CMD="" CHANGES="" DROP_BUILD_DEPS="" UPGRADE_EXTRA="" STUBS="" ROOT_CMD=""
if [ -f "$pkgdir/config" ]; then
    # shellcheck source=/dev/null
    . "$pkgdir/config"
fi
UPGRADE="$UPGRADE $UPGRADE_EXTRA"
profiles="$PROFILES $EXTRA_PROFILES"
profiles_csv=$(echo $profiles | tr ' ' ',')
options="nocheck noautodbgsym parallel=$JOBS $OPTIONS"
case " $profiles " in *" nodoc "*) options="$options nodoc" ;; esac
if [ "$INDEP" = yes ]; then build_opt=-b arch_only=(); else build_opt=-B arch_only=(--arch-only); fi

mkdir -p "$out/source"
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
            LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive \
            DEB_BUILD_PROFILES="$PROFILES_IN" DEB_BUILD_OPTIONS="$OPTIONS_IN" "$@"' \
        in_root "$root" "$@"
}
export PROFILES_IN=$profiles OPTIONS_IN=$options
as_builder() { in_root su builder -s /bin/bash -c "$1"; }

system="Debian $BASE"
[ -n "$LOCAL_REPO" ] && system="$system with crearmbian's own trixie packages"
[ "$TRIXIE_ALL" = yes ] && system="$system and trixie's Architecture: all packages"
demoted=""
state=failed step=setup version="" t_setup=0 t_deps=0 t_build=0 started=$SECONDS
record() {
    local debs=0 bytes=0 f
    for f in "$out"/*.deb; do
        [ -e "$f" ] || continue
        debs=$((debs + 1)); bytes=$((bytes + $(stat -c %s "$f")))
    done
    printf '{"package":"%s","suite":"%s","version":"%s","arch":"%s","state":"%s","step":"%s","jobs":%d,"setup_s":%d,"deps_s":%d,"build_s":%d,"debs":%d,"bytes":%d,"patched":%s,"profiles":"%s","pass":%d,"system":"%s","demoted":"%s","stubs":"%s","commit":"%s"}\n' \
        "$package" "$suite" "$version" "$ARCH" "$state" "$step" "$JOBS" \
        "$t_setup" "$t_deps" "$t_build" "$debs" "$bytes" "$([ -n "$SUFFIX" ] && echo true || echo false)" \
        "$(echo $profiles)" "$PASS" "$system" "$(echo $demoted)" "$STUBS" "${GITHUB_SHA:-}" > "$out/result.json"
}
trap 'record; rm -rf --one-file-system "$work"' EXIT

echo "== a $BASE system for $ARCH"
mmdebstrap --quiet --arch="$ARCH" --variant=buildd --components=main \
    --keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
    --include=ca-certificates,debian-archive-keyring,fakeroot \
    "$BASE" "$root" "$MIRROR"
{
    echo "deb $MIRROR $BASE main"
    echo "deb $MIRROR $BASE-updates main"
    [ "$BACKPORTS" = yes ] && echo "deb $MIRROR $BASE-backports main"
    case $suite in
        trixie)
            echo "deb-src $MIRROR trixie main"
            echo "deb-src $MIRROR trixie-updates main"
            echo "deb-src $SECURITY_MIRROR trixie-security main" ;;
        bookworm) echo "deb-src $MIRROR bookworm main" ;;
        bookworm-security) echo "deb-src $SECURITY_MIRROR bookworm-security main" ;;
    esac
    if [ "$TRIXIE_ALL" = yes ]; then
        # trixie has no mipsel; arch=all makes apt read its binary-all lists
        echo "deb [arch=all] $MIRROR trixie main"
        echo "deb [arch=all] $MIRROR trixie-updates main"
        echo "deb [arch=all] $SECURITY_MIRROR trixie-security main"
    fi
    [ -n "$LOCAL_REPO" ] && echo "deb [trusted=yes] file:/srv/repo ./"
} > "$root/etc/apt/sources.list"
if [ "$TRIXIE_ALL" = yes ]; then
    # ours (990) > trixie's all packages > bookworm-backports > bookworm (500)
    for n in trixie trixie-updates trixie-security; do
        printf 'Package: *\nPin: release n=%s\nPin-Priority: 700\n\n' "$n"
    done > "$root/etc/apt/preferences.d/trixie-all"
    if [ "$BACKPORTS" = yes ]; then
        printf 'Package: *\nPin: release n=%s-backports\nPin-Priority: 600\n' "$BASE" > "$root/etc/apt/preferences.d/backports"
    fi
fi
if [ -n "$LOCAL_REPO" ]; then
    mkdir -p "$root/srv/repo"
    cp -r "$LOCAL_REPO"/. "$root/srv/repo/"
    # as high as backports, so the newer of the two wins
    printf 'Package: *\nPin: release o=crearmbian\nPin-Priority: 990\n' > "$root/etc/apt/preferences.d/crearmbian"
fi
cp /etc/resolv.conf "$root/etc/resolv.conf"
in_root useradd --create-home --home-dir /build builder
in_root apt-get -q update
if [ -n "${UPGRADE// /}" ]; then
    # shellcheck disable=SC2086
    in_root apt-get -q -y --no-install-recommends install $UPGRADE
fi
t_setup=$((SECONDS - started))

echo "== the source of $package"
step=source started=$SECONDS
for v in $(in_root apt-cache showsrc --only-source "$package" | sed -n 's/^Version: //p'); do
    if [ -z "$version" ] || dpkg --compare-versions "$v" gt "$version"; then version=$v; fi
done
[ -n "$version" ] || { echo "no source package $package in $suite" >&2; exit 1; }
as_builder "cd /build && apt-get -q source --only-source --download-only '$package=$version' && dpkg-source -x *.dsc src >/dev/null"
find "$root/build" -maxdepth 1 -type f ! -name ".*" -exec cp -t "$out/source" {} +
for p in "$pkgdir"/*.patch; do
    [ -e "$p" ] || continue
    echo "applying $(basename "$p")"
    in_root su builder -s /bin/bash -c "cd /build/src && patch -p1 --no-backup-if-mismatch" < "$p"
    cp "$p" "$out/source/"
done
[ -f "$pkgdir/config" ] && cp "$pkgdir/config" "$out/source/crearmbian-config"
if [ -n "$SUFFIX" ]; then
    # shellcheck disable=SC2016  # expanded in the chroot
    as_builder 'cd /build/src && v=$(dpkg-parsechangelog -S Version) d=$(dpkg-parsechangelog -S Date) &&
        dist=$(dpkg-parsechangelog -S Distribution) &&
        { printf "%s (%s) %s; urgency=medium\n\n" "'"$package"'" "$v'"$SUFFIX"'" "$dist"
          printf "%s\n" "'"$CHANGES"'" | fold -s -w 72 | sed "1s/^/  * /; 1!s/^/    /"
          printf "\n -- %s  %s\n\n" "'"$MAINT"'" "$d"
          cat debian/changelog; } > debian/changelog.new && mv debian/changelog.new debian/changelog'
fi
version=$(as_builder "cd /build/src && dpkg-parsechangelog -S Version")
t_deps=$((SECONDS - started))

echo "== what $package $version needs to build"
step=deps started=$SECONDS
if [ -n "$PREP_PKGS" ]; then
    # shellcheck disable=SC2086
    in_root apt-get -q -y --no-install-recommends install $PREP_PKGS
fi
if [ -n "$PREP_CMD" ]; then
    as_builder "cd /build/src && $PREP_CMD"
fi
if [ -n "$DROP_BUILD_DEPS" ]; then
    # shellcheck disable=SC2086
    python3 -I "$here/drop-build-deps.py" "$root/build/src/debian/control" $DROP_BUILD_DEPS
fi
target=()
# (with TRIXIE_ALL, backports has its own pin, below trixie's)
[ "$BACKPORTS" = yes ] && [ "$TRIXIE_ALL" != yes ] && target=(-t "$BASE-backports")
for s in $STUBS; do
    echo "== an empty stand-in for $s (named by a build dependency, not used by the build)"
    mkdir -p "$work/stub-$s/DEBIAN"
    printf 'Package: %s\nVersion: 0~crearmbian.stub\nArchitecture: all\nMaintainer: %s\nDescription: empty build-time stand-in for %s\n' \
        "$s" "$MAINT" "$s" > "$work/stub-$s/DEBIAN/control"
    dpkg-deb --root-owner-group -b "$work/stub-$s" "$root/tmp/stub-$s.deb" >/dev/null
    in_root dpkg -i "/tmp/stub-$s.deb"
    in_root apt-mark hold "$s"
done
builddep() {  # apt-get build-dep with the given extra options
    in_root bash -c "cd /build && apt-get -q --no-install-recommends ${arch_only[*]} -P '$profiles_csv' ${target[*]} $* build-dep ./src"
}
# Is $1's candidate one of trixie's Architecture: all packages?
from_trixie() {
    in_root apt-cache policy "$1" | awk '
        /^  Candidate:/ {c = $2}
        /^ (\*\*\*|   ) [^ ]+ [0-9-]+$/ {v = $(NF - 1)}
        v == c && / trixie(-updates|-security)?\/main all Packages$/ {f = 1}
        END {exit !f}'
}
if [ "$TRIXIE_ALL" = yes ] && [ -n "$LOCAL_REPO" ] && [[ " $UPGRADE " != *" perl-base "* ]]; then
    # Perl: bookworm's 5.36, unless the config installs our 5.40 first
    # (UPGRADE_EXTRA, for Perl XS modules and nginx). Our 5.40 would come in
    # through our Perl XS modules (liblocale-gettext-perl for help2man...),
    # and bookworm's XS modules (texinfo's, libxml-libxml-perl...) can't go
    # with it. So ours that are perl 5.40 or need it stay out of the way.
    awk '/^Package:/ {p = $2} /^Package: perl$/ || /^Source: perl( |$)/ || /perlapi-5\.40/ {print p}' "$LOCAL_REPO/Packages" |
        sort -u | while read -r p; do
            printf 'Package: %s\nPin: release o=crearmbian\nPin-Priority: 100\n\n' "$p"
        done > "$root/etc/apt/preferences.d/crearmbian-perl"
    echo "== perl 5.36 (bookworm's): ours held back: $(sed -n 's/^Package: //p' "$root/etc/apt/preferences.d/crearmbian-perl" | paste -sd ' ' -)"
fi
if [ "$TRIXIE_ALL" = yes ] && [ -n "$LOCAL_REPO" ]; then
    # Where one of our trixie libraries replaces a bookworm one under its new
    # t64 name (libnettle8t64 provides libnettle8), apt would still pick
    # bookworm's real package for a dependency on the old name, and link the
    # build against it (and our apt 3.0 conflicts with some of them). So the
    # old names are only ever satisfied by ours.
    awk '/^Package:/ {p = $2}
        /^Provides:/ {n = split(substr($0, 11), a, ","); for (i = 1; i <= n; i++) {
            split(a[i], w, " "); if (p == w[1] "t64") print w[1] }}' "$LOCAL_REPO/Packages" |
        sort -u | while read -r p; do
            printf 'Package: %s\nPin: release o=Debian\nPin-Priority: -1\n\n' "$p"
        done > "$root/etc/apt/preferences.d/crearmbian-t64"
    echo "== bookworm libraries that ours replace under a t64 name: $(grep -c '^Package:' "$root/etc/apt/preferences.d/crearmbian-t64")"
fi
if [ "$TRIXIE_ALL" = yes ]; then
    # Some of trixie's Architecture: all packages need arch-specific trixie
    # packages that we don't build (texinfo needs texinfo-lib), and some
    # bookworm packages need their own version of an Architecture: all
    # package (libgs10 needs libgs10-common of the same version), or get a
    # trixie transitional package instead of a library (libc-ares-dev needs
    # libc-ares2 1.18.1-3; trixie's libc-ares2 is an empty package that
    # depends on libcares2). If apt
    # can't install the build dependencies for such a reason, those packages
    # come from bookworm instead: any trixie Architecture: all package that
    # apt names on either side of a dependency it can't satisfy.
    for round in 1 2 3 4 5 6; do
        sim=$(builddep -s 2>&1) && break
        new=$(echo "$sim" | awk '
            /^ [^ ]+ : / {a = $1; sub(/^ [^ ]+ : /, "")}
            /^ *(Depends|PreDepends|Pre-Depends|Breaks|Conflicts): / && a != "" {
                sub(/^ +/, ""); b = $2
                print a; print b
            }' | sort -u | while read -r p; do
                case " $demoted " in *" $p "*) continue ;; esac
                if [[ $p =~ ^[a-z0-9][a-z0-9+.-]+$ ]] && from_trixie "$p"; then echo "$p"; fi
            done)
        [ -n "$new" ] || break
        for p in $new; do
            echo "== $p: bookworm's, not trixie's (trixie's can't be used here)"
            for n in trixie trixie-updates trixie-security; do
                printf 'Package: %s\nPin: release n=%s\nPin-Priority: 100\n\n' "$p" "$n"
            done >> "$root/etc/apt/preferences.d/trixie-all-not"
            demoted="$demoted $p"
        done
    done
fi
if [ "$PROBE" = yes ]; then
    echo "== probe: the packages it would build"
    awk '/^Package:/ {p = $2} /^Architecture:/ {printf "%s (%s) ", p, $2}' "$root/build/src/debian/control"; echo
    echo "== probe: its build dependencies, as dpkg sees them now"
    in_root bash -c "cd /build/src && dpkg-checkbuilddeps ${arch_only[*]:+-B} -P '$profiles_csv'" || true
    echo "== probe: can apt install them?"
    echo "bookworm's instead of trixie's:${demoted:- none}"
    builddep -s 2>&1 | grep -v '^Inst\|^Conf' || true
    builddep -s 2>&1 | grep -c '^Inst' || true
    if ! builddep -s >/dev/null 2>&1; then
        echo "== probe: apt's 3.0 solver on the same question"
        sim=$(builddep -s --solver 3.0 2>&1 || true)
        echo "$sim" | grep -v '^Inst\|^Conf' | tail -n 40
        for p in $(echo "$sim" | grep -o -E '[a-z0-9][a-z0-9+.-]+:mipsel|[a-z0-9][a-z0-9+.-]+:all' | sed 's/:.*//' | sort -u | head -n 12); do
            in_root apt-cache policy "$p" | head -n 12
            in_root apt-cache showpkg "$p" | sed -n '/^Reverse Depends:/,/^Dependencies:/p' | grep -i -E 'break|conflict' | head -n 8 || true
        done
    fi
    state=probed step=deps
    exit 0
fi
# --allow-downgrades: in pass 1 some of our trixie builds carry the same
# version as bookworm's (jansson 2.14-2), and apt may want bookworm's back.
if ! builddep -y --allow-downgrades; then
    echo "== why: apt's 3.0 solver on the same question, and the packages named"
    sim=$(builddep -s --solver 3.0 2>&1 || true)
    echo "$sim" | grep -v '^Inst\|^Conf' | tail -n 40
    for p in $(echo "$sim" | grep -o -E '[a-z0-9][a-z0-9+.-]+:mipsel|[a-z0-9][a-z0-9+.-]+:all' | sed 's/:.*//' | sort -u | head -n 12); do
        in_root apt-cache policy "$p" | head -n 12
    done
    exit 1
fi
if [ -n "$ROOT_CMD" ]; then
    echo "== adjusting the build system: $ROOT_CMD"
    in_root bash -c "$ROOT_CMD"
fi
t_deps=$((t_deps + SECONDS - started))

echo "== building $package $version with $JOBS jobs ($build_opt, profiles: $profiles)"
in_root bash -c 'echo "dpkg $(dpkg-query -W -f="\${Version}" dpkg-dev), abi: $(dpkg-buildflags --query-features abi 2>/dev/null |
    sed -n "s/^Feature: //p;s/^Enabled: //p" | paste -sd " " -), CPPFLAGS: $(dpkg-buildflags --get CPPFLAGS)"' | tee -a "$out/build.log"
step=build started=$SECONDS
set +e
in_root offline su builder -s /bin/bash -c \
    "cd /build/src && dpkg-buildpackage $build_opt -us -uc -rfakeroot" >> "$out/build.log" 2>&1
rc=$?
set -e
t_build=$((SECONDS - started))
find "$root/build" -maxdepth 1 \( -name '*.deb' -o -name '*.buildinfo' -o -name '*.changes' \) -exec cp -t "$out" {} +

if [ $rc -ne 0 ]; then
    echo "the build failed ($rc); the end of its log:"
    tail -n 80 "$out/build.log"
    exit 1
fi
for f in "$out"/*.deb; do
    got=$(dpkg-deb -f "$f" Architecture)
    case $got in "$ARCH") ;; all) [ "$INDEP" = yes ] || { echo "$(basename "$f") is for all" >&2; exit 1; } ;;
        *) echo "$(basename "$f") is for $got, not $ARCH" >&2; exit 1 ;; esac
done
state=built step=finished
echo "== built $package $version in $((t_build / 60)) min $((t_build % 60)) s"
