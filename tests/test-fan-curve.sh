#!/usr/bin/env bash
# Offline check for the editable fan curve (rootfs/overlay/usr/bin/retroforge-powerd).
#
#   tests/test-fan-curve.sh
#
# WHY THIS EXISTS. The curve is a three-layer config (/usr factory -> the operator's /etc
# file -> our own drop-in) whose failure modes are all SILENT. A drop-in that stops
# overriding, a resample that disagrees with what the fan tick actually runs, a reset that
# leaves the file in place, a quarantine path that drops the wrong layer -- every one of
# those exits 0 and simply blows the wrong amount of air. There is no error anyone sees.
#
# So this drives the REAL parse, resample, write and reset paths against fabricated config
# trees and asserts on the answers.
#
# It also covers the boot CPU governor and the persisted state, the other two things powerd still
# owns besides the fan (power profiles were dropped on 2026-10-03; PowerStation owns the limits).
#
# NOT covered here: pwm1 writes and the D-Bus surface itself -- those need gi, a bus and a
# device. The property handlers are thin wrappers over the functions checked here.
#
# Runs on the host with no root and no device.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
POWERD="$ROOT/rootfs/overlay/usr/bin/retroforge-powerd"
FACTORY="$ROOT/rootfs/overlay/usr/share/retroforge/power.conf"

[[ -f $POWERD ]]  || { echo "retroforge-powerd missing: $POWERD" >&2; exit 1; }
[[ -f $FACTORY ]] || { echo "power.conf missing: $FACTORY" >&2; exit 1; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# Loading retroforge-powerd as a module writes a __pycache__ into rootfs/overlay/usr/bin, which the
# assembler copies into the rootfs verbatim. Keep the bytecode in the sandbox.
export PYTHONPYCACHEPREFIX="$TMP/pycache"

RETROFORGE_POWERD_FACTORY="$FACTORY" RETROFORGE_POWERD_ETC="$TMP/etc" \
python3 - "$POWERD" "$ROOT" "$TMP" <<'PYEOF'
import configparser
import importlib.machinery
import importlib.util
import os
import pathlib
import sys

powerd_path, root, tmp = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3])

spec = importlib.util.spec_from_loader(
    "powerd", importlib.machinery.SourceFileLoader("powerd", powerd_path))
pd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pd)

results = []
def check(name, got, want):
    results.append(("PASS" if got == want else f"FAIL (got {got!r}, want {want!r})", name))

def raises(name, fn):
    try:
        fn()
    except Exception:
        results.append(("PASS", name))
        return
    results.append(("FAIL (no exception)", name))

etc = pathlib.Path(os.environ["RETROFORGE_POWERD_ETC"])
etc.mkdir(parents=True, exist_ok=True)

# __init__ globs sysfs and writes pwm1, so build the object without it and stub the
# device-touching half of the reload path. What stays real is everything this suite is
# about: the config layering, the curve maths, and the drop-in read/write.
def fresh():
    obj = pd.RetroForgePower.__new__(pd.RetroForgePower)
    obj.cpu_scheduler = pd.DEFAULT_CPU_SCHEDULER
    obj.discover = lambda: None
    obj.apply_cpu_governor = lambda: None
    obj.load_config()
    return obj

# ------------------------------------------------------------------ pure curve maths ---
# The factory "moderate" curve, as shipped.
moderate = pd.parse_fan_curve("96:255,90:204,84:153,78:102,72:77,0:51")
check("parse keeps every point", len(moderate), 6)
check("curve_pwm clamps below the floor", pd.curve_pwm(moderate, -5), 51)
check("curve_pwm clamps above the top", pd.curve_pwm(moderate, 130), 255)
check("curve_pwm hits a point exactly", pd.curve_pwm(moderate, 84), 153)
# 81 is the midpoint of 78:102 -> 84:153, so the interpolation must land on 127.5 -> 128.
check("curve_pwm interpolates", pd.curve_pwm(moderate, 81), 128)
check("curve_pwm on an empty curve", pd.curve_pwm([], 80), 0)

check("stops parse", pd.parse_curve_stops("60,70,80,90,100"), [60, 70, 80, 90, 100])
raises("stops must rise", lambda: pd.parse_curve_stops("60,80,70"))
raises("stops reject duplicates", lambda: pd.parse_curve_stops("60,60"))
raises("stops reject one point", lambda: pd.parse_curve_stops("60"))
raises("stops reject junk", lambda: pd.parse_curve_stops("60,abc"))
raises("stops reject out of range", lambda: pd.parse_curve_stops("60,130"))

# Resampling must be LOSSLESS at the stops: this is the promise the UI makes when it shows
# a factory curve on the sliders and claims that is what the fan is doing.
stops = [60, 70, 80, 90, 100]
sampled = pd.resample_curve(moderate, stops)
for stop, pwm in zip(stops, sampled):
    check(f"resample matches the curve at {stop}C", pwm, pd.curve_pwm(moderate, stop))
