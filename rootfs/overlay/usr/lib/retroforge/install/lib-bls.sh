# retroforge Boot Loader Specification primitives: the slot entries OpenABL (or, on firmware without
# it, systemd-boot) boots, and the A/B state they carry.
#
# SOURCED, never executed (mode 0444, like lib-slotwrite.sh).
#
# THE BOOT CHAIN IS ONE STEP. OpenABL reads \loader\entries\*.conf (Boot Loader Specification
# Type #1) and starts the kernel an entry names, with that entry's initrd and command line. On a
# device whose stock firmware starts \EFI\BOOT\BOOTAA64.EFI instead (AYN's stock ABL boots a U-Boot
# that does), that file is stock systemd-boot, which reads the same entries by the same rules:
# OpenABL orders, picks the default and counts tries as systemd-boot does. Neither is modified, and
# there is no RetroForge loader logic.
#
# EVERYTHING IS ON THE ESP, both slots included, because systemd-boot reads entries only off the
# partition it was started from (and one XBOOTLDR partition), and an entry's paths resolve on the
# partition the entry sits on:
#
#   \EFI\BOOT\BOOTAA64.EFI                     systemd-boot, out of the newest installed root
#   \loader\loader.conf                        `default retroforge-<primary>.conf`
#   \loader\entries\retroforge-a+3.conf        slot A's entry; +3 is its boot counter
#   \loader\entries\retroforge-debug-a.conf    slot A, booted verbosely (uncounted)
#   \retroforge\a\vmlinuz-<kernel version>     slot A's kernel and initramfs, out of root A
#   \retroforge\a\initramfs-<kernel version>.img
#   \dtbs\<board>.dtb                          the DTBs, out of the newest installed root
#   \dtbs\<fdtfile>                            a stock-EFI board's DTB, under the name its U-Boot loads
#   ... and the same for B, but for the DTBs, which both slots share.
#
# NO ENTRY NAMES A DEVICETREE. The loader brings it: OpenABL installs its Device model setting's,
# found by model in \dtbs (its Device model list), and the stock U-Boot installs its `fdtfile` from
# the ESP before it starts systemd-boot, which hands it on (boot/efi-boards.list). So one entry per
# slot serves every board, with no menu on either loader. The DTBs are shared by both slots and come
# from whichever root was installed last: a kernel boots a devicetree from another build, so the
# other slot's kernel booting the newer DTBs (a fall-back after a failed update) is fine.
#
# THE A/B STATE IS THE SLOT ENTRIES' FILE NAMES, as in systemd's Automatic Boot Assessment, which
# OpenABL and systemd-boot both implement:
#
#   retroforge-a+3.conf     three tries left. The loader renames it before each boot:
#   retroforge-a+2-1.conf   two left, one done ... and on to
#   retroforge-a+0-3.conf   none left: "bad". It sorts last, and the loader.conf default no longer
#                           matches it, so the other slot boots.
#
# Every boot is counted, not just the first one after an update: retroforge-bootctl mark-good (a
# healthy boot, confirmed) puts the counter back to +3. Three boots in a row that never got that far
# and the other slot takes over. systemd-bless-boot, which would drop the counter instead and stop
# the counting for good, is masked.
#
# THE DEBUG ENTRIES carry no counter and no sort-key, so the loaders list them after every slot
# entry: they are picked by hand from the menu, and booted unattended only when neither slot has a
# try left, which is when a verbose boot is the most useful thing left to do.
#
# RAUC drives the state through its custom bootloader backend, which is retroforge-bootctl, which
# calls these:
#
#   get-primary      the loader.conf default if that slot is good, else the other slot if it is
#   set-primary X    X's counter back to +3 and loader.conf `default retroforge-x.conf`
#   get-state X      good while X's entry has tries left (or no counter), bad otherwise or absent
#   set-state X good X's counter back to +3
#   set-state X bad  X's counter to +0: the loaders boot the other slot first
#
# A FRESH CARD carries the same slot entries every device gets, with one difference: one image serves
# every board, so its slot entries carry only the command line every board shares. The first healthy
# boot rewrites the booted slot's entries with the board's own arguments added (refresh_booted in
# retroforge-bootctl, run by mark-good). The update hook and the internal installer run on a device
# that has already booted, so they read the board off the running devicetree and write the board's
# entries straight away.
#
# WHAT AN ENTRY SAYS comes from the root it boots, out of /usr/lib/retroforge/boot (rootfs/
# lib-assemble-boot.sh): boards.tsv and cmdline (boot/gen-bls.sh), and `release`, which names the
# build version and the kernel version.
#
# The functions take explicit arguments and touch nothing implicitly, like lib-slotwrite.sh's: <esp>
# is wherever the ESP is mounted.

