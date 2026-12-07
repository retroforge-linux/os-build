#!/usr/bin/env bash
# The tv-commander tile's art. OGUI lists tv-commander from its own
# /usr/share/applications/tv-commander.desktop (packages/tv-commander/PKGBUILD) as an app (OGUI's
# "desktop" library), and no store or scraper has art for it, so the image ships its own, drawn here
# from shapes and text only: tv-commander's screen, two panes, in its own colours (sampled from a
# screenshot on the RG55G1, 2026-12-07), and an icon reduced from it. One PNG per OGUI layout, at
# OGUI's placeholder sizes, into rootfs/overlay/usr/share/retroforge/desktop-art/tv-commander/,
# where art_paths.gd desktop_art reads it.
#
#   image/desktop-art/tv-commander.sh
#
# Renders in Docker (alpine: rsvg-convert, Noto Sans, Noto Sans Mono), so the text is the same on
# every host.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/rootfs/overlay/usr/share/retroforge/desktop-art/tv-commander"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

python3 - "$WORK" <<'PY'
import sys

out = sys.argv[1]

BAR, BAR_TEXT = "#66554a", "#e9e5e3"          # path bar, status bar, pane divider
ROW, ROW_ALT = "#ffffff", "#e8e4e0"           # striped rows
CURSOR, CURSOR_IDLE = "#e89850", "#e8c9ad"    # cursor in the active pane, in the other one
GLYPH, TEXT = "#4b46a4", "#461b0a"            # folder / up icons, file names
GROUND_IN, GROUND_MID, GROUND_OUT = "#5c4b41", "#2e2520", "#17120f"
CREAM = "#f6f1ec"
SANS = 'font-family="Noto Sans"'
MONO = 'font-family="Noto Sans Mono"'

LEFT = ("/home/player", ["..", "bios", "emulators", "roms", "saves", "screenshots", "states"], 3)
RIGHT = ("/home/player/roms", ["..", "gb", "gba", "n64", "nds", "psx", "snes"], 2)

# tv-commander's two glyphs, outlined on a 24 grid.
FOLDER = "M2.5 19V5.5h6.5l2 2.5h9.5v3 M2.5 19l3.2-8H22l-3.2 8z"
UP = "M12 2.8 4.6 11h4.6v9.5h5.6V11h4.6z"


def glyph(path, x, y, size):
    return (f'<path d="{path}" transform="translate({x:.1f} {y:.1f}) scale({size / 24:.4f})" fill="none" '
            f'stroke="{GLYPH}" stroke-width="2.2" stroke-linejoin="round" stroke-linecap="round"/>')


def pane(x, y, w, h, size, listing, active):
    """One pane: path bar, striped rows (folders, then empty stripes), the cursor, status bar."""
    path, names, cursor = listing
    bar, row, foot = size * 2.0, size * 1.76, size * 1.5
    parts = [f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{bar:.1f}" fill="{BAR}"/>',
             f'<text x="{x + size * 0.3:.1f}" y="{y + bar * 0.68:.1f}" {MONO} font-size="{size}" fill="{BAR_TEXT}">{path}</text>']
    top, i = y + bar, 0
    while top + i * row < y + h - foot - 0.5:
        ry = top + i * row
        rh = min(row, y + h - foot - ry)
        fill = (CURSOR if active else CURSOR_IDLE) if i == cursor else (ROW if i % 2 == 0 else ROW_ALT)
        parts.append(f'<rect x="{x:.1f}" y="{ry:.1f}" width="{w:.1f}" height="{rh:.1f}" fill="{fill}"/>')
        if i < len(names):
            gs = size * 1.3
            parts.append(glyph(UP if names[i] == ".." else FOLDER, x + size * 0.2, ry + (row - gs) / 2, gs))
            parts.append(f'<text x="{x + size * 1.75:.1f}" y="{ry + row * 0.68:.1f}" {MONO} font-size="{size}" '
                         f'fill="{TEXT}">{names[i]}</text>')
        i += 1
    fy = y + h - foot
    parts.append(f'<rect x="{x:.1f}" y="{fy:.1f}" width="{w:.1f}" height="{foot:.1f}" fill="{BAR}"/>')
    parts.append(f'<text x="{x + size * 0.4:.1f}" y="{fy + foot * 0.74:.1f}" {MONO} font-size="{size * 0.9:.1f}" '
                 f'fill="{BAR_TEXT}">Size:</text>')
    parts.append(f'<text x="{x + w - size * 0.4:.1f}" y="{fy + foot * 0.74:.1f}" {MONO} font-size="{size * 0.9:.1f}" '
                 f'fill="{BAR_TEXT}" text-anchor="end">&lt;DIR&gt;</text>')
    return "\n".join(parts)


def window(x, y, w, h, size, clip, shadow=True, opacity=1.0):
    """tv-commander's screen: two panes split by a bar-coloured line, in a rounded frame."""
    split = max(2, size * 0.16)
    pw = (w - split) / 2
    fx = ' filter="url(#shadow)"' if shadow else ""
    return "\n".join([
        f'<clipPath id="{clip}"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{size * 0.7:.1f}"/></clipPath>',
        f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{size * 0.7:.1f}" fill="{BAR}"{fx} opacity="{opacity}"/>',
        f'<g clip-path="url(#{clip})" opacity="{opacity}">',
        pane(x, y, pw, h, size, LEFT, True),
        pane(x + pw + split, y, pw, h, size, RIGHT, False),
        "</g>"])