check("resample keeps one value per stop", len(sampled), len(stops))
check("resample of a round trip is stable",
      pd.resample_curve(list(zip(stops, sampled)), stops), sampled)

check("pwms clamp into range", pd.clean_curve_pwms([0, 0, 0, 0, 300], stops, 51, 255),
      [51, 51, 51, 51, 255])
check("pwms are forced to not fall", pd.clean_curve_pwms([200, 100, 150, 90, 255], stops, 51, 255),
      [200, 200, 200, 200, 255])
raises("pwms must match the stop count",
       lambda: pd.clean_curve_pwms([51, 77], stops, 51, 255))

# ------------------------------------------------------------------ layering ---
power = fresh()
check("factory stops are read from the config", power.fan_config["curve_stops"], stops)
check("factory starts on the moderate curve", power.fan_curve_name, "moderate")
check("FanCurveIsCustom is false on factory", power.fan_curve_name == pd.CUSTOM_CURVE, False)
check("factory curve resamples to the shipped moderate curve",
      power.fan_curve_pwms(), pd.resample_curve(moderate, stops))
check("factory governor is ondemand", power.cpu_governor, "ondemand")

# An operator's own /etc file must still win over factory and survive everything below.
(etc / "power.conf").write_text(
    "# operator notes that must never be eaten\n"
    "[fan_curve.operator]\n"
    "curve=95:255,60:51\n"
    "[fan]\n"
    "curve=operator\n"
)
power = fresh()
check("operator /etc file overrides factory", power.fan_curve_name, "operator")
check("operator curve is what resamples", power.fan_curve_pwms(),
      pd.resample_curve(pd.parse_fan_curve("95:255,60:51"), stops))
check("an operator [fan] override inherits the rest of [fan]", power.fan_config["min_pwm"], 51)

# ------------------------------------------------------------------ write + reset ---
power.set_fan_curve([60, 90, 120, 180, 240])
check("write lands in the drop-in dir", pd.FAN_CURVE_DROPIN.exists(), True)
check("the drop-in outranks the operator file", power.fan_curve_name, pd.CUSTOM_CURVE)
check("FanCurveIsCustom is true after a write", power.fan_curve_name == pd.CUSTOM_CURVE, True)
check("what was written is what reads back", power.fan_curve_pwms(), [60, 90, 120, 180, 240])
check("and it is what the fan tick would run at a stop",
      pd.curve_pwm(power.fan_curve_points, 80), 120)
check("the operator's comments survived",
      "operator notes that must never be eaten" in (etc / "power.conf").read_text(), True)

# A second write replaces the first rather than adding to it.
power.set_fan_curve([100, 130, 160, 200, 255])
check("a second write replaces the curve", power.fan_curve_pwms(), [100, 130, 160, 200, 255])

# Only the shipped `temp:pwm` grammar goes to disk -- no new format to keep in step.
saved = configparser.ConfigParser()
saved.read(pd.FAN_CURVE_DROPIN)
check("drop-in uses the shipped curve grammar",
      saved.get(f"fan_curve.{pd.CUSTOM_CURVE}", "curve"), "100:255,90:200,80:160,70:130,60:100")
check("drop-in selects its own curve", saved.get("fan", "curve"), pd.CUSTOM_CURVE)

power.reset_fan_curve()
check("reset removes the file", pd.FAN_CURVE_DROPIN.exists(), False)
check("reset falls back to the operator curve, not factory", power.fan_curve_name, "operator")
(etc / "power.conf").unlink()

# Inline points in [fan] curve= are a curve too, with no name to call it by.
(etc / "power.conf").write_text("[fan]\ncurve=90:255,0:51\n")
power = fresh()
check("an inline [fan] curve is used", power.fan_curve_points, pd.parse_fan_curve("90:255,0:51"))
check("and is not reported as custom", power.fan_curve_name == pd.CUSTOM_CURVE, False)
(etc / "power.conf").unlink()

# A [fan] curve= naming nothing is a broken config, not a silent fallback to some curve.
(etc / "power.conf").write_text("[fan]\ncurve=nonesuch\n")
power = fresh()
check("an unknown curve name is quarantined", (etc / "power.conf").exists(), False)
check("and the daemon comes up on the factory curve", power.fan_curve_name, "moderate")
for leftover in etc.glob("power.conf.invalid-*"):
    leftover.unlink()

# ------------------------------------------------------------------ persisted state ---
# A state file from an image that still had power profiles must load, keep the scheduler and
# shed the rest on the next save.
pd.STATE_FILE = tmp / "powerd.state"
pd.STATE_FILE.write_text("profile=performance\ngpu_level=manual\nmanual_gpu_clock=500\n"
                         "cpu_scheduler=lavd\n")
