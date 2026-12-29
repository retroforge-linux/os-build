#!/usr/bin/env python3
"""Draws the button icons, plugin/buttons/*.svg: one plain white set for every gamepad (button_icons.gd).

    python3 apps/ogui-retroforge-plugin/make-buttons.py [out-dir]    # default: plugin/buttons

Every icon is 64 x 64 with its shape 48 across, as OpenGamepadUI's own, so none looks larger than another.
Letters are strokes, not text: Godot's SVG reader draws no text. Edit here and run it; tests/test-plugin.sh
checks the files are what this draws.

The dev_ icons are the menu buttons as printed on the handhelds, read off product photos: one icon for every
board with that key.
"""
import os
import sys

INK = "#16181d"
DISC = '<circle cx="32" cy="32" r="24" fill="#fff"/>'
BUMPER = '<path fill="#fff" d="M22 17H49a7 7 0 0 1 7 7V40a7 7 0 0 1-7 7H15a7 7 0 0 1-7-7V31A14 14 0 0 1 22 17z"/>'
TRIGGER = '<path fill="#fff" d="M30 8H45a7 7 0 0 1 7 7V49a7 7 0 0 1-7 7H19a7 7 0 0 1-7-7V26A18 18 0 0 1 30 8z"/>'
PADDLE = '<rect x="8" y="17" width="48" height="30" rx="15" fill="#fff"/>'
KEY = '<rect x="8" y="16" width="48" height="32" rx="7" fill="#fff"/>'
PILL = '<rect x="8" y="17" width="48" height="30" rx="15" fill="#fff"/>'
RING = f'<circle cx="32" cy="32" r="20" fill="none" stroke="{INK}" stroke-width="2.500"/>'
CROSS = ("M27 8H37a3 3 0 0 1 3 3V24H53a3 3 0 0 1 3 3V37a3 3 0 0 1-3 3H40V53a3 3 0 0 1-3 3H27a3 3 0 0 1-3-3V40"
         "H11a3 3 0 0 1-3-3V27a3 3 0 0 1 3-3H24V11a3 3 0 0 1 3-3z")
ARM = "M27 8H37a3 3 0 0 1 3 3V24L32 32L24 24V11a3 3 0 0 1 3-3z"
TURN = {"up": 0, "right": 90, "down": 180, "left": 270}

# In a box 10 wide and 17 high
SMALL = {
    "L": "M1 0V17H9.500", "R": "M0.500 17V0H5a4.700 4.700 0 0 1 0 9.400H0.500M5 9.400L9.500 17",
    "1": "M2 3.500L6 0V17", "2": "M0.500 4.500a4.500 4.500 0 0 1 9 0c0 4.500-9 7.500-9 12.500H9.500",
    "3": "M0.500 0H9L4.500 6.500a5.200 5.200 0 1 1-4.500 7.800", "4": "M7 17V0L0 12H10",
    "5": "M8.500 0H1.800L1 7.200a5.200 5.200 0 1 1-1 7.300",
    "A": "M0 17L5 0L10 17M2 11.500H8", "Y": "M0 0L5 8.500L10 0M5 8.500V17", "T": "M0 0H10M5 0V17",
    "E": "M9.500 0H1V17H9.500M1 8.300H8", "B": "M1 0V17H5a4.500 4.500 0 0 0 0-9H1M5 8a4 4 0 0 0 0-8H1",
    "S": "M9.300 2.700C8.300 1 7 0 5 0C2.500 0 0.700 1.500 0.700 4C0.700 9.500 9.500 7 9.500 12.700C9.500 15.500 7.500 17 5 17C2.700 17 1.200 16 0.300 14.200",
    "C": "M9.500 3C8.500 1 7 0 5 0C2 0 0.500 3.500 0.500 8.500S2 17 5 17C7 17 8.500 16 9.500 14",
    "O": "M5 0C2 0 0.500 3.500 0.500 8.500S2 17 5 17S9.500 13.500 9.500 8.500S8 0 5 0z",
    "U": "M0.500 0V12a4.500 5 0 0 0 9 0V0",
}


