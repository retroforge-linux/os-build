#!/usr/bin/env bash
# Offline test for /usr/bin/retroforge-suspend's PANEL BLANK path, and for its radio block never
# being restored at a later boot.
#
#   tests/test-suspend.sh
#
# WHY THIS FILE EXISTS, and why it does not run the engine. retroforge-suspend freezes cgroups and
# offlines CPUs; running do_suspend on a workstation would freeze the workstation. So this covers the
# one part that is pure logic and was the actual defect (#41): what happens to the screen when
# gamescope cannot be reached.
#
# THE DEFECT, HW 2026-07-26: entering suspend by any path that is not Steam's own sleep flow left the
# panel LIT for the whole frozen window. retroforge-suspend runs as systemd-suspend.service (root,
# system.slice) and cannot resolve the live gamescope socket from there, so the KMS blank never
# happened -- and `panel()` reported success anyway, so nothing noticed. Steam's client blank was the
# only thing turning the screen off.
#
# HOW IT WORKS: the two functions are extracted from the SHIPPED script by name and sourced into a
# sandbox, with RETROFORGE_BL_GLOB pointed at a fake backlight tree. What runs under test is the text
# that ships; nothing is reimplemented here. The wiring between them (do_suspend falling back,
# do_resume unblanking unconditionally) cannot be executed safely, so it is asserted structurally
# against the same file, and that limit is stated rather than papered over.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SUSPEND="$ROOT/rootfs/overlay/usr/bin/retroforge-suspend"
[ -f "$SUSPEND" ] || { echo "no retroforge-suspend: $SUSPEND" >&2; exit 1; }

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT

# Pull the functions out of the shipped file rather than copying them. A rename breaks the extract
# and fails the suite, which is the intended behaviour: this file must not drift into testing a
# private copy of logic that no longer ships.
extract() { sed -n "/^$1() {/,/^}/p" "$SUSPEND"; }
for fn in bl_power panel; do
  [ -n "$(extract "$fn")" ] || { echo "could not extract $fn() from the shipped script" >&2; exit 1; }
done

{ echo 'log() { :; }'; extract bl_power; } > "$W/bl.sh"

# =================================================================================================
CASE="bl_power-writes-every-backlight"
mkdir -p "$W/bl/panel0" "$W/bl/panel1"
echo 0 >"$W/bl/panel0/bl_power"; echo 0 >"$W/bl/panel1/bl_power"
sh -c ". $W/bl.sh; RETROFORGE_BL_GLOB=\"$W/bl/*\"; bl_power 4"
got="$(cat "$W/bl/panel0/bl_power")$(cat "$W/bl/panel1/bl_power")"
[ "$got" = "44" ] && ok "4 (FB_BLANK_POWERDOWN) reaches every device" \
                  || bad "devices read '$got', expected '44'"
sh -c ". $W/bl.sh; RETROFORGE_BL_GLOB=\"$W/bl/*\"; bl_power 0"
got="$(cat "$W/bl/panel0/bl_power")$(cat "$W/bl/panel1/bl_power")"
[ "$got" = "00" ] && ok "0 restores every device" || bad "devices read '$got', expected '00'"

CASE="bl_power-reports-when-it-did-nothing"
# The return value is what decides whether the suspend log says "SLEEPING WITH THE PANEL LIT". A
# fallback that silently no-ops is the same defect as the one this fixes, one layer down.
mkdir -p "$W/empty"
sh -c ". $W/bl.sh; RETROFORGE_BL_GLOB=\"$W/empty/*\"; bl_power 4"
[ $? -ne 0 ] && ok "returns non-zero when no writable bl_power exists" \
             || bad "returned 0 with nothing to write to"

CASE="panel-reports-an-unreachable-gamescope"
# THE ORIGINAL BUG. panel() used to `return 0` when gamescopectl was missing -- "nothing to do" --
# which is indistinguishable from "the screen is off" to every caller. With no gamescopectl on PATH
# it must now FAIL, because that is what arms the fallback.
{ echo 'log() { :; }'; echo 'gs_resolve_display() { return 1; }'; extract panel; } > "$W/panel.sh"
# The interpreter is invoked by ABSOLUTE PATH and PATH is emptied INSIDE it. Emptying PATH for `env`
# instead makes `sh` itself unfindable, and the test then passes on env's 127 -- which it did on the
# first run of this file. A marker on stdout proves the function actually ran.
mkdir -p "$W/nothing"
out="$(env -i RETROFORGE_REST_SCREEN=external /bin/sh -c \
  ". $W/panel.sh; PATH=$W/nothing; panel 1; echo \"rc=\$?\"" 2>/dev/null)"
case "$out" in
  rc=0) bad "reported success with no gamescopectl -- the caller would freeze with the panel lit" ;;
  rc=*) ok "no gamescopectl on PATH is a failure, not a no-op ($out)" ;;
  *)    bad "panel() never ran (output: '${out:-<nothing>}') -- the case proves nothing" ;;
