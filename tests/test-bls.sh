#!/usr/bin/env bash
# Offline test for the Boot Loader Specification boot data and the library that writes the entries.
#
#   tests/test-bls.sh
#
# Four files have to agree about what a board IS, and each of them is edited for a different
# reason, so they drift silently:
#
#   boot/boards.map                                    build-time catalog: id / name / dtb / bootargs
#   kernel/dts/qcom/*.dts                              the DTBs that ship, and each board's root model
#   rootfs/overlay/usr/lib/retroforge/devices/*.conf   the identity the RUNNING system reports
#   rootfs/overlay/usr/lib/retroforge/device-env       the model -> profile map
#
# boot/gen-bls.sh turns the first two into the board table every entry is written from, and
# lib-bls.sh writes the entries. A mismatch anywhere is a board that cannot be committed, an entry
# that boots the wrong DTB, or a slot that mounts the other slot's /var.
#
# Everything runs on the host with no root, no device and no cross-build: the board table is
# GENERATED here into a temp dir, so this never asserts against a stale out/boot. Run via `make test`.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEVICES="$ROOT/rootfs/overlay/usr/lib/retroforge/devices"
BOARDS="$ROOT/boot/boards.map"
DTS="$ROOT/kernel/dts/qcom"
GEN="$ROOT/boot/gen-bls.sh"
BLSLIB="$ROOT/rootfs/overlay/usr/lib/retroforge/install/lib-bls.sh"

PASS=0; FAIL=0; CASE=""
ok()   { PASS=$((PASS+1)); printf '  ok   %s -- %s\n' "$CASE" "$1"; }
bad()  { FAIL=$((FAIL+1)); printf '  FAIL %s -- %s\n' "$CASE" "$1"; }

for f in "$BOARDS" "$GEN" "$BLSLIB"; do
  [ -e "$f" ] || { echo "missing input: $f" >&2; exit 1; }