power = fresh()
power.load_state()
check("a legacy state file keeps the scheduler choice", power.cpu_scheduler, "lavd")
power.save_state()
check("and is rewritten with only the scheduler", pd.STATE_FILE.read_text(), "cpu_scheduler=lavd\n")

# ------------------------------------------------------------------ quarantine ---
# A bad DROP-IN must be quarantined too. Dropping only the /etc file would leave the real
# culprit in place and re-break on the next boot, forever, with no visible error.
pd.CONFIG_DROPIN_DIR.mkdir(parents=True, exist_ok=True)
pd.FAN_CURVE_DROPIN.write_text("[fan]\nmin_pwm=not-a-number\n")
power = fresh()
check("a bad drop-in is quarantined", pd.FAN_CURVE_DROPIN.exists(), False)
check("quarantine renames out of the glob's reach",
      any(p.name.startswith("50-fan-curves.conf.invalid-")
          for p in pd.CONFIG_DROPIN_DIR.iterdir()), True)
check("and the daemon comes up on factory", power.fan_config["min_pwm"], 51)
check("quarantine took the /etc layer with it",
      (etc / "power.conf").exists(), False)

# ------------------------------------------------------------------- cpu governor ---
# write_governor's fallback is the quietest failure in this daemon: it once left two power
# profiles on the SAME governor for a whole release, because the preferred one was missing
# from scaling_available_governors and nothing said so. The rule under test is that the
# preferred name is tried by WRITING it -- a governor built as a module is absent from that
# list until the write itself autoloads it, so a list check would make it unreachable.

def fake_policy(name, accepts, listed):
    """A cpufreq policy dir whose scaling_governor only takes `accepts`, like the kernel's."""
    policy = tmp / "cpufreq" / name
    policy.mkdir(parents=True, exist_ok=True)
    (policy / "scaling_governor").write_text("performance\n")
    (policy / "scaling_available_governors").write_text(" ".join(listed) + "\n")
    return policy

real_try_write = pd.try_write
def kernel_like(accepts):
    def probe(path, value):
        if value not in accepts:
            return False           # EINVAL: the kernel has no such governor
        return real_try_write(path, value)
    return probe

power_gov = fresh()

# The shipping case: every governor the config might name is present.
pd.try_write = kernel_like({"schedutil", "ondemand", "conservative", "performance"})
policy = fake_policy("policy0", None, ["schedutil", "ondemand", "conservative", "performance"])
check("preferred governor is written", power_gov.write_governor(policy, "conservative"),
      "conservative")
check("and it actually landed in sysfs", pd.read_text(policy / "scaling_governor"),
      "conservative")

# The trap: conservative is built =m, so it is NOT in scaling_available_governors -- but the
# write still succeeds, because that write is what loads it. A list check fails this.
pd.try_write = kernel_like({"schedutil", "ondemand", "conservative"})
policy = fake_policy("policy1", None, ["schedutil", "ondemand"])
check("an unlisted-but-loadable governor is still reached",
      power_gov.write_governor(policy, "conservative"), "conservative")

# Genuinely absent: fall back, and the fallback must be the documented order.
pd.try_write = kernel_like({"ondemand", "performance"})
policy = fake_policy("policy2", None, ["ondemand", "performance"])
check("absent governor falls back past schedutil to ondemand",
      power_gov.write_governor(policy, "conservative"), "ondemand")

pd.try_write = kernel_like({"schedutil", "ondemand"})
policy = fake_policy("policy3", None, ["schedutil", "ondemand"])
check("schedutil is preferred over ondemand when falling back",
      power_gov.write_governor(policy, "conservative"), "schedutil")

# Nothing is settable: say so and leave the governor alone rather than reporting success.
pd.try_write = kernel_like(set())
policy = fake_policy("policy4", None, ["performance"])
check("an unsettable governor reports failure", power_gov.write_governor(policy, "schedutil"),
      None)
check("and does not clobber what was there",
      pd.read_text(policy / "scaling_governor"), "performance")

# A preferred that IS the first fallback must not be retried as one.
pd.try_write = kernel_like({"schedutil"})
policy = fake_policy("policy5", None, ["schedutil"])
check("preferred==schedutil is not reported as a fallback",
      power_gov.write_governor(policy, "schedutil"), "schedutil")

pd.try_write = real_try_write


# apply_cpu_governor puts the configured governor on EVERY policy: the kernel boots on
# `performance`, and a policy left on it runs flat out.
power_gov = fresh()
power_gov.cpu_governor = "ondemand"
power_gov.cpu_policies = [fake_policy(f"apply{i}", None, ["ondemand", "performance"])
                          for i in range(3)]
