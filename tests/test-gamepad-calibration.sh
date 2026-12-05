#!/usr/bin/env bash
# Offline check for the gamepad stick/trigger calibration userspace
# (rootfs/overlay/usr/lib/retroforge/retroforge_gamepad.py, the gamepad-calibration CLI,
# retroforge-gamepadd, and the udev/systemd re-apply wiring).
#
#   tests/test-gamepad-calibration.sh
#
# WHY THIS EXISTS. The kernel (patch 0742) validates every write, but a refused write half-way
# through a multi-axis save would leave the pad mixed between two calibrations, so the module
# validates the whole candidate first with the kernel's own rules; those rules are mirrored here
# and drift silently. The state file's keying is the other sharp edge: a card moved to another
# unit, or to another board whose driver counts in different raw units, must never get values
# written that were measured elsewhere. Both are pure decision logic, driven here against a
# fabricated /sys/class/input tree.
#
# NOT covered here: the kernel's own validation and scaling (HW, and the helper's comments), and
# udev actually firing the unit (HW: a driver rebind re-applies).
#
# Runs on the host with no root and no device.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB_DIR="$ROOT/rootfs/overlay/usr/lib/retroforge"

[[ -f $LIB_DIR/retroforge_gamepad.py ]] || { echo "retroforge_gamepad.py missing: $LIB_DIR" >&2; exit 1; }

TMP=$(mktemp -d); trap 'chmod -R u+w "$TMP"; rm -rf "$TMP"' EXIT
export PYTHONPYCACHEPREFIX="$TMP/pycache"

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); }
fail() { FAIL=$((FAIL+1)); echo "FAIL: $1" >&2; }

run_py() { python3 - "$@" <<PYEOF
import json, os, sys
sys.path.insert(0, "$LIB_DIR")
import retroforge_gamepad as gp
TMP = "$TMP"
def rd(path):
    return open(path).read().strip()
def state():
    return json.load(open(os.environ["RETROFORGE_GAMEPAD_STATE"]))

$PY_BODY
PYEOF
}

# --- fabricated sysfs: an rsinput pad registering two input devices (one parent), a keyboard
# without calibration, and the pad's group as the kernel lays it out.
SYS="$TMP/sys"
PAD="$SYS/devices/platform/serial0-0"
mkdir -p "$SYS/class/input" "$PAD/calibration" "$PAD/of_node" "$SYS/devices/gpio-keys"
printf 'gamepad,rsinput\0rocknix,other\0' > "$PAD/of_node/compatible"
echo "left_x left_y right_x right_y left_trigger right_trigger" > "$PAD/calibration/axes"
echo "3 -5 12 0 1801 1770" > "$PAD/calibration/raw"
for a in left_x left_y right_x right_y; do echo "-1408 0 1408 64" > "$PAD/calibration/$a"; done
for a in left_trigger right_trigger; do echo "1552 0 64" > "$PAD/calibration/$a"; done
: > "$PAD/calibration/reset"
for n in 3 4; do mkdir -p "$SYS/class/input/input$n"; ln -s "$PAD" "$SYS/class/input/input$n/device"; done
echo "rsinput Gamepad" > "$SYS/class/input/input3/name"
echo "rsinput Gamepad Touch" > "$SYS/class/input/input4/name"
mkdir -p "$SYS/class/input/input12"; ln -s "$SYS/devices/gpio-keys" "$SYS/class/input/input12/device"
echo "gpio-keys" > "$SYS/class/input/input12/name"
printf 'SERIAL-A\0' > "$TMP/serial"

export RETROFORGE_GAMEPAD_SYSFS_GLOB="$SYS/class/input/input*"
export RETROFORGE_GAMEPAD_STATE="$TMP/state/gamepad-calibration.json"
export RETROFORGE_GAMEPAD_SERIAL="$TMP/serial"
export RETROFORGE_GAMEPAD_FACTORY="$TMP/persist/retrostation/joys"