done
[ -d "$DTS" ] || { echo "missing dts dir: $DTS" >&2; exit 1; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

# --- 1. every catalog row names a real board DTB (bootargs may be empty) ------------------------
CASE="board catalog -> DTB"
unset pids;  declare -A pids
unset pdtbs; declare -A pdtbs
ncat=0
while IFS=$'\t' read -r id name dtb ba; do
  [ -n "$id" ] || continue
  [[ $id == \#* ]] && continue
  ncat=$((ncat+1))
  [ -n "$name" ] || bad "$id has no menu name in the catalog"
  [ -n "$dtb" ] || { bad "$id has no DTB in the catalog"; continue; }
  pids["$id"]=1
  pdtbs["$dtb"]=1
  [ -f "$DTS/$dtb.dts" ] && ok "$id -> $dtb.dts" || bad "$id names missing DTB $dtb.dts"
done < "$BOARDS"
[ "$ncat" -gt 0 ] && ok "$ncat boards in the catalog" || bad "the catalog is empty"

# --- 2. the catalog and the runtime device profiles agree on identity ---------------------------
# The catalog id is what an entry is written for; RETROFORGE_DEVICE_ID is what device-env reports at
# runtime. They are the same identity and must stay spelled the same, or a board is committed
# under a name the OS has never heard of.
CASE="catalog <-> device profiles"
unset confids; declare -A confids
for f in "$DEVICES"/*.conf; do
  [ "$(basename "$f")" = "defaults.conf" ] && continue
  id=$(sed -n 's/^RETROFORGE_DEVICE_ID=//p' "$f" | head -1 | tr -d "'\"")
  [ -n "$id" ] && confids["$id"]=1 || bad "$(basename "$f") has no RETROFORGE_DEVICE_ID"
done
[ "${#confids[@]}" -eq "$ncat" ] \
  && ok "${#confids[@]} device profiles, ${ncat} catalog rows" \
  || bad "${#confids[@]} device profiles vs $ncat catalog rows"
for id in "${!pids[@]}"; do
  [ -n "${confids[$id]:-}" ] && ok "catalog id '$id' has a device profile" \
                             || bad "catalog id '$id' has no device profile"
done
for id in "${!confids[@]}"; do
  [ -n "${pids[$id]:-}" ] && ok "device profile '$id' has a catalog row" \
                          || bad "device profile '$id' is missing from the catalog"
done

# --- 2b. device-env can actually REACH every profile --------------------------------------------
# A fourth file has to agree and nothing checked it until a six-board SoC import made the gap
# obvious. rootfs/overlay/usr/lib/retroforge/device-env maps the devicetree `model` string to a profile
# name with a hand-written case. Miss a board there and it does not fail: it falls through to
# defaults.conf, so the running system reports device-id `unknown`, exports no SOC_CLASS (powerd
# loses its underclock table) and no panel dims (retroforge-session falls back to a generic
# landscape 1920x1080 on the wrong connector). No error, just a subtly wrong session.
CASE="device-env <-> profiles"
DEVENV="$ROOT/rootfs/overlay/usr/lib/retroforge/device-env"
if [ ! -r "$DEVENV" ]; then
  bad "cannot read $DEVENV"
else
  # Case arms look like:  "AYN Thor Lite")   profile=ayn-thor-lite ;;
  unset envprof; declare -A envprof
  unset envmodel; declare -A envmodel
  while IFS= read -r line; do
    m=$(printf '%s' "$line" | sed -n 's/^[[:space:]]*"\([^"]*\)").*profile=\([A-Za-z0-9._-]*\).*/\1/p')
    p=$(printf '%s' "$line" | sed -n 's/^[[:space:]]*"\([^"]*\)").*profile=\([A-Za-z0-9._-]*\).*/\2/p')
    [ -n "$p" ] || continue
    envprof["$p"]=1
    envmodel["$m"]=1
  done < "$DEVENV"

  for id in "${!confids[@]}"; do
    [ -n "${envprof[$id]:-}" ] && ok "device-env can select profile '$id'" \
      || bad "device-env has no model string mapping to '$id' -- that board silently gets defaults.conf"
  done
  for p in "${!envprof[@]}"; do
    [ -r "$DEVICES/$p.conf" ] && ok "device-env's '$p' arm has a profile file" \
      || bad "device-env maps a model to '$p', but $p.conf does not exist"
  done

  # And the case KEYS must be real model strings, or the match never fires on hardware. Compare
  # against the root `model` of every board .dts (following one level of #include for the boards
  # that inherit their root node from a sibling .dts).
  for dts in "$DTS"/*.dts; do
    mdl=$(sed -n 's/^[[:space:]]*model = "\(.*\)";.*/\1/p' "$dts" | head -1)
    [ -n "$mdl" ] || continue
    [ -n "${envmodel[$mdl]:-}" ] && ok "model '$mdl' is matched by device-env" \
      || bad "$(basename "$dts") declares model '$mdl', which device-env's case never matches"
  done
fi

# --- 3. every shipped DTB is reachable from the catalog ------------------------------------------
# A DTB with no catalog row is only legal when it is a hardware variant deriving from one (the
# RP6's top-dpad revision). Anything else ships a board nobody can boot.
CASE="DTB -> catalog"
ndtb=0
for dts in "$DTS"/*.dts; do
  base=$(basename "$dts" .dts)
  ndtb=$((ndtb+1))
  if [ -n "${pdtbs[$base]:-}" ]; then
    ok "$base covered by a catalog row"
  elif [ -n "${pdtbs[${base%-top-dpad}]:-}" ] && [ "$base" != "${base%-top-dpad}" ]; then
    ok "$base covered by the derived ${base%-top-dpad} entry"
  else
    bad "$base has no catalog row and no parent to derive from"
  fi
done
ok "$ndtb board DTBs, $ncat catalog rows, $((ndtb - ncat)) derived"

# --- 4. gen-bls.sh: the board table and the command line ----------------------------------------
CASE="gen-bls.sh"
if bash "$GEN" "$T/boot" >/dev/null 2>"$T/generr"; then
  ok "generates"
else
  bad "gen-bls.sh failed: $(head -3 "$T/generr")"
fi
TSV="$T/boot/boards.tsv"
rows=$(grep -vc '^#' "$TSV" 2>/dev/null || echo 0)
[ "$rows" -eq "$ndtb" ] && ok "boards.tsv has $rows rows, one per DTB" || bad "boards.tsv has $rows rows, expected $ndtb"
while IFS=$'\t' read -r id name dtb model args efi; do
  [[ $id == \#* ]] && continue
  [ -n "$model" ] || { bad "$id has no model"; continue; }
  [ -f "$DTS/$dtb.dts" ] || bad "$id names $dtb, which has no .dts"
  nf=$(awk -F'\t' -v i="$id" '$1==i {print NF}' "$TSV")
  [ "$nf" = 6 ] || bad "$id has $nf fields, not 6"
  case "$efi" in ''|efi) ;; *) bad "$id: efi column '$efi'" ;; esac
done <"$TSV"
ok "every row has six fields, a model and a real DTB"
# The stock-EFI column: exactly the listed boards, and a derived row follows its parent.
EFILIST="$ROOT/boot/efi-boards.list"
want_efi="$(sed -e 's/#.*//' -e 's/[[:space:]]//g' "$EFILIST" | grep -v '^$' | sort)"
for id in $want_efi; do
  [ "$(awk -F'\t' -v i="$id" '$1==i {print $6}' "$TSV")" = efi ] && ok "$id is marked efi" || bad "$id is listed but not marked efi"
done
got_efi="$(awk -F'\t' '/^#/ {next} $6=="efi" {print $1}' "$TSV" | sort)"
for id in $got_efi; do
  grep -qxF "$id" <<<"$want_efi" && continue
  [ "${id%-top-dpad}" != "$id" ] && grep -qx "$(awk -F'\t' -v d="${id%-top-dpad}" '$3==d {print $1}' "$TSV")" <<<"$want_efi" \
    && { ok "$id is efi with its parent"; continue; }
  bad "$id is marked efi but not listed"
done
for id in "${!pids[@]}"; do
  want=$(awk -F'\t' -v i="$id" '$1==i {print $4}' "$BOARDS")
  got=$(awk -F'\t' -v i="$id" '$1==i {print $5}' "$TSV")
  [ "$want" = "$got" ] || bad "$id: bootargs '$got' in boards.tsv, '$want' in boards.map"
done
ok "the board args are boards.map's, verbatim"
[ -z "$(grep -v '^#' "$TSV" | cut -f4 | sort | uniq -d)" ] && ok "no two boards share a model" \
  || bad "models shared: $(grep -v '^#' "$TSV" | cut -f4 | sort | uniq -d | tr '\n' ' ')"
# Every model a running system can report must be in the table, or that board's first boot can never
# commit and its updates are refused.
for dts in "$DTS"/*.dts; do
  mdl=$(sed -n 's/^[[:space:]]*model = "\(.*\)";.*/\1/p' "$dts" | head -1)
  [ -n "$mdl" ] || continue
  cut -f4 "$TSV" | grep -qxF -- "$mdl" || bad "$(basename "$dts")'s model '$mdl' is not in boards.tsv"
done
ok "every DTS model is in boards.tsv"
CMD="$(cat "$T/boot/cmdline" 2>/dev/null)"
[ "$(wc -l <"$T/boot/cmdline")" = 1 ] && ok "cmdline is one line" || bad "cmdline is not one line"
for a in quiet loglevel=3 console=tty0 drm_kms_helper.fbdev_emulation=0; do
  grep -qw -- "$a" <<<"$CMD" && ok "cmdline carries $a" || bad "cmdline lacks $a: $CMD"
done
for a in root= rauc.slot= retroforge.slot=; do
  grep -q -- "$a" <<<"$CMD" && bad "cmdline carries $a, which is per slot" || ok "cmdline carries no $a"
done
mkdir -p "$T/badroot/boot" "$T/badroot/kernel"
cp "$GEN" "$EFILIST" "$T/badroot/boot/"; ln -s "$DTS/.." "$T/badroot/kernel/dts"
{ cat "$BOARDS"; printf 'bogus-board\tBogus\tqcs-nonexistent\t\n'; } >"$T/badroot/boot/boards.map"
if bash "$T/badroot/boot/gen-bls.sh" "$T/badout" >/dev/null 2>"$T/baderr"; then
  bad "a catalog row naming a missing DTB was accepted"
else
  grep -q 'bogus-board names DTB qcs-nonexistent' "$T/baderr" && ok "a catalog row naming a missing DTB fails the build" \
    || bad "failed for another reason: $(head -2 "$T/baderr")"
fi
cp "$BOARDS" "$T/badroot/boot/boards.map"; printf 'no-such-board\n' >>"$T/badroot/boot/efi-boards.list"
if bash "$T/badroot/boot/gen-bls.sh" "$T/badout" >/dev/null 2>"$T/baderr"; then
  bad "an efi-boards.list id with no catalog row was accepted"
else
  grep -q 'names no-such-board' "$T/baderr" && ok "an efi-boards.list id with no catalog row fails the build" \
    || bad "failed for another reason: $(head -2 "$T/baderr")"
fi

# --- 5. lib-bls.sh: what goes in an entry -------------------------------------------------------
# shellcheck source=/dev/null
. "$BLSLIB"

CASE="bls_cmdline"
c="$(bls_cmdline 'quiet' 'irqaffinity=0-2' B r-uuid v-uuid)"
[ "$c" = "quiet irqaffinity=0-2 root=PARTUUID=r-uuid rootfstype=btrfs rootwait ro retroforge.var=PARTUUID=v-uuid retroforge.slot=B rauc.slot=B" ] \
  && ok "common, board, then the slot's partitions and name" || bad "$c"
c="$(bls_cmdline 'quiet' '' a r v)"
[ "$c" = "quiet root=PARTUUID=r rootfstype=btrfs rootwait ro retroforge.var=PARTUUID=v retroforge.slot=A rauc.slot=A" ] \
  && ok "no board args leave no double space, and the slot is upper-cased" || bad "'$c'"
( bls_cmdline 'quiet' '' A r '' ) >/dev/null 2>&1 && bad "accepted a missing PARTUUID" || ok "a missing PARTUUID is fatal"
( bls_cmdline 'quiet' '' C r v ) >/dev/null 2>&1 && bad "accepted slot C" || ok "slot C is refused"
grep -q -- 'retroforge.efi=' <<<"$c" && bad "the command line still names an efi partition" || ok "no retroforge.efi="
# The initramfs reads these keys; the names must be the ones it parses.
for k in retroforge.var= retroforge.slot=; do
  grep -q -- "$k" "$ROOT/image/initramfs/init" && ok "the initramfs reads $k" || bad "image/initramfs/init never reads $k"
done

CASE="bls_debug_cmdline"
c="$(bls_debug_cmdline 'quiet loglevel=3 console=tty0 drm_kms_helper.fbdev_emulation=0 retroforge.splash=1 systemd.show_status=0 root=PARTUUID=r ro')"
[ "$c" = "console=tty0 root=PARTUUID=r ro loglevel=7 retroforge.splash=0 systemd.show_status=1" ] \
  && ok "drops quiet, the log level, the splash and the fbdev switch; boots verbosely" || bad "'$c'"

CASE="bls_title"
[ "$(bls_title a)" = "RetroForge (Slot A)" ] && ok "RetroForge (Slot A)" || bad "$(bls_title a)"
[ "$(bls_title B debug)" = "RetroForge (Slot B, debug)" ] && ok "RetroForge (Slot B, debug)" || bad "$(bls_title B debug)"

CASE="bls_release"
printf 'version=1.2.3\nkernel=6.18.4\n' >"$T/release"
[ "$(bls_release "$T/release" version)" = 1.2.3 ] && [ "$(bls_release "$T/release" kernel)" = 6.18.4 ] \
  && ok "reads version= and kernel=" || bad "$(cat "$T/release")"
( bls_release "$T/nowhere" kernel ) >/dev/null 2>&1 && bad "read a missing release" || ok "no release file is fatal"
printf 'version=1 2\n' >"$T/release-bad"
( bls_release "$T/release-bad" version ) >/dev/null 2>&1 && bad "accepted a version with a space" || ok "a version that is not plain is fatal"

CASE="bls_entry_text"
e="$(bls_entry_text 'RetroForge (Slot B)' 1.2.3 6.18.4 'quiet root=PARTUUID=r' B retroforge)"
want=$'title RetroForge (Slot B)\nversion 1.2.3\nsort-key retroforge\nlinux /retroforge/b/vmlinuz-6.18.4\ninitrd /retroforge/b/initramfs-6.18.4.img\noptions quiet root=PARTUUID=r'
[ "$e" = "$want" ] && ok "title, version, sort-key, linux, initrd, options -- in that order, in the slot's folder, no devicetree" || bad "$e"
e="$(bls_entry_text 'RetroForge (Slot B, debug)' 1.2.3 6.18.4 'o' B)"
grep -q '^sort-key' <<<"$e" && bad "an entry without a sort-key got one" || ok "no sort-key unless one is given"
e="$(bls_entry_text 'T' 1.2.3 6.18.4 'o' a '' qcs8550-ayn-thor)"
want=$'title T\nversion 1.2.3\nlinux /retroforge/a/vmlinuz-6.18.4\ninitrd /retroforge/a/initramfs-6.18.4.img\ndevicetree /retroforge/a/dtbs/qcs8550-ayn-thor.dtb\noptions o'
[ "$e" = "$want" ] && ok "a board entry names its DTB in the slot's dtbs, after the initrd" || bad "$e"
( bls_entry_text 'T' 1 2 'o' C ) >/dev/null 2>&1 && bad "an entry for slot C" || ok "slot C is refused"

CASE="bls_loader_conf_text"
c="$(bls_loader_conf_text B | grep -v '^#')"
[ "$c" = $'default retroforge-b.conf\ntimeout menu-force' ] && ok "the default and menu-force, nothing else" || bad "$c"

CASE="bls_device_entry"
mkdir -p "$T/dev-boot"
printf '# id\tname\tdtb\tmodel\tbootargs\tefi\none\tOne\tdtb-one\tModel One\targ=1\t\nthor\tAYN Thor\tdtb-thor\tAYN Thor\tirq=0-2\tefi\nrp5\tRP 5\tdtb-rp5\tRP 5\t\tefi\n' >"$T/dev-boot/boards.tsv"
printf 'quiet common\n' >"$T/dev-boot/cmdline"
printf 'version=9.9\nkernel=6.18.4\n' >"$T/dev-boot/release"
printf 'Model One\0' >"$T/model"
e="$(DT_MODEL="$T/model" bls_device_entry "$T/dev-boot" A r v)"
grep -qx 'title RetroForge (Slot A)' <<<"$e" && grep -qx 'version 9.9' <<<"$e" \
  && grep -qx 'sort-key retroforge' <<<"$e" && grep -qx 'linux /retroforge/a/vmlinuz-6.18.4' <<<"$e" \
  && ! grep -q '^devicetree' <<<"$e" && grep -q '^options quiet common arg=1 root=PARTUUID=r ' <<<"$e" \
  && ok "the running model's row, from the given root's table and release" || bad "$e"
e="$(DT_MODEL="$T/model" bls_device_entry "$T/dev-boot" A r v debug)"
grep -qx 'title RetroForge (Slot A, debug)' <<<"$e" && ! grep -q '^sort-key' <<<"$e" \
  && grep -q '^options common arg=1 .* loglevel=7 retroforge.splash=0 systemd.show_status=1$' <<<"$e" \
  && ok "the debug entry: its own title, no sort-key, the verbose command line" || bad "$e"
printf 'Model Two\0' >"$T/model"
( DT_MODEL="$T/model" bls_device_entry "$T/dev-boot" A r v ) >/dev/null 2>&1 \
  && bad "wrote an entry for a board the table does not know" || ok "an unknown board is fatal"
( DT_MODEL="$T/model" bls_device_entry "$T/nowhere" A r v ) >/dev/null 2>&1 \
  && bad "wrote an entry with no board table" || ok "a root with no board table is fatal"
printf 'Model One\0' >"$T/model"; rm "$T/dev-boot/release"
( DT_MODEL="$T/model" bls_device_entry "$T/dev-boot" A r v ) >/dev/null 2>&1 \
  && bad "wrote an entry with no release" || ok "a root with no release is fatal"

# --- 6. lib-bls.sh: the state, read and written -------------------------------------------------
CASE="bls_tries_left"
for pair in 'retroforge-a+3.conf:3' 'retroforge-a+2-1.conf:2' 'retroforge-a+0-3.conf:0' \
            'retroforge-a.conf:' 'retroforge-a+x.conf:' 'retroforge-a+010.conf:10'; do
  n="${pair%%:*}"; want="${pair#*:}"
  got="$(bls_tries_left "/x/$n")"
  [ "$got" = "$want" ] && ok "$n -> '${want}'" || bad "$n -> '$got', expected '$want'"
done

# The ESP, as a directory: both slots' entries and files.
E="$T/esp"; EN="$E/loader/entries"
fresh() { rm -rf "$E"; mkdir -p "$E/loader/entries"; }

CASE="bls_state / bls_primary"
fresh
[ "$(bls_state "$E" A)" = bad ] && ok "no entry is bad" || bad "no entry: $(bls_state "$E" A)"
: >"$EN/retroforge-a+1-2.conf"; : >"$EN/retroforge-b+0-3.conf"
[ "$(bls_state "$E" A)" = good ] && [ "$(bls_state "$E" B)" = bad ] && ok "+1 good, +0 bad" || bad "A=$(bls_state "$E" A) B=$(bls_state "$E" B)"
: >"$EN/retroforge-b-thor.conf"; : >"$EN/retroforge-debug-b.conf"
[ "$(bls_state "$E" B)" = bad ] && ok "a board or debug entry is not the slot's entry" || bad "B=$(bls_state "$E" B)"
printf 'default retroforge-b.conf\n' >"$E/loader/loader.conf"
[ "$(bls_default "$E")" = B ] && ok "the default is read off the ESP" || bad "default=$(bls_default "$E")"
[ "$(bls_primary "$E")" = A ] && ok "a bad default falls through to the good slot, as the loaders do" || bad "primary=$(bls_primary "$E")"
rm "$EN/retroforge-a+1-2.conf"
bls_primary "$E" >/dev/null && bad "named a primary with no good slot" || ok "no good slot: status 1"

CASE="bls_set_tries"
fresh
printf 'BODY\n' >"$EN/retroforge-a+0-3.conf"; : >"$EN/retroforge-a-thor.conf"
bls_set_tries "$E" A 3
[ "$(ls "$EN" | tr '\n' ' ')" = "retroforge-a+3.conf retroforge-a-thor.conf " ] && [ "$(cat "$EN/retroforge-a+3.conf")" = BODY ] \
  && ok "a rename to +3, content kept, the board entry untouched" || bad "$(ls "$EN" | tr '\n' ' ')"
bls_set_tries "$E" B 3 && bad "renamed an entry that does not exist" || ok "no entry: status 1"

CASE="bls_write_entry / bls_write_debug / bls_set_default / bls_remove"
fresh
: >"$EN/retroforge-b+1-2.conf"; : >"$EN/retroforge-b.conf"; : >"$EN/retroforge-b-thor.conf"
bls_write_entry "$E" B $'title new\n'
[ "$(ls "$EN" | grep -v -- '-thor' | tr '\n' ' ')" = "retroforge-b+3.conf " ] && ok "replaces every entry the slot had, armed with three tries" \
  || bad "$(ls "$EN" | tr '\n' ' ')"
[ -e "$EN/retroforge-b-thor.conf" ] && ok "and leaves its board entries" || bad "the board entry went"
bls_write_debug "$E" B $'title debug\n'
[ "$(cat "$EN/retroforge-debug-b.conf")" = "title debug" ] && ok "the debug entry, uncounted" \
  || bad "$(ls "$EN" | tr '\n' ' ')"
bls_write_entry "$E" A $'title a\n' 0
[ -f "$EN/retroforge-a+0.conf" ] && ok "an explicit counter is honoured" || bad "$(ls "$EN" | tr '\n' ' ')"
bls_set_default "$E" B
[ "$(grep -v '^#' "$E/loader/loader.conf")" = $'default retroforge-b.conf\ntimeout menu-force' ] \
  && ok "default retroforge-b.conf and menu-force, nothing else" || bad "$(cat "$E/loader/loader.conf")"
[ -z "$(find "$E" -name '*.new')" ] && ok "no temporary file left behind" || bad "$(find "$E" -name '*.new')"
bls_remove "$E" B
[ "$(ls "$EN" | tr '\n' ' ')" = "retroforge-a+0.conf " ] && ok "bls_remove takes the entry, the debug entry and the board entries" \
  || bad "$(ls "$EN" | tr '\n' ' ')"
[ -e "$EN/retroforge-a+0.conf" ] && ok "and nothing of the other slot" || bad "$(ls "$EN" | tr '\n' ' ')"

CASE="bls_write_board_entries"
fresh
printf 'version=9.9\nkernel=6.18.4\n' >"$T/dev-boot/release"
: >"$EN/retroforge-a-dropped.conf"; : >"$EN/retroforge-b-dropped.conf"; : >"$EN/retroforge-a+3.conf"
bls_write_board_entries "$E" A "$T/dev-boot" r v
[ "$(ls "$EN" | tr '\n' ' ')" = "retroforge-a+3.conf retroforge-a-rp5.conf retroforge-a-thor.conf retroforge-b-dropped.conf " ] \
  && ok "one per efi row; a board the table dropped loses its entry; the slot entry and the other slot's left" \
  || bad "$(ls "$EN" | tr '\n' ' ')"
e="$(cat "$EN/retroforge-a-thor.conf")"
want=$'title RetroForge 9.9 (Slot A) - AYN Thor\nversion 9.9\nlinux /retroforge/a/vmlinuz-6.18.4\ninitrd /retroforge/a/initramfs-6.18.4.img\ndevicetree /retroforge/a/dtbs/dtb-thor.dtb\noptions quiet common irq=0-2 root=PARTUUID=r rootfstype=btrfs rootwait ro retroforge.var=PARTUUID=v retroforge.slot=A rauc.slot=A'
[ "$e" = "$want" ] && ok "titled with the build, its DTB, its args, no sort-key, no counter" || bad "$e"
[ "$(bls_state "$E" A)" = good ] && [ "$(bls_entry_file "$E" A)" = "$EN/retroforge-a+3.conf" ] \
  && ok "the slot's state still reads its own entry" || bad "$(bls_entry_file "$E" A)"

CASE="bls_install_slot_files / bls_install_esp_files"
R="$T/root"; rm -rf "$R"; mkdir -p "$R/boot" "$R/usr/lib/retroforge/boot/dtbs" "$R/usr/lib/systemd/boot/efi"
printf 'version=2.0\nkernel=6.19.1\n' >"$R/usr/lib/retroforge/boot/release"
printf 'K' >"$R/boot/vmlinuz.efi"; printf 'I' >"$R/boot/initramfs-retroforge.img"
printf 'D1' >"$R/usr/lib/retroforge/boot/dtbs/one.dtb"; printf 'D2' >"$R/usr/lib/retroforge/boot/dtbs/two.dtb"
printf 'SDB' >"$R/usr/lib/systemd/boot/efi/systemd-bootaa64.efi"
fresh
mkdir -p "$E/retroforge/b/dtbs" "$E/retroforge/a"
: >"$E/retroforge/b/vmlinuz-6.18.4"; : >"$E/retroforge/b/initramfs-6.18.4.img"; : >"$E/retroforge/b/dtbs/gone.dtb"
printf 'A-K' >"$E/retroforge/a/vmlinuz-6.18.4"
bls_slot_files_present "$E" B && ok "slot B's old files are seen" || bad "missed B's files"
( bls_install_slot_files "$E" B "$R" ) && ok "installs" || bad "failed"
FB="$E/retroforge/b"
[ "$(cat "$FB/vmlinuz-6.19.1")" = K ] && [ "$(cat "$FB/initramfs-6.19.1.img")" = I ] \
  && ok "the root's vmlinuz.efi and initramfs, named by its kernel version" || bad "$(ls "$FB" | tr '\n' ' ')"
[ "$(cat "$FB/dtbs/one.dtb")$(cat "$FB/dtbs/two.dtb")" = D1D2 ] && ok "the root's DTBs" || bad "$(ls "$FB/dtbs" | tr '\n' ' ')"
[ ! -e "$FB/vmlinuz-6.18.4" ] && [ ! -e "$FB/initramfs-6.18.4.img" ] && [ ! -e "$FB/dtbs/gone.dtb" ] \
  && ok "the older build's files are gone" || bad "$(find "$FB" -type f | tr '\n' ' ')"
[ "$(cat "$E/retroforge/a/vmlinuz-6.18.4")" = A-K ] && ok "and the other slot's are untouched" || bad "slot A's kernel changed"
[ -z "$(find "$E" -name '*.new')" ] && ok "no temporary file left behind" || bad "$(find "$E" -name '*.new')"
( bls_install_esp_files "$E" "$R" ) && ok "the shared files install" || bad "bls_install_esp_files failed"
[ "$(cat "$E/EFI/BOOT/BOOTAA64.EFI")" = SDB ] && ok "systemd-boot is BOOTAA64.EFI" || bad "no BOOTAA64.EFI"
[ "$(cat "$E/dtbs/one.dtb")$(cat "$E/dtbs/two.dtb")" = D1D2 ] && ok "and the Device model list" || bad "$(ls "$E/dtbs" | tr '\n' ' ')"
rm "$R/boot/vmlinuz.efi"
( bls_install_slot_files "$E" A "$R" ) >/dev/null 2>&1 && bad "installed from a root with no kernel" || ok "a root with no kernel is fatal"
rm "$R/usr/lib/systemd/boot/efi/systemd-bootaa64.efi"
( bls_install_esp_files "$E" "$R" ) >/dev/null 2>&1 && bad "installed from a root with no systemd-boot" || ok "a root with no systemd-boot is fatal"

# --- 7. the shipped config hands the state to this backend ---------------------------------------
CASE="rauc + systemd"
SYSCONF="$ROOT/rootfs/overlay/etc/rauc/system.conf"
grep -qx 'bootloader=custom' "$SYSCONF" && ok "rauc's bootloader is custom" || bad "system.conf does not say bootloader=custom"
grep -qx 'bootloader-custom-backend=/usr/bin/retroforge-bootctl' "$SYSCONF" \
  && ok "and the backend is retroforge-bootctl" || bad "system.conf names no retroforge-bootctl backend"
grep -q 'grub' "$SYSCONF" && bad "system.conf still mentions grub" || ok "and nothing of grub"
bless="$ROOT/rootfs/overlay/etc/systemd/system/systemd-bless-boot.service"
[ "$(readlink "$bless" 2>/dev/null)" = /dev/null ] \
  && ok "systemd-bless-boot is masked, so it never strips a counter" || bad "systemd-bless-boot is not masked"

echo
echo "test-bls.sh: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
