# crearmbian-mipsel

Debian packages rebuilt for 32-bit MIPS (mipsel), on GitHub's free build
machines.

Debian 12 "bookworm" is the last Debian release for mipsel; Debian 13 "trixie"
dropped it, and since June 2026 bookworm's security updates aren't built for
mipsel either. Some 3D printers have a 32-bit MIPS processor (Ingenic X2000E),
and crearmbian, an Armbian-based system for them, needs both: bookworm's
security fixes now, and trixie later. This is where they are built.

**Work in progress.** Nothing here has been tested on a printer yet.

## What gets built

- **bookworm-security:** bookworm's current security fixes for the packages a
  crearmbian image uses (`stages/bookworm-security.txt`), built the way Debian
  builds them, with the test suites skipped.
- **trixie:** the 196 source packages a crearmbian image needs, built in two
  passes. Pass 1 (`stages/p1-*.txt`) builds trixie's sources in a bookworm
  system, adding its own packages stage by stage; it only feeds pass 2 and isn't
  published. Pass 2 rebuilds everything against pass 1 and is published.

Trixie for mipsel keeps a 32-bit `time_t`, as Debian's i386 port does, so that
bookworm's packages can still be used while building. That takes small changes
to dpkg and gcc-14 (`packages/trixie/`). gcc-14 is built for C, C++ and Fortran
only, and glibc without its 64-bit variants, since the images use nothing else.
Unchanged sources keep Debian's version; changed ones get `+crearmbian1`.

## The archive

Each source package is a release of its own (tag `CHANNEL-src-PACKAGE-VERSION`)
with its .deb files, the exact source it was built from, and the build's
records. The apt index of a channel is the release named after the channel
(`bookworm-security`), and every update also makes a dated snapshot of it that
never changes (`bookworm-security-YYYYMMDD`). Debian's `Architecture: all`
packages are copied in unchanged, after checking Debian's signatures.

To use it on a mipsel Debian system, next to Debian's own sources:

    deb [signed-by=/usr/share/keyrings/crearmbian-archive.gpg] https://github.com/destinal/crearmbian-mipsel/releases/download/ bookworm-security/

with the key below, dearmored, as `/usr/share/keyrings/crearmbian-archive.gpg`:

    gpg --dearmor < keys/crearmbian-archive.asc > crearmbian-archive.gpg

### The signing key

The indexes are signed with crearmbian's archive key, `keys/crearmbian-archive.asc`:

| | Fingerprint | |
|---|---|---|
| Main key (Ed25519, certifies only, kept offline) | `1D37 9CE2 4AF5 4832 16DD  F5C6 A833 6E06 3AE5 6332` | expires 2031-12-10 |
| Signing subkey (Ed25519) | `CD50 9B78 977E 9AE2 6CCC  1C4E 71BC 911B 86FC 6920` | expires 2027-12-11 |

Check the fingerprint before you trust the key. The signing subkey lives only in
a protected GitHub environment, and every signed publication waits for the
owner's approval. Test releases made before the key existed were unsigned, and
said so.

The Release files have no `Valid-Until` date for now, so apt doesn't refuse an
index for being old; this will be revisited once the archive has real users.

## Running a build

Actions > "build a stage" > "Run workflow", with the stage's name (for example
`bookworm-security` or `p1-a`). Each package builds in a job of its own, at
most 18 at a time. The "collect" job gathers the results into an apt repository
(the artifact `repo-CHANNEL`); give that run's ID as `repo_run` to the next
stage, so that it can use the packages. `only` rebuilds a few packages of a
stage, for example after a failure.

Each job sets up a bookworm mipsel system, runs its compiler under QEMU's user
emulation, and builds the package as Debian does, except that the test suites
are skipped and there are no packages of debug symbols.

"stage 0 checks" checks that apt can read packages from GitHub releases, that
apt 3.0 verifies signatures with gpgv when sqv isn't there (sqv is written in
Rust, which mipsel lacks), and what the trimmed gcc-14 and glibc need.
"timing test" was the first experiment: how long three packages take.

## On your own computer

On Debian or Ubuntu, with `mmdebstrap`, `qemu-user-static`, `binfmt-support` and
`debian-archive-keyring` installed:

    sudo scripts/build-package.sh nginx trixie out

## Licence

The scripts here are under the GPL, version 2 (see LICENSE), like Armbian's build
framework. Debian's packages have their own licences; each release carries the
source it was built from. This project is not part of Debian or Armbian.