pd.RetroForgePower.apply_cpu_governor(power_gov)
check("the governor lands on every policy",
      [pd.read_text(p / "scaling_governor") for p in power_gov.cpu_policies],
      ["ondemand"] * 3)

# The boot governor goes in once per boot: a restarted powerd, or a reload, must not undo the
# power profile PowerStation set since.
calls = []
power_boot = fresh()
power_boot.apply_cpu_governor = lambda: calls.append("applied")
pd.BOOT_GOVERNOR_MARKER = pathlib.Path(os.environ["RETROFORGE_POWERD_ETC"]).parent / "run/boot-governor-applied"
pd.RetroForgePower.apply_boot_cpu_governor(power_boot)
pd.RetroForgePower.apply_boot_cpu_governor(power_boot)
check("the boot governor is applied once per boot", calls, ["applied"])
check("the boot marker is left behind", pd.BOOT_GOVERNOR_MARKER.exists(), True)
power_boot.discover = lambda: None
pd.RetroForgePower.reload_config(power_boot)
check("a reload leaves the governor alone", calls, ["applied"])

# The governor the shipped config names must be one the kernel config builds, or the fallback
# above silently replaces it.
factory = configparser.ConfigParser()
factory.read(os.path.join(root, "rootfs/overlay/usr/share/retroforge/power.conf"))
named = factory.get("cpu", "governor")
kconfig = pathlib.Path(root, "kernel/kernel.config").read_text()
check("the shipped governor is built =y",
      f"CONFIG_CPU_FREQ_GOV_{named.upper()}=y" in kconfig
      or f"CONFIG_CPU_FREQ_DEFAULT_GOV_{named.upper()}=y" in kconfig, True)

# PowerStation's "balanced" profile (packages/powerstation patch 0002) is the boot governor by
# another name: OGUI saves the default performance profile from what it reads at startup, so if
# the two drifted, the boot state would match no profile and the first one applied would change it.
import re
patch = next(pathlib.Path(root, "packages/powerstation/patches").glob("0002-*.patch")).read_text()
balanced = re.search(r'name: "balanced",\n\+\s*cpu_governor: "([a-z_]+)"', patch)
check("the boot governor is PowerStation's balanced profile",
      balanced and balanced.group(1), named)

# --- two-speed fans (gpio-fan: off or full; the SM6115 MANGMI boards) ------------------------
moderate = pd.parse_fan_curve("96:255,90:204,84:153,78:102,72:77,0:51")
check("2-speed: off at 60 C", pd.binary_fan_on(moderate, 60, False, 77, 6), False)
check("2-speed: off just below the knee", pd.binary_fan_on(moderate, 71, False, 77, 6), False)
check("2-speed: on at the knee (72 C, curve 77)", pd.binary_fan_on(moderate, 72, False, 77, 6), True)
check("2-speed: stays on inside the hysteresis", pd.binary_fan_on(moderate, 67, True, 77, 6), True)
check("2-speed: off below knee - hysteresis", pd.binary_fan_on(moderate, 65, True, 77, 6), False)
check("2-speed: no curve keeps the state", pd.binary_fan_on([], 90, True, 77, 6), True)
# By fixed temperatures (RETROFORGE_FAN_ON_ABOVE / _OFF_BELOW), as the Air X's stock Android: 60 / 50
check("2-speed fixed: off at 60 C (not above 60)", pd.binary_fan_on_between(60, False, 60, 50), False)
check("2-speed fixed: on at 61 C", pd.binary_fan_on_between(61, False, 60, 50), True)
check("2-speed fixed: stays on at 55 C", pd.binary_fan_on_between(55, True, 60, 50), True)
check("2-speed fixed: stays on at 50 C (not below 50)", pd.binary_fan_on_between(50, True, 60, 50), True)
check("2-speed fixed: off at 49 C", pd.binary_fan_on_between(49, True, 60, 50), False)
check("2-speed fixed: stays off at 55 C", pd.binary_fan_on_between(55, False, 60, 50), False)

def fake_fan(name, cdev_type, max_state):
    base = tmp / f"sys-{name}-{cdev_type}-{max_state}"
    hw = base / "hwmon" / "hwmon20"; hw.mkdir(parents=True, exist_ok=True)
    (hw / "name").write_text(name + "\n"); (hw / "pwm1").write_text("0\n")
    cd = base / "thermal" / "cooling_device3"; cd.mkdir(parents=True, exist_ok=True)
    (cd / "type").write_text(cdev_type + "\n"); (cd / "max_state").write_text(f"{max_state}\n")
    return hw, base / "thermal"
