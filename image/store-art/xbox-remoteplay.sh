#!/usr/bin/env bash
# The Xbox Remote Play tile's art (store xbox, REMOTE_PLAY): play.xbox.com/remoteplay has no
# box art, so the image ships its own, drawn here (a console streaming to a handheld; no Microsoft
# artwork or logo). One PNG per OGUI layout, at OGUI's placeholder sizes, into
# rootfs/overlay/usr/share/retroforge/stores/art/xbox-remoteplay/, where library_store.gd reads it.
#
#   image/store-art/xbox-remoteplay.sh
#
# Renders in Docker (alpine: rsvg-convert, Noto Sans), so the text is the same on every host.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/rootfs/overlay/usr/share/retroforge/stores/art/xbox-remoteplay"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

python3 - "$WORK" <<'PY'
import sys

out = sys.argv[1]
GREEN, LIGHT, WHITE = "#107c10", "#7ddc7d", "#f4f7f4"
FONT = "font-family=\"Noto Sans\""

# A console, signal arcs, a handheld: drawn in a 520 x 260 box, centred on (260, 135).
MOTIF = f"""
<g fill="none" stroke-linecap="round" stroke-linejoin="round">
  <rect x="20" y="40" width="100" height="190" rx="16" fill="{WHITE}" fill-opacity="0.07" stroke="{WHITE}" stroke-width="10"/>
  <circle cx="70" cy="74" r="8" fill="{LIGHT}" stroke="none"/>
  <line x1="46" y1="200" x2="94" y2="200" stroke="{WHITE}" stroke-width="6"/>
  <path d="M 156 112 A 32 32 0 0 1 156 158" stroke="{LIGHT}" stroke-width="10"/>
  <path d="M 178 90 A 62 62 0 0 1 178 180" stroke="{LIGHT}" stroke-width="10" stroke-opacity="0.8"/>
  <path d="M 200 68 A 92 92 0 0 1 200 202" stroke="{LIGHT}" stroke-width="10" stroke-opacity="0.6"/>
  <rect x="262" y="78" width="238" height="114" rx="48" fill="{WHITE}" fill-opacity="0.07" stroke="{WHITE}" stroke-width="10"/>
  <rect x="332" y="98" width="98" height="74" rx="8" fill="url(#screen)" stroke="none"/>
  <circle cx="300" cy="122" r="13" stroke="{WHITE}" stroke-width="6"/>
  <path d="M 292 158 h 16 M 300 150 v 16" stroke="{WHITE}" stroke-width="6"/>
  <g fill="{WHITE}" stroke="none">
    <circle cx="465" cy="116" r="7"/><circle cx="465" cy="154" r="7"/>
    <circle cx="446" cy="135" r="7"/><circle cx="484" cy="135" r="7"/>
  </g>
</g>"""


def defs(cx, cy, r):
    return f"""<defs>
  <radialGradient id="bg" gradientUnits="userSpaceOnUse" cx="{cx}" cy="{cy}" r="{r}">
    <stop offset="0" stop-color="#1f6b1f"/><stop offset="0.45" stop-color="#0b2c0d"/><stop offset="1" stop-color="#040805"/>
  </radialGradient>
  <linearGradient id="screen" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#3fbf3f"/><stop offset="1" stop-color="{GREEN}"/>
  </linearGradient>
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
            f'fill="{LIGHT}" text-anchor="{anchor}">XBOX</text>')


def title(x, y, size, text, anchor="start"):
    return f'<text x="{x}" y="{y}" {FONT} font-weight="700" font-size="{size}" fill="{WHITE}" text-anchor="{anchor}">{text}</text>'


# GRID_PORTRAIT, 600 x 900: the card.
svg("portrait", 600, 900, "\n".join([
    defs(300, 360, 640),
    '<rect width="600" height="900" fill="url(#bg)"/>',
    ripples(300, 360, range(200, 700, 90)),
    f'<g transform="translate(300 360) scale(1.05) translate(-260 -135)">{MOTIF}</g>',
    label(300, 610, 46, 18, "middle"),
    title(300, 724, 104, "REMOTE", "middle"),
    title(300, 836, 104, "PLAY", "middle"),
]))

# GRID_LANDSCAPE, 920 x 430 (OGUI's 460 x 215, twice).
svg("landscape", 920, 430, "\n".join([
    defs(250, 215, 620),
    '<rect width="920" height="430" fill="url(#bg)"/>',
    ripples(250, 215, range(170, 900, 110)),
    f'<g transform="translate(250 215) scale(0.82) translate(-260 -135)">{MOTIF}</g>',
    label(486, 158, 40, 14),
    title(482, 250, 88, "REMOTE"),
    title(482, 342, 88, "PLAY"),
]))

# BANNER, 1920 x 620: behind the logo, which OGUI centres on it (game menu, loading screen).
svg("hero", 1920, 620, "\n".join([
    defs(960, 310, 1100),
    '<rect width="1920" height="620" fill="url(#bg)"/>',
    ripples(960, 310, range(150, 1300, 115), 0.09),
]))

# LOGO, 1660 x 320, transparent: the mark and the name, with a shadow to read on any banner.
svg("logo", 1660, 320, "\n".join([
    defs(0, 0, 1),
    '<g filter="url(#shadow)">',
    f'<g transform="translate(318 160) scale(1.2) translate(-260 -135)">{MOTIF}</g>',
    label(660, 118, 62, 22),
    title(654, 268, 144, "REMOTE PLAY"),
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