if ! declare -F die >/dev/null 2>&1; then
  die() { printf '[lib-bls] ERROR: %s\n' "$1" >&2; exit 1; }
fi
if ! declare -F log >/dev/null 2>&1; then
  log() { printf '[lib-bls] %s\n' "$1"; }
fi

# Tries a slot gets: after an update, and again after every confirmed boot.
BLS_TRIES=3

# Where things are, relative to the ESP's root. Forward slashes: the loaders turn them into the UEFI
# path separator themselves, and the specification writes them this way.
BLS_ENTRIES=loader/entries
BLS_LOADER_CONF=loader/loader.conf
BLS_SLOTS=retroforge                 # <BLS_SLOTS>/a, <BLS_SLOTS>/b: each slot's kernel and initramfs
BLS_FALLBACK=EFI/BOOT/BOOTAA64.EFI   # systemd-boot, for firmware without OpenABL
BLS_MODELS=dtbs                      # the DTBs: OpenABL's Device model list, U-Boot's fdtfile
# Where a root carries systemd-boot.
BLS_SDBOOT=usr/lib/systemd/boot/efi/systemd-bootaa64.efi

# Slot entries sort under one key, ahead of everything without one (the debug entries).
BLS_SORT_KEY=retroforge

bls_lc() {  # <A|B> -> a|b
  case "${1:-}" in
    A|a) echo a ;;
    B|b) echo b ;;
    *) die "'${1:-}' is not a slot (A or B)" ;;
  esac
}

bls_other() {  # <A|B> -> the other one
  case "${1:-}" in
    A|a) echo B ;;
    B|b) echo A ;;
    *) die "'${1:-}' is not a slot (A or B)" ;;
  esac
}

bls_slot_dir() {  # <A|B> -> retroforge/a, relative to the ESP
  local lc
  lc="$(bls_lc "$1")" || return 1
  printf '%s/%s\n' "$BLS_SLOTS" "$lc"
}

# --- pure: what goes in an entry ----------------------------------------------------------------

# The board row for a devicetree model, from the board table boot/gen-bls.sh generated. Empty when
# the model is not a board this build knows.
bls_board_row() {  # <boards.tsv> <model> -> id<TAB>name<TAB>dtb<TAB>model<TAB>bootargs<TAB>fdtfile
  [ -r "$1" ] || die "no board table at $1"
  awk -F'\t' -v m="$2" '/^#/ { next } $4 == m { print; exit }' "$1"
}

bls_board_by_id() {  # <boards.tsv> <id> -> the row
  [ -r "$1" ] || die "no board table at $1"
  awk -F'\t' -v i="$2" '/^#/ { next } $1 == i { print; exit }' "$1"
}

# The rows of the boards whose stock U-Boot loads a DTB off the ESP (a sixth field other than -).
bls_fdtfile_rows() {  # <boards.tsv>
  [ -r "$1" ] || die "no board table at $1"
  awk -F'\t' '/^#/ { next } $6 != "" && $6 != "-" { print }' "$1"
}

bls_field() {  # <row> <1-6>
  printf '%s\n' "$1" | cut -f"$2"
}

# One key of a root's `release` file (version=, kernel=). Dies when it is not there: an entry with
# no kernel version names a file that does not exist.
bls_release() {  # <release-file> <key>
  local v
  [ -r "$1" ] || die "no release file at $1 -- that root predates the BLS boot chain"
  v="$(sed -n "s/^$2=//p" "$1" | head -1)"
  [ -n "$v" ] || die "$1 names no $2"
  case "$v" in *[!A-Za-z0-9._+~-]*) die "$1: $2 '$v' is not a plain version" ;; esac
  printf '%s\n' "$v"
}

