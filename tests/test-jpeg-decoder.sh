#!/usr/bin/env bash
# Offline test for apps/retroforge-jpeg, the Godot extension the OGUI plugin decodes JPEG art with.
#
#   RETROFORGE_GODOT=<Godot 4.7 binary> tests/test-jpeg-decoder.sh     (or godot on PATH)
#
# WHY THIS EXISTS. The extension stands in for Godot's own JPEG decoder under every card and banner, so
# it has to give the same pixels, and the plugin has to work as before where it is absent or declines a
# file. Neither would show as an error: wrong pixels are just a wrong picture, and a decoder that never
# loads is just slow. So: the same bytes through both decoders on a real Godot, every chroma layout,
# progressive, grey, CMYK and damaged files, from many threads; and that the image installs it where
# the plugin looks.
#
# The Godot half needs a C compiler, libturbojpeg.so.0 and a Godot; it is skipped without them.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/apps/retroforge-jpeg"
PLUGIN="$ROOT/apps/ogui-retroforge-plugin/plugin"
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

# Where the image puts it, and where the plugin looks.
path="$(sed -n 's/^static var jpeg_extension := "\([^"]*\)".*/\1/p' "$PLUGIN/art_paths.gd")"
[ -n "$path" ] && grep -qF "\"\$stage$path\"" "$ROOT/rootfs/lib-assemble-jpeg.sh" \
  && grep -qF "\"\$stage${path%/*}/libretroforge-jpeg.so\"" "$ROOT/rootfs/lib-assemble-jpeg.sh" \
  && ok "the image installs the extension and its library where the plugin looks ($path)" \
  || bad "the plugin looks at '$path', which lib-assemble-jpeg.sh does not install"
grep -qx '. "$ROOT/rootfs/lib-assemble-jpeg.sh"' "$ROOT/rootfs/assemble-rootfs.sh" \
  && grep -q '^$(ROOTFS):.* $(JPEG_LIB) ' "$ROOT/Makefile" \
  && ok "every image build makes and installs it" || bad "the image build does not make or install it"
grep -qx 'linux.arm64 = "libretroforge-jpeg.so"' "$APP/retroforge-jpeg.gdextension" \
  && grep -qx 'entry_symbol = "retroforge_jpeg_init"' "$APP/retroforge-jpeg.gdextension" \
  && grep -q 'GDExtensionBool retroforge_jpeg_init(' "$APP/src/retroforge-jpeg.c" \
  && ok "the .gdextension names the library and its entry" || bad "the .gdextension does not match the source"
awk '/load_jpeg_decoder\(\)/ {d = NR} /add_boxart\(art\)/ {a = NR} END {exit !(d && a && d < a)}' "$PLUGIN/plugin.gd" \
  && ok "the plugin loads it before any card asks for art" || bad "plugin.gd does not load it before add_boxart()"

GODOT="${RETROFORGE_GODOT:-$(command -v godot || true)}"
if [ -z "$GODOT" ]; then
  echo "  skip the decoder itself -- no Godot (set RETROFORGE_GODOT to a Godot 4.7 binary)"
elif ! command -v cc >/dev/null; then
  echo "  skip the decoder itself -- no C compiler"
elif ! cc -x c - -o "$T/has" -ldl <<<'#include <dlfcn.h>
int main(void) { return dlopen("libturbojpeg.so.0", RTLD_NOW) ? 0 : 1; }' || ! "$T/has"; then
  echo "  skip the decoder itself -- no libturbojpeg.so.0"
elif ! cc -O2 -std=c11 -Wall -Wextra -Werror -fPIC -shared -fvisibility=hidden \
    -o "$T/libretroforge-jpeg.so" "$APP/src/retroforge-jpeg.c" -ldl; then
  bad "retroforge-jpeg.c does not compile without warnings"
else
  cp "$APP/retroforge-jpeg.gdextension" "$PLUGIN/art_paths.gd" "$T/"
  printf 'config_version=5\n' >"$T/project.godot"
  cat >"$T/test.gd" <<GD
extends SceneTree
const ArtPaths := preload("res://art_paths.gd")
const SAMPLES := "$ROOT/tests/jpeg-samples"

func check(what: String, good: bool, got: Variant = "") -> void:
	print(("  ok   " if good else "  FAIL ") + what + ("" if good else ": %s" % got))

func godot(bytes: PackedByteArray) -> Image:
	var image := Image.new()
	return image if image.load_jpg_from_buffer(bytes) == OK else null

func native(bytes: PackedByteArray) -> Image:
	return ClassDB.class_call_static("RetroForgeJpeg", "decode", bytes)

## "" when both decoders give the same picture, else what differs.
func differs(bytes: PackedByteArray) -> String:
	var g := godot(bytes)
	var n := native(bytes)
	if g == null or n == null:
		return "Godot %s, native %s" % [g, n]
	g.convert(Image.FORMAT_RGBA8)
	if n.get_format() != Image.FORMAT_RGBA8 or n.has_mipmaps() or n.get_size() != g.get_size():
		return "format %d, %s for %s" % [n.get_format(), n.get_size(), g.get_size()]
	return "" if n.get_data() == g.get_data() else "other pixels"

func noise(w: int, h: int, from: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = from
	var data := PackedByteArray()
	data.resize(w * h * 3)
	for i in data.size():
		data[i] = ((i * 5) / 7 + rng.randi_range(0, 60)) & 255
	return Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)

func _init() -> void:
	var card := noise(300, 450, 1)
	var bytes := card.save_jpg_to_buffer(0.85)
	# Without the extension: Godot's decoder, as before.
	ArtPaths.jpeg_extension = "$T/none.gdextension"
	check("no extension in the image: load_jpeg_decoder() says so", not ArtPaths.load_jpeg_decoder())
	var plain := ArtPaths.decode_jpeg(bytes)
	check("and Godot's decoder decodes", plain != null and plain.get_format() == Image.FORMAT_RGB8 and plain.get_size() == Vector2i(300, 450))
	ArtPaths.jpeg_extension = "$T/retroforge-jpeg.gdextension"
	check("the extension loads in this Godot (%s)" % Engine.get_version_info()["string"], ArtPaths.load_jpeg_decoder() and ArtPaths.load_jpeg_decoder())
	if not ClassDB.class_exists("RetroForgeJpeg"):
		quit()
		return
	var wrong := []
	for size: Vector2i in [Vector2i(1, 1), Vector2i(2, 1), Vector2i(7, 5), Vector2i(16, 16), Vector2i(17, 33), Vector2i(300, 450), Vector2i(641, 361)]:
		for quality: float in [0.3, 0.85, 1.0]:
			var what := differs(noise(size.x, size.y, size.x).save_jpg_to_buffer(quality))
			if what != "":
				wrong.append([size, quality, what])
	check("Godot's own JPEGs, 1x1 to 641x361 at three qualities: the same pixels", wrong.is_empty(), wrong)
	for kind: String in ["444", "422", "420", "progressive", "gray"]:
		var what := differs(FileAccess.get_file_as_bytes(SAMPLES.path_join(kind + ".jpg")))
		check("a %s JPEG: the same pixels" % kind, what == "", what)
	var used := ArtPaths.decode_jpeg(bytes)
	check("decode_jpeg() uses it: RGBA8, nothing left to convert for the texture", used != null and used.get_format() == Image.FORMAT_RGBA8)
	# What it declines goes to Godot's decoder, so the plugin shows exactly what it did before.
	check("not a JPEG, or nothing: null", native(PackedByteArray()) == null and native("no picture".to_utf8_buffer()) == null)
	for bad: Array in [["a CMYK JPEG", FileAccess.get_file_as_bytes(SAMPLES.path_join("cmyk.jpg"))], ["one cut short", bytes.slice(0, bytes.size() / 2)], ["a header alone", bytes.slice(0, 200)]]:
		var g := godot(bad[1])
		var p := ArtPaths.decode_jpeg(bad[1])
		if g != null and p != null:
			g.convert(Image.FORMAT_RGBA8)
			p.convert(Image.FORMAT_RGBA8)
		check("%s: what Godot's decoder makes of it (%s)" % [bad[0], "a picture" if g else "nothing"], (g == null and p == null) or (g != null and p != null and g.get_data() == p.get_data()))
	card.save_jpg("$T/art.jpg", 0.85)
	var art := ArtPaths.load_art("$T/art.jpg")
	check("load_art() marks a JPEG lossy and opaque", art != null and art.get_meta("lossy") and art.get_meta("opaque"))
	# As shared_art.gd runs it: many at once on the worker threads.
	var want := used.get_data()
	var same := []
	same.resize(200)
	var group := WorkerThreadPool.add_group_task(func(i: int) -> void: same[i] = ArtPaths.decode_jpeg(bytes).get_data() == want, same.size())
	WorkerThreadPool.wait_for_group_task_completion(group)
	check("200 decodes on the worker threads: all the same picture", same.count(true) == same.size(), same.count(true))
	var before := OS.get_static_memory_usage()
	for i in 200:
		native(bytes)
	var grown := OS.get_static_memory_usage() - before
	check("200 more keep nothing (a card is 540 KB)", grown < 200000, grown)
	quit()
GD
  out="$(cd "$T" && HOME="$T" timeout 60 "$GODOT" --headless --path "$T" --script res://test.gd 2>&1)"; rc=$?
  lines="$(grep -E '^  (ok  |FAIL) ' <<<"$out")"
  [ -n "$lines" ] && printf '%s\n' "$lines"
  PASS=$((PASS + $(grep -c '^  ok ' <<<"$lines"))) FAIL=$((FAIL + $(grep -c '^  FAIL ' <<<"$lines")))
  if [ "$rc" != 0 ] || grep -q 'SCRIPT ERROR\|Parse Error' <<<"$out" || ! grep -q 'keep nothing' <<<"$lines"; then
    bad "the Godot half did not finish (rc $rc): $(grep -m3 'ERROR\|Error' <<<"$out" | tr '\n' ' ')"
  fi
fi

echo
echo "test-jpeg-decoder.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