esac

CASE="wait_panel-counts-a-powered-off-second-screen-as-dark"
# RG DDS: with the bottom screen unused, DSI-2 stays "enabled" with dpms Off, so the wait for
# "disabled" ran its full 3 s at every sleep.
[ -n "$(extract wait_panel)" ] || { echo "could not extract wait_panel() from the shipped script" >&2; exit 1; }
extract wait_panel > "$W/wait.sh"
conn() { mkdir -p "$W/drm/$1"; echo connected >"$W/drm/$1/status"; echo "$2" >"$W/drm/$1/enabled"; echo "$3" >"$W/drm/$1/dpms"; }
waitp() { RETROFORGE_PANEL_WAIT_DS=2 RETROFORGE_PANEL_GLOB="$W/drm/*" sh -c ". $W/wait.sh; wait_panel $1"; }
conn DSI-1 disabled Off; conn DSI-2 enabled Off
waitp disabled && ok "top disabled, bottom enabled with dpms Off is dark" || bad "still waits on the unused screen"
conn DSI-2 enabled On
waitp disabled && bad "reported dark with the second screen lit" || ok "a lit second screen is not dark"
conn DSI-1 enabled On; conn DSI-2 enabled Off
waitp disabled && bad "reported dark with the first screen lit" || ok "a lit first screen is not dark"
waitp enabled && ok "the wake still waits for enabled only" || bad "the wake wait changed"

CASE="bluetooth-that-is-off-stays-off"
# BlueZ powers an adapter on when its rfkill block is lifted, so Bluetooth that was off before a sleep
# was on after it (RG DDS).
mkdir -p "$W/bin"
cat > "$W/bin/busctl" <<'EOF'
#!/bin/sh
[ -n "$BT_REPLY" ] || exit 1
echo "$BT_REPLY"
EOF
chmod +x "$W/bin/busctl"
rf() {  # $1 = BlueZ's reply; prints the soft state of bluetooth, wlan during and after the sleep
  for n in 0 1; do mkdir -p "$W/rf/rfkill$n"; echo 0 >"$W/rf/rfkill$n/soft"; done
  echo bluetooth >"$W/rf/rfkill0/type"; echo hci0 >"$W/rf/rfkill0/name"
  echo wlan >"$W/rf/rfkill1/type"; echo phy0 >"$W/rf/rfkill1/name"
  mkdir -p "$W/pow"
  BT_REPLY="$1" PATH="$W/bin:$PATH" POWER_STATE_DIR="$W/pow" POWER_RFKILL_GLOB="$W/rf/rfkill*" sh -c "
    . '$ROOT/rootfs/overlay/usr/lib/retroforge/power-ops.sh'
    _pow_rf_enter; cat '$W/rf/rfkill0/soft' '$W/rf/rfkill1/soft' '$W/pow/rfkill' | tr '\n' ' '"
}
got="$(rf 'b false')"; [ "$got" = "0 1 rfkill1 " ] && ok "off: not blocked, Wi-Fi is" || bad "off: got '$got'"
got="$(rf 'b true')";  [ "$got" = "1 1 rfkill0 rfkill1 " ] && ok "on: blocked for the sleep" || bad "on: got '$got'"
got="$(rf '')";        [ "$got" = "1 1 rfkill0 rfkill1 " ] && ok "no answer: blocked, as before" || bad "no answer: got '$got'"

CASE="the-wiring"
# STRUCTURAL, and deliberately so: do_suspend freezes cgroups, so executing it here would freeze the
# machine running the tests. These assert that the two call sites exist at all -- weaker than running
# them, and the honest limit of an offline suite for this file.
if grep -qE '^\s*panel 1; _kms=\$\?\s*$' "$SUSPEND" \
   && grep -qE '^\s*if \[ "\$_kms" = 0 \] && wait_panel disabled; then' "$SUSPEND"; then
  ok "the blank waits on the connector only when gamescope actually answered"
else
  bad "do_suspend no longer short-circuits the wait on an unreachable gamescope"
fi
# The backlight goes off before gamescope is asked, since gamescope needs about half a second to take
# the panel down. It is also the fallback when gamescope cannot be reached.
if extract do_suspend | grep -nE '^\s*(bl_power 4; _dark=\$\?|panel 1; _kms=\$\?)\s*$' | head -1 | grep -q 'bl_power 4'; then
  ok "the backlight is switched off first, ahead of the KMS blank"
else
  bad "bl_power 4 no longer comes before panel 1 in do_suspend"
fi
if extract do_suspend | grep -q 'SLEEPING WITH THE PANEL LIT'; then
  ok "a suspend with neither blank says so in the log"
else
  bad "do_suspend no longer reports sleeping with the panel lit"
