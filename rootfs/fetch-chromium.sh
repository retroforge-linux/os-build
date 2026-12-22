#!/usr/bin/env bash
# fetch-chromium.sh — the packages of the image's Chromium (chromium.pin) into work/prebuilt/chromium, each
# checked against the pin's sha256: source-mirror's copy first, as every fetch (tools/source-mirror/rf-fetch),
# then the pin's own addresses. Run on the host by build-image.sh; lib-assemble-chromium.sh unpacks them.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PIN="$ROOT/rootfs/overlay/usr/share/retroforge/stores/chromium.pin"
OUT="${1:-$ROOT/work/prebuilt/chromium}"
mkdir -p "$OUT"
keep=()
while read -r _ name sha _size urls; do
  keep+=("$name")
  if [ -f "$OUT/$name" ] && echo "$sha  $OUT/$name" | sha256sum -c --status -; then continue; fi
  got=
  for url in $urls; do
    if "$ROOT/tools/source-mirror/rf-fetch" --sha256 "$sha" "$OUT/$name.part" "$url" \
       && echo "$sha  $OUT/$name.part" | sha256sum -c --status -; then got=1; break; fi
  done
  [ -n "$got" ] || { echo "could not fetch $name (chromium.pin)" >&2; exit 1; }
  mv -f "$OUT/$name.part" "$OUT/$name"
  echo "[retroforge] fetched $name" >&2
done < <(grep '^package:' "$PIN")
[ "${#keep[@]}" -gt 0 ] || { echo "no packages in $PIN" >&2; exit 1; }
for f in "$OUT"/*; do  # an older pin's packages
  case " ${keep[*]} " in *" ${f##*/} "*) ;; *) rm -f "$f" ;; esac
done
