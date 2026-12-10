# crearmbian-mipsel

Can a current Debian be rebuilt for 32-bit MIPS (mipsel) on GitHub's free build
machines? This repository measures it.

Debian 12 "bookworm" is the last Debian release for mipsel; Debian 13 "trixie"
dropped it. Some 3D printers have a 32-bit MIPS processor (Ingenic X2000E), and
crearmbian, an Armbian-based system for them, starts out on bookworm. If the
numbers here look good, this is where the newer packages it needs would be built.

**There is nothing to install here yet.** The packages the test builds are
unsigned and are not published.

## The timing test

Actions > "timing test" > "Run workflow". It builds three packages, each in a job
of its own, and reports how long each took and what came out:

| Package | Source from | Why this one |
|---|---|---|
| nginx | trixie | a typical C program |
| python3.13 | trixie | one of the largest that a printer needs |
| numpy | bookworm | slow C and Cython code; trixie's version first needs a newer Cython, so bookworm's stands in for the timing |

Each job sets up a bookworm mipsel system, runs its compiler under QEMU's user
emulation, and builds the package as Debian does, with three differences: the test
suites are skipped, there are no packages of debug symbols, and only the packages
that depend on the processor are built. The others (`Architecture: all`) are the
same for every processor, so they can come from Debian itself.

## On your own computer

On Debian or Ubuntu, with `mmdebstrap`, `qemu-user-static`, `binfmt-support` and
`debian-archive-keyring` installed:

    sudo scripts/build-package.sh nginx trixie out

## Licence

The scripts here are under the GPL, version 2 (see LICENSE), like Armbian's build
framework. Debian's packages have their own licences. This project is not part of
Debian or Armbian.
