# lib-assemble-chromium.sh — STAGE chromium: the browser of the store sign-in, guest Wi-Fi logins and Xbox Cloud
# streams, from the packages fetch-chromium.sh put in work/prebuilt/chromium, into the root at
# /usr/lib/retroforge/chromium. The device's own code unpacks it (python/chromium_setup.py bake()), so the image's
# copy and one a device downloads are the same files. Sourced by assemble-rootfs.sh ($stage, $ROOT).
echo "== STAGE chromium =="
python3 -B - "$ROOT/rootfs/overlay/usr/lib/retroforge/python" "$ROOT/rootfs/overlay/usr/share/retroforge/stores/chromium.pin" \
  "$ROOT/work/prebuilt/chromium" "$stage/usr/lib/retroforge/chromium" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import chromium_setup
try:
    chromium_setup.bake(*sys.argv[2:5])
except (chromium_setup.SetupError, OSError) as err:
    sys.exit(f"the image's Chromium: {err}")
PY
echo "  ok   Chromium ($(sed -n 's/^source: //p' "$ROOT/rootfs/overlay/usr/share/retroforge/stores/chromium.pin"))," \
     "$(du -sm "$stage/usr/lib/retroforge/chromium" | cut -f1) MiB before compression"