hw, th = fake_fan("gpio_fan", "gpio-fan", 1)
check("2-speed detect: gpio-fan with max_state 1", pd.is_two_speed_fan(hw, th), True)
hw, th = fake_fan("gpio_fan", "gpio-fan", 3)
check("2-speed detect: gpio-fan with 4 speeds is a PWM fan", pd.is_two_speed_fan(hw, th), False)
hw, th = fake_fan("pwmfan", "pwm-fan", 1)
check("2-speed detect: pwm-fan never", pd.is_two_speed_fan(hw, th), False)
check("2-speed detect: no fan", pd.is_two_speed_fan(None, th), False)

# --- RGB LEDs (powerd [led]) ------------------------------------------------------------------
check("led: channels follow multi_index", pd.led_intensity("red green blue", (0, 96, 255)), "0 96 255")
check("led: other channel order", pd.led_intensity("blue red green", (1, 2, 3)), "3 1 2")
check("led: unknown channel gets 0", pd.led_intensity("red white", (9, 9, 9)), "9 0")
leds = tmp / "leds"
for name, multi in (("rgb:l1", True), ("rgb:l2", True), ("mmc0::", False), ("left_red_1", False),
                    ("input12:rgb:indicator", True)):  # InputPlumber's DualSense Edge's lightbar
    d = leds / name; d.mkdir(parents=True, exist_ok=True)
    (d / "brightness").write_text("0\n"); (d / "max_brightness").write_text("255\n")
    if multi:
        (d / "multi_index").write_text("red green blue\n"); (d / "multi_intensity").write_text("255 255 255\n")
found = pd.discover_leds(leds, hw=tmp / "no-hw-map")
check("led: only multicolor LEDs are found, not an input device's (the DualSense pad's lightbar)", [p.name for p in found], ["rgb:l1", "rgb:l2"])
pd.apply_leds(found, (0, 96, 255), 64)
check("led: colour written", (leds / "rgb:l1" / "multi_intensity").read_text().strip(), "0 96 255")
check("led: brightness written", (leds / "rgb:l2" / "brightness").read_text().strip(), "64")
check("led: plain LED untouched", (leds / "mmc0::" / "brightness").read_text().strip(), "0")
lp = configparser.ConfigParser(); lp.read(pathlib.Path(root) / "rootfs/overlay/usr/share/retroforge/power.conf")
check("led: factory config parses", pd.parse_led_config(lp), {"enabled": True, "color": (0, 96, 255), "brightness": 64})
bad = configparser.ConfigParser(); bad.read_string("[led]\ncolor=1,2\n")
raises("led: a two-channel colour is rejected", lambda: pd.parse_led_config(bad))
empty = configparser.ConfigParser()
check("led: no [led] section means the defaults", pd.parse_led_config(empty)["enabled"], True)

# --- the hardware map as the source of the fan and LEDs (docs/hardware-map.md) ----------------
hw = tmp / "hw"
(hw / "leds" / "ring").mkdir(parents=True, exist_ok=True)
(hw / "leds" / "power").mkdir(parents=True, exist_ok=True)
plain = leds / "power-led"; plain.mkdir(parents=True, exist_ok=True)
(plain / "brightness").write_text("0\n"); (plain / "max_brightness").write_text("1\n")
os.symlink(leds / "rgb:l2", hw / "leds" / "ring" / "01")
os.symlink(leds / "rgb:l1", hw / "leds" / "ring" / "02")
os.symlink(plain, hw / "leds" / "power" / "01")
mapped = pd.discover_leds(leds, hw=hw)
check("hw: LEDs come from the map's groups, in group order", [p.name for p in mapped], ["power-led", "rgb:l2", "rgb:l1"])
pd.apply_leds(mapped, (0, 96, 255), 255)
check("hw: a single-colour LED is lit at its own max", (plain / "brightness").read_text().strip(), "1")
pd.apply_leds(mapped, (0, 0, 0), 255)
check("hw: black turns a single-colour LED off", (plain / "brightness").read_text().strip(), "0")
pd.apply_leds(mapped, (10, 20, 30), 128)
check("hw: brightness scales onto a 0-1 LED", (plain / "brightness").read_text().strip(), "1")
# The Pocket Max / Air Y Pro rings: aw20036 channels named <color>:indicator-N, no multicolor device
check("led: channel names", [pd.led_channel(n) for n in ("red:indicator-0", "green:indicator-15", "blue:x", "white:status", "power-led", "left_red_1")],
      [0, 1, 2, None, None, None])
ring = tmp / "hw-ring"; (ring / "leds" / "ring-left").mkdir(parents=True, exist_ok=True)
for i, name in enumerate(("blue:indicator-0", "green:indicator-0", "red:indicator-0")):
    d = leds / name; d.mkdir(parents=True, exist_ok=True)
    (d / "brightness").write_text("0\n"); (d / "max_brightness").write_text("255\n")
    os.symlink(d, ring / "leds" / "ring-left" / f"{i + 1:02d}")
