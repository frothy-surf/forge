#!/bin/bash
# frothy: run a forge export bundle on this Mac, natively (Apple Silicon),
# with no Docker. The native twin of the forge image's `docker run`
# (image/local_run.py): the same pipeline (geogrid, ungrib, metgrid, real,
# wrf, wind products), the same options, the same output layout, on WPS
# and WRF built for Apple Silicon.
#
#   frothy run --bundle ./my-model --geog ./WPS_GEOG --out ./out [--hours 24]
#   frothy geog fetch [DIR] [--low-res]
#   frothy zephyr install --token TOKEN   (paid tiers: the zephyr engine)
#   frothy version
#
# The runtime root (bin/, lib/, tables/, wrf_run/, worker/, python/,
# VERSION) is this script's own install: <root>/bin/frothy. FROTHY_ROOT
# overrides it. Written for the bash every Mac has (3.2).
set -euo pipefail

FROTHY_HOME="${FROTHY_HOME:-$HOME/Library/Application Support/frothy}"
FROTHY_CACHE="${FROTHY_CACHE:-$HOME/Library/Caches/frothy}"
# UCAR's WPS geographical datasets: the mandatory fields WPS needs, at high
# resolution (real runs) or low resolution (checking a setup end to end)
GEOG_URL_HIGH="https://www2.mmm.ucar.edu/wrf/src/wps_files/geog_high_res_mandatory.tar.gz"
GEOG_URL_LOW="https://www2.mmm.ucar.edu/wrf/src/wps_files/geog_low_res_mandatory.tar.gz"
GEOG_PAGE="https://www2.mmm.ucar.edu/wrf/users/download/get_sources_wps_geog.html"

usage() {
  cat <<'EOF'
usage: frothy <command> [options]

commands:
  run          run a forge bundle: geogrid, the boundary-data download,
               ungrib, metgrid, real, wrf, then the wind products
  geog fetch   download UCAR's standard WPS_GEOG (the static data geogrid
               needs; once per machine)
  zephyr       install | status | uninstall the zephyr engine (paid tiers;
               licensed separately, see below)
  version      what this runner is built from, and which engines it can use

frothy run --bundle DIR --out DIR [--geog DIR] [options]
  --bundle DIR      the forge export (namelist.wps, namelist.input,
                    region.json, product.json)
  --out DIR         output: work/ (run directory, geo_em cache, NetCDF) and
                    wind/ (products). Rerunning into it reuses the geo_em
  --geog DIR        WPS_GEOG       [the `frothy geog fetch` default, if there]
  --engine E        wrf: the WRF bundled with this runner (default)
                    zephyr: a separately installed zephyr engine runs the
                    model step in place of wrf.exe; not part of this runner
  --zephyr DIR      where that install is (DIR/bin/wrf.exe); implies
                    --engine zephyr  [$ZEPHYR_HOME, else the install holding
                    $ZEPHYR_BIN, else the frothy home's zephyr/current, else
                    the install holding `zephyr` on PATH]
  --cpus N          CPUs real.exe and wrf.exe may use                 [all]
  --port N          the local status page's port (127.0.0.1 only)    [8760]
  --hours N         forecast length         [region.json forecast_hours]
  --date YYYY-MM-DD --cycle HH
                    the forcing cycle              [newest available]
  --offset N        start the window N hours after the cycle
  --geog-res R      geog_data_res for geogrid: default (high-res set),
                    lowres (low-res set), keep (the bundle's own values and
                    GEOGRID.TBL)   [lowres when --geog is the low-res set]
  --geopolar-sst, --stop-after STAGE, --no-serve, --no-telemetry, --dry-run
                    as in the forge image (frothy run --help-runner)

frothy geog fetch [DIR] [--low-res] [--stream]
  DIR               where it goes      [<frothy home>/WPS_GEOG, or
                                        WPS_GEOG_LOW_RES with --low-res]
  --low-res         the low-resolution set (~150 MB): enough to check a
                    setup end to end, not for real forecasts
  --stream          extract while downloading: no 2.6 GB tarball on disk
                    beside the ~29 GB of data, but a dropped connection
                    starts over (default: download, resumable, then extract)