fi
# Unconditional on resume: if the blank came from the fallback, gamescope never knew the screen was
# off and nothing else will turn it back on. A woken device stuck dark is worse than one that slept lit.
if grep -qE '^\s*bl_power 0\s*$' "$SUSPEND"; then
  ok "the resume path unblanks the backlight unconditionally"
else
  bad "bl_power 0 is missing or conditional in do_resume -- a wake could stay dark"
fi

CASE="the-radio-block-never-outlives-the-boot"
# HW 2026-10-23, MANGMI Air X: an update was installed while the device slept, it was woken and
# rebooted, and the new slot came up with Wi-Fi soft-blocked. systemd-rfkill had saved power_enter's
# temporary block to /var/lib/systemd/rfkill, and post-install copies the running /var into the new
# slot; losing power or rebooting while asleep ends the same way. So nothing may save or restore
# rfkill state across boots. Structural, like the-wiring: systemd does not run here.
UNITS="$ROOT/rootfs/overlay/etc/systemd/system"
for u in systemd-rfkill.service systemd-rfkill.socket; do
  if [ -L "$UNITS/$u" ] && [ "$(readlink "$UNITS/$u")" = /dev/null ]; then
    ok "$u is masked"
  else
    bad "$u is not masked -- a block saved during sleep comes back at the next boot"
  fi
done
RULE="$ROOT/rootfs/overlay/usr/lib/udev/rules.d/99-zz-retroforge-rfkill.rules"
if grep -qxF 'SUBSYSTEM=="misc", KERNEL=="rfkill", ENV{SYSTEMD_WANTS}=""' "$RULE" 2>/dev/null; then
  ok "udev no longer wants the masked socket"
else
  bad "no rule clearing /dev/rfkill's SYSTEMD_WANTS -- every rfkill uevent logs a masked-unit warning"
fi
# udev applies rules files in strcmp order; ahead of 99-systemd.rules the clear is undone.
first="$(printf '%s\n' "${RULE##*/}" 99-systemd.rules | LC_ALL=C sort | head -n1)"
if [ "$first" = 99-systemd.rules ]; then
  ok "${RULE##*/} runs after 99-systemd.rules"
else
  bad "${RULE##*/} sorts before 99-systemd.rules, so its clear is undone"
fi

CASE="audio-park"
# A kernel suspend parks every sound card on its "off" profile and puts the old profile back on
# resume, then puts the default sink and the streams back. The shipped audio_park/audio_unpark/
# audio_restreams run against a stub pa() that plays pactl: SINKS is "index name" pairs, SINK_INPUTS
# "stream sink" pairs, DEFAULT the default sink's name; what it is asked to set goes to PA_LOG.
for fn in audio_close audio_recheck audio_park audio_unpark audio_restreams; do
  [ -n "$(extract "$fn")" ] || { echo "could not extract $fn() from the shipped script" >&2; exit 1; }
done
{
  echo 'log() { :; }'
  echo "AUDIO_STATE=$W/audio-profiles"
  echo "AUDIO_STREAMS=$W/audio-streams"
  cat <<'STUB'
pa() {
  case "$1" in
    get-default-sink) echo "$DEFAULT" ;;
    set-default-sink) printf 'default %s\n' "$2" >> "$PA_LOG" ;;
    move-sink-input) printf 'move %s|%s\n' "$2" "$3" >> "$PA_LOG" ;;
    suspend-sink) printf 'suspend %s|%s\n' "$2" "$3" >> "$PA_LOG" ;;
    set-card-profile) printf '%s|%s\n' "$2" "$3" >> "$PA_LOG" ;;
    list)
      case "$2 $3" in
        'short sink-inputs') [ -z "$SINK_INPUTS" ] || printf '%s\t%s\tclient\tdriver\tspec\n' $SINK_INPUTS ;;
        'short sinks') printf '%s\t%s\tPipeWire\tspec\tSUSPENDED\n' $SINKS \
          | awk -v open="$OPEN" 'open != "" && index($0, open) { sub(/SUSPENDED$/, "RUNNING") } { print }' ;;
        *) printf 'Card #0\n\tName: alsa_card.platform-sound\n\tDriver: alsa\n\tProfiles:\n\t\toff: Off (sinks: 0)\n\t\tHiFi (Headphones, Speaker): x\n\tActive Profile: HiFi (Headphones, Speaker)\nCard #1\n\tName: alsa_card.usb-dongle\n\tActive Profile: off\n' ;;
      esac ;;
  esac
}
STUB
  extract audio_close; extract audio_recheck; extract audio_park; extract audio_unpark; extract audio_restreams
} > "$W/audio.sh"
HP=alsa_output.platform-sound.HiFi__Headphones__sink
SPK=alsa_output.platform-sound.HiFi__Speaker__sink
: > "$W/pa.log"
# Before the park: Speaker 65 is the default; the shell's stream 84 and the emulator's 119 play on it,
# a stream 90 was sent to Headphones 64 on purpose.
sh -c ". $W/audio.sh; PA_LOG=$W/pa.log; SINKS='31 retroforge-fallback 64 $HP 65 $SPK'; DEFAULT=$SPK; SINK_INPUTS='84 65 119 65 90 64'; audio_park"
[ "$(cat "$W/pa.log")" = 'alsa_card.platform-sound|off' ] \
  && ok "parks the active card on off and leaves a card that is already off alone" \
  || bad "set-card-profile calls: '$(cat "$W/pa.log")'"
