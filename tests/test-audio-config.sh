#!/usr/bin/env bash
# The PipeWire / WirePlumber configuration the image ships, checked offline.
#
# - No WirePlumber V4L2 monitor (50-retroforge-no-v4l2-monitor.conf): WirePlumber 0.5.16's async
#   monitor/v4l2/create-device hook never finished for SM4450's iris encoder node, whose open()
#   returns ENODEV (kernel/patches/1470), and stopped the whole event dispatcher. The second ALSA
#   sink never got ports, so the RG 55G1 booted with retroforge-fallback as its default sink and no
#   sound (HW 2026-12-11).
# - retroforge-fallback stays the lowest-priority sink, so a real sink always wins when it exists.
# - A stored "off" card profile is never restored (50-retroforge-dont-restore-off.conf).
#
# Runs on the host with no root, no device and no build.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OV="$ROOT/rootfs/overlay"
WPD="$OV/usr/share/wireplumber/wireplumber.conf.d"
NO_V4L2="$WPD/50-retroforge-no-v4l2-monitor.conf"
NO_OFF="$WPD/50-retroforge-dont-restore-off.conf"
FALLBACK="$OV/usr/share/pipewire/pipewire.conf.d/99-retroforge-fallback.conf"
KPATCH="$ROOT/kernel/patches/1470-media-iris-ar50-lite-fixes-for-the-gen2-decoder-ubwc-10-bit-and-the-sm4450-vendor-firmware.patch"

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

# SPA-JSON without comments, one token run per line: enough to read these flat fragments.
body() { sed -e 's/#.*$//' "$1" | tr -s ' \t\n' ' '; }

CASE="no v4l2 monitor"
if [ -f "$NO_V4L2" ]; then
  b="$(body "$NO_V4L2")"
  case "$b" in
    *"wireplumber.profiles = { main = { monitor.v4l2 = disabled } }"*)
      ok "the main profile disables monitor.v4l2 (WirePlumber 0.5.16's v4l2 hook stalls on SM4450's encoder)" ;;
    *) bad "50-retroforge-no-v4l2-monitor.conf does not set main.monitor.v4l2 = disabled: '$b'" ;;
  esac
  grep -q 'monitor.v4l2.rules' <(body "$NO_V4L2") \
    && bad "a monitor.v4l2.rules device.disabled entry stalls the same way in 0.5.16: disable the monitor instead" \
    || ok "no device.disabled rule (that branch stalls too in 0.5.16)"
else
  bad "missing $NO_V4L2"
fi
# The reason stays true only while 1470 keeps the encoder node registered and refusing opens.
grep -q 'enc_needs_secure_arp' "$KPATCH" 2>/dev/null \
  && ok "kernel 1470 still refuses the SM4450 vendor-firmware encoder (the node the hook hung on)" \
  || bad "kernel 1470 no longer refuses the encoder: re-check whether the v4l2 monitor can come back"

CASE="fallback sink"
fb_prio="$(body "$FALLBACK" | grep -o 'priority.session *= *[0-9]*' | grep -o '[0-9]*$')"
[ "$fb_prio" = 1 ] && body "$FALLBACK" | grep -q 'media.class *= *Audio/Sink' \
  && ok "retroforge-fallback is an Audio/Sink at priority.session 1, below every ALSA sink" \
  || bad "retroforge-fallback priority.session is '$fb_prio' (want 1) or it is not an Audio/Sink"

CASE="stored off profile"
body "$NO_OFF" | grep -q 'session.dont-restore-off-profile *= *true' \
  && ok "every ALSA card skips a stored off profile" || bad "dont-restore-off-profile is not set"

