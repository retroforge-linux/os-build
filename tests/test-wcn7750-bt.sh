#!/usr/bin/env bash
# Offline test of the WCN7750 Bluetooth-after-Wi-Fi order (Retroid Pocket Duo).
#
#   tests/test-wcn7750-bt.sh
#
# Checks the modprobe alias and wcn7750-bt-after-wifi against a fake sysfs and modprobe, so neither
# the Wi-Fi crash comes back nor Bluetooth stays off on some board. Run via `make test`.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OV="$ROOT/rootfs/overlay"
SCRIPT="$OV/usr/lib/retroforge/wcn7750-bt-after-wifi"
CONF="$OV/usr/lib/modprobe.d/retroforge-wcn7750-bt.conf"
UNIT=retroforge-wcn7750-bt.service

PASS=0; FAIL=0; CASE=""
ok()  { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# A sysfs with the given serdev and wiphy compatibles (NUL-terminated, as the kernel exports them).
mksys() {
	local sys=$1 bt=$2 wifi=$3
	mkdir -p "$sys/bus/serial/devices/serial1-0/of_node" "$sys/class/ieee80211"
	printf '%s\0' "$bt" >"$sys/bus/serial/devices/serial1-0/of_node/compatible"
	if [[ -n "$wifi" ]]; then
		mkdir -p "$sys/class/ieee80211/phy0/device/of_node"
		printf '%s\0' "$wifi" >"$sys/class/ieee80211/phy0/device/of_node/compatible"
	fi
}

# Runs the script; the fake modprobe appends its arguments to $1/modprobe.log.
run() {
	local dir=$1
	printf '#!/bin/sh\necho "$*" >>"%s/modprobe.log"\n' "$dir" >"$dir/modprobe"
	chmod +x "$dir/modprobe"
	RETROFORGE_SYSFS="$dir/sys" RETROFORGE_MODPROBE="$dir/modprobe" \
		RETROFORGE_WCN7750_BT_WAIT_TRIES=2 bash "$SCRIPT" >"$dir/out" 2>&1
}

# =================================================================================================
CASE="another board"
d="$TMP/other"; mkdir -p "$d"; mksys "$d/sys" 'qcom,wcn6750-bt' 'qcom,wcn6750-wifi'
run "$d"; rc=$?
[[ $rc -eq 0 ]] && ok "exits 0" || bad "exit $rc"
[[ ! -e "$d/modprobe.log" ]] && ok "loads nothing (its hci_uart autoloads as before)" \
	|| bad "ran modprobe $(cat "$d/modprobe.log")"

CASE="WCN7750, Wi-Fi up"
d="$TMP/up"; mkdir -p "$d"; mksys "$d/sys" 'qcom,wcn7750-bt' 'qcom,wcn7750-wifi'
run "$d"
[[ "$(cat "$d/modprobe.log" 2>/dev/null)" == hci_uart ]] && ok "loads hci_uart" \
	|| bad "modprobe got: $(cat "$d/modprobe.log" 2>/dev/null)"
grep -q 'is up' "$d/out" && ok "says the Wi-Fi is up" || bad "output: $(cat "$d/out")"

CASE="WCN7750, Wi-Fi never up"
d="$TMP/down"; mkdir -p "$d"; mksys "$d/sys" 'qcom,wcn7750-bt' ''
run "$d"
[[ "$(cat "$d/modprobe.log" 2>/dev/null)" == hci_uart ]] && ok "still loads hci_uart after the wait" \
	|| bad "modprobe got: $(cat "$d/modprobe.log" 2>/dev/null)"
grep -q 'anyway' "$d/out" && ok "says it gave up waiting" || bad "output: $(cat "$d/out")"

CASE="WCN7750, another chip's wiphy"
d="$TMP/otherphy"; mkdir -p "$d"; mksys "$d/sys" 'qcom,wcn7750-bt' 'qcom,wcn6855-wifi'
run "$d"
grep -q 'anyway' "$d/out" && ok "waits for the WCN7750's own wiphy" || bad "output: $(cat "$d/out")"

# =================================================================================================
CASE="modprobe.d alias"
pattern=$(awk '$1 == "alias" { print $2 }' "$CONF")
target=$(awk '$1 == "alias" { print $3 }' "$CONF")
# kmod matches config aliases with fnmatch(); a bash glob match is the same test.
# shellcheck disable=SC2053
[[ 'of:NbluetoothT(null)Cqcom,wcn7750-bt' == $pattern ]] \
	&& ok "the alias catches the WCN7750 Bluetooth's modalias" || bad "alias '$pattern' misses it"
for other in wcn6750 wcn6855 wcn7850 qca6390; do
	# shellcheck disable=SC2053
	[[ "of:NbluetoothT(null)Cqcom,$other-bt" == $pattern ]] \
		&& bad "the alias also catches $other (its Bluetooth would never load)" || ok "leaves $other alone"
done
grep -qx "install $target /usr/bin/true" "$CONF" \
	&& ok "the alias target installs nothing" || bad "no no-op install for '$target'"
[[ "$target" != hci_uart ]] && ok "an explicit modprobe hci_uart still loads it" \
	|| bad "the alias target is hci_uart itself"

CASE="$UNIT"
grep -qx "ExecStart=/usr/lib/retroforge/wcn7750-bt-after-wifi" "$OV/usr/lib/systemd/system/$UNIT" \
	&& ok "runs the script" || bad "no ExecStart for the script"
grep -qx "Type=exec" "$OV/usr/lib/systemd/system/$UNIT" \
	&& ok "Type=exec, so the wait does not hold multi-user.target" || bad "not Type=exec"
grep -qx "enable $UNIT" "$OV/usr/lib/systemd/system-preset/60-retroforge-wcn7750-bt.preset" \
	&& ok "preset enables it" || bad "no preset"
[[ -L "$OV/etc/systemd/system/multi-user.target.wants/$UNIT" ]] \
	&& ok "has a multi-user.target.wants link" || bad "no wants link: enablement rides on first-boot presets alone"
[[ -x "$SCRIPT" ]] && ok "script is executable" || bad "script not executable"

echo
echo "test-wcn7750-bt.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