frothy zephyr install [--token TOKEN] [--version V] [--accept-eula] [--name N]
  Downloads the zephyr engine from frothy, checks it, installs it under
  <frothy home>/zephyr/<version> (zephyr/current is the one `frothy run
  --engine zephyr` uses) and activates this Mac. Needs a paid tier with a
  free Mac seat and an API token of scope "zephyr" (account page, API
  tokens): --token, or FROTHY_TOKEN. zephyr then renews its license by
  itself; deactivate a Mac on the account page.
  --version V       a specific release            [the newest]
  --accept-eula     accept the zephyr license agreement without the prompt
  --name N          this Mac's name on the account page   [its computer name]
  --force           reinstall a version that is already there
frothy zephyr status       the installed version and its license
frothy zephyr uninstall    remove the installed versions (the Mac stays
                           activated until you deactivate it on the account page)

environment: FROTHY_HOME [~/Library/Application Support/frothy],
FROTHY_CACHE [~/Library/Caches/frothy: boundary-data downloads, kept 7
days], FROTHY_ROOT (another runtime root), FROTHY_API [https://api.frothy.surf],
FROTHY_TOKEN (zephyr install), DO_NOT_TRACK=1 (no telemetry).
EOF
}

die() { echo "frothy: $*" >&2; exit 1; }

abs_dir() {   # abs_dir <dir>: the directory's absolute physical path
  (cd "$1" 2>/dev/null && pwd -P)
}