# The full command line of one slot's entry. The common part and the board's part come from the
# root being booted (its /usr/lib/retroforge/boot/cmdline and boards.tsv); the rest is this disk.
#
# PARTUUID, NOT PARTLABEL. Every retroforge medium carries the same GPT names, so with a card left
# in after an install to internal storage a PARTLABEL resolves to whichever disk enumerates first.
# The UUIDs are read off the disk the entry is written to, so they name it by construction, and
# nothing has to rewrite them when the slot is updated (an update writes the root's content, never
# the partition table).
#
# retroforge.slot= and rauc.slot= are stated outright: a PARTUUID carries no slot letter, the
# initramfs mounts by the first, and RAUC finds the booted slot by the second.
bls_cmdline() {  # <common> <board-bootargs> <A|B> <root-uuid> <var-uuid>
  local common="$1" board="$2" slot="${3^^}" root="$4" var="$5"
  bls_lc "$slot" >/dev/null
  [ -n "$root" ] && [ -n "$var" ] \
    || die "slot $slot: a partition UUID is missing (root '$root', var '$var')"
  printf '%s%s root=PARTUUID=%s rootfstype=btrfs rootwait ro retroforge.var=PARTUUID=%s retroforge.slot=%s rauc.slot=%s\n' \
    "$common" "${board:+ $board}" "$root" "$var" "$slot" "$slot"
}

# The debug variant of a command line: everything the quiet boot hides, shown. No `quiet`, the full
# console log level, no splash over it, systemd's unit status on the console, and the kernel's fbdev
# console back so there is somewhere to show it.
bls_debug_cmdline() {  # <cmdline>
  local a out=""
  for a in $1; do
    case "$a" in
      quiet|loglevel=*|drm_kms_helper.fbdev_emulation=*|retroforge.splash=*|systemd.show_status=*) continue ;;
    esac
    out="${out:+$out }$a"
  done
  printf '%s loglevel=7 retroforge.splash=0 systemd.show_status=1\n' "$out"
}

bls_title() {  # <A|B> [debug]
  if [ -n "${2:-}" ]; then printf 'RetroForge (Slot %s, debug)\n' "${1^^}"
  else printf 'RetroForge (Slot %s)\n' "${1^^}"; fi
}

# One Type #1 entry. The paths are on the ESP, under the slot's folder. <sort-key> is empty for an
# entry that sorts after all of them (debug). No devicetree: the loader brings it (see the header).
bls_entry_text() {  # <title> <build-version> <kernel-version> <cmdline> <A|B> [sort-key]
  local dir
  dir="/$(bls_slot_dir "$5")" || return 1
  printf 'title %s\n' "$1"
  printf 'version %s\n' "$2"
  [ -z "${6:-}" ] || printf 'sort-key %s\n' "$6"
  printf 'linux %s/vmlinuz-%s\n' "$dir" "$3"
  printf 'initrd %s/initramfs-%s.img\n' "$dir" "$3"
  printf 'options %s\n' "$4"
}

# loader.conf. No timeout: both loaders boot the default at once, and show their menu when asked.
bls_loader_conf_text() {  # [A|B]
  printf '# retroforge. The default is the primary slot; RAUC moves it through retroforge-bootctl.\n'
  [ -z "${1:-}" ] || printf 'default retroforge-%s.conf\n' "$(bls_lc "$1")"
}

bls_entry_name() {  # <A|B> <tries-left> -> retroforge-a+3.conf
  printf 'retroforge-%s+%s.conf\n' "$(bls_lc "$1")" "$2"
}

bls_debug_name() {  # <A|B> -> retroforge-debug-a.conf
  printf 'retroforge-debug-%s.conf\n' "$(bls_lc "$1")"
}

# --- reading the state --------------------------------------------------------------------------

# The slot's entry file, whichever counter it carries. Status 1 when there is none.
bls_entry_file() {  # <esp> <A|B>
  local esp="$1" lc f
  lc="$(bls_lc "$2")" || exit 1
  for f in "$esp/$BLS_ENTRIES/retroforge-$lc.conf" "$esp/$BLS_ENTRIES/retroforge-$lc+"*.conf; do
    [ -f "$f" ] && { printf '%s\n' "$f"; return 0; }
  done
  return 1
}

