#!/bin/sh
# Install the frothy native runner on a Mac with Apple Silicon: WPS and WRF
# built for it, the forge run scripts, a self-contained Python, and the
# `frothy` command. No Docker, no package manager, no account.
#
#   curl -fsSL https://forge.frothy.surf/install-native.sh | sh
#   sh install-native.sh [--prefix DIR] [--tarball FILE] [--force] [--uninstall]
#
# Downloads one pinned release tarball, checks it against the sha256 pinned
# here, checks every executable and library in it with `codesign --verify`
# (and, once a Team ID is pinned here, that Apple's Developer ID of that
# team signed it), unpacks it to
#   ~/Library/Application Support/frothy/native/<version>
# points native/current at it, and links `frothy` into ~/.local/bin (or
# <prefix>/bin). Nothing outside those two places is touched; no sudo.
#
# Options and their environment equivalents:
#   --prefix DIR     where bin/frothy is linked           [~/.local]
#   --tarball FILE   install this file instead of downloading (it must still
#                    match the pinned sha256)
#   --url URL        FROTHY_NATIVE_URL      the tarball      [pinned below]
#   --sha256 HEX     FROTHY_NATIVE_SHA256   its sha256       [pinned below]
#   --version V      FROTHY_NATIVE_VERSION  its version      [pinned below]
#   --force          reinstall a version that is already there
#   --uninstall      remove the link, native/current and every installed
#                    version (WPS_GEOG and caches stay)
#   FROTHY_HOME      [~/Library/Application Support/frothy]
set -eu

# ---- the pinned release ------------------------------------------------------
# Filled in when a release is published (the release notes carry all four
# values). Until then the placeholders make this script refuse to run
# unless --url and --sha256 (or the variables) are given.
PIN_VERSION="0.1.0"
PIN_URL="__FROTHY_NATIVE_TARBALL_URL__"
PIN_SHA256="__FROTHY_NATIVE_TARBALL_SHA256__"
# Apple Developer Team ID that signs releases; empty until releases are
# Developer ID signed (until then only signature integrity is checked)
PIN_TEAM_ID=""

version="${FROTHY_NATIVE_VERSION:-$PIN_VERSION}"
url="${FROTHY_NATIVE_URL:-$PIN_URL}"
sha="${FROTHY_NATIVE_SHA256:-$PIN_SHA256}"
team="${FROTHY_NATIVE_TEAM_ID:-$PIN_TEAM_ID}"
home="${FROTHY_HOME:-$HOME/Library/Application Support/frothy}"
prefix="$HOME/.local"
tarball=""
force=0
uninstall=0

die() { echo "install-native: $*" >&2; exit 1; }
say() { echo "install-native: $*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) prefix="${2:?--prefix needs a directory}"; shift 2 ;;
    --tarball) tarball="${2:?--tarball needs a file}"; shift 2 ;;
    --url) url="${2:?--url needs a URL}"; shift 2 ;;
    --sha256) sha="${2:?--sha256 needs a hex digest}"; shift 2 ;;
    --version) version="${2:?--version needs a version}"; shift 2 ;;
    --force) force=1; shift ;;
    --uninstall) uninstall=1; shift ;;
    -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0" 2>/dev/null; exit 0 ;;
    *) die "unknown option: $1 (--help)" ;;
  esac
done

native="$home/native"
link="$prefix/bin/frothy"