channels = pd.discover_leds(leds, hw=ring)
pd.apply_leds(channels, (255, 96, 0), 200)
check("hw: each channel LED takes its own component of the colour",
      [(leds / n / "brightness").read_text().strip() for n in ("red:indicator-0", "green:indicator-0", "blue:indicator-0")],
      ["200", "75", "0"])
pd.apply_leds(channels, (0, 0, 0), 200)
check("hw: black turns every channel off",
      {(leds / n / "brightness").read_text().strip() for n in ("red:indicator-0", "green:indicator-0", "blue:indicator-0")}, {"0"})
# The RG 55G1 status light: three separate on/off gpio-leds, red, green and amber
status = tmp / "hw-status"; (status / "leds" / "power").mkdir(parents=True, exist_ok=True)
for i, name in enumerate(("amber:indicator", "green:indicator", "red:indicator")):
    d = leds / name; d.mkdir(parents=True, exist_ok=True)
    (d / "brightness").write_text("0\n"); (d / "max_brightness").write_text("1\n")
    os.symlink(d, status / "leds" / "power" / f"{i + 1:02d}")
lamps = pd.discover_leds(leds, hw=status)
def lamp_states():
    return [(leds / n / "brightness").read_text().strip() for n in ("red:indicator", "green:indicator", "amber:indicator")]
pd.apply_leds(lamps, (0, 96, 255), 64)
check("onoff: the default blue lights the nearest lamp, green, even dim", lamp_states(), ["0", "1", "0"])
pd.apply_leds(lamps, (255, 191, 0), 255)
check("onoff: amber lights amber only", lamp_states(), ["0", "0", "1"])
pd.apply_leds(lamps, (200, 10, 0), 255)
check("onoff: red lights red only", lamp_states(), ["1", "0", "0"])
pd.apply_leds(lamps, (200, 10, 0), 0)
check("onoff: brightness 0 turns every lamp off", lamp_states(), ["0", "0", "0"])
pd.apply_leds(lamps, (0, 0, 0), 255)
check("onoff: black turns every lamp off", lamp_states(), ["0", "0", "0"])
# The AYN Odin: four blue on/off gpio-leds, strip and stick lamps in two rings, light together
odin = tmp / "hw-odin"
for ring_name, nums in (("ring-left", (1, 3)), ("ring-right", (2, 4))):
    (odin / "leds" / ring_name).mkdir(parents=True, exist_ok=True)
    for i, n in enumerate(nums):
        d = leds / f"blue:backlight-{n}"; d.mkdir(parents=True, exist_ok=True)
        (d / "brightness").write_text("0\n"); (d / "max_brightness").write_text("1\n")
        os.symlink(d, odin / "leds" / ring_name / f"{i + 1:02d}")
odin_lamps = pd.discover_leds(leds, hw=odin)
def odin_states():
    return [(leds / f"blue:backlight-{n}" / "brightness").read_text().strip() for n in (1, 2, 3, 4)]
pd.apply_leds(odin_lamps, (200, 10, 0), 255)
check("onoff: lamps of one colour light together, whatever the colour", odin_states(), ["1", "1", "1", "1"])
pd.apply_leds(odin_lamps, (0, 0, 0), 255)
check("onoff: black turns the same-colour lamps off", odin_states(), ["0", "0", "0", "0"])
empty = tmp / "hw-empty"; (empty / "leds").mkdir(parents=True, exist_ok=True)
check("hw: a map with no LED groups falls back to the RGB scan",
      [p.name for p in pd.discover_leds(leds, hw=empty)], ["rgb:l1", "rgb:l2"])
hwmon = tmp / "hwmon"; fan = hwmon / "hwmon7"; fan.mkdir(parents=True, exist_ok=True)
(fan / "name").write_text("gpio_fan\n"); (fan / "pwm1").write_text("0\n")
other = hwmon / "hwmon1"; other.mkdir(parents=True, exist_ok=True); (other / "name").write_text("cpu_thermal\n")
os.symlink(fan, hw / "fan")
check("hw: the fan is the map's fan link", pd.discover_fan(hw=hw, hwmon_root=hwmon), fan.resolve())
check("hw: no map -> the first hwmon with pwm1", pd.discover_fan(hw=empty, hwmon_root=hwmon), fan)
cfg = {"enabled": False, "color": (255, 0, 64), "brightness": 200}
rt = configparser.ConfigParser(); rt.read_string(pd.render_led_dropin(cfg))
check("led drop-in: round-trips through the parser", pd.parse_led_config(rt), cfg)