# ---------- discovery: one entry per parent, keyed by the first compatible ----------
PY_BODY='
pads = gp.devices()
assert len(pads) == 1, pads
p = pads[0]
assert p["id"] == "gamepad,rsinput", p
assert p["input"] == "input3" and p["name"] == "rsinput Gamepad", p
assert p["axes"] == list(gp.AXES), p
assert gp.read_raw(p) == {"left_x": 3, "left_y": -5, "right_x": 12, "right_y": 0,
                          "left_trigger": 1801, "right_trigger": 1770}
assert gp.device_serial() == "SERIAL-A"
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "discovery"

# ---------- validation mirrors joypad_cal_valid() ----------
PY_BODY='
v = gp.validate
assert v("left_x", [-1000, 0, 1000, 64]) is None
assert v("left_x", [-1000, 0, 1000, 0]) is None
assert v("left_x", [-1000, 0, 1000, -1])               # negative deadzone
assert v("left_x", [0, 0, 1000, 10])                   # min == center
assert v("left_x", [-1000, 0, 0, 10])                  # center == max
assert v("left_x", [-100, 0, 1000, 100])               # deadzone == shorter side
assert v("left_x", [-101, 0, 1000, 100]) is None       # asymmetric, shorter side 101
assert v("left_x", [-1000, 0, 1000])                   # three values for a stick
assert v("left_x", [-1000, 0, 1000, 1.5])              # not an int
assert v("left_x", [-1000, 0, True, 1])                # bool is not an int here
assert v("left_trigger", [1552, 0, 64]) is None        # falls when pressed
assert v("left_trigger", [2900, 4000, 40]) is None     # rises when pressed (Air X)
assert v("left_trigger", [100, 100, 0])                # rest == full
assert v("left_trigger", [1552, 0, 1552])              # deadzone == span
assert v("left_trigger", [1552, 0, 64, 1])             # four values for a trigger
assert v("left_z", [0, 1, 0])                          # unknown axis
assert v("left_x", [-2**31, 0, 2**31 - 1, 0])         # kernel int maths would overflow
assert v("left_x", [-1000, 0, 2**32 + 1000, 64])      # %d would truncate to 1000
assert v("left_x", [-gp.VALUE_LIMIT, 0, gp.VALUE_LIMIT, 0]) is None
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "validation"

# ---------- status: current from sysfs, nothing saved yet ----------
PY_BODY='
s = gp.status()
assert s["serial"] == "SERIAL-A"
d = s["devices"][0]
assert d["sticks"] == list(gp.STICKS) and d["triggers"] == list(gp.TRIGGERS)
assert d["current"]["left_x"] == [-1408, 0, 1408, 64], d["current"]
assert d["current"]["right_trigger"] == [1552, 0, 64]
assert d["saved"] == {}
assert d["path"].endswith("serial0-0/calibration")
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "status"

# ---------- preview writes, persists nothing ----------
PY_BODY='
r = gp.preview({"axes": {"left_x": [-1200, 20, 1180, 70]}})
assert r == {"device": "gamepad,rsinput", "applied": {"left_x": [-1200, 20, 1180, 70]}}, r
assert rd(TMP + "/sys/devices/platform/serial0-0/calibration/left_x") == "-1200 20 1180 70"
assert not os.path.exists(os.environ["RETROFORGE_GAMEPAD_STATE"])
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "preview persists nothing"

# ---------- save writes and merges into this unit + pad entry ----------
PY_BODY='
gp.save({"device": "gamepad,rsinput", "axes": {"left_x": [-1300, 10, 1290, 70], "left_y": [-1310, -4, 1320, 70]}})
r = gp.save({"axes": {"left_trigger": [1790, 10, 60]}})
assert set(r["saved"]) == {"left_x", "left_y", "left_trigger"}, r
st = state()
assert st["SERIAL-A"]["gamepad,rsinput"]["left_x"] == [-1300, 10, 1290, 70], st
assert st["SERIAL-A"]["gamepad,rsinput"]["left_trigger"] == [1790, 10, 60]
assert rd(TMP + "/sys/devices/platform/serial0-0/calibration/left_trigger") == "1790 10 60"
assert gp.status()["devices"][0]["saved"]["left_y"] == [-1310, -4, 1320, 70]
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "save merges per unit and pad"

