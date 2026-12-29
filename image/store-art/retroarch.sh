#!/usr/bin/env bash
# RetroArch's card art (library_retroarch.gd): the card opens RetroArch's own menu, and no store has art
# for it, so the image ships its own, laid out as PlayStation Remote Play's (playstation-remoteplay.sh
# beside this): RetroArch's own invader (media/retroarch-vector_invader-only.svg, RetroArch v1.22.2,
# GPL-3.0; downloaded here, checked by sha256, never kept in the tree) in white on dark blue, and the name
# in plain Noto Sans. One PNG per OGUI layout, at OGUI's placeholder sizes, into
# rootfs/overlay/usr/share/retroforge/stores/art/retroarch/, where boxart_retroforge.gd reads it.
#
#   image/store-art/retroarch.sh
#
# Renders in Docker (alpine: rsvg-convert, Noto Sans), so the text is the same on every host. Needs the
# network for the logo.
set -euo pipefail

LOGO_URL="https://raw.githubusercontent.com/libretro/RetroArch/v1.22.2/media/retroarch-vector_invader-only.svg"
LOGO_SHA256="f2a489c7c61833b1db1561c27ce4a2d4e8385db9b4f4b0d4d314b0771a79a634"

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/rootfs/overlay/usr/share/retroforge/stores/art/retroarch"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

curl -fsSL --retry 3 -o "$WORK/invader.svg" "$LOGO_URL"
echo "$LOGO_SHA256  $WORK/invader.svg" | sha256sum -c --quiet - \
  || { echo "retroarch.sh: $LOGO_URL changed (sha256)" >&2; exit 1; }

python3 - "$WORK" <<'PY'
import re
import sys

out = sys.argv[1]
WHITE, BLUE = "#f4f6fb", "#8fb4ff"
FONT = 'font-family="Noto Sans"'
with open(f"{out}/invader.svg") as f:
    INVADER = f.read()
PATHS = re.findall(r'\sd="([^"]+)"', INVADER)
X, Y, W, H = map(float, re.search(r'viewBox="([^"]+)"', INVADER).group(1).split())


# The invader, w wide, its centre on (cx, cy).
def logo(cx, cy, w):
    h = w * H / W
    paths = "".join(f'<path fill="{WHITE}" d="{d}"/>' for d in PATHS)
    return (f'<svg x="{cx - w / 2:.2f}" y="{cy - h / 2:.2f}" width="{w}" height="{h:.2f}" '
            f'viewBox="{X} {Y} {W} {H}">{paths}</svg>')


def defs(cx, cy, r):
    return f"""<defs>
  <radialGradient id="bg" gradientUnits="userSpaceOnUse" cx="{cx}" cy="{cy}" r="{r}">
    <stop offset="0" stop-color="#2b4a8c"/><stop offset="0.45" stop-color="#121f42"/><stop offset="1" stop-color="#050914"/>
  </radialGradient>
  <filter id="shadow" x="-10%" y="-30%" width="120%" height="160%">
    <feDropShadow dx="0" dy="4" stdDeviation="8" flood-color="#000" flood-opacity="0.6"/>
  </filter>
</defs>"""


def svg(name, w, h, body):
    with open(f"{out}/{name}.svg", "w") as f:
        f.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">\n{body}\n</svg>\n')


def title(x, y, size, text, anchor="start", fill=WHITE):
    return f'<text x="{x}" y="{y}" {FONT} font-weight="700" font-size="{size}" fill="{fill}" text-anchor="{anchor}">{text}</text>'


# GRID_PORTRAIT, 600 x 900: the card.
svg("portrait", 600, 900, "\n".join([
    defs(300, 345, 640),
    '<rect width="600" height="900" fill="url(#bg)"/>',
    logo(300, 350, 420),
    title(300, 720, 104, "RETRO", "middle"),
    title(300, 832, 104, "ARCH", "middle", BLUE),
]))

# GRID_LANDSCAPE, 920 x 430 (OGUI's 460 x 215, twice).
svg("landscape", 920, 430, "\n".join([
    defs(250, 215, 620),
    '<rect width="920" height="430" fill="url(#bg)"/>',
    logo(250, 215, 340),
    title(490, 206, 96, "RETRO"),
    title(490, 306, 96, "ARCH", "start", BLUE),
]))

# BANNER, 1920 x 620: behind the logo, which OGUI centres on it (game menu, loading screen).
svg("hero", 1920, 620, "\n".join([
    defs(960, 310, 1100),
    '<rect width="1920" height="620" fill="url(#bg)"/>',
]))

# LOGO, 1660 x 320, transparent: the invader and the name, with a shadow to read on any banner.
svg("logo", 1660, 320, "\n".join([
    defs(0, 0, 1),
    '<g filter="url(#shadow)">',
    logo(280, 160, 380),
    f'<text x="540" y="222" {FONT} font-weight="700" font-size="176" fill="{WHITE}">RETRO<tspan fill="{BLUE}">ARCH</tspan></text>',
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