[ "$(cat "$W/audio-profiles")" = "$(printf 'alsa_card.platform-sound\tHiFi (Headphones, Speaker)')" ] \
  && ok "records the profile to restore, spaces and all" \
  || bad "state file: '$(cat "$W/audio-profiles")'"
[ "$(cat "$W/audio-streams")" = "$(printf 'default\t65\n84\t65\n119\t65\n90\t64')" ] \
  && ok "records the default sink and the sink of each stream" \
  || bad "streams file: '$(cat "$W/audio-streams")'"
: > "$W/pa.log"
# After the wake (HW 2026-12-13): the old sinks survived and the restore added Headphones 131; the
# emulator dropped 119 and opened 146 on Headphones 64; 84 and 90 sit where they were.
sh -c ". $W/audio.sh; PA_LOG=$W/pa.log; SINKS='31 retroforge-fallback 64 $HP 65 $SPK 131 $HP'; SINK_INPUTS='84 65 146 64 90 64'; audio_unpark"
[ "$(cat "$W/pa.log")" = "$(printf 'alsa_card.platform-sound|HiFi (Headphones, Speaker)\ndefault 65\nmove 146|65')" ] \
  && [ ! -e "$W/audio-profiles" ] && [ ! -e "$W/audio-streams" ] \
  && ok "restores the profile and the default, moves the new stream onto it, leaves the others, removes the state files" \
  || bad "restore calls: '$(cat "$W/pa.log")', state files left: $(ls "$W"/audio-profiles "$W"/audio-streams 2>/dev/null)"
: > "$W/pa.log"
printf 'default\t65\n90\t64\n' > "$W/audio-streams"
sh -c ". $W/audio.sh; PA_LOG=$W/pa.log; SINKS='31 retroforge-fallback 131 $HP'; SINK_INPUTS='90 131 150 131'; audio_restreams"
[ ! -s "$W/pa.log" ] && [ ! -e "$W/audio-streams" ] \
  && ok "touches nothing when the old default and sinks are gone" \
  || bad "calls with the sinks gone: '$(cat "$W/pa.log")'"
: > "$W/pa.log"
sh -c ". $W/audio.sh; RETROFORGE_SOC_CLASS=SM8250; PA_LOG=$W/pa.log; SINKS='31 retroforge-fallback 64 $HP 65 $SPK'; DEFAULT=$SPK; SINK_INPUTS='84 65 90 64'; audio_park"
[ "$(cat "$W/pa.log")" = "$(printf 'move 84|31\nmove 90|31\nsuspend 64|1\nsuspend 65|1')" ] \
  && ok "SM8250 moves the streams to the fallback, then suspends the real sinks, and leaves the card alone" \
  || bad "SM8250 park calls: '$(cat "$W/pa.log")'"
: > "$W/pa.log"
sh -c ". $W/audio.sh; RETROFORGE_SOC_CLASS=SM8250; PA_LOG=$W/pa.log; SINKS='31 retroforge-fallback 64 $HP 65 $SPK'; SINK_INPUTS='84 31 90 31'; audio_unpark"
[ "$(cat "$W/pa.log")" = "$(printf 'default 65\nmove 84|65\nmove 90|64')" ] \
  && [ ! -e "$W/audio-profiles" ] && [ ! -e "$W/audio-streams" ] \
  && ok "SM8250 puts each stream back on its sink and removes the state files" \
  || bad "SM8250 restore calls: '$(cat "$W/pa.log")'"
# A sound that starts while the panel goes down (stream 146 on Speaker 65) is closed before the freeze.
recheck() {  # $1 = SoC class, $2 = the sink that is open
  : > "$W/pa.log"
  sh -c ". $W/audio.sh; RETROFORGE_SOC_CLASS=$1; OPEN=$2; PA_LOG=$W/pa.log; SINKS='31 retroforge-fallback 65 $SPK'; SINK_INPUTS='146 65'; audio_recheck"
  cat "$W/pa.log"
}
[ "$(recheck SM8250 Speaker)" = "$(printf 'move 146|31\nsuspend 65|1')" ] \
  && ok "SM8250 closes a sink that opened again before the freeze" \
  || bad "SM8250 recheck calls: '$(cat "$W/pa.log")'"