# ---------- one bad axis refuses the whole candidate before any write ----------
PY_BODY='
before = rd(TMP + "/sys/devices/platform/serial0-0/calibration/right_x")
for req, why in [({"axes": {"right_x": [-900, 0, 900, 50], "right_y": [0, 0, 900, 50]}}, "min < center"),
                 ({"axes": {"right_x": [-900, 0, 900, 50]}, "device": "nope"}, "no calibratable pad"),
                 ({"axes": {}}, "request needs"),
                 ([1, 2], "request needs")]:
    try:
        gp.save(req)
        print("no-error", req); break
    except RuntimeError as e:
        assert why in str(e), (why, e)
else:
    assert rd(TMP + "/sys/devices/platform/serial0-0/calibration/right_x") == before
    assert "right_x" not in state()["SERIAL-A"]["gamepad,rsinput"]
    print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "invalid candidate refused before writing"

# ---------- a write the kernel refuses surfaces as an error ----------
chmod 444 "$PAD/calibration/right_y"
PY_BODY='
try:
    gp.preview({"axes": {"right_y": [-900, 0, 900, 50]}})
    print("no-error")
except RuntimeError as e:
    assert "right_y rejected the write" in str(e), e
    print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "a refused sysfs write is an error"
chmod 644 "$PAD/calibration/right_y"

# ---------- apply: this unit's values for this pad, nothing else ----------
PY_BODY='
cal = TMP + "/sys/devices/platform/serial0-0/calibration/"
json.dump({"SERIAL-A": {"gamepad,rsinput": {"right_x": [-1000, 5, 1000, 64],
                                            "right_y": [5, 0, 1000, 64],      # invalid now: skipped
                                            "left_z": [1, 2, 3]}},            # unknown: skipped
           "SERIAL-A-other": {"gamepad,rsinput": {"left_x": [-1, 0, 1, 0]}},
           "SERIAL-B": {"gamepad,rsinput": {"right_x": [-7, 0, 7, 0]}}},
          open(os.environ["RETROFORGE_GAMEPAD_STATE"], "w"))
open(cal + "right_y", "w").write("-1408 0 1408 64")
assert gp.apply_saved("input12") == {}                       # the keyboard: not this pad
assert gp.apply_saved("input4") == {"gamepad,rsinput": {"right_x": [-1000, 5, 1000, 64]}}
assert rd(cal + "right_x") == "-1000 5 1000 64"
assert rd(cal + "right_y") == "-1408 0 1408 64"
open(TMP + "/serial", "wb").write(b"SERIAL-C\x00")           # the card moved to another unit
open(cal + "right_x", "w").write("-1408 0 1408 64")
assert gp.apply_saved() == {}
assert rd(cal + "right_x") == "-1408 0 1408 64"
open(TMP + "/serial", "wb").write(b"SERIAL-A\x00")
open(cal + "../of_node/compatible", "wb").write(b"retroid,retroid-pocket-gamepad\x00")  # another board
assert gp.apply_saved() == {}
open(cal + "../of_node/compatible", "wb").write(b"gamepad,rsinput\x00rocknix,other\x00")
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "apply is per unit and per pad"

# ---------- a saved axis the kernel refuses is skipped; the rest still lands ----------
chmod 444 "$PAD/calibration/left_x"
PY_BODY='
cal = TMP + "/sys/devices/platform/serial0-0/calibration/"
st = state()
st["SERIAL-A"]["gamepad,rsinput"]["left_x"] = [-1200, 0, 1200, 64]
json.dump(st, open(os.environ["RETROFORGE_GAMEPAD_STATE"], "w"))
open(cal + "right_x", "w").write("-1408 0 1408 64")
assert gp.apply_saved() == {"gamepad,rsinput": {"right_x": [-1000, 5, 1000, 64]}}
assert rd(cal + "right_x") == "-1000 5 1000 64"
del st["SERIAL-A"]["gamepad,rsinput"]["left_x"]
json.dump(st, open(os.environ["RETROFORGE_GAMEPAD_STATE"], "w"))
print("ok")
'
[[ $(run_py 2>/dev/null) == ok ]] && ok || fail "apply skips a kernel-refused axis and keeps going"
chmod 644 "$PAD/calibration/left_x"

