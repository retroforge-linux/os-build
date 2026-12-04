#!/usr/bin/env bash
# The PlayStation Remote Play card's art (library_playstation.gd, .claude/plans/chiaki-ng.plan.md D5):
# the card opens chiaki-ng, and no store has art for it, so the image ships its own, laid out as Xbox
# Remote Play's (image/store-art/xbox-remoteplay.sh): chiaki-ng's own logo (gui/res/chiaking-logo.svg,
# chiaki-ng v1.10.1, AGPL-3.0; downloaded here, checked by sha256, never kept in the tree) on chiaki-ng's navy, its dark parts drawn white so they
# read on it, and the name in plain Noto Sans; no Sony artwork, logo or logotype. One PNG per OGUI
# layout, at OGUI's placeholder sizes, into rootfs/overlay/usr/share/retroforge/stores/art/
# playstation-remoteplay/, where boxart_retroforge.gd reads it.
#
#   image/store-art/playstation-remoteplay.sh
#
# Renders in Docker (alpine: rsvg-convert, Noto Sans), so the text is the same on every host. Needs the
# network for the logo.
set -euo pipefail

LOGO_URL="https://raw.githubusercontent.com/chiaki-ng/chiaki-ng/v1.10.1/gui/res/chiaking-logo.svg"
LOGO_SHA256="a61acb58893e00b9635f529d05b9d0b68879952e244aedbc18e73f71cf03d2d0"

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/rootfs/overlay/usr/share/retroforge/stores/art/playstation-remoteplay"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

curl -fsSL --retry 3 -o "$WORK/chiaking-logo.svg" "$LOGO_URL"
echo "$LOGO_SHA256  $WORK/chiaking-logo.svg" | sha256sum -c --quiet - \
  || { echo "playstation-remoteplay.sh: $LOGO_URL changed (sha256)" >&2; exit 1; }

python3 - "$WORK" "$WORK/chiaking-logo.svg" <<'PY'
import re
import sys

out, logo_svg = sys.argv[1], sys.argv[2]
LIME, WHITE = "#cddc28", "#f4f6fb"
FONT = "font-family=\"Noto Sans\""

# chiaki-ng's logo is one PNG in an SVG wrapper, 654.08 x 388.8: navy #152d4f and lime #cddc28 on
# transparent, edges smoothed by alpha only.
LOGO_W, LOGO_H = 654.08, 388.8
with open(logo_svg) as f:
    LOGO_PNG = re.sub(r"\s", "", re.search(r'href="(data:image/png;base64,[^"]+)"', f.read()).group(1))


# Navy to white, lime kept: each channel is linear in red, which is 21 on navy and 205 on lime.
def duotone_matrix():
    navy_r, lime_r = 21, 205
    rows = []
    for w, l in zip((244, 246, 251), (205, 220, 40)):
        k = (l - w) / (lime_r - navy_r)
        rows.append(f"{k:.5f} 0 0 0 {(w - k * navy_r) / 255:.5f}")
    return "  ".join(rows + ["0 0 0 1 0"])


# The logo, w wide, its centre on (cx, cy).
def logo(cx, cy, w):
    h = w * LOGO_H / LOGO_W
    return (f'<image x="{cx - w / 2:.1f}" y="{cy - h / 2:.1f}" width="{w}" height="{h:.1f}" '
            f'preserveAspectRatio="none" filter="url(#duotone)" href="{LOGO_PNG}"/>')


def defs(cx, cy, r):
    return f"""<defs>
  <radialGradient id="bg" gradientUnits="userSpaceOnUse" cx="{cx}" cy="{cy}" r="{r}">
    <stop offset="0" stop-color="#244c80"/><stop offset="0.45" stop-color="#0e2140"/><stop offset="1" stop-color="#040a14"/>
  </radialGradient>
  <filter id="duotone" color-interpolation-filters="sRGB">
    <feColorMatrix type="matrix" values="{duotone_matrix()}"/>
  </filter>
  <filter id="shadow" x="-10%" y="-30%" width="120%" height="160%">
    <feDropShadow dx="0" dy="4" stdDeviation="8" flood-color="#000" flood-opacity="0.6"/>
  </filter>
</defs>"""


def ripples(cx, cy, radii, top=0.08):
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
            f'fill="{LIME}" text-anchor="{anchor}">PLAYSTATION</text>')


def title(x, y, size, text, anchor="start"):
    return f'<text x="{x}" y="{y}" {FONT} font-weight="700" font-size="{size}" fill="{WHITE}" text-anchor="{anchor}">{text}</text>'


# GRID_PORTRAIT, 600 x 900: the card.
svg("portrait", 600, 900, "\n".join([
    defs(300, 345, 640),
    '<rect width="600" height="900" fill="url(#bg)"/>',
    ripples(300, 345, range(200, 700, 90)),
    logo(300, 340, 460),
    label(300, 610, 46, 10, "middle"),
    title(300, 724, 104, "REMOTE", "middle"),
    title(300, 836, 104, "PLAY", "middle"),
]))

# GRID_LANDSCAPE, 920 x 430 (OGUI's 460 x 215, twice).
svg("landscape", 920, 430, "\n".join([
    defs(250, 215, 620),
    '<rect width="920" height="430" fill="url(#bg)"/>',
    ripples(250, 215, range(170, 900, 110)),
    logo(250, 215, 380),
    label(486, 158, 30, 8),
    title(482, 250, 88, "REMOTE"),
    title(482, 342, 88, "PLAY"),
]))

# BANNER, 1920 x 620: behind the logo, which OGUI centres on it (game menu, loading screen).
svg("hero", 1920, 620, "\n".join([
    defs(960, 310, 1100),
    '<rect width="1920" height="620" fill="url(#bg)"/>',
    ripples(960, 310, range(150, 1300, 115), 0.09),
]))

# LOGO, 1660 x 320, transparent: chiaki-ng's logo and the name, with a shadow to read on any banner.
svg("logo", 1660, 320, "\n".join([
    defs(0, 0, 1),
    '<g filter="url(#shadow)">',
    logo(310, 160, 460),
    label(612, 118, 62, 22),
    title(606, 268, 144, "REMOTE PLAY"),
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