if [ "$uninstall" = 1 ]; then
  if [ -L "$link" ]; then
    case "$(readlink "$link")" in "$native"/*) rm -f "$link"; say "removed $link" ;; *) say "left $link: not ours" ;; esac
  fi
  [ ! -d "$native" ] || chmod -R u+w "$native"
  rm -rf "$native"
  say "removed $native (WPS_GEOG and caches under $home and ~/Library/Caches/frothy stay)"
  exit 0
fi

[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] \
  || die "the native runner is for macOS on Apple Silicon (this is $(uname -s)/$(uname -m)); elsewhere, use the forge Docker image"
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || die "macOS 14 or newer is needed (this is $(sw_vers -productVersion))"
case "$version" in ''|*[!0-9.]*) die "bad version: $version" ;; esac
case "$sha" in
  __*__|'') die "no release is pinned in this script yet: pass --url and --sha256 (from a release's notes)" ;;
esac
printf '%s' "$sha" | grep -Eq '^[0-9a-f]{64}$' || die "--sha256: 64 lowercase hex digits"

dest="$native/$version"
if [ -d "$dest" ] && [ "$force" = 0 ]; then
  say "$version is already installed at $dest (--force reinstalls)"
else
  mkdir -p "$native"
  # beside the destination: the final move is a rename on the same volume
  tmp="$(mktemp -d "$native/.install.XXXXXX")"
  trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT INT TERM
  if [ -n "$tarball" ]; then
    [ -f "$tarball" ] || die "--tarball: no file $tarball"
    file="$tarball"
  else
    case "$url" in __*__|'') die "no release is pinned in this script yet: pass --url and --sha256" ;; esac
    case "$url" in https://*) ;; *) die "--url must be https" ;; esac
    file="$tmp/frothy-native.tar.xz"
    say "downloading $url"
    curl -fL --retry 3 --progress-bar -o "$file" "$url" || die "download failed"
  fi

  got="$(shasum -a 256 "$file" | awk '{print $1}')"
  [ "$got" = "$sha" ] || die "sha256 mismatch: got $got, expected $sha. Not installing."
  say "sha256 ok"

  mkdir "$tmp/x"
  tar -xJf "$file" -C "$tmp/x" || die "unpacking failed"
  top="$(ls "$tmp/x")"
  [ "$(printf '%s\n' "$top" | wc -l | tr -d ' ')" = 1 ] && [ -x "$tmp/x/$top/bin/frothy" ] \
    || die "not a frothy native runner tarball (want one top directory with bin/frothy)"
  src="$tmp/x/$top"
  got_version="$(awk -F= '$1=="version"{print $2}' "$src/VERSION")"
  [ "$got_version" = "$version" ] || die "the tarball is version $got_version, expected $version"

  # every Mach-O: an intact signature, and with a pinned team, that team's
  # Developer ID. The file list goes through a file, not a pipe, so a
  # failure here stops the install.
  find "$src" -type f \( -perm -u+x -o -name '*.dylib' -o -name '*.so' \) > "$tmp/candidates"
  n=0
  while IFS= read -r f; do
    file -b "$f" | grep -q '^Mach-O' || continue
    n=$((n + 1))
    codesign --verify --strict "$f" 2>/dev/null || die "signature check failed: ${f#"$src"/}. Not installing."
    if [ -n "$team" ]; then
      t="$(codesign -dv "$f" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
      [ "$t" = "$team" ] || die "${f#"$src"/} is signed by team '${t:-none}', expected $team. Not installing."
    fi
  done < "$tmp/candidates"
  [ "$n" -gt 0 ] || die "no executables in the tarball"
  if [ -n "$team" ]; then
    say "signatures ok: $n executables and libraries, Developer ID team $team"
    spctl --assess --type execute "$src/bin/wrf.exe" 2>/dev/null \
      || say "note: Gatekeeper could not confirm notarization of bin/wrf.exe (offline?); the signatures above are intact"
  else
    say "signatures intact: $n executables and libraries (no signing team pinned in this script)"
  fi
  if xattr -p com.apple.quarantine "$src/bin/wrf.exe" >/dev/null 2>&1; then
    say "note: the tarball was quarantined (a browser download); Gatekeeper checks each program on its first run"
  fi

  # a tarball from before writable archives has read-only directories
  chmod -R u+w "$src"
  if [ -d "$dest" ]; then chmod -R u+w "$dest"; rm -rf "$dest"; fi
  mv "$src" "$dest"
  say "installed $version at $dest"
fi

ln -sfn "$version" "$native/current"
mkdir -p "$prefix/bin"
ln -sf "$native/current/bin/frothy" "$link"
say "linked $link"
"$link" version | sed -n '1,3p'

case ":$PATH:" in
  *":$prefix/bin:"*) ;;
  *) echo
     echo "$prefix/bin is not on your PATH. Add it, e.g. for zsh:"
     echo "  echo 'export PATH=\"$prefix/bin:\$PATH\"' >> ~/.zprofile && . ~/.zprofile" ;;
esac
cat <<EOF

Next:
  frothy geog fetch          # UCAR's WPS_GEOG, once (~2.6 GB download, ~29 GB on disk)
  frothy run --bundle ./my-model --out ./out --hours 24
EOF