# ---------- revert: reset, then the saved values back ----------
PY_BODY='
cal = TMP + "/sys/devices/platform/serial0-0/calibration/"
open(cal + "reset", "w").write("")
gp.preview({"axes": {"right_x": [-500, 0, 500, 10]}})
r = gp.revert()
assert r == {"applied": {"gamepad,rsinput": {"right_x": [-1000, 5, 1000, 64]}}}, r
assert rd(cal + "reset") == "1"
assert rd(cal + "right_x") == "-1000 5 1000 64"
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "revert"

# ---------- reset: defaults, this unit's pad entry deleted, others kept ----------
PY_BODY='
cal = TMP + "/sys/devices/platform/serial0-0/calibration/"
open(cal + "reset", "w").write("")
assert gp.reset() == {"reset": ["gamepad,rsinput"]}
assert rd(cal + "reset") == "1"
st = state()
assert "SERIAL-A" not in st, st
assert st["SERIAL-B"]["gamepad,rsinput"]["right_x"] == [-7, 0, 7, 0]
assert gp.reset() == {"reset": []}
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "reset"

# ---------- a hand-edited state file never breaks the boot re-apply or a save ----------
PY_BODY='
json.dump({"SERIAL-A": "junk", "SERIAL-B": {"gamepad,rsinput": [1, 2]}}, open(os.environ["RETROFORGE_GAMEPAD_STATE"], "w"))
assert gp.apply_saved() == {}
open(TMP + "/serial", "wb").write(b"SERIAL-B\x00")
assert gp.apply_saved() == {}
assert gp.status()["devices"][0]["saved"] == {}
gp.save({"axes": {"left_x": [-1300, 0, 1300, 64]}})
assert state()["SERIAL-B"] == {"gamepad,rsinput": {"left_x": [-1300, 0, 1300, 64]}}, state()
open(TMP + "/state/gamepad-calibration.json", "w").write("{truncated")
assert gp.apply_saved() == {} and gp.reset() == {"reset": []}
open(TMP + "/serial", "wb").write(b"SERIAL-A\x00")
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "a corrupt state file degrades to nothing saved"

# ---------- factory calibration: a Retroid unit's persist joys file, under the saved values ----------
# The Retroid Pocket Duo's own file (MCU counts) and DT defaults; rsinput negates the stick words.
mkdir -p "$TMP/persist/retrostation"
cat > "$RETROFORGE_GAMEPAD_FACTORY" <<'JOYS'
right_x_center=1987.0
l2_min=225.0
right_y_max=3451.0
r2_min=69.0
left_y_center=2090.0
right_x_max=3258.0
left_x_center=1983.0
left_y_min=805.0
left_x_max=3280.0
r2_max=1894.0
l2_max=1894.0
right_y_min=623.0
right_x_min=694.0
left_x_min=708.0
left_y_max=3564.0
right_y_center=2055.0
left_radius_0=1299.0527318011382
right_radius_71=1273.330279228449
JOYS
duo_defaults() {
  for a in left_x left_y right_x right_y; do echo "-3500 -2000 -500 64" > "$PAD/calibration/$a"; done
  for a in left_trigger right_trigger; do echo "2000 100 64" > "$PAD/calibration/$a"; done
}
duo_defaults
printf 'retroidpocket,duo-gamepad\0gamepad,rsinput\0' > "$PAD/of_node/compatible"
rm -f "$RETROFORGE_GAMEPAD_STATE"
DUO_FACTORY='{"left_x": [-3280, -1983, -708, 64], "left_y": [-3564, -2090, -805, 64],
              "right_x": [-3258, -1987, -694, 64], "right_y": [-3451, -2055, -623, 64],
              "left_trigger": [1894, 225, 64], "right_trigger": [1894, 69, 64]}'