# Tries left on an entry file name, or "" for an uncounted one. Malformed counters read as
# uncounted, which is how the loaders read them too.
bls_tries_left() {  # <file>
  local name="${1##*/}" counter
  name="${name%.conf}"
  case "$name" in
    *+*) counter="${name##*+}" ;;
    *) return 0 ;;
  esac
  counter="${counter%%-*}"
  case "$counter" in
    ''|*[!0-9]*) return 0 ;;
  esac
  printf '%s\n' "$((10#$counter))"
}

bls_state() {  # <esp> <A|B> -> good|bad
  local f left
  f="$(bls_entry_file "$1" "$2")" || { echo bad; return 0; }
  left="$(bls_tries_left "$f")"
  if [ -z "$left" ] || [ "$left" -gt 0 ]; then echo good; else echo bad; fi
}

bls_default() {  # <esp> -> A|B, or nothing
  local conf="$1/$BLS_LOADER_CONF" d
  [ -f "$conf" ] || return 0
  d="$(sed -n 's/^[[:space:]]*default[[:space:]]\{1,\}retroforge-\([abAB]\)\.conf[[:space:]]*$/\1/p' "$conf" | tail -1)"
  [ -z "$d" ] || printf '%s\n' "${d^^}"
}

# The slot the loader boots next, by its own rule: the default if it has tries left, else the first
# that does. Status 1 when neither has.
bls_primary() {  # <esp> -> A|B
  local esp="$1" first s
  first="$(bls_default "$esp")"
  for s in $first A B; do
    [ "$(bls_state "$esp" "$s")" = good ] && { printf '%s\n' "$s"; return 0; }
  done
  return 1
}

# --- writing the state --------------------------------------------------------------------------
# EVERY WRITE IS ONE RENAME OR ONE CREATE, so a power cut leaves the old state or the new one. vfat's
# rename replaces the target's directory entry in place. Content goes to a name the loaders do not
# read (.conf.new) and is renamed into place once it is on disk.

bls_sync() {
  sync -f "$1" 2>/dev/null || sync
}

# Moves the slot's counter to <left> tries. Status 1 when the slot has no entry.
bls_set_tries() {  # <esp> <A|B> <left>
  local esp="$1" slot="$2" left="$3" f dst
  f="$(bls_entry_file "$esp" "$slot")" || return 1
  dst="$esp/$BLS_ENTRIES/$(bls_entry_name "$slot" "$left")"
  if [ "$f" != "$dst" ]; then
    mv -f "$f" "$dst" || die "cannot rename ${f##*/} to ${dst##*/}"
  fi
  bls_sync "$esp/$BLS_ENTRIES"
}

# Takes away everything that boots the slot: its entry and its debug entry, so nothing boots the
# slot's folder while it is being rewritten. The other slot's are not touched.
bls_remove() {  # <esp> <A|B>
  local esp="$1" f
  bls_lc "$2" >/dev/null || exit 1
  while f="$(bls_entry_file "$esp" "$2")"; do
    rm -f "$f" || die "cannot remove ${f##*/}"
  done
  rm -f "$esp/$BLS_ENTRIES/$(bls_debug_name "$2")" || die "cannot remove slot $2's debug entry"
  bls_sync "$esp/$BLS_ENTRIES"
}

# Writes a file into place through a temporary name the loaders ignore.
bls_put() {  # <path> <content>
  local dst="$1"
  mkdir -p "${dst%/*}" || die "cannot create ${dst%/*}"
  printf '%s' "$2" >"$dst.new" || die "cannot write $dst.new"
  bls_sync "$dst.new"
  mv -f "$dst.new" "$dst" || die "cannot rename $dst.new over $dst"
  bls_sync "${dst%/*}"
}

