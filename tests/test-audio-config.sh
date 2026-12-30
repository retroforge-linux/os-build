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
# - A stream's moved output is never saved (50-retroforge-dont-restore-target.conf).
#
# Runs on the host with no root, no device and no build.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OV="$ROOT/rootfs/overlay"
WPD="$OV/usr/share/wireplumber/wireplumber.conf.d"
NO_V4L2="$WPD/50-retroforge-no-v4l2-monitor.conf"
NO_OFF="$WPD/50-retroforge-dont-restore-off.conf"
NO_TARGET="$WPD/50-retroforge-dont-restore-target.conf"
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
body "$NO_TARGET" | grep -q 'state.restore-target *= *false' \
  && ok "a stream moved for suspend is not saved on the fallback sink" || bad "state.restore-target is not off"

# Boards whose qdsp6 back end is fixed to S16_LE with a no-conversion COPP: the front end has to be
# opened S16LE too, or the output is noise (Thor Lite) or silent (Odin, HW A/B 2026-12-13). The rule
# matches the card by name, so the name must stay the `model` of a sound node in the board's DTS.
CASE="S16LE pins"
for f in "$WPD/51-ayn-thor-lite.conf" "$WPD/51-ayn-odin.conf" "$WPD/51-mangmi-air-x-y.conf" "$WPD/51-retroid-pocket.conf" "$WPD/51-mangmi-ayaneo-sm8250.conf"; do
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

# The card's long name follows the firmware's SMBIOS (U-Boot has one, OpenABL none), so the lookup ends
# at the card's own name, which every board's profile must then have.
CASE="profile by card name"
stage="$(mktemp -d)"; mkdir -p "$stage/usr/share/alsa/ucm2"; ucm="$stage/usr/share/alsa/ucm2/ucm.conf"
printf '\t\t\t\tUseCasePath.confd%s {\n\t\t\t\t\tDirectory "conf.d/${var:Driver}"\n\t\t\t\t\tFile "%s.conf"\n\t\t\t\t}\n' \
  1 '${CardLongName}' 2 '${var:Driver}' >"$ucm"; printf '\t\t\t}\n' >>"$ucm"
(. "$ROOT/rootfs/lib-assemble-ucm.sh") >/dev/null 2>&1
[ "$(grep -oE 'confd[0-9]|File .*' "$ucm" | xargs)" = \
  'confd1 File ${CardLongName}.conf confd2 File ${var:Driver}.conf confd3 File ${CardName}.conf' ] \
  && ok "the card's own name is looked up last" || bad "ucm.conf came out as: $(cat "$ucm")"
echo changed >"$ucm"; (. "$ROOT/rootfs/lib-assemble-ucm.sh") >/dev/null 2>&1 \
  && bad "a ucm.conf with no place for it goes unnoticed" || ok "a ucm.conf with no place for it stops the build"
rm -r "$stage"
grep -qx '. "$ROOT/rootfs/lib-assemble-ucm.sh"' "$ROOT/rootfs/assemble-rootfs.sh" \
  && ok "the assembler runs it" || bad "assemble-rootfs.sh does not run lib-assemble-ucm.sh"
while IFS= read -r name; do
  # The kernel cuts the name at 31 characters.
  [ "${#name}" -le 31 ] && [ -n "$(find "$OV/usr/share/alsa/ucm2/conf.d" -name "$name.conf")" ] \
    && ok "$name has a profile" || bad "the sound card '$name' has no conf.d/<driver>/$name.conf"
done < <(grep -hA14 -E '^\s*(sound|&sound)[^;]*\{' "$ROOT"/kernel/dts/qcom/*.dts* | grep -oE 'model = "[^"]+"' | sed 's/model = "//; s/"$//' | sort -u)

# The amps' volume in PipeWire's hands keeps the stream near full scale, which the digital gain clips.
# The codec's half of the compander without the amps' (or the other way round) is a wrong gain. A digital
# gain over 96 (+12 dB, the most any stock uses) is one tuned on the quiet 24-bit stream.
while read -r prof dts; do
  CASE="$prof speaker level"
  RP="$ROOT/rootfs/overlay/usr/share/alsa/ucm2/Qualcomm/sm8250/$prof/HiFi.conf"
  ! grep -q 'PlaybackMixerElem "Speakers"' "$RP" && [ "$(grep -cE "Spkr(Left|Right) PA Volume' 12\"" "$RP")" -eq 2 ] \
    && ok "the amps are fixed at 18 dB" || bad "the amps' gain follows the volume, or is not 18 dB"
  [ "$(grep -cE "WSA_COMP[12] Switch' 1\"" "$RP")" -eq 2 ] \
    && [ "$(grep -c '^[[:space:]]*qcom,dre-with-compander;' "$ROOT/kernel/dts/qcom/$dts")" -eq 2 ] \
    && ok "the compander is on in the codec and in both amps" || bad "the compander is not on in both the codec and the amps"
  gains="$(sed -nE "s/^[[:space:]]*cset .*WSA_RX[01] Digital Volume' ([0-9]+)\"/\1/p" "$RP")"
  [ "$(wc -l <<<"$gains")" -eq 2 ] && [ "$(sort -n <<<"$gains" | tail -1)" -le 96 ] \
    && ok "the digital gain fits a full-level stream" || bad "digital gains '$(xargs <<<"$gains")', want two of at most 96"
done <<'EOF'
RetroidPocket sm8250-retroidpocket-common.dtsi
PocketMax sm8250-mangmi-pocket-max.dts
AirYPro sm8250-mangmi-air-y-pro.dts
PocketMICRO2 sm8250-ayaneo-pocket-micro2.dts
EOF

printf '\ntest-audio-config.sh: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