PY_BODY='
want = '"$DUO_FACTORY"'
dev = gp.devices()[0]
assert dev["id"] == "retroidpocket,duo-gamepad", dev
assert gp.factory(dev) == want, gp.factory(dev)
assert gp.status()["devices"][0]["factory"] == want
assert gp.apply_saved("input3") == {"retroidpocket,duo-gamepad": want}
cal = TMP + "/sys/devices/platform/serial0-0/calibration/"
assert rd(cal + "left_x") == "-3280 -1983 -708 64" and rd(cal + "right_trigger") == "1894 69 64"
assert not os.path.exists(os.environ["RETROFORGE_GAMEPAD_STATE"])   # never persisted
# the kernel mapping (joypad_cal_apply) of a few raw samples, ADC counts negated
def stick(r, raw):
    lo, c, hi, dz = r; d = raw - c; side = c - lo if d < 0 else hi - c
    m = 0 if abs(d) <= dz else 32767 if abs(d) >= side else (abs(d) - dz) * 32767 // (side - dz)
    return -m if d < 0 else m
assert [stick(want["left_x"], -adc) for adc in (1983, 3280, 708, 2600)] == [0, -32767, 32767, -14695]
assert stick([-3500, -2000, -500, 64], -3280) == -27746                # the DT default stops at 85 %
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "factory: the joys file converted to raw units and applied, not saved"

PY_BODY='
want = '"$DUO_FACTORY"'
cal = TMP + "/sys/devices/platform/serial0-0/calibration/"
def boot():   # what the kernel holds at boot or after its reset (the fake reset is a plain file)
    for a in ("left_x", "left_y", "right_x", "right_y"):
        open(cal + a, "w").write("-3500 -2000 -500 64")
    for a in ("left_trigger", "right_trigger"):
        open(cal + a, "w").write("2000 100 64")
    open(cal + "reset", "w").write("")
gp.save({"axes": {"left_x": [-3300, -1990, -700, 80], "right_trigger": [1900, 60, 40]}})
boot()
got = gp.apply_saved()["retroidpocket,duo-gamepad"]
assert got == {**want, "left_x": [-3300, -1990, -700, 80], "right_trigger": [1900, 60, 40]}, got
assert rd(cal + "left_x") == "-3300 -1990 -700 80" and rd(cal + "left_y") == "-3564 -2090 -805 64"
assert state()["SERIAL-A"] == {"retroidpocket,duo-gamepad": {"left_x": [-3300, -1990, -700, 80],
                                                             "right_trigger": [1900, 60, 40]}}, state()
boot()
r = gp.revert()["applied"]["retroidpocket,duo-gamepad"]
assert r == got, r
boot()
assert gp.reset() == {"reset": ["retroidpocket,duo-gamepad"]}
assert rd(cal + "reset") == "1" and rd(cal + "left_x") == "-3280 -1983 -708 64"   # as at boot
assert "SERIAL-A" not in state()
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "factory: a saved axis wins, the rest stay factory; revert and reset come back to it"

duo_defaults
echo "500 2000 3500 64" > "$PAD/calibration/left_x"; : > "$PAD/of_node/invert-x"
echo "-1408 0 1408 64" > "$PAD/calibration/right_x"
echo "100 2000 64" > "$PAD/calibration/left_trigger"
PY_BODY='
joys = os.environ["RETROFORGE_GAMEPAD_FACTORY"]
text = open(joys).read().replace("right_y_max=3451.0", "right_y_max=nan")
open(joys, "w").write(text)
f = gp.factory(gp.devices()[0])
assert f["left_x"] == [708, 1983, 3280, 64], f                          # invert-x keeps the sign
assert "right_x" not in f                                              # centre outside the range
assert "right_y" not in f                                              # unusable value
assert f["left_trigger"] == [225, 1894, 64], f                         # rises when pressed
assert f["left_y"] == [-3564, -2090, -805, 64] and f["right_trigger"] == [1894, 69, 64]
open(TMP + "/sys/devices/platform/serial0-0/of_node/compatible", "wb").write(b"retroid,retroid-pocket-gamepad\x00")
assert gp.factory(gp.devices()[0]) == {}                               # not an rsinput pad
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "factory: orientation, units and pad checks"
rm -f "$PAD/of_node/invert-x"
printf 'retroidpocket,duo-gamepad\0gamepad,rsinput\0' > "$PAD/of_node/compatible"
duo_defaults
out=$("$LIB_DIR/gamepad-calibration" apply input3) && [[ $out == *'"left_x": [-3280, -1983, -708, 64]'* ]] \
  && ok || fail "factory: CLI apply"
