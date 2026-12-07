#!/bin/bash
# Files that ship in the public forge image (or are embedded in its
# provenance) carry technical rationale only: no code origins, no incident
# history, no dates or job ids, no references to private documents or to
# the hosted service's internals. The file list is scripts/shipped-files.txt;
# the narrative behind those files lives in the private monorepo. This runs
# in both the private CI (before anything is mirrored) and the public
# reference repo's CI (before the image builds), unchanged in both.
#
#
# Second rule: nothing of the zephyr engine (separately licensed, never
# public) ships in the public set: the shipped files, the mirror's other
# files (scripts/public-files.txt) and the native runner tarball. Only the
# runner's CLI may name the engine, to select an install the user brings;
# no file may carry its paths, its release refs or its lease.
#
#   scripts/check-shipped-hygiene.sh                  # exit 1 on any hit
#   scripts/check-shipped-hygiene.sh --native DIR     # also an unpacked native runner tarball
set -uo pipefail
native=""
if [ "${1:-}" = "--native" ]; then
  native="$(cd "${2:?--native needs a directory (an unpacked tarball)}" && pwd -P)" || exit 2
fi
cd "$(dirname "$0")/.." || exit 2

read_list() {
  [ -f "$1" ] || return 0
  while IFS= read -r line; do
    case "$line" in ''|'#'*) continue ;; esac
    echo "$line"
  done < "$1"
}
FILES=()
while IFS= read -r line; do FILES+=("$line"); done < <(read_list scripts/shipped-files.txt)

# One alternation, case-insensitive. Keep it about provenance and history,
# not vocabulary: a technical word that happens to be in here should be
# rewritten in the file, not removed from this list.
PATTERN='rasp|sfalmo|drjack|blipmap'
PATTERN+='|PLATFORM\.md|FEATURES-PLAN|COMMERCIAL\.md|DATA-API\.md|TODO\.md|workstream|\bws [0-9]'
PATTERN+='|railway|cloudflare|\bR2\b|nix/|admin/src|user_schedules|control[- ]plane|claim loop|\bfleet\b'
PATTERN+='|worker/(ingest|burnoff|bench|cam|sensor)|tj-?wrf|wxtofly|cams\.json|emulator'
PATTERN+='|\bjobs? [0-9]{3,}|20[0-9]{2}-[0-9]{2}-[0-9]{2}|seen in prod|user report|first hosted'
PATTERN+='|used to (be|come)|packaging bug|\bbug\b|regression|outage|incident|test-[a-z-]+\.py'

rc=0
for f in "${FILES[@]}"; do
  if hits=$(grep -nEi "$PATTERN" "$f"); then
    echo "== $f"; echo "$hits"; rc=1
  fi
done
[ $rc = 0 ] && echo "shipped files clean (${#FILES[@]} files)"

# ---- zephyr ------------------------------------------------------------------
# Anywhere, binaries too: the engine's code, install layout, release refs,
# lease, compiled kernels.
# Case-sensitive: the CLI's ZEPHYR_HOME / ZEPHYR_BIN are the user's own settings.
ZHARD='engines/zephyr|zephyr-bin|share/zephyr|zephyr[-_]?lease|\.metallib|github\.com[/:][^[:space:]]*/zephyr'
# The only files that may name it at all: the CLI (engine selection) and
# this check, which has to
ZNAMED='scripts/frothy.sh scripts/check-shipped-hygiene.sh'
PUBLIC=("${FILES[@]}")
while IFS= read -r line; do PUBLIC+=("$line"); done < <(read_list scripts/public-files.txt)
if [ -d public/overlay ]; then
  while IFS= read -r line; do PUBLIC+=("$line"); done < <(find public/overlay -type f)
fi
zrc=0
for f in "${PUBLIC[@]}"; do
  [ -f "$f" ] || continue
  case "$f" in *[Zz][Ee][Pp][Hh][Yy][Rr]*) echo "== $f: a zephyr path in the public set"; zrc=1; continue ;; esac
  case " $ZNAMED " in *" $f "*) [ "$f" = scripts/check-shipped-hygiene.sh ] && continue ;; esac
  if hits=$(grep -nE "$ZHARD" "$f"); then echo "== $f (zephyr internals)"; echo "$hits"; zrc=1; fi
  case " $ZNAMED " in *" $f "*) continue ;; esac
  if hits=$(grep -ni zephyr "$f"); then echo "== $f (names zephyr; only $ZNAMED may)"; echo "$hits"; zrc=1; fi
done
[ $zrc = 0 ] && echo "public set clean of zephyr (${#PUBLIC[@]} files)"

if [ -n "$native" ]; then
  # paths; text files except the CLI; every file, binaries included, for
  # the internals (third-party binaries may say "zephyr": MIT Kerberos has
  # a Zephyr notice service, which is no concern of this rule)
  nrc=0
  if hits=$(cd "$native" && find . -iname '*zephyr*'); then
    [ -z "$hits" ] || { echo "== $native: zephyr paths"; echo "$hits"; nrc=1; }
  fi
  if hits=$(grep -rIil zephyr "$native" | grep -v "^$native/bin/frothy\$"); then
    echo "== $native: text files naming zephyr"; echo "$hits"; nrc=1
  fi
  if hits=$(grep -rlaE "$ZHARD" "$native"); then
    echo "== $native: files carrying zephyr internals"; echo "$hits"; nrc=1
  fi
  [ $nrc = 0 ] && echo "native tree clean of zephyr ($(find "$native" -type f | wc -l | tr -d ' ') files)"
  [ $nrc = 0 ] || zrc=1
fi
[ $rc = 0 ] && [ $zrc = 0 ]
exit $?