def stroke(d, width=5):
    return f'<path fill="none" stroke="{INK}" stroke-width="{width}" stroke-linecap="round" stroke-linejoin="round" d="{d}"/>'


def ink(d):
    return f'<path fill="{INK}" stroke="{INK}" stroke-width="2" stroke-linejoin="round" d="{d}"/>'


def dot(x, y, r=3.5):
    return f'<circle cx="{x}" cy="{y}" r="{r}" fill="{INK}"/>'


def word(text, cy=32.0, scale=1.0, gap=7):
    """The letters of SMALL side by side, centred on (32, cy)."""
    width = (len(text) * 10 + (len(text) - 1) * gap) * scale
    out = ""
    for i, c in enumerate(text):
        x, y = 32 - width / 2 + i * (10 + gap) * scale, cy - 8.5 * scale
        out += f'<g transform="translate({x:g} {y:g}) scale({scale:g})">{stroke(SMALL[c], 4.5)}</g>'
    return out


def mirror(shape):
    return f'<g transform="translate(64 0) scale(-1 1)">{shape}</g>'


def turned(shape, way):
    return f'<g transform="rotate({TURN[way]} 32 32)">{shape}</g>'


def fill(d, color=INK):
    return f'<path fill="{color}" d="{d}"/>'


def line(d, width, color=INK):
    """A stroke with square corners and ends."""
    return f'<path fill="none" stroke="{color}" stroke-width="{width}" d="{d}"/>'


def caption(text, y, key_y, scale, gap, key_width):
    """A blank pill key and its name beside it, both white, as printed on the case."""
    key = f'<rect x="{32 - key_width / 2:g}" y="{key_y}" width="{key_width}" height="16" rx="8" fill="#fff"/>'
    return key + word(text, y, scale, gap).replace(INK, "#fff")


def aya():
    """AYANEO's mark: a wide M of parallel bands. Drawn in the units of their own artwork."""
    left = (line("M62 216H118L209 307", 11, "#fff") + line("M88 238L176 326", 11, "#fff")
            + fill("M90 268V298L100 308H124z", "#fff"))
    return (DISC + '<g transform="translate(32 32) scale(0.115) translate(-224 -266)">'
            + fill("M72 205H152L224 277L296 205H376V308L357 327H91L72 308z")
            + left + f'<g transform="translate(448 0) scale(-1 1)">{left}</g></g>')