PY_BODY='
os.environ.pop("RETROFORGE_GAMEPAD_FACTORY")
unit = open(sys.argv[1]).read()
assert "ConditionPathExists=|" + gp.factory_file() + "\n" in unit, gp.factory_file()
print("ok")
'
[[ $(run_py "$ROOT/rootfs/overlay/usr/lib/systemd/system/retroforge-gamepad-calibration@.service") == ok ]] \
  && ok || fail "factory: the module and the apply unit name the same joys path"
rm -rf "$TMP/persist" "$RETROFORGE_GAMEPAD_STATE"
printf 'gamepad,rsinput\0rocknix,other\0' > "$PAD/of_node/compatible"
for a in left_x left_y right_x right_y; do echo "-1408 0 1408 64" > "$PAD/calibration/$a"; done
for a in left_trigger right_trigger; do echo "1552 0 64" > "$PAD/calibration/$a"; done

# ---------- a single-stick pad: absent axes are refused; two pads need a device ----------
PAD2="$SYS/devices/platform/joypad"
mkdir -p "$PAD2/calibration" "$SYS/class/input/input7"
ln -s "$PAD2" "$SYS/class/input/input7/device"
echo "Air Y Joypad" > "$SYS/class/input/input7/name"
echo "left_x left_y" > "$PAD2/calibration/axes"
echo "2000 2010" > "$PAD2/calibration/raw"
echo "800 2000 3200 40" > "$PAD2/calibration/left_x"; echo "800 2000 3200 40" > "$PAD2/calibration/left_y"
mkdir -p "$SYS/bus/platform/drivers/mangmi-joypad"; ln -s "$SYS/bus/platform/drivers/mangmi-joypad" "$PAD2/driver"
PY_BODY='
pads = {p["id"]: p for p in gp.devices()}
assert set(pads) == {"gamepad,rsinput", "mangmi-joypad"}, pads   # no of_node: the driver name
assert pads["mangmi-joypad"]["axes"] == ["left_x", "left_y"]
try:
    gp.save({"axes": {"left_x": [800, 2000, 3200, 40]}})
    print("no-error"); raise SystemExit
except RuntimeError as e:
    assert "2 calibratable pads" in str(e), e
try:
    gp.save({"device": "mangmi-joypad", "axes": {"right_x": [800, 2000, 3200, 40]}})
    print("no-error"); raise SystemExit
except RuntimeError as e:
    assert "has no right_x" in str(e), e
print("ok")
'
[[ $(run_py) == ok ]] && ok || fail "single-stick pad and pad selection"
rm -rf "$SYS/class/input/input7"

# ---------- the CLI wrapper emits JSON and the right exit codes ----------
CLI="$LIB_DIR/gamepad-calibration"
out=$("$CLI" status) && echo "$out" | python3 -c 'import json,sys; s=json.load(sys.stdin); assert s["devices"][0]["id"] == "gamepad,rsinput"' \
  && ok || fail "CLI status"
out=$("$CLI" set right_x -- -1100 0 1100 64 --preview 2>&1); [[ $? -eq 1 ]] && ok || fail "CLI set refuses a non-integer"
out=$("$CLI" set right_x -1100 0 1100 64 --preview) && [[ $(cat "$PAD/calibration/right_x") == "-1100 0 1100 64" && ! -e $RETROFORGE_GAMEPAD_STATE.tmp ]] \
  && ok || fail "CLI set --preview writes"
out=$("$CLI" set right_trigger 0x700 0 64 --device gamepad,rsinput) \
  && python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s["SERIAL-A"]["gamepad,rsinput"]["right_trigger"] == [1792, 0, 64]' "$RETROFORGE_GAMEPAD_STATE" \
  && ok || fail "CLI set saves (hex accepted)"
out=$("$CLI" apply input3) && [[ $out == *'"right_trigger": [1792, 0, 64]'* ]] && ok || fail "CLI apply inputN"
out=$("$CLI" set left_x 1 2 3 4 2>/dev/null); [[ $? -eq 1 && $out == *'"error"'* ]] && ok || fail "CLI set refuses an invalid range"
out=$("$CLI" bogus 2>/dev/null); [[ $? -eq 1 && $out == *'"error"'* ]] && ok || fail "CLI unknown command errors"