[ -z "$(recheck SM8250 '')$(recheck SM8250 fallback)$(recheck SM8550 Speaker)" ] \
  && ok "the recheck does nothing when only the fallback plays, or on another SoC" \
  || bad "the recheck acted when it had nothing to close"
if extract do_suspend | grep -B1 -E '^ *freeze 1$' | grep -qF 'audio_recheck; fi'; then
  ok "the recheck runs right before the freeze"
else
  bad "do_suspend does not run audio_recheck right before the freeze"
fi
if grep -qE '^\s*audio_park\s*$' "$SUSPEND" && extract do_resume | tr '\n' ' ' | grep -qE 'audio_unpark & _audio=\$!.*wait "\$_audio"'; then
  ok "do_suspend parks and do_resume unparks"
else
  bad "audio_park/audio_unpark are not both called"
fi

CASE="kernel-sleep-mem-mode"
# RETROFORGE_SUSPEND_MODE=mem boards suspend the kernel from kernel_sleep. Run the shipped function
# against a fake /sys/power: libinput is a stub function (the real one would grab this machine's keys)
# and the debounce is 0, so nothing sleeps or blocks.
for fn in kernel_sleep grab_key release_key release_after_debounce wait_for_wake; do
  [ -n "$(extract "$fn")" ] || { echo "could not extract $fn() from the shipped script" >&2; exit 1; }
done
{
  echo 'log() { :; }'; echo 'find_power_dev() { return 1; }'; echo 'now_ms() { echo 1000; }'
  echo 'libinput() { echo DEVICE_ADDED; }'; echo "GRAB_OUT=$W/grab; grab=''"
  extract grab_key; extract release_key; extract kernel_sleep
} > "$W/ks.sh"
ks() {  # $1 = power dir
  sh -c ". $W/ks.sh; RETROFORGE_POWER_DIR=$1; RETROFORGE_WAKE_DEBOUNCE_MS=0; kernel_sleep; echo \"rc=\$?\""
}
mkdir -p "$W/pw1"; echo 's2idle [deep]' > "$W/pw1/mem_sleep"; : > "$W/pw1/state"
out="$(ks "$W/pw1")"
[ "$out" = rc=0 ] && [ "$(cat "$W/pw1/state")" = mem ] && [ "$(cat "$W/pw1/mem_sleep")" = deep ] \
  && ok "writes mem to state and picks deep where the platform offers it" \
  || bad "got '$out', state '$(cat "$W/pw1/state")', mem_sleep '$(cat "$W/pw1/mem_sleep")'"
# The key stays grabbed after the kernel resumes: the debounce lets it go, after the screen is back.
[ -e "$W/grab" ] && ok "the key is still grabbed when kernel_sleep returns" \
                 || bad "kernel_sleep let the key go before the resume"
rm -f "$W/grab"
# A refused suspend: the write fails (state is a directory here), and wait_for_wake needs the key.
mkdir -p "$W/pw4/state"
out="$(ks "$W/pw4" 2>/dev/null)"
[ "$out" != rc=0 ] && [ ! -e "$W/grab" ] \
  && ok "a refused suspend returns non-zero and lets the key go ($out)" \
  || bad "got '$out', grab file still there: $([ -e "$W/grab" ] && echo yes || echo no)"
mkdir -p "$W/pw2"; echo '[s2idle]' > "$W/pw2/mem_sleep"; : > "$W/pw2/state"
out="$(ks "$W/pw2")"
[ "$out" = rc=0 ] && [ "$(cat "$W/pw2/mem_sleep")" = '[s2idle]' ] \
  && ok "leaves mem_sleep alone when deep is not offered (s2idle)" \
  || bad "got '$out', mem_sleep '$(cat "$W/pw2/mem_sleep")'"
mkdir -p "$W/pw3"
out="$(ks "$W/pw3")"
[ "$out" != rc=0 ] && ok "fails when there is no writable state ($out)" || bad "returned 0 with no state file"
if grep -qE '^\s*kernel_sleep \|\| \{ lower_for_wait; wait_for_wake; return 0; \}\s*$' "$SUSPEND"; then
  ok "a refused kernel suspend lowers power and falls back to waiting for the power key"
else
  bad "the mem dispatch does not fall back to lower_for_wait + wait_for_wake"
fi
if grep -qE 'RETROFORGE_SUSPEND_MODE:=.*device-env.*RETROFORGE_SUSPEND_MODE=' "$SUSPEND"; then
  ok "the mode comes from the board profile via device-env"
else
  bad "retroforge-suspend does not read RETROFORGE_SUSPEND_MODE from device-env"
fi