# The runtime root: FROTHY_ROOT, else the directory above this script's
# real location (symlinks resolved one hop at a time: macOS readlink has no -f)
find_root() {
  local p d
  if [ -n "${FROTHY_ROOT:-}" ]; then echo "$FROTHY_ROOT"; return; fi
  p="$0"
  case "$p" in */*) ;; *) p="$(command -v "$p")" ;; esac
  while [ -L "$p" ]; do
    d="$(dirname "$p")"
    p="$(readlink "$p")"
    case "$p" in /*) ;; *) p="$d/$p" ;; esac
  done
  abs_dir "$(dirname "$p")/.."
}

root_field() { awk -F= -v k="$1" '$1==k{print $2; exit}' "$root/VERSION"; }

# A zephyr install: a directory whose bin/wrf.exe is the zephyr engine. Its
# wrf.exe goes first on PATH, so the run's model step is zephyr's.
resolve_zephyr() {
  local z="$1" b
  if [ -z "$z" ] && [ -n "${ZEPHYR_HOME:-}" ]; then z="$ZEPHYR_HOME"; fi
  if [ -z "$z" ] && [ -n "${ZEPHYR_BIN:-}" ]; then
    z="$(abs_dir "$(dirname "$ZEPHYR_BIN")/..")"
  fi
  if [ -z "$z" ] && [ -d "$FROTHY_HOME/zephyr/current" ]; then z="$FROTHY_HOME/zephyr/current"; fi
  if [ -z "$z" ]; then
    b="$(command -v zephyr 2>/dev/null || true)"
    if [ -n "$b" ]; then z="$(abs_dir "$(dirname "$b")/..")"; fi
  fi
  [ -n "$z" ] || die "--engine zephyr: no zephyr install found. zephyr is a separately licensed engine, not part of this runner: install it, or pass --zephyr DIR (a directory with bin/wrf.exe). The bundled WRF needs nothing extra: --engine wrf (the default)"
  z="$(abs_dir "$z")" || die "--zephyr: $1 is not a directory"
  [ -x "$z/bin/wrf.exe" ] || die "$z/bin/wrf.exe is missing or not executable: not a zephyr install (pass --zephyr DIR)"
  echo "$z"
}

# ---- run --------------------------------------------------------------------
cmd_run() {
  local bundle="" out="" geog="" engine="" zdir="" cpus="" port="" geog_res=0 a
  local pass=()
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      --bundle) bundle="${2:?--bundle needs a directory}"; shift 2 ;;
      --out) out="${2:?--out needs a directory}"; shift 2 ;;
      --geog) geog="${2:?--geog needs a directory}"; shift 2 ;;
      --engine) engine="${2:?--engine needs wrf or zephyr}"; shift 2 ;;
      --zephyr) zdir="${2:?--zephyr needs a directory}"; shift 2 ;;
      --cpus) cpus="${2:?--cpus needs a number}"; shift 2 ;;
      --port) port="${2:?--port needs a number}"; shift 2 ;;
      --bundle=*|--out=*|--geog=*|--engine=*|--zephyr=*|--cpus=*|--port=*)
        set -- "${a%%=*}" "${a#*=}" "${@:2}" ;;
      --help-runner) pass+=(--help); shift ;;
      -h|--help) usage; exit 0 ;;
      --geog-res|--geog-res=*) geog_res=1; pass+=("$a"); shift ;;
      *) pass+=("$a"); shift ;;
    esac
  done
  case "${engine:-}" in
    '') if [ -n "$zdir" ]; then engine=zephyr; else engine=wrf; fi ;;
    wrf) [ -z "$zdir" ] || die "--zephyr DIR is for --engine zephyr" ;;
    zephyr) ;;
    *) die "--engine: wrf or zephyr (got $engine)" ;;
  esac
  case "$cpus" in *[!0-9]*) die "--cpus: a whole number" ;; esac
  case "$port" in *[!0-9]*) die "--port: a whole number" ;; esac

  [ -f "$root/VERSION" ] && [ -d "$root/bin" ] || die "no runtime at $root (FROTHY_ROOT, or reinstall)"
  local py="$root/python/bin/python3"
  [ -x "$py" ] || die "$py is missing: incomplete install"

  local is_help=0
  for a in "${pass[@]+"${pass[@]}"}"; do [ "$a" = --help ] && is_help=1; done
  if [ "$is_help" = 0 ]; then
    [ -n "$bundle" ] || die "--bundle DIR is required (a forge export, unzipped)"
    [ -n "$out" ] || die "--out DIR is required"
    bundle="$(abs_dir "$bundle")" || die "--bundle: not a directory"
    mkdir -p "$out" || die "--out: cannot create $out"
    out="$(abs_dir "$out")"
    if [ -z "$geog" ]; then
      if [ -d "$FROTHY_HOME/WPS_GEOG" ]; then geog="$FROTHY_HOME/WPS_GEOG"
      elif [ -d "$FROTHY_HOME/WPS_GEOG_LOW_RES" ]; then geog="$FROTHY_HOME/WPS_GEOG_LOW_RES"
      fi
    fi
    if [ -n "$geog" ]; then
      geog="$(abs_dir "$geog")" || die "--geog: not a directory"
      # the low-res set has only the coarse fields: geogrid must ask for those
      if [ "$geog_res" = 0 ] && [ ! -d "$geog/topo_gmted2010_30s" ] && [ -d "$geog/topo_gmted2010_5m" ]; then
        echo "frothy: $geog is the low-resolution WPS_GEOG set: --geog-res lowres" >&2
        pass+=(--geog-res lowres)
      fi
    else
      # local_run fails with the download link if geogrid is needed; with
      # geo_em already cached in out/work none is
      geog="$FROTHY_HOME/WPS_GEOG"
      ls "$out"/work/geo_em.d01.nc >/dev/null 2>&1 \
        || echo "frothy: no WPS_GEOG given and none at $geog: frothy geog fetch, or pass --geog DIR" >&2
    fi
  fi

  local exe_dir="" model_id ver
  ver="$(root_field version)"
  model_id="$(root_field model_id)"
  if [ "$engine" = zephyr ]; then
    exe_dir="$(resolve_zephyr "$zdir")"
    model_id="$model_id+zephyr-$(shasum -a 256 "$exe_dir/bin/wrf.exe" | cut -c1-12)"
    echo "frothy: engine zephyr ($exe_dir)" >&2
  else
    [ -x "$root/bin/wrf.exe" ] || die "this runner has no bin/wrf.exe (runtime $ver): update it"
  fi

  # the runtime: everything the forge image sets, at this root
  unset PYTHONPATH PYTHONHOME
  export BASEDIR="$root" BLIP_BASEDIR="$root" WORKER_DIR="$root/worker"
  export BLIP_WRF_PARALLEL=smpar           # OpenMP: one process, every core
  export OMP_STACKSIZE="${OMP_STACKSIZE:-512M}"
  export BLIP_IMAGE_REV="native-$ver" BLIP_MODEL_ID="$model_id"
  export FROTHY_NATIVE=1 FORGE_STATUS_BIND=127.0.0.1
  [ -n "$port" ] && export FORGE_STATUS_PORT="$port"
  [ -n "$cpus" ] && export BLIP_CPUS="$cpus"
  # boundary data shared by every run on this machine (evicted after 7 days
  # unused); compiled Python beside it, so the install itself stays as shipped
  export BLIP_GRIB_CACHE="${BLIP_GRIB_CACHE:-$FROTHY_CACHE/grib}"
  export PYTHONPYCACHEPREFIX="$FROTHY_CACHE/pycache" PYTHONNOUSERSITE=1
  # wrf.exe by name: the engine's first when one was chosen, then ours
  export PATH="${exe_dir:+$exe_dir/bin:}$root/bin:$root/python/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
  mkdir -p "$BLIP_GRIB_CACHE" "$PYTHONPYCACHEPREFIX"

  if [ "$is_help" = 1 ]; then
    exec "$py" -u "$root/bin/local_run.py" --help
  fi
  exec "$py" -u "$root/bin/local_run.py" --bundle "$bundle" --geog "$geog" --out "$out" \
    "${pass[@]+"${pass[@]}"}"
}

# ---- geog fetch -------------------------------------------------------------
cmd_geog() {
  local sub="${1:-}" dir="" low=0 stream=0 url top sentinel need_gb parent avail_kb
  [ "$sub" = fetch ] || die "usage: frothy geog fetch [DIR] [--low-res] [--stream]"
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --low-res) low=1; shift ;;
      --stream) stream=1; shift ;;
      -h|--help) usage; exit 0 ;;
      -*) die "geog fetch: unknown option $1" ;;
      *) [ -z "$dir" ] || die "geog fetch: one DIR"; dir="$1"; shift ;;
    esac
  done
  if [ "$low" = 1 ]; then
    url="$GEOG_URL_LOW"; top=WPS_GEOG_LOW_RES; sentinel=topo_gmted2010_5m; need_gb=2
  else
    url="$GEOG_URL_HIGH"; top=WPS_GEOG; sentinel=topo_gmted2010_30s; need_gb=30
  fi
  dir="${dir:-$FROTHY_HOME/$top}"
  if [ -d "$dir/$sentinel" ]; then
    echo "$dir already holds the $([ "$low" = 1 ] && echo low || echo high)-resolution set"
    return 0
  fi
  [ ! -e "$dir" ] || [ -z "$(ls -A "$dir" 2>/dev/null)" ] \
    || die "$dir exists and is not a WPS_GEOG of this kind: move it or pass another DIR"
  parent="$(dirname "$dir")"
  mkdir -p "$parent"
  parent="$(abs_dir "$parent")"
  # the compressed download sits beside the data unless streamed
  [ "$stream" = 1 ] || need_gb=$((need_gb + (low == 1 ? 1 : 3)))
  avail_kb="$(df -k "$parent" | awk 'NR==2{print $4}')"
  [ "$avail_kb" -ge $((need_gb * 1024 * 1024)) ] \
    || die "$parent has $((avail_kb / 1024 / 1024)) GB free; this needs about $need_gb GB$([ "$stream" = 1 ] || echo " (--stream needs ~3 GB less)")"

  # global: the EXIT trap may run after this function has returned
  geog_tmp="$parent/.frothy-geog-$$"
  local tmp="$geog_tmp"
  mkdir -p "$tmp"
  trap 'rm -rf "$geog_tmp"' EXIT
  echo "fetching $url"
  echo "  into $dir (UCAR's WPS geographical data; terms: $GEOG_PAGE)"
  if [ "$stream" = 1 ]; then
    curl -fL --progress-bar "$url" | tar -xzf - -C "$tmp" || die "download or extract failed (rerun to start over)"
  else
    local part="$parent/.$top.tar.gz.part"
    # resumable: a rerun continues a dropped download
    curl -fL --retry 5 --retry-delay 5 -C - --progress-bar -o "$part" "$url" \
      || die "download failed; rerun to resume ($part)"
    echo "extracting"
    tar -xzf "$part" -C "$tmp" || die "extract failed: $part may be damaged (delete it and rerun)"
    rm -f "$part"
  fi
  [ -d "$tmp/$top/$sentinel" ] || die "the download did not contain $top/$sentinel"
  rmdir "$dir" 2>/dev/null || true
  mv "$tmp/$top" "$dir"
  echo "WPS_GEOG ready: $dir ($(du -sh "$dir" | cut -f1))"
  [ "$low" = 0 ] || echo "low-res set: frothy run picks --geog-res lowres for it"
}

# ---- zephyr -------------------------------------------------------------------
# The zephyr engine is licensed separately (paid tiers) and never part of
# this runner. `frothy zephyr install` downloads a release from frothy with a
# zephyr-scoped API token, checks its sha256 and signature, installs it to
# $FROTHY_HOME/zephyr/<version>, points zephyr/current at it (resolve_zephyr
# finds it there) and runs zephyr's own activation, which binds this Mac.
FROTHY_API="${FROTHY_API:-https://api.frothy.surf}"

zephyr_home() { echo "$FROTHY_HOME/zephyr"; }

cmd_zephyr() {
  local sub="${1:-}"
  [ $# -eq 0 ] || shift
  case "$sub" in
    install) zephyr_install "$@" ;;
    status) zephyr_status ;;
    uninstall) zephyr_uninstall ;;
    *) die "usage: frothy zephyr install|status|uninstall (frothy --help)" ;;
  esac
}

# a header's value from a curl -D dump (case-insensitive name)
header_value() { tr -d '\r' < "$1" | awk -v h="$2" 'BEGIN { h = tolower(h) } { i = index($0, ":"); if (i && tolower(substr($0, 1, i - 1)) == h) { v = substr($0, i + 1); sub(/^ +/, "", v); print v } }' | tail -1; }

zephyr_install() {
  local token="${FROTHY_TOKEN:-}" version="" name="" accept="" force=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --token) token="${2:?--token needs a token}"; shift 2 ;;
      --version) version="${2:?--version needs a version}"; shift 2 ;;
      --name) name="${2:?--name needs a name}"; shift 2 ;;
      --accept-eula) accept="--accept-eula"; shift ;;
      --force) force=1; shift ;;
      *) die "frothy zephyr install: unknown option: $1 (frothy --help)" ;;
    esac
  done
  [ -n "$token" ] || die "frothy zephyr install needs an API token of scope \"zephyr\": create one on your frothy account page (API tokens), then pass --token TOKEN or set FROTHY_TOKEN"
  [ -z "$version" ] || [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "--version: like 0.7.0 (got $version)"

  # global, not local: the EXIT trap runs after this function has returned
  ZEPHYR_TMP="$(mktemp -d "${TMPDIR:-/tmp}/frothy-zephyr.XXXXXX")"
  trap 'rm -rf "${ZEPHYR_TMP:?}"' EXIT
  local tmp="$ZEPHYR_TMP"
  # the token goes to curl through a 0600 file, not its command line
  ( umask 077; printf 'Authorization: Bearer %s\n' "$token" > "$tmp/auth" )
  echo "frothy: downloading zephyr${version:+ $version} from $FROTHY_API"
  local code
  code="$(curl -sS -L --fail-early -H @"$tmp/auth" -D "$tmp/headers" -o "$tmp/zephyr.tar.gz" -w '%{http_code}' \
          "$FROTHY_API/v1/zephyr/download${version:+?version=$version}")" || die "the download failed (network?)"
  if [ "$code" != 200 ]; then
    local why
    why="$(sed -n 's/.*"error":"\([^"]*\)".*/\1/p' "$tmp/zephyr.tar.gz" | head -1)"
    die "the download was refused ($code): ${why:-$(head -c 200 "$tmp/zephyr.tar.gz")}"
  fi
  local got_version want_sha got_sha
  got_version="$(header_value "$tmp/headers" x-zephyr-version)"
  want_sha="$(header_value "$tmp/headers" x-sha256)"
  [[ "$got_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the server did not say which version it sent"
  [ -n "$want_sha" ] || die "the server sent no checksum for zephyr $got_version; not installing it"
  got_sha="$(shasum -a 256 "$tmp/zephyr.tar.gz" | cut -d' ' -f1)"
  [ "$got_sha" = "$want_sha" ] || die "zephyr $got_version: checksum mismatch (got $got_sha, expected $want_sha); not installing it"

  local zh dir
  zh="$(zephyr_home)"
  dir="$zh/$got_version"
  if [ -x "$dir/bin/zephyr" ] && [ "$force" = 0 ]; then
    echo "frothy: zephyr $got_version is already installed ($dir)"
  else
    mkdir -p "$tmp/x"
    tar -xzf "$tmp/zephyr.tar.gz" -C "$tmp/x" || die "zephyr $got_version: the download is not a readable tarball"
    [ -x "$tmp/x/bin/zephyr" ] && [ -e "$tmp/x/bin/wrf.exe" ] || die "zephyr $got_version: the tarball has no bin/zephyr and bin/wrf.exe"
    codesign --verify --strict "$tmp/x/bin/zephyr" 2>/dev/null || die "zephyr $got_version: bin/zephyr fails codesign --verify"
    "$tmp/x/bin/zephyr" selftest --backend cpu >/dev/null 2>&1 || die "zephyr $got_version: its CPU selftest fails on this Mac"
    mkdir -p "$zh"
    if [ -e "$dir" ]; then chmod -R u+w "$dir"; rm -rf "$dir"; fi
    mv "$tmp/x" "$dir"
    echo "frothy: installed zephyr $got_version in $dir"
  fi
  ln -sfn "$got_version" "$zh/current"

  # zephyr's own activation: this Mac's device key and its first license
  # (it prompts for the license agreement unless --accept-eula)
  FROTHY_TOKEN="$token" "$dir/bin/zephyr" activate --server "$FROTHY_API" ${name:+--name "$name"} $accept \
    || die "zephyr $got_version is installed but this Mac is not activated (above); rerun frothy zephyr install"
  echo "frothy: ready: frothy run --engine zephyr ..."
}

zephyr_status() {
  local z
  z="$(resolve_zephyr "" 2>/dev/null)" || { echo "zephyr: not installed (frothy zephyr install)"; return 1; }
  echo "zephyr install: $z"
  [ ! -f "$z/VERSION" ] || sed 's/^/  /' "$z/VERSION"
  "$z/bin/zephyr" license status
}

zephyr_uninstall() {
  local zh d n=0
  zh="$(zephyr_home)"
  for d in "$zh"/*/; do
    d="${d%/}"
    [ -x "$d/bin/zephyr" ] && [ ! -L "$d" ] || continue
    chmod -R u+w "$d"; rm -rf "$d"; n=$((n + 1))
  done
  rm -f "$zh/current"
  echo "frothy: removed $n zephyr install(s) from $zh"
  echo "frothy: this Mac keeps its seat until you deactivate it on your frothy account page"
}

# ---- version ----------------------------------------------------------------
cmd_version() {
  [ -f "$root/VERSION" ] || die "no runtime at $root"
  echo "frothy native runner at $root"
  sed 's/^/  /' "$root/VERSION"
  if [ -x "$root/bin/wrf.exe" ]; then echo "  engine wrf: $root/bin/wrf.exe"; fi
  local z
  if z="$(resolve_zephyr "" 2>/dev/null)"; then echo "  engine zephyr: $z"; else echo "  engine zephyr: not installed"; fi
}

cmd="${1:-}"
[ -n "$cmd" ] || { usage; exit 2; }
shift
root="$(find_root)" || die "cannot locate the runtime (set FROTHY_ROOT)"
case "$cmd" in
  run) cmd_run "$@" ;;
  geog) cmd_geog "$@" ;;
  zephyr) cmd_zephyr "$@" ;;
  version|--version) cmd_version ;;
  -h|--help|help) usage ;;
  *) echo "frothy: unknown command: $cmd" >&2; usage >&2; exit 2 ;;
esac
