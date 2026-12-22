#!/usr/bin/env bash
# retroforge read-only root assembler — stages `jpeg`.
#
# SOURCED by rootfs/assemble-rootfs.sh, never executed.
#
# Runs on EVERY build, release included.
#
# Reads the assembler's globals rather than taking arguments -- $stage (the staged tree), $ROOT
# (repo root).

# STAGE jpeg — /usr/lib/retroforge/godot/retroforge-jpeg.gdextension and its library, the Godot
# extension the OGUI plugin decodes JPEG art with (apps/retroforge-jpeg): NEON, where Godot's own
# decoder has none. The plugin's art_paths.gd names this path, and uses Godot's decoder without it.
#
# Built by `make jpeg` (a $(ROOTFS) prerequisite). Missing means a stale invocation bypassed make; the
# plugin would hide that behind its fallback, so fail here.
jpeg_dir="$ROOT/apps/retroforge-jpeg"
[ -s "$jpeg_dir/build/libretroforge-jpeg.so" ] || {
  echo "JPEG extension missing: apps/retroforge-jpeg/build/libretroforge-jpeg.so (run: make jpeg)" >&2
  exit 1
}
echo "  injecting the JPEG decoder for OGUI -> /usr/lib/retroforge/godot/retroforge-jpeg.gdextension"
install -D -m 0644 "$jpeg_dir/build/libretroforge-jpeg.so" "$stage/usr/lib/retroforge/godot/libretroforge-jpeg.so"
install -D -m 0644 "$jpeg_dir/retroforge-jpeg.gdextension" "$stage/usr/lib/retroforge/godot/retroforge-jpeg.gdextension"
unset jpeg_dir