CASE="a-closed-lid-goes-back-to-sleep"
# An alarm or a cable woke the RG DDS with the lid closed, and it stayed on until the lid was opened.
# $1 = what the lid reads at each look (c/o), $2 = length of each sleep in ms,
# $3 = what the key grab has printed. Prints the number of sleeps, and "wait" for the userspace wait.
{
  echo 'log() { :; }; sleep() { :; }; release_key() { :; }; lower_for_wait() { :; }; wifi_out() { :; }'
  echo 'wait_for_wake() { echo wait; }; now_ms() { echo 1000; }'
  echo 'kernel_sleep() { n=$((n + 1)); woke_ms=$((1000 + LEN)); }'
  echo 'lid_closed() { r=${LID%"${LID#?}"}; LID=${LID#?}; [ "$r" = c ]; }'
  echo 'RESLEEP_SHORT_MS=5000; RETROFORGE_WAKE_KEY=KEY_POWER; n=0; woke_ms=0'
  extract sleep_mem
} > "$W/lid.sh"
lid() { printf '%s\n' "$3" > "$W/lidgrab"; timeout 10 sh -c ". $W/lid.sh; LID=$1; LEN=$2; GRAB_OUT=$W/lidgrab; sleep_mem; echo \$n" | xargs; }
is() { [ "$2" = "$3" ] && ok "$1" || bad "$1: got '$2', want '$3'"; }
is "an open lid wakes at once" "$(lid o 60000 DEVICE_ADDED)" 1
is "a closed lid sleeps again, until it opens" "$(lid cccco 60000 DEVICE_ADDED)" 3
is "a lid that opens between the two looks wakes" "$(lid co 60000 DEVICE_ADDED)" 1
is "the power key wakes with the lid closed" "$(lid cc 60000 'KEY_POWER (116) pressed')" 1
is "five short sleeps in a row end in the userspace wait" "$(lid cccccccccccccccc 1000 DEVICE_ADDED)" "wait 5"

CASE="wifi-driver-out-for-the-sleep"
# RG DDS: the WPSS only sleeps when it runs without ath11k. modprobe is a stub over a fake
# /sys/module; the fake remoteproc is a plain file, so it reads back what was written last.
{
  echo 'log() { :; }; timeout() { shift; "$@"; }'
  echo 'modprobe() { echo "modprobe $*" >> $W/wifi.log; case "$*" in "-r "*) rm -rf "$W/mod/ath11k_ahb" ;; ath11k_ahb) mkdir "$W/mod/ath11k_ahb" ;; esac; }'
  echo "RETROFORGE_MODULE_DIR=$W/mod; RETROFORGE_RPROC_GLOB=\"$W/rp/*\"; RETROFORGE_CHARGER_GLOB=\"$W/chg*\"; WIFI_OUT=$W/wifi-out; W=$W"
  extract wpss; extract wifi_out; extract wifi_in
} > "$W/wifi.sh"
wf() {  # $1 = RETROFORGE_SUSPEND_UNLOAD_WIFI, $2 = RETROFORGE_SUSPEND_SKIP, $3 = calls, $4 = charger in
  rm -rf "$W/mod" "$W/rp" "$W/wifi-out"; mkdir -p "$W/mod/ath11k_ahb" "$W/rp/r0" "$W/rp/r1"
  echo adsp > "$W/rp/r0/name"; echo running > "$W/rp/r0/state"; echo wpss > "$W/rp/r1/name"; echo offline > "$W/rp/r1/state"
  : > "$W/wifi.log"; echo 0 > "$W/chg0"; echo "${4:-0}" > "$W/chg1"
  sh -c ". $W/wifi.sh; RETROFORGE_SUSPEND_UNLOAD_WIFI=$1; RETROFORGE_SUSPEND_SKIP='$2'; $3"
  echo "$(tr '\n' ';' < "$W/wifi.log")$(cat "$W/rp/r0/state" "$W/rp/r1/state" | xargs)"
}
got="$(wf 1 '' wifi_out)"
[ "$got" = "modprobe -r ath11k_ahb ath11k;running start" ] && ok "the driver goes and the WPSS starts alone" || bad "got '$got'"
got="$(wf 1 '' 'wifi_out; wifi_in')"
[ "$got" = "modprobe -r ath11k_ahb ath11k;modprobe ath11k cold_boot_cal=0;modprobe ath11k_ahb;running stop" ] \
  && [ ! -e "$W/wifi-out" ] && ok "the wake stops the WPSS, and loads without the calibration" || bad "got '$got'"
[ "$(wf 1 '' 'wifi_out; wifi_in' 1)" = "running offline" ] && ok "the driver stays while a charger is in" || bad "it went with a charger in"
got="$(wf 1 '' "wifi_out; echo 0 > $W/chg1; wifi_out; wifi_out" 1)"
[ "$got" = "modprobe -r ath11k_ahb ath11k;running start" ] && ok "it goes once the charger is out, and only once" || bad "got '$got'"
[ "$(wf '' '' 'wifi_out; wifi_in')$(wf 1 'led rfkill' 'wifi_out; wifi_in')" = "running offlinerunning offline" ] \
  && ok "nothing happens on other boards, or when the radios are skipped" || bad "the driver was touched"