# ---------- retroforge-gamepadd: the shell's root side, over a private D-Bus ----------
DAEMON="$ROOT/rootfs/overlay/usr/bin/retroforge-gamepadd"
if ! command -v dbus-run-session >/dev/null || ! python3 -c 'import gi' 2>/dev/null; then
  echo "skip: retroforge-gamepadd (no dbus-run-session or python gi)" >&2
else
  rm -f "$RETROFORGE_GAMEPAD_STATE"
  cat > "$TMP/gamepadd_test.py" <<PYEOF
import json, os, threading, time
os.environ.update(RETROFORGE_GAMEPAD_LIB="$LIB_DIR", RETROFORGE_GAMEPADD_BUS="session", RETROFORGE_GAMEPADD_IDLE_S="2")
import importlib.util
from importlib.machinery import SourceFileLoader
loader = SourceFileLoader("gamepadd", "$DAEMON")
gamepadd = importlib.util.module_from_spec(importlib.util.spec_from_loader("gamepadd", loader))
loader.exec_module(gamepadd)
# Before the daemon thread starts: two threads loading GLib's overrides at once can leave one
# with a half-initialised module (same trap as the paneld harness).
from gi.repository import Gio, GLib
daemon = threading.Thread(target=gamepadd.main)
daemon.start()
bus = Gio.bus_get_sync(Gio.BusType.SESSION)
def call(method, axes=None, device=""):
    args = GLib.Variant("(sa{sai})", (device, axes)) if axes is not None else None
    try:
        reply = bus.call_sync("org.retroforge.Gamepad", "/org/retroforge/Gamepad", "org.retroforge.Gamepad1", method,
                              args, GLib.VariantType("(s)"), Gio.DBusCallFlags.NONE, 10000, None)
        return json.loads(reply.unpack()[0])
    except GLib.Error as e:
        return {"dbus_error": Gio.DBusError.get_remote_error(e), "message": e.message}
for _ in range(100):
    if bus.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameHasOwner",
                     GLib.Variant("(s)", ("org.retroforge.Gamepad",)), None, 0, 1000, None).unpack()[0]:
        break
    time.sleep(0.05)
def check(name, cond):
    print(("ok " if cond else "FAIL ") + name)
cal = "$PAD/calibration/"
rd = lambda a: open(cal + a).read().strip()

s = call("Status")
check("Status is the module's JSON", s.get("serial") == "SERIAL-A" and s["devices"][0]["id"] == "gamepad,rsinput")
p = call("Preview", {"left_x": [-1250, 0, 1250, 64]})
check("Preview writes", p.get("applied") == {"left_x": [-1250, 0, 1250, 64]} and rd("left_x") == "-1250 0 1250 64")
check("Preview persists nothing", not os.path.exists(os.environ["RETROFORGE_GAMEPAD_STATE"]))
sv = call("Save", {"left_y": [-1240, 3, 1260, 64]}, "gamepad,rsinput")
check("Save persists", sv.get("saved") == {"left_y": [-1240, 3, 1260, 64]})
bad = call("Save", {"left_y": [0, 0, 1, 0]})
check("an invalid range is Error.Failed with the reason",
      bad.get("dbus_error") == "org.retroforge.Gamepad.Error.Failed" and "min < center" in bad.get("message", ""))
nopad = call("Preview", {"left_y": [-1240, 3, 1260, 64]}, "retroid,retroid-pocket-gamepad")
check("an unknown pad is Error.Failed", nopad.get("dbus_error") == "org.retroforge.Gamepad.Error.Failed" and "no calibratable pad" in nopad.get("message", ""))
try:
    bus.call_sync("org.retroforge.Gamepad", "/org/retroforge/Gamepad", "org.retroforge.Gamepad1", "Save",
                  GLib.Variant("(s)", ("{}",)), GLib.VariantType("(s)"), Gio.DBusCallFlags.NONE, 10000, None)
    check("the old JSON-string signature is refused by the bus", False)
except GLib.Error as e:
    check("the old JSON-string signature is refused by the bus", "InvalidArgs" in (Gio.DBusError.get_remote_error(e) or ""))