# --- PWM fan: off below a temperature; per-board fan values ----------------------------------
check("off_below 0 never stops the fan", pd.fan_stopped(0, 30, False), False)
check("below off_below the fan stops", pd.fan_stopped(60, 55, False), True)
check("a stopped fan stays stopped until off_below + 3", pd.fan_stopped(60, 62, True), True)
check("... and restarts at off_below + 3", pd.fan_stopped(60, 63, True), False)
check("no temperature never stops the fan", pd.fan_stopped(60, 0, False), False)
check("board fan keys: digits only, mapped to [fan] keys",
      pd.board_fan_config({"RETROFORGE_FAN_MIN_PWM": "80", "RETROFORGE_FAN_OFF_BELOW": "", "RETROFORGE_X": "1"}),
      {"min_pwm": "80"})
check("board fan keys: the two-speed on/off temperatures",
      pd.board_fan_config({"RETROFORGE_FAN_ON_ABOVE": "60", "RETROFORGE_FAN_OFF_BELOW": "50"}),
      {"on_above": "60", "off_below": "50"})

# --- Suspend pins the frequencies, Park does not ---------------------------------------------
# A kernel suspend calls Park: the fan is parked, the frequencies stay as they are, and the LEDs the
# kernel turns off itself are left to it. The pin made the wake slow, as it ran on one slow core.
def fake_freq_policy(name):
    policy = tmp / "sleep" / name
    policy.mkdir(parents=True, exist_ok=True)
    (policy / "scaling_available_frequencies").write_text("300000 1000000 2016000\n")
    (policy / "scaling_min_freq").write_text("300000\n")
    (policy / "scaling_max_freq").write_text("2016000\n")
    return policy

def fake_led(name, driver, group_of=None):
    """An LED class dir whose device is bound to `driver`; group_of names the controller driver
    behind a leds-group-multicolor LED (its device link)."""
    base = tmp / "sleepleds" / name
    dev = base / "dev"
    drv = tmp / "sleepleds" / "drivers" / (driver if not group_of else "leds_group_multicolor")
    drv.mkdir(parents=True, exist_ok=True)
    led = base / "led"
    led.mkdir(parents=True, exist_ok=True)
    dev.mkdir(parents=True, exist_ok=True)
    os.symlink(drv, dev / "driver")
    os.symlink(dev, led / "device")
    if group_of:
        sup = base / "sup"; sup.mkdir()
        ctl = tmp / "sleepleds" / "drivers" / group_of; ctl.mkdir(parents=True, exist_ok=True)
        os.symlink(ctl, sup / "driver")
        (dev / "supplier:i2c:1-003a").mkdir()
        os.symlink(sup, dev / "supplier:i2c:1-003a" / "supplier")
    (led / "brightness").write_text("64\n"); (led / "max_brightness").write_text("255\n")
    (led / "multi_index").write_text("red green blue\n"); (led / "multi_intensity").write_text("0 96 255\n")
    return led

ring = fake_led("ring", None, group_of="aw200xx")      # Air X stick ring: group over aw20036 channels
lpg = fake_led("power", "qcom-spmi-lpg")               # AYN/AYANEO power LED: the PMIC keeps driving it
pad = fake_led("padring", "singleadc-joypad")          # RG 55G1 ring: no suspend handling in the driver
loose = fake_led("loose", None, group_of="aw200xx"); os.remove(loose / "device" / "supplier:i2c:1-003a" / "supplier")
check("led: a group over aw200xx is the kernel's to put out", pd.kernel_suspends_led(ring), True)
check("led: the PMIC's LPG LED is not", pd.kernel_suspends_led(lpg), False)
check("led: a gamepad MCU's LED is not", pd.kernel_suspends_led(pad), False)
check("led: a group whose controller cannot be told is not", pd.kernel_suspends_led(loose), False)

def sleeper():
    obj = fresh()
    obj.cpu_policies = [fake_freq_policy("policy0"), fake_freq_policy("policy4")]
    obj.gpu = None
    obj.suspended = False
    obj.suspend_fan_active = False
    obj.suspend_save = {}
    obj.smoothed_temp = 0.0
    obj.leds = [ring, lpg, pad]
    obj.led_config = {"enabled": True, "color": (0, 96, 255), "brightness": 64}
    for led in obj.leds:
        (led / "brightness").write_text("64\n")
    obj.fan_tick = lambda: True
    return obj

def limits(obj):
    return [(pd.read_text(p / "scaling_min_freq"), pd.read_text(p / "scaling_max_freq"))
            for p in obj.cpu_policies]

def levels(obj):
    return [pd.read_text(led / "brightness") for led in obj.leds]