if extract do_suspend | tr '\n' ' ' | grep -qE 'power_enter;.*wifi_out & _wifi=\$!.*wait "\$_wifi"; audio_recheck; fi +freeze 1' \
   && extract do_resume | tr '\n' ' ' | grep -qE 'freeze 0.*panel 0;.*wifi_in & _wifi=\$!.*wait "\$_wifi"'; then
  ok "it overlaps the blank, ends before the freeze, and comes back after the screen"
else
  bad "wifi_out/wifi_in are not where they belong"
fi

CASE="kernel-suspend-keeps-the-cpus"
# The kernel stops the CPUs itself in a suspend. Offlining them and pinning the last one first cost the
# Air X about 3 s on the way down and 6 s on the way up. This only reads the script, since do_suspend
# freezes cgroups.
if grep -qxF ': "${RETROFORGE_SUSPEND_MEM_SKIP=cpu governor gpugov}"' "$SUSPEND" \
   && grep -qF 'POWER_SKIP="$RETROFORGE_SUSPEND_SKIP $RETROFORGE_SUSPEND_MEM_SKIP"; power_enter' "$SUSPEND"; then
  ok "mem mode skips the CPU offline and both governors before the kernel suspend"
else
  bad "mem mode no longer skips cpu/governor/gpugov -- the wake runs on one slow core again"
fi
# The slow steps run while gamescope takes the panel down, ahead of the wait for it.
order="$(extract do_suspend | grep -nE '^\s*(audio_park|powerd_call Park|grab_key|if \[ "\$_kms" = 0 \] && wait_panel disabled; then|freeze 1)\s*$' | sed -E 's/^[0-9]+:\s*//' | tr '\n' '|')"
if [ "$order" = 'audio_park|powerd_call Park|grab_key|if [ "$_kms" = 0 ] && wait_panel disabled; then|freeze 1|' ]; then
  ok "audio, power and the key grab overlap the panel going down; the freeze still follows the blank"
else
  bad "do_suspend order: $order"
fi
if grep -qE '^\s*powerd_call Park\s*$' "$SUSPEND"; then
  ok "mem mode asks powerd to Park (no frequency pin)"
else
  bad "mem mode does not call powerd Park"
fi
# A refused suspend runs only what was left out: an op run twice overwrites its own record.
{ echo 'log() { :; }; power_enter() { echo $POWER_SKIP; }; powerd_call() { echo $1; }'; extract lower_for_wait; } > "$W/lfw.sh"
lfw() { sh -c ". $W/lfw.sh; RETROFORGE_SUSPEND_SKIP='$1'; RETROFORGE_SUSPEND_MEM_SKIP='$2'; lower_for_wait" | xargs; }
[ "$(lfw '' 'cpu governor gpugov')" = "led rfkill Suspend" ] \
  && ok "a refused suspend lowers the rest and keeps the LED and radio records" || bad "got '$(lfw '' 'cpu governor gpugov')'"
[ "$(lfw rfkill '')" = "rfkill led governor gpugov cpu rfkill Suspend" ] \
  && ok "with the skip list empty nothing is lowered twice" || bad "got '$(lfw rfkill '')'"
if extract kernel_sleep | grep -qE '^\s*sleep '; then
  bad "kernel_sleep sleeps again before the resume -- the screen waits for the debounce"
else
  ok "kernel_sleep returns as soon as the kernel resumes"
fi
# After a kernel suspend the screen comes first; with CPUs offline (a wait in userspace) power does.
order="$(extract do_resume | grep -nE '^\s*(\[ -n "\$_power_first" \] && restore_power|freeze 0|bl_power 0|panel 0; _unblank=\$\?|\[ -n "\$_power_first" \] \|\| restore_power|audio_unpark & _audio=\$!)\s*$' | sed -E 's/^[0-9]+:\s*//' | tr '\n' '|')"
if [ "$order" = '[ -n "$_power_first" ] && restore_power|freeze 0|bl_power 0|panel 0; _unblank=$?|[ -n "$_power_first" ] || restore_power|audio_unpark & _audio=$!|' ] \
   && extract do_resume | grep -qF '[ -s "$POWER_STATE_DIR/cpus" ] && _power_first=1'; then
  ok "the wake thaws and unblanks before powerd and the radios unless CPUs are offline"
else
  bad "do_resume order: $order"
fi
if grep -A1 -E '^\s*do_resume\s*$' "$SUSPEND" | grep -qE '^\s*release_after_debounce\s*$'; then
  ok "the debounce runs after do_resume"
else
  bad "release_after_debounce does not follow do_resume in the dispatch"
fi