# The slot's entry, armed with <left> tries. Replaces whatever entry the slot had.
bls_write_entry() {  # <esp> <A|B> <text> [left]
  local esp="$1" slot="$2" text="$3" left="${4:-$BLS_TRIES}" name f
  name="$(bls_entry_name "$slot" "$left")"
  mkdir -p "$esp/$BLS_ENTRIES" || die "cannot create $esp/$BLS_ENTRIES"
  printf '%s' "$text" >"$esp/$BLS_ENTRIES/$name.new" || die "cannot write $name.new"
  bls_sync "$esp/$BLS_ENTRIES/$name.new"
  while f="$(bls_entry_file "$esp" "$slot")"; do
    rm -f "$f" || die "cannot remove ${f##*/}"
  done
  mv -f "$esp/$BLS_ENTRIES/$name.new" "$esp/$BLS_ENTRIES/$name" || die "cannot rename $name.new into place"
  bls_sync "$esp/$BLS_ENTRIES"
}

bls_write_debug() {  # <esp> <A|B> <text>
  bls_put "$1/$BLS_ENTRIES/$(bls_debug_name "$2")" "$3"
}

bls_set_default() {  # <esp> <A|B>
  bls_put "$1/$BLS_LOADER_CONF" "$(bls_loader_conf_text "$2")"$'\n'
}

# The slot's kernel and initramfs, out of a mounted root, into the slot's folder on the ESP, named by
# the kernel version the root's `release` gives. The kernel is the root's vmlinuz.efi, an EFI zboot
# image both loaders start as it is (kernel/build.sh). <rootmnt> is the root being installed --
# never the running one -- so a root and the files that boot it come from one build.
#
# The CALLER takes the slot's entries away first (bls_remove): the files are replaced, and an entry
# pointing at them in the meantime would be a try spent on files that are not there. The folder is
# emptied first, so it holds one build, and the ESP never holds two builds of one slot.
bls_install_slot_files() {  # <esp> <A|B> <rootmnt>
  local esp="$1" rootmnt="$3" dir kver
  dir="$esp/$(bls_slot_dir "$2")" || exit 1
  kver="$(bls_release "$rootmnt/usr/lib/retroforge/boot/release" kernel)"
  [ -f "$rootmnt/boot/vmlinuz.efi" ] || die "the root at $rootmnt has no /boot/vmlinuz.efi"
  [ -f "$rootmnt/boot/initramfs-retroforge.img" ] || die "the root at $rootmnt has no /boot/initramfs-retroforge.img"
  rm -rf "$dir" || die "cannot clear the old boot files out of $dir"
  mkdir -p "$dir" || die "cannot create $dir"
  cp "$rootmnt/boot/vmlinuz.efi" "$dir/vmlinuz-$kver.new" || die "cannot copy the kernel to $dir"
  cp "$rootmnt/boot/initramfs-retroforge.img" "$dir/initramfs-$kver.img.new" || die "cannot copy the initramfs to $dir"
  bls_sync "$dir"
  mv -f "$dir/vmlinuz-$kver.new" "$dir/vmlinuz-$kver" || die "cannot move the kernel into place"
  mv -f "$dir/initramfs-$kver.img.new" "$dir/initramfs-$kver.img" || die "cannot move the initramfs into place"
  bls_sync "$dir"
}

bls_slot_files_present() {  # <esp> <A|B>
  compgen -G "$1/$(bls_slot_dir "$2")/vmlinuz-*" >/dev/null
}

# What the ESP carries for both slots, out of a mounted root: systemd-boot as the firmware's default
# file, and the DTBs. The DTBs are /usr/lib/retroforge/boot/dtbs, the copies with a splash region
# where the board's tree has none (boot/splash-dtbs.sh says why OpenABL needs one), not the bare
# /boot/dtbs: flat in \dtbs, which OpenABL lists its Device models from and installs the chosen one's
# out of, and once more under each stock-EFI board's fdtfile, which its U-Boot loads (boards.tsv's
# sixth field). OpenABL lists a model once however many files carry it. Each file is replaced through
# a temporary name, so a cut leaves the old file or the new one.
#
# Two halves, because the installer orders them apart: the DTBs before the slot entry it flips the
# device with (the entry boots with them), systemd-boot after it (bootable on its own, it would flip
# the device too).
bls_install_esp_files() {  # <esp> <rootmnt>
  bls_install_dtbs "$1" "$2"
  bls_install_sdboot "$1" "$2"
}

bls_install_sdboot() {  # <esp> <rootmnt>
  local esp="$1" rootmnt="$2"
  [ -f "$rootmnt/$BLS_SDBOOT" ] || die "the root at $rootmnt has no /$BLS_SDBOOT"
  bls_put_file "$rootmnt/$BLS_SDBOOT" "$esp/$BLS_FALLBACK"
  bls_sync "$esp/${BLS_FALLBACK%/*}"
}