# Boards whose qdsp6 back end is fixed to S16_LE with a no-conversion COPP: the front end has to be
# opened S16LE too, or the output is noise (Thor Lite) or silent (Odin, HW A/B 2026-12-13). The rule
# matches the card by name, so the name must stay the `model` of a sound node in the board's DTS.
CASE="S16LE pins"
for f in "$WPD/51-ayn-thor-lite.conf" "$WPD/51-ayn-odin.conf" "$WPD/51-mangmi-air-x-y.conf"; do
  [ -f "$f" ] || { bad "missing $f"; continue; }
  b="$(body "$f")"
  grep -q 'audio.format *= *"S16LE"' <<<"$b" \
    && ok "$(basename "$f") pins S16LE" || bad "$(basename "$f") does not set audio.format = \"S16LE\""
  names="$(grep -o 'alsa.card_name *= *"[^"]*"' <<<"$b" | sed 's/.*= *"//; s/"$//')"
  [ -n "$names" ] || bad "$(basename "$f") matches no alsa.card_name"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    grep -q "model = \"$name\";" "$ROOT"/kernel/dts/qcom/*.dts* \
      && ok "$(basename "$f"): \"$name\" is a sound card model in kernel/dts" \
      || bad "$(basename "$f"): card name '$name' is no DTS model, so the pin would never match"
  done <<<"$names"
done

# Our copy of WirePlumber's ALSA monitor script, read before the package's because /usr/local/share
# comes first in XDG_DATA_DIRS. It is 0.5.16's file plus marked changes: with the markers taken out it
# has to be that file byte for byte, and the image has to still ship 0.5.16. A WirePlumber bump fails
# here: put the changes onto the new alsa.lua, or delete the copy if upstream destroys the node itself.
CASE="wireplumber alsa.lua"
WP_ALSA="$OV/usr/local/share/wireplumber/scripts/monitors/alsa.lua"
WP_ALSA_0516=3ebe12ff62064ea740893fe46bf8a182ad9d92187a419cb6dd26c797df8c20a2
if [ -f "$WP_ALSA" ]; then
  grep -q '^wireplumber 0\.5\.16-' "$ROOT/rootfs/manifest.lock" \
    && ok "the image ships WirePlumber 0.5.16, the version the copy is made from" \
    || bad "rootfs/manifest.lock no longer has wireplumber 0.5.16: rebase or drop the alsa.lua copy"
  base="$(awk '
    /^[ \t]*-- retroforge begin$/ { skip = 1; next }
    /^[ \t]*-- retroforge end$/   { skip = 0; next }
    skip { next }
    match($0, / -- retroforge was: /) {
      ind = $0; sub(/[^ \t].*$/, "", ind)
      print ind substr($0, RSTART + RLENGTH); next
    }
    { print }' "$WP_ALSA" | sha256sum | cut -d' ' -f1)"
  [ "$base" = "$WP_ALSA_0516" ] \
    && ok "without the marked changes it is 0.5.16's alsa.lua byte for byte" \
    || bad "without the marked changes it is not 0.5.16's alsa.lua ($base): an unmarked edit?"
  awk '/^function removeNode/,/^end/' "$WP_ALSA" | grep -q 'obj:request_destroy()' \
    && ok "removeNode destroys the node, so a card profile off releases the PCM" \
    || bad "removeNode no longer calls request_destroy()"
  sed 's/--.*$//' "$WP_ALSA" | grep -q 'store_managed_pending' \
    && bad "a store_managed_pending call is left (0.5.16's Lua API has no such method)" \
    || ok "no call to store_managed_pending, which 0.5.16's Lua API lacks"
else
  bad "missing $WP_ALSA"
fi

# Pocket Max speakers: a fixed 19 dB codec gain with the compander off, and the multiband compressor
# and ceiling of tools/speaker-graph.py run inside the speaker sink with the volume as its first
# stage. The halves only work together: the ceilings were measured at that gain, and the compander
# pumps the amps' gain under them, which popped and crackled (HW 2026-12-16).
CASE="pocket max speakers"
PM_UCM="$OV/usr/share/alsa/ucm2/Qualcomm/sm8250/PocketMax/HiFi.conf"
PM_DTS="$ROOT/kernel/dts/qcom/sm8250-mangmi-pocket-max.dts"
PM_WP="$WPD/52-pocket-max-speakers.conf"
spk="$(awk '/^SectionDevice\."Speaker"/,/^}/' "$PM_UCM" | sed 's/#.*$//')"
for c in "WSA_COMP1 Switch' 0" "WSA_COMP2 Switch' 0" "SpkrLeft COMP Switch' 0" "SpkrRight COMP Switch' 0" \
         "WSA_Softclip0 Enable' 0" "WSA_Softclip1 Enable' 0" "WSA_RX0 Digital Volume' 91" \
         "WSA_RX1 Digital Volume' 91" "SpkrLeft PA Volume' 8" "SpkrRight PA Volume' 8"; do
  grep -q "$c" <<<"$spk" && ok "Speaker sets $c" || bad "Speaker does not set $c"
done
grep -q 'PlaybackMixerElem' <<<"$spk" \
  && bad "the Speaker device binds a mixer element: the volume belongs to the filter's first stage" \
  || ok "the Speaker device has no mixer element: its volume is the filter's first stage"
grep -q 'qcom,dre-with-compander' "$PM_DTS" \
  && bad "a Pocket Max amp node has qcom,dre-with-compander: the compander would set the amps' gain" \
  || ok "no Pocket Max amp takes its gain from the compander"
if [ -f "$PM_WP" ]; then
  if command -v python3 >/dev/null; then
    diff -q <(python3 "$ROOT/tools/speaker-graph.py" mangmi-pocket-max) "$PM_WP" >/dev/null \
      && ok "52-pocket-max-speakers.conf is what tools/speaker-graph.py writes" \
      || bad "52-pocket-max-speakers.conf differs from tools/speaker-graph.py's output: regenerate it"
  fi
  w="$(body "$PM_WP")"
  grep -q 'api.alsa.path = "hw:PocketMax,1"' <<<"$w" \
    && ok "the filter matches the speaker PCM only (hw:PocketMax,1)" \
    || bad "the filter does not match hw:PocketMax,1"
  grep -q 'audioconvert.filter-graph.0 = {' <<<"$w" && grep -q 'capture.volumes = \[ { control = "vol:Mult"' <<<"$w" \
    && ok "the graph runs in the sink and takes its volume at the first stage" \
    || bad "the graph is not an in-sink filter-graph with the volume on vol:Mult"
else
  bad "missing $PM_WP"
fi

printf '\ntest-audio-config.sh: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
