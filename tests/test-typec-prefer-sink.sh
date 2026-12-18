#!/usr/bin/env bash
# Offline check for the helper that asks a USB host this device is powering to power it instead.
#
#   tests/test-typec-prefer-sink.sh
#
# A Pocket Max that lost Try.SNK to a Mac powered the Mac from its battery for 74 minutes
# (2026-12-18). The helper runs the REAL rootfs/overlay/usr/lib/retroforge/typec-prefer-sink
# against a fabricated /sys/class/typec. It checks that it asks for the sink role only as the
# power source to a PD host, never in host mode, and that a refusal is not retried for a minute.
#
# Runs on the host with no root and no device.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPER="$ROOT/rootfs/overlay/usr/lib/retroforge/typec-prefer-sink"
RULE="$ROOT/rootfs/overlay/usr/lib/udev/rules.d/70-retroforge-typec-prefer-sink.rules"
UNIT="$ROOT/rootfs/overlay/usr/lib/systemd/system/retroforge-typec-prefer-sink@.service"

PASS=0; FAIL=0
ok()   { printf '  ok   %s\n' "$1"; PASS=$((PASS + 1)); }
bad()  { printf '  FAIL %s\n' "$1"; FAIL=$((FAIL + 1)); }
check() { [[ $2 == "$3" ]] && ok "$1" || bad "$1 (want '$3', got '$2')"; }
has()  { [[ $2 == *"$3"* ]] && ok "$1" || bad "$1 (no '$3' in '$2')"; }

[[ -x $HELPER ]] || { echo "typec-prefer-sink is missing or not executable: $HELPER" >&2; exit 1; }

TMP=$(mktemp -d); trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export RETROFORGE_TYPEC_DIR="$TMP/sys/class/typec" RETROFORGE_RUN_DIR="$TMP/run" \
       RETROFORGE_UPTIME_FILE="$TMP/uptime" RETROFORGE_SETTLE_S=0 RETROFORGE_RETRY_S=0
P="$RETROFORGE_TYPEC_DIR/port0"

port() {  # port power_role data_role [opmode] [preferred] [partner]
    chmod -R u+w "$TMP/sys" 2>/dev/null; rm -rf "$TMP/sys"; mkdir -p "$P"
    echo "$1" >"$P/power_role"; echo "$2" >"$P/data_role"
    echo "${3:-usb_power_delivery}" >"$P/power_operation_mode"
    echo "${4-sink}" >"$P/preferred_role"
    [[ ${5:-yes} == yes ]] && mkdir -p "$P/port0-partner"
}
uptime() { echo "$1.42 9999.00" >"$RETROFORGE_UPTIME_FILE"; }
run() { "$HELPER" "${1-port0}" 2>&1; }
role() { cat "$P/power_role"; }

uptime 1000

echo "== the incident: source to a PD host, so ask for sink"
port "[source] sink" "host [device]"
out=$(run); check "power_role written" "$(role)" sink
has "says the host took over" "$out" "now powers the port"
[[ ! -e $RETROFORGE_RUN_DIR/typec-prefer-sink.port0 ]] && ok "no stamp after a swap" || bad "stamp left after a swap"

echo "== host mode is never touched"
port "[source] sink" "[host] device"
run >/dev/null; check "source + host: untouched" "$(role)" "[source] sink"

echo "== already sinking"
port "source [sink]" "host [device]"
run >/dev/null; check "sink: untouched" "$(role)" "source [sink]"

echo "== no PD, no partner, or a board that prefers to source"
port "[source] sink" "host [device]" 3.0A
run >/dev/null; check "not PD: untouched" "$(role)" "[source] sink"
port "[source] sink" "host [device]" usb_power_delivery sink no
run >/dev/null; check "no partner: untouched" "$(role)" "[source] sink"
port "[source] sink" "host [device]" usb_power_delivery source
run >/dev/null; check "preferred source: untouched" "$(role)" "[source] sink"
port "[source] sink" "host [device]" usb_power_delivery ""
run >/dev/null; check "no preferred role: untouched" "$(role)" "[source] sink"

if [[ $(id -u) -ne 0 ]]; then
    echo "== the host refuses: three tries, then a minute's rest"
    port "[source] sink" "host [device]"; chmod a-w "$P/power_role"
    out=$(run); has "says it was refused" "$out" "refused to power the port"
    check "stamp holds the uptime" "$(cat "$RETROFORGE_RUN_DIR/typec-prefer-sink.port0" 2>/dev/null)" 1000
    uptime 1030; out=$(run); has "not again within a minute" "$out" "not asking again"
    uptime 1061; chmod u+w "$P/power_role"; out=$(run)
    check "asked again after a minute" "$(role)" sink
    [[ ! -e $RETROFORGE_RUN_DIR/typec-prefer-sink.port0 ]] && ok "stamp cleared by the swap" || bad "stamp kept after a swap"
else
    echo "== (refusal cases skipped as root: a read-only file is still writable)"
fi

echo "== bad port names do nothing"
port "[source] sink" "host [device]"
for name in "" "../port0" "port0/../port0" "usb0" "port"; do
    run "$name" >/dev/null; rc=$?
    check "'$name': exit 0" "$rc" 0
done
check "nothing written" "$(role)" "[source] sink"

echo "== the rule and unit agree with the helper"
rule=$(grep -v '^#' "$RULE" | tr -d '\\\n')
has "rule matches the port" "$rule" 'ENV{DEVTYPE}=="typec_port"'
has "rule wants source" "$rule" 'ATTR{power_role}=="[[]source] sink"'
has "rule wants device" "$rule" 'ATTR{data_role}=="host [[]device]"'
has "rule starts the unit" "$rule" "retroforge-typec-prefer-sink@%k.service"
has "unit runs the helper" "$(cat "$UNIT")" "ExecStart=/usr/lib/retroforge/typec-prefer-sink %i"

echo
echo "typec-prefer-sink: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