# The icon, on a 256 grid: the same screen, reduced to bars, stripes, the cursor and folders.
def icon_body():
    parts = ['<clipPath id="icon-clip"><rect width="256" height="256" rx="52"/></clipPath>',
             f'<rect width="256" height="256" rx="52" fill="{BAR}"/>',
             '<g clip-path="url(#icon-clip)">']
    top, row = 56, 33
    for i in range(5):
        for side, x0 in ((0, 0), (1, 131)):
            fill = CURSOR if (side, i) == (0, 1) else CURSOR_IDLE if (side, i) == (1, 3) else (ROW if i % 2 == 0 else ROW_ALT)
            parts.append(f'<rect x="{x0}" y="{top + i * row}" width="125" height="{row}" fill="{fill}"/>')
            parts.append(glyph(UP if i == 0 else FOLDER, x0 + 12, top + i * row + 5, 23))
            parts.append(f'<rect x="{x0 + 44}" y="{top + i * row + 13}" width="{[40, 56, 34, 48, 30][(i + side * 2) % 5]}" '
                         f'height="7" rx="3.5" fill="{TEXT}" fill-opacity="0.85"/>')
    parts.append(f'<rect x="16" y="24" width="72" height="9" rx="4.5" fill="{BAR_TEXT}"/>')
    parts.append(f'<rect x="147" y="24" width="56" height="9" rx="4.5" fill="{BAR_TEXT}"/>')
    parts.append("</g>")
    return "\n".join(parts)


ICON = icon_body()


def icon(cx, cy, size):
    return f'<g transform="translate({cx - size / 2:.1f} {cy - size / 2:.1f}) scale({size / 256:.4f})">{ICON}</g>'


def defs(cx, cy, r):
    return f"""<defs>
  <radialGradient id="bg" gradientUnits="userSpaceOnUse" cx="{cx}" cy="{cy}" r="{r}">
    <stop offset="0" stop-color="{GROUND_IN}"/><stop offset="0.5" stop-color="{GROUND_MID}"/><stop offset="1" stop-color="{GROUND_OUT}"/>
  </radialGradient>
  <filter id="shadow" x="-10%" y="-20%" width="120%" height="140%">
    <feDropShadow dx="0" dy="8" stdDeviation="14" flood-color="#000" flood-opacity="0.55"/>
  </filter>
</defs>"""


def label(x, y, size, spacing, anchor="start"):
    dx = spacing / 2 if anchor == "middle" else 0
    return (f'<text x="{x + dx}" y="{y}" {SANS} font-weight="600" font-size="{size}" letter-spacing="{spacing}" '
            f'fill="{CURSOR}" text-anchor="{anchor}">FILE MANAGER</text>')


def title(x, y, size, anchor="start"):
    return f'<text x="{x}" y="{y}" {SANS} font-weight="700" font-size="{size}" fill="{CREAM}" text-anchor="{anchor}">TV COMMANDER</text>'


def svg(name, w, h, body):
    with open(f"{out}/{name}.svg", "w") as f:
        f.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">\n{body}\n</svg>\n')


# GRID_PORTRAIT, 600 x 900: the card.
svg("portrait", 600, 900, "\n".join([
    defs(300, 340, 700),
    '<rect width="600" height="900" fill="url(#bg)"/>',
    window(40, 70, 520, 560, 17, "w-portrait"),
    label(300, 716, 28, 9, "middle"),
    title(300, 798, 60, "middle"),
]))

# GRID_LANDSCAPE, 920 x 430 (OGUI's 460 x 215, twice).
svg("landscape", 920, 430, "\n".join([
    defs(230, 215, 620),
    '<rect width="920" height="430" fill="url(#bg)"/>',
    window(36, 40, 400, 350, 13, "w-landscape"),
    label(480, 190, 24, 6),
    title(476, 258, 48),
]))

# BANNER, 1920 x 620: behind the logo, which OGUI centres on it, so the screen stays dim.
svg("hero", 1920, 620, "\n".join([
    defs(960, 310, 1100),
    '<rect width="1920" height="620" fill="url(#bg)"/>',
    window(80, 60, 1760, 620, 30, "w-hero", shadow=False, opacity=0.22),
    f'<rect width="1920" height="620" fill="url(#bg)" opacity="0.35"/>',
]))

# LOGO, 1660 x 320, transparent: the icon and the name, with a shadow to read on any banner.
svg("logo", 1660, 320, "\n".join([
    defs(0, 0, 1),
    '<g filter="url(#shadow)">',
    icon(300, 160, 240),
    label(468, 122, 46, 11),
    title(462, 258, 124),
    '</g>',
]))
PY

mkdir -p "$OUT"
docker run --rm -v "$WORK:/w" alpine:3.20 sh -euc '
  apk add --no-cache -q rsvg-convert font-noto >/dev/null
  fc-cache -f >/dev/null
  for f in portrait landscape hero logo; do rsvg-convert -o /w/$f.png /w/$f.svg; done'
for f in portrait landscape hero logo; do cp "$WORK/$f.png" "$OUT/$f.png"; done
ls -l "$OUT"
