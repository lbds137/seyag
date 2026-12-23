#!/usr/bin/env bash
# Install the pinned gitleaks release for tests/prepush-secrets.probe.sh (CI and the cloud VM).
# The checksum is checked before anything is unpacked; only the `gitleaks` member is taken.
#
# Usage: tests/install-gitleaks.sh <dest-dir>
# Exit codes: 0 = installed (prints the version); 1 = failed, reason on stderr, nothing installed;
# 2 = usage.
set -euo pipefail

VERSION=8.30.1
SHA_X64=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
SHA_ARM64=e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080

die() { echo "install-gitleaks: $1" >&2; exit 1; }

[ $# -eq 1 ] && [ -n "$1" ] || { echo "usage: install-gitleaks.sh <dest-dir>" >&2; exit 2; }
dest=$1

machine=$(uname -m)
case $machine in
  x86_64 | amd64) arch=x64 sha=$SHA_X64 ;;
  aarch64 | arm64) arch=arm64 sha=$SHA_ARM64 ;;
  *) die "no pinned build for machine type '$machine'" ;;
esac

tmp=$(mktemp -d) || die "mktemp failed"
trap 'rm -rf "$tmp"' EXIT
tgz="$tmp/gitleaks.tar.gz"
url="https://github.com/gitleaks/gitleaks/releases/download/v$VERSION/gitleaks_${VERSION}_linux_$arch.tar.gz"

curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 120 -o "$tgz" "$url" || die "download failed: $url"
echo "$sha  $tgz" | sha256sum -c --status - || die "sha256 mismatch for $url"
mkdir "$tmp/out"
tar -xzf "$tgz" -C "$tmp/out" gitleaks || die "unpacking gitleaks failed"
mkdir -p "$dest" || die "cannot create $dest"
install -m 755 "$tmp/out/gitleaks" "$dest/gitleaks" || die "cannot install into $dest"
got=$("$dest/gitleaks" version) || die "the installed binary does not run"
echo "gitleaks $got"