park = sleeper()
pd.RetroForgePower.suspend(park, pin=False)
check("Park marks the daemon suspended", park.suspended, True)
check("Park puts out only the LEDs the kernel leaves lit", levels(park), ["64", "0", "0"])
check("Park leaves the CPU limits alone", limits(park), [("300000", "2016000")] * 2)
pd.RetroForgePower.suspend(park)
check("Suspend after Park pins every policy to its lowest frequency", limits(park), [("300000", "300000")] * 2)
check("... and puts every LED out", levels(park), ["0", "0", "0"])
pd.RetroForgePower.resume(park)
check("Resume puts the limits back", limits(park), [("300000", "2016000")] * 2)
check("... and lights every LED", (park.suspended, levels(park)), (False, ["64", "64", "64"]))
park2 = sleeper()
pd.RetroForgePower.suspend(park2, pin=False)
pd.RetroForgePower.resume(park2)
check("Resume after Park alone changes no limit", limits(park2), [("300000", "2016000")] * 2)
check("Park is a D-Bus method", '<method name="Park"/>' in pd.XML, True)

# --- the backlight goes off when logind announces a suspend -----------------------------------
# logind waits for the delay locks before it starts the suspend engine (Air X: about 0.4 s), so
# powerd darkens the screen at the announcement and lights it again if the suspend never starts.
class Announce:
    def __init__(self, starting): self.starting = starting
    def unpack(self): return (self.starting,)
bls = tmp / "backlights"
for name in ("panel0", "panel1"):
    (bls / name).mkdir(parents=True, exist_ok=True)
    (bls / name / "bl_power").write_text("0\n"); (bls / name / "brightness").write_text("120\n")
pd.BACKLIGHTS = bls
sleepy = fresh()
pd.RetroForgePower.on_prepare_for_sleep(sleepy, None, None, None, None, None, Announce(True))
check("PrepareForSleep(true) switches every backlight off",
      [(bls / n / "bl_power").read_text().strip() for n in ("panel0", "panel1")], ["4", "4"])
check("... and leaves the brightness level alone", (bls / "panel0" / "brightness").read_text().strip(), "120")
pd.RetroForgePower.on_prepare_for_sleep(sleepy, None, None, None, None, None, Announce(False))
check("PrepareForSleep(false) switches them back on",
      [(bls / n / "bl_power").read_text().strip() for n in ("panel0", "panel1")], ["0", "0"])

# Wi-Fi power save goes off while a streaming program runs, and back on after it.
proc, net = tmp / "proc", tmp / "net"
(net / "wlan0" / "phy80211").mkdir(parents=True); (net / "eth0").mkdir()
def process(pid, comm):
    (proc / pid).mkdir(parents=True, exist_ok=True); (proc / pid / "comm").write_text(comm + "\n")
def end(pid):
    (proc / pid / "comm").unlink(); (proc / pid).rmdir()
pd.PROC, pd.NET, pd.WIFI_MARKER = proc, net, tmp / "run" / "wifi-power-save-off"
radio, sets = {"wlan0": "on"}, []
def powerd():
    obj = fresh()
    obj.suspended, obj.proc_looks, obj.stream_pids = False, {}, set()
    obj.streaming = pd.WIFI_MARKER.exists()
    def iw(name, verb, _what, value=None):
        if verb == "set":
            radio[name] = value; sets.append(value)
        return f"Power save: {radio[name]}\n"
    obj.iw = iw
    return obj
process("1", "systemd"); process("40", "retroarch"); (proc / "self").mkdir()
w = powerd(); w.stream_tick()
check("no stream: Wi-Fi power save is not touched", (radio["wlan0"], sets), ("on", []))
process("50", "env"); w.stream_tick(); process("50", "moonlight"); w.stream_tick(); w.stream_tick()
check("a program that execs into Moonlight turns it off, once", (radio["wlan0"], sets), ("off", ["off"]))
w = powerd(); w.stream_tick()
check("a powerd restarted mid-stream leaves it off", (radio["wlan0"], sets), ("off", ["off"]))
process("51", "streaming_clien"); w.stream_tick(); end("50"); w.stream_tick()
check("it stays off while another stream runs", radio["wlan0"], "off")
end("51"); w.stream_tick(); w.stream_tick()
check("the last stream's end turns it back on, once",
      (radio["wlan0"], sets, pd.WIFI_MARKER.exists()), ("on", ["off", "on"], False))
process("52", "chiaki"); w.stream_tick(); end("52"); w = powerd(); w.stream_tick()
check("a stream that ended while powerd was down is cleaned up", radio["wlan0"], "on")
radio["wlan0"], sets[:] = "off", []
process("53", "chromium"); w.stream_tick(); end("53"); w.stream_tick()
check("a board that keeps power save off is left alone", (radio["wlan0"], sets), ("off", []))
check("the names fit /proc's 15 characters", max(map(len, pd.STREAM_COMMS)) <= 15, True)

for status, name in results:
    print(f"{status} {name}")
sys.exit(1 if any(s.startswith("FAIL") for s, _ in results) else 0)
PYEOF
py_rc=$?

if [[ $py_rc -eq 0 ]]; then
  echo "test-fan-curve: all checks passed"
else
  echo "test-fan-curve: FAILURES above" >&2
fi
exit "$py_rc"