def device_icons():
    """The menu buttons as they are on the handhelds: the key's shape and what is engraved on it."""
    star = "M37.500 21.500L40.300 28.200L47 31L40.300 33.800L37.500 40.500L34.700 33.800L28 31L34.700 28.200z"
    windows = "M20.500 33V21.500H37M27 28H44V41.500H27z"
    return {
        # Home / Back: engraved solid on Retroid, a square loop on AYN and the Retroid Mini, one key on Anbernic
        "dev_back": DISC + line("M27 26H36a7.750 7.750 0 0 1 0 15.500H25.500a5 5 0 0 1-5-3.500", 4.5) + fill("M29.500 18V34L18 26z"),
        "dev_back_square": DISC + line("M27 25H43V42H22.500V35.500", 4) + fill("M29.500 17.500V32.500L18.500 25z"),
        "dev_home_back": DISC + line("M43.500 18.500L22 45.500", 3)
        + fill("M24 15.500L15 23.500H18.500V30.500H22.300V26.500H25.700V30.500H29.500V23.500H33z")
        + line("M37 37H42.500a3.700 3.700 0 0 1 0 7.400H35", 3) + fill("M39 32.500V41.500L32 37z"),
        # Select / Start: solid on Retroid and MANGMI, outlined on AYN
        "dev_square": DISC + fill("M23.500 23.500H40.500V40.500H23.500z"),
        "dev_square_line": DISC + line("M23.500 23.500H40.500V40.500H23.500z", 3.5),
        "dev_start_line": DISC + stroke("M26 21.500L43 32L26 42.500z", 3.5),
        "dev_screen": DISC + fill("M20.500 25H43.500V39H20.500z"),
        "dev_windows": DISC + line(windows, 3.2),
        "dev_menu_lines": DISC + line("M21.500 24H42.500M21.500 32H42.500M21.500 40H42.500", 3.5),
        # SE and ST: round keys (RG DDS), square ones (Pocket ACE, MICRO 2), printed over a blank pill (Air Y, DMG)
        "dev_se": DISC + word("SE", 32, 0.9, 6),
        "dev_st": DISC + word("ST", 32, 0.9, 6),
        "dev_se_key": KEY + word("SE", 32, 1, 7),
        "dev_st_key": KEY + word("ST", 32, 1, 7),
        "dev_se_caption": caption("SE", 21, 37, 1, 8, 48),
        "dev_st_caption": caption("ST", 21, 37, 1, 8, 48),
        # Their names under a blank pill (RG 47G1, Odin)
        "dev_select": caption("SELECT", 43, 16, 0.57, 4, 40),
        "dev_start": caption("START", 43, 16, 0.68, 4, 40),
        # Makers' marks
        "dev_m": DISC + fill("M17.500 21L32 30L46.500 21V43H42V28.500L32 35.500L22 28.500V43H17.500z"),
        "dev_k": DISC + fill("M16.500 18.500H27V45.500H18.500V21.500zM29.800 18.500H45L29.800 33.500zM32 37.700L37.800 30.500L47.500 45.500H39.800z"),
        "dev_r": DISC + '<path fill="%s" fill-rule="evenodd" d="M21 19H34.500a9.200 9.200 0 0 1 6 16.300L46 45H37L32.500 37.400V45H21zM32 25.500V31H34a2.750 2.750 0 0 0 0-5.500z"/>' % INK,
        "dev_ai": DISC + stroke("M19.500 42.500L26.500 22.500L36.500 42.500")
        + f'<path fill="{INK}" stroke="#fff" stroke-width="3" paint-order="stroke" d="{star}"/>' + fill(star),
        "dev_aya": aya(),
        "dev_equals": DISC + fill("M22 25.500L42 20.500V27L22 32zM22 37.500L42 32.500V39L22 44z"),
        "dev_quad": DISC + fill("M21 21H29.500V29.500H21zM34.500 21H43V29.500H34.500zM21 34.500H29.500V43H21z")
        + f'<rect x="34.500" y="34.500" width="8.500" height="8.500" rx="3.500" fill="{INK}"/>',
        "dev_turbo": '<rect x="8" y="18" width="48" height="28" rx="4" fill="#fff"/>'
        + f'<g transform="translate(32 32) skewX(-12) translate(-32 -32)">{word("TURBO", 32, 0.6, 4)}</g>',
        # The dual-screen boards' pill keys and the Pocket FIT's
        "dev_list": PILL + dot(22, 27, 3.2) + dot(22, 37, 3.2) + stroke("M31.500 27H42M31.500 37H42", 6),
        "dev_dual_screen": PILL + fill("M25 21.500H39V30H25zM25 34H39V42.500H25z"),
        "dev_screens": PILL + line("M29.500 38.500H20V22.500H39.500V28", 3.2) + line("M34.500 32.500H44.500V41H34.500z", 3.2),
        "dev_screen_arrow": DISC + line("M42 29V21H21V43H30", 3.5) + line("M32.500 32.500L41 41", 3.5) + fill("M44 34V44H34L37.500 40.500L40.500 37.500z"),
    }