CASE="the-key-grab-is-confirmed"
# The kernel froze libinput while it was still starting, so the press that woke the device reached
# retroforge-powerbuttond as well. grab_key must not return before libinput's first line. The stub
# prints late and then stays, like the real one.
{
  echo 'log() { :; }'; echo 'find_power_dev() { return 1; }'
  echo 'libinput() { sleep 0.3; echo DEVICE_ADDED; exec sleep 30; }'; echo "GRAB_OUT=$W/grab2; grab=''"
  extract grab_key; extract release_key
} > "$W/grab.sh"
out="$(sh -c ". $W/grab.sh; grab_key; [ -s \"\$GRAB_OUT\" ] && printf held; p=\$grab; release_key
       kill -0 \"\$p\" 2>/dev/null && printf ' alive' || printf ' gone'" 2>/dev/null)"
[ "$out" = "held gone" ] && [ ! -e "$W/grab2" ] \
  && ok "grab_key returns once libinput has the device, release_key ends it" \
  || bad "got '$out', grab file still there: $([ -e "$W/grab2" ] && echo yes || echo no)"

CASE="debounce-after-the-resume"
# The key stays grabbed for RETROFORGE_WAKE_DEBOUNCE_MS from the kernel's resume, however long
# do_resume took. sleep and release_key are stubs that record; the arithmetic is the shipped text.
{
  echo 'log() { :; }'; echo 'now_ms() { echo "$NOW"; }'
  echo "sleep() { echo \"sleep \$1\" >> $W/deb.log; }"; echo "release_key() { echo released >> $W/deb.log; }"
  extract release_after_debounce
} > "$W/deb.sh"
deb() {  # $1 = grab, $2 = woke_ms, $3 = now
  : > "$W/deb.log"
  sh -c ". $W/deb.sh; grab=$1; woke_ms=$2; NOW=$3; RETROFORGE_WAKE_DEBOUNCE_MS=1000; release_after_debounce"
  tr '\n' ' ' < "$W/deb.log"
}
[ "$(deb 7 1000 1300)" = "sleep 0.700 released " ] && ok "waits out what is left of the debounce" \
  || bad "300 ms after the resume: '$(deb 7 1000 1300)'"
[ "$(deb 7 1000 9000)" = "released " ] && ok "does not wait when the resume outlasted it" \
  || bad "8 s after the resume: '$(deb 7 1000 9000)'"
[ "$(deb 7 1000 500)" = "sleep 1.000 released " ] && ok "a clock that stepped back waits one debounce at most" \
  || bad "clock stepped back: '$(deb 7 1000 500)'"
[ -z "$(deb "''" 1000 1300)" ] && ok "nothing to do when no key was grabbed" \
  || bad "no grab: '$(deb "''" 1000 1300)'"

CASE="a-forced-wake-ends-the-engine"
# systemd refuses "systemctl stop" on the unit ("transaction is destructive") while suspend.target
# waits on it. The engine then kept the power key, and logind refused every later suspend.
_res="$(sed -n '/^  resume)/,/;;/p' "$SUSPEND" | grep -v '^ *#')"
case "$_res" in
  *"systemctl stop"*) bad "resume still asks systemd to stop the unit" ;;
  *"systemctl kill --kill-whom=main --signal=TERM systemd-suspend.service"*) ok "resume signals the engine itself" ;;
  *) bad "resume does not end the engine" ;;
esac

CASE="a-forced-wake-restores-with-the-default-IFS"
# Stopping the unit while it waited for the key left every governor on powersave. The INT/TERM trap runs
# inside the wait loop's read, and that read had "IFS=" in front, so power_leave's "read -r policy
# governor" got the whole line in its first variable. The shipped wait_for_wake runs here under bash
# (the image's /bin/sh) with a trap that splits two words.
{
  echo 'log() { :; }'; echo 'now_ms() { echo 0; }'; echo 'find_power_dev() { return 1; }'
  echo 'libinput() { exec sleep 30; }'; echo 'release_key() { :; }'
  echo "FIFO=$W/wake.fifo; li=''; RETROFORGE_WAKE_KEY=KEY_POWER; RETROFORGE_WAKE_DEBOUNCE_MS=0"
  echo 'find_lid_dev() { return 1; }'; echo "lli=''"
  extract wake_cleanup; extract wait_for_wake
  echo "trap 'wake_cleanup; printf \"policy0 ondemand\\n\" > $W/line; read -r p g < $W/line; echo \"\$p|\$g\" > $W/trap.out; exit 0' TERM"
  echo 'wait_for_wake'
} > "$W/trap.sh"
bash "$W/trap.sh" 2>/dev/null & tp=$!
sleep 1; kill -TERM "$tp" 2>/dev/null; wait "$tp" 2>/dev/null
got="$(cat "$W/trap.out" 2>/dev/null)"
[ "$got" = "policy0|ondemand" ] && ok "a read inside the trap still splits on spaces" \
  || bad "inside the trap a two-word line read as '${got:-<trap never ran>}'"

echo
echo "test-suspend.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