bls_install_dtbs() {  # <esp> <rootmnt>
  local esp="$1" rootmnt="$2" dtbs="$2/usr/lib/retroforge/boot/dtbs" d row dtb f
  compgen -G "$dtbs/*.dtb" >/dev/null || die "the root at $rootmnt has no DTBs in /usr/lib/retroforge/boot/dtbs"
  mkdir -p "$esp/$BLS_MODELS" || die "cannot create $esp/$BLS_MODELS"
  for d in "$dtbs"/*.dtb; do
    bls_put_file "$d" "$esp/$BLS_MODELS/${d##*/}"
  done
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    dtb="$(bls_field "$row" 3)"; f="$(bls_field "$row" 6)"
    [ -f "$dtbs/$dtb.dtb" ] || die "board $(bls_field "$row" 1)'s DTB $dtb is not in the root at $rootmnt"
    bls_put_file "$dtbs/$dtb.dtb" "$esp/$BLS_MODELS/$f"
  done < <(bls_fdtfile_rows "$rootmnt/usr/lib/retroforge/boot/boards.tsv")
  bls_sync "$esp/$BLS_MODELS"
}

# A copy of <src> at <dst> through a temporary name, making <dst>'s folder.
bls_put_file() {  # <src> <dst>
  mkdir -p "${2%/*}" || die "cannot create ${2%/*}"
  cp "$1" "$2.new" || die "cannot copy ${1##*/} to ${2%/*}"
  bls_sync "$2.new"
  mv -f "$2.new" "$2" || die "cannot move ${2##*/} into place"
}

# --- on a running device ------------------------------------------------------------------------

# A partition's PARTUUID, lower case, from its device node; empty when blkid cannot say, which the
# callers check, so a failing blkid is never a silent exit under set -e -o pipefail. BLKID is the
# offline suites' seam.
bls_dev_partuuid() {  # <dev>
  local u
  u="$("${BLKID:-blkid}" -s PARTUUID -o value "$1" 2>/dev/null)" || u=""
  printf '%s\n' "$u" | tr 'A-Z' 'a-z'
}

# The devicetree model this system booted with: how a running device names its board. DT_MODEL is
# the offline suites' seam.
bls_running_model() {
  tr -d '\0' <"${DT_MODEL:-/sys/firmware/devicetree/base/model}" 2>/dev/null || true
}

# The two entry texts for one slot of THIS device, from the boot data of the root being booted
# (<bootdir> is that root's /usr/lib/retroforge/boot) and the slot's root and var UUIDs: the
# slot's entry, or with `debug` its debug entry. Dies when the running board is not one that root
# knows: an entry without the board's arguments is a slot that may not boot, so it is refused
# before anything is written.
bls_device_entry() {  # <bootdir> <A|B> <root-uuid> <var-uuid> [debug]
  local bootdir="$1" slot="${2^^}" model row version kver cmd
  [ -r "$bootdir/boards.tsv" ] && [ -r "$bootdir/cmdline" ] && [ -r "$bootdir/release" ] \
    || die "no board table, command line or release in $bootdir -- that root predates the BLS boot chain"
  version="$(bls_release "$bootdir/release" version)"
  kver="$(bls_release "$bootdir/release" kernel)"
  model="$(bls_running_model)"
  [ -n "$model" ] || die "cannot read this device's devicetree model"
  row="$(bls_board_row "$bootdir/boards.tsv" "$model")"
  [ -n "$row" ] || die "this device's model '$model' is not a board that root knows"
  cmd="$(bls_cmdline "$(head -1 "$bootdir/cmdline")" "$(bls_field "$row" 5)" "$slot" "$3" "$4")"
  if [ -n "${5:-}" ]; then
    bls_entry_text "$(bls_title "$slot" debug)" "$version" "$kver" "$(bls_debug_cmdline "$cmd")" "$slot"
  else
    bls_entry_text "$(bls_title "$slot")" "$version" "$kver" "$cmd" "$slot" "$BLS_SORT_KEY"
  fi
}