def icons():
    out = {
        "a": DISC + stroke("M23.500 42.500L32 21L40.500 42.500M27 35.500H37"),
        "b": DISC + stroke("M26 21.500V42.500H33.500a5.700 5.700 0 0 0 0-11.400H26M33 31.100a4.800 4.800 0 0 0 0-9.600H26"),
        "x": DISC + stroke("M24.500 21.500L39.500 42.500M39.500 21.500L24.500 42.500"),
        "y": DISC + stroke("M24 21.500L32 32.500L40 21.500M32 32.500V42.500"),
        "cross": DISC + stroke("M23 23L41 41M41 23L23 41"),
        "circle": DISC + f'<circle cx="32" cy="32" r="10.500" fill="none" stroke="{INK}" stroke-width="5"/>',
        "square": DISC + stroke("M22.500 22.500H41.500V41.500H22.500z"),
        "triangle": DISC + stroke("M32 19.500L43 38.500H21z"),
        "home": DISC + ink("M32 19.500L18.500 31.500H22.500V43H29.500V36H34.500V43H41.500V31.500H45.500z"),
        "start": DISC + ink("M26.500 22L42.500 32L26.500 42z"),
        "select": DISC + '<rect x="20.500" y="24" width="23" height="16" rx="3" fill="none" stroke="%s" stroke-width="4.500"/>' % INK,
        "share": DISC + stroke("M32 35V19.500M25.500 25.500L32 19L38.500 25.500M21.500 34V43H42.500V34", 4.5),
        "screenshot": DISC + ink("M20 25H26L28.500 21H35.500L38 25H44V42H20z") + '<circle cx="32" cy="33" r="5.500" fill="#fff"/>',
        "quickaccess": DISC + dot(21.5, 32) + dot(32, 32) + dot(42.5, 32),
        "quickaccess_2": DISC + dot(26.5, 32) + dot(37.5, 32),
        "keyboard": DISC + ink("M18.500 24H45.500V41H18.500z")
        + '<path fill="none" stroke="#fff" stroke-width="3" stroke-linecap="round" d="M23 29H23.100M29 29H29.100M35 29H35.100M41 29H41.100M27 36H37"/>',
        "gyro": DISC + stroke("M43.500 27A12.500 12.500 0 1 0 44.500 32M44.500 19.500V27.500H36.500", 4.5) + dot(32, 32, 4),
        "dpad": f'<path fill="#fff" d="{CROSS}"/>',
        "center_pad": '<rect x="8" y="15" width="48" height="34" rx="7" fill="#fff"/>' + dot(32, 32, 5),
    }
    for way in TURN:
        out["dpad_" + way] = f'<path fill="#fff" fill-opacity="0.350" d="{CROSS}"/>' + turned(f'<path fill="#fff" d="{ARM}"/>', way)
    for side, name in (("L", "left"), ("R", "right")):
        face = (lambda s: s) if side == "L" else mirror
        out[name + "_shoulder"] = face(BUMPER) + word(side + "1", 32.5, 0.95)
        out[name + "_trigger"] = face(TRIGGER) + word(side + "2", 34)
        out[name + "_paddle_1"] = PADDLE + word(side + "4", 32, 0.9)
        out[name + "_paddle_2"] = PADDLE + word(side + "5", 32, 0.9)
        out[name + "_pad"] = '<rect x="9" y="9" width="46" height="46" rx="9" fill="#fff"/>' + word(side)
        out[name + "_stick"] = DISC + RING + word(side)
        out[name + "_stick_click"] = DISC + RING + word(side + "3", 32, 0.85)
        for way in TURN:
            # The disc makes room for the arrow, so the two together are 48 long
            dx, dy = {"up": (0, 8), "right": (-8, 0), "down": (0, -8), "left": (8, 0)}[way]
            out[f"{name}_stick_{way}"] = (f'<g transform="translate({dx} {dy})"><circle cx="32" cy="32" r="16" fill="#fff"/>'
                                          + word(side, 32, 0.9) + "</g>"
                                          + turned('<path fill="#fff" d="M32 8L40 19H24z"/>', way))
    out.update(device_icons())
    return out


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "plugin", "buttons")
    os.makedirs(out, exist_ok=True)
    for name, body in icons().items():
        with open(os.path.join(out, name + ".svg"), "w") as f:
            f.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">{body}</svg>\n')


if __name__ == "__main__":
    main()