open(cal + "reset", "w").write("")
rv = call("Revert")
check("Revert resets and re-applies the saved values", rv == {"applied": {"gamepad,rsinput": {"left_y": [-1240, 3, 1260, 64]}}} and rd("reset") == "1")
check("Reset drops the saved entry", call("Reset") == {"reset": ["gamepad,rsinput"]} and call("Status")["devices"][0]["saved"] == {})
daemon.join(timeout=6)
check("idle exit after RETROFORGE_GAMEPADD_IDLE_S", not daemon.is_alive())
PYEOF
  out=$(PYTHONDONTWRITEBYTECODE=1 timeout 60 dbus-run-session -- python3 "$TMP/gamepadd_test.py" 2>&1)
  while IFS= read -r line; do
    case $line in
      "ok "*) ok ;;
      "FAIL "*) fail "gamepadd: ${line#FAIL }" ;;
    esac
  done <<< "$out"
  [[ $out == *"ok idle exit"* ]] || fail "gamepadd harness did not finish: $(tail -3 <<< "$out")"
fi

# ---------- the bus, systemd and udev wiring agree ----------
OV="$ROOT/rootfs/overlay"
ACT="$OV/usr/share/dbus-1/system-services/org.retroforge.Gamepad.service"
POL="$OV/usr/share/dbus-1/system.d/org.retroforge.Gamepad.conf"
UNIT="$OV/usr/lib/systemd/system/retroforge-gamepadd.service"
APPLY="$OV/usr/lib/systemd/system/retroforge-gamepad-calibration@.service"
RULE="$OV/usr/lib/udev/rules.d/70-retroforge-gamepad-calibration.rules"
grep -qx 'SystemdService=retroforge-gamepadd.service' "$ACT" && grep -qx 'BusName=org.retroforge.Gamepad' "$UNIT" \
  && ok || fail "the activation file and retroforge-gamepadd.service do not name each other"
python3 - "$POL" <<'PYEOF' && ok || fail "the bus policy must let root own and wheel (player) call org.retroforge.Gamepad"
import sys, xml.etree.ElementTree as ET
pol = {p.get("user") or p.get("group"): [(a.attrib) for a in p] for p in ET.parse(sys.argv[1]).getroot()}
assert {"own": "org.retroforge.Gamepad"} in pol["root"]
assert {"send_destination": "org.retroforge.Gamepad"} in pol["wheel"]
PYEOF
! grep -q '^\[Install\]' "$UNIT" && ok || fail "retroforge-gamepadd.service has an [Install] section: it is activated by its first call, never at boot"
[[ -x $DAEMON && -x $CLI ]] && ok || fail "retroforge-gamepadd or gamepad-calibration is not executable"
grep -q 'ENV{SYSTEMD_WANTS}+="retroforge-gamepad-calibration@%k.service"' "$RULE" && grep -q 'TAG+="systemd"' "$RULE" \
  && grep -q 'TEST=="device/calibration/axes"' "$RULE" \
  && ok || fail "the udev rule must tag calibratable input devices for systemd and want the apply unit per inputN"
grep -qx 'ExecStart=/usr/lib/retroforge/gamepad-calibration apply %i' "$APPLY" \
  && grep -qx 'ConditionPathExists=|/var/lib/retroforge/gamepad-calibration.json' "$APPLY" \
  && grep -qx 'ConditionPathExists=|/run/msm-firmware-loader/mnt/persist/retrostation/joys' "$APPLY" \
  && ok || fail "the apply unit must re-apply only its own input device, and only with a saved or factory calibration"
grep -qx 'Wants=msm-firmware-loader-hexagonrpc.service' "$APPLY" && grep -qx 'After=msm-firmware-loader-hexagonrpc.service' "$APPLY" \
  && ok || fail "the apply unit must wait for msm-firmware-loader's persist mount (the factory calibration)"
if command -v udevadm >/dev/null && udevadm verify --help >/dev/null 2>&1; then
  udevadm verify --no-style "$RULE" >/dev/null 2>&1 && ok || fail "udevadm verify: $(udevadm verify --no-style "$RULE" 2>&1 | tail -2)"
fi

echo
echo "gamepad-calibration: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
