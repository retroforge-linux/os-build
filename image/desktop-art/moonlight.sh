#!/usr/bin/env bash
# The Moonlight tile's art. OGUI lists moonlight-qt's com.moonlight_stream.Moonlight.desktop as an
# app (OGUI's "desktop" library), and no store or scraper has art for it, so the image ships its
# own, drawn here around Moonlight's icon (moonlight-qt's app/res/moonlight.svg, GPL-3.0-or-later,
# the same icon the package installs as /usr/share/icons/hicolor/scalable/apps/moonlight.svg). One
# PNG per OGUI layout, at OGUI's placeholder sizes, into
# rootfs/overlay/usr/share/retroforge/desktop-art/com.moonlight_stream.Moonlight/, where
# art_paths.gd desktop_art reads it.
#
#   image/desktop-art/moonlight.sh
#
# Renders in Docker (alpine: rsvg-convert, Noto Sans), so the text is the same on every host.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/rootfs/overlay/usr/share/retroforge/desktop-art/com.moonlight_stream.Moonlight"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

python3 - "$WORK" <<'PY'
import random
import sys

out = sys.argv[1]
GREY, PALE, WHITE = "#565c64", "#a9bdd6", "#f4f7fa"
FONT = "font-family=\"Noto Sans\""

# Moonlight's icon, as moonlight-qt draws it: a grey disc, a white one, a grey eight-point star.
ICON = f"""
<circle cx="128" cy="128" r="128" fill="{GREY}"/>
<circle cx="128" cy="128" r="96" fill="#ffffff"/>
<path fill-rule="evenodd" fill="{GREY}" d="M 137.66 132 L 224 132 L 224 124 L 137.66 124 L 198.71 62.95 L 193.05 57.29
  L 132 118.34 L 132 32 L 124 32 L 124 118.34 L 62.95 57.29 L 57.29 62.95 L 118.34 124 L 32 124 L 32 132 L 118.34 132
  L 57.29 193.05 L 62.95 198.71 L 124 137.66 L 124 224 L 132 224 L 132 137.66 L 193.05 198.71 L 198.71 193.05
  L 137.66 132 Z"/>"""


def icon(cx, cy, size, glow=True):
    """The icon, size px wide, centred on (cx, cy), in a soft glow of moonlight."""
    halo = f'<circle cx="{cx}" cy="{cy}" r="{size * 0.95:.1f}" fill="url(#glow)"/>' if glow else ""
    return f'{halo}<g transform="translate({cx - size / 2:.1f} {cy - size / 2:.1f}) scale({size / 256:.4f})">{ICON}</g>'


def defs(cx, cy, r):
    return f"""<defs>
  <radialGradient id="bg" gradientUnits="userSpaceOnUse" cx="{cx}" cy="{cy}" r="{r}">
    <stop offset="0" stop-color="#34465e"/><stop offset="0.45" stop-color="#151d29"/><stop offset="1" stop-color="#07090d"/>
  </radialGradient>
  <radialGradient id="glow">
    <stop offset="0.5" stop-color="#dbe7f5" stop-opacity="0.35"/><stop offset="1" stop-color="#dbe7f5" stop-opacity="0"/>
  </radialGradient>
  <filter id="shadow" x="-10%" y="-30%" width="120%" height="160%">
    <feDropShadow dx="0" dy="4" stdDeviation="8" flood-color="#000" flood-opacity="0.6"/>
  </filter>
</defs>"""


def stars(w, h, count, seed):
    """Small stars, the same on every run (seeded), fainter the smaller."""
    rng = random.Random(seed)
    dots = []
    for _ in range(count):
        r = rng.choice((1.2, 1.6, 2.2, 3.0))
        dots.append(f'<circle cx="{rng.uniform(0, w):.1f}" cy="{rng.uniform(0, h):.1f}" r="{r}" '
                    f'fill="{WHITE}" fill-opacity="{0.18 + r * 0.12:.2f}"/>')
    return "\n".join(dots)


def ripples(cx, cy, radii, top=0.07):
    radii = list(radii)
    rings = []
    for i, r in enumerate(radii):
        alpha = top * (1 - i / len(radii))
        rings.append(f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="none" stroke="{WHITE}" stroke-opacity="{alpha:.3f}" stroke-width="3"/>')
    return "\n".join(rings)


def svg(name, w, h, body):
    with open(f"{out}/{name}.svg", "w") as f:
        f.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">\n{body}\n</svg>\n')


# Letter spacing trails the last letter: centred text moves left by half of it, so shift it back.
def label(x, y, size, spacing, anchor="start"):
    dx = spacing / 2 if anchor == "middle" else 0
    return (f'<text x="{x + dx}" y="{y}" {FONT} font-weight="600" font-size="{size}" letter-spacing="{spacing}" '
            f'fill="{PALE}" text-anchor="{anchor}">GAME STREAMING</text>')


def title(x, y, size, anchor="start"):
    return f'<text x="{x}" y="{y}" {FONT} font-weight="700" font-size="{size}" fill="{WHITE}" text-anchor="{anchor}">MOONLIGHT</text>'


# GRID_PORTRAIT, 600 x 900: the card.
svg("portrait", 600, 900, "\n".join([
    defs(300, 340, 640),
    '<rect width="600" height="900" fill="url(#bg)"/>',
    stars(600, 900, 70, 1),
    ripples(300, 340, range(210, 700, 90)),
    icon(300, 340, 300),
    label(300, 640, 34, 9, "middle"),
    title(300, 748, 80, "middle"),
]))

# GRID_LANDSCAPE, 920 x 430 (OGUI's 460 x 215, twice).
svg("landscape", 920, 430, "\n".join([
    defs(210, 215, 620),
    '<rect width="920" height="430" fill="url(#bg)"/>',
    stars(920, 430, 60, 2),
    ripples(210, 215, range(180, 900, 110)),
    icon(210, 215, 250),
    label(398, 180, 28, 7),
    title(395, 262, 70),
]))

# BANNER, 1920 x 620: behind the logo, which OGUI centres on it (game menu, loading screen).
svg("hero", 1920, 620, "\n".join([
    defs(960, 310, 1100),
    '<rect width="1920" height="620" fill="url(#bg)"/>',
    stars(1920, 620, 160, 3),
    ripples(960, 310, range(150, 1300, 115), 0.08),
]))

# LOGO, 1660 x 320, transparent: the icon and the name, with a shadow to read on any banner.
svg("logo", 1660, 320, "\n".join([
    defs(0, 0, 1),
    '<g filter="url(#shadow)">',
    icon(372, 160, 240, glow=False),
    label(540, 122, 46, 11),
    title(534, 262, 140),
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
