# boot/

The UEFI boot chain is one step:

```
ABL (OpenABL)  →  kernel + initramfs + DTB of one Boot Loader Specification entry,
                  \loader\entries\retroforge-<slot>+N.conf on that slot's boot partition,
                  picked by the ESP's loader.conf default and the entry's boot counter
```

There is no second-stage loader. OpenABL reads Boot Loader Specification Type #1 entries
(`\loader\entries\*.conf`) and starts the kernel an entry names, with that entry's `initrd`,
`devicetree` and `options`. Each slot has its own FAT partition for what boots it, and an entry's
paths resolve on the partition the entry sits on:

```
boot-a  \loader\entries\retroforge-a+3.conf      slot A's entry, three tries left
        \vmlinuz-<kernel version>            slot A's kernel, initramfs and DTBs, copied out of root A
        \initramfs-<kernel version>.img
        \dtbs\<board>.dtb
boot-b  the same for B
ESP     \loader\loader.conf                    default retroforge-<primary>.conf
        \EFI\BOOT\BOOTAA64.EFI                  the loader for boards without OpenABL (below)
        \dtbs\<board>.dtb                      the slots' DTBs again, beside that loader
        \loader\blsboot-device                 the device picked in that loader, if one was
```

A slot entry looks like this:

```
title RetroForge (A)
version <build version>
sort-key retroforge
linux /vmlinuz-<kernel version>
initrd /initramfs-<kernel version>.img
options <kernel command line>
```

An entry names no `devicetree`. OpenABL installs the DTB of its **Device model** setting, read from
the `\dtbs` of the partition the entry it boots sits on (`HandoverPrepare` with the entry's own
filesystem, `Efi/Models.c`), so slot A boots with boot-a's DTBs and slot B with boot-b's. Set the
Device model in OpenABL's menu once per device.

OpenABL ranks the entries of every FAT filesystem on the boot drive as one list, as the
specification does for an ESP plus an XBOOTLDR partition, and reads `loader.conf` from whichever of
them has one. Without that, the ranking and the default would be per partition, and a slot out of
tries would still be booted first whenever the firmware listed its partition first.

### Boards without OpenABL

Firmware without OpenABL (edk2, U-Boot, a stock UEFI) starts `\EFI\BOOT\BOOTAA64.EFI` off the ESP
and nothing else, and stock systemd-boot cannot boot this layout: it reads the ESP and one
XBOOTLDR partition, not every FAT partition. So the ESP carries retroforge's own loader there,
`packages/retroforge-blsboot`, which does with the same files what OpenABL does:

- it ranks the entries of every FAT partition on its own disk as one list, with OpenABL's own
  `Core/Bls.c` compiled in, and takes `loader.conf`'s default, else the first entry with tries left;
  an entry that fails to start falls through to the next, so a broken slot falls back to the other;
- it counts a try before each boot by renaming the entry, as OpenABL does. U-Boot's FAT driver
  cannot rename, so there it writes the entry under the new name and then deletes the old file;
- for the DTB, where OpenABL takes its Device model setting, it takes the `.dtb` on the entry's
  partition (`\dtbs` and OpenABL's other folders) for the device picked earlier, else the one whose
  root `model` is the model of the tree the firmware installed, else one whose first `compatible`
  matches, and applies the firmware's fix-ups (`EFI_DT_FIXUP_PROTOCOL`). With no match it asks;
- it inflates the gzip kernel (with libdeflate, compiled in) and passes the initramfs through the `LINUX_EFI_INITRD_MEDIA`
  `LoadFile2` handle, so any EFI-stub kernel boots.

**The device picker** lists the models of the DTBs on the entry's partition. It comes up when

- nothing matches: the firmware uses another name for the board, or gives no devicetree (ACPI);
- a volume or arrow key is down at boot, on any board without OpenABL;
- the last start on a picked device was not confirmed (its entry has a try spent). It then waits ten
  seconds and goes on with the same pick, so a wrong pick can be put right even where the firmware
  does not show the loader a held key.

Volume or arrow keys move, Power or Enter picks. After a minute without a key it boots what it would
have without the picker: the match, else the firmware's own tree. It comes before the try is counted,
so switching the device off there spends none (unless the key came late, while the kernel loaded). A
pick is kept on the ESP in `\loader\blsboot-device`, so both slots use it, updates leave it alone and
an internal install copies it (`bls_copy_device`):

```
firmware <the model the firmware gives, so a card moved to another board is asked again>
model <the picked DTB's model, or "none" for the firmware's own tree>
```

Where the firmware passes no buttons to UEFI programs, write that file by hand: a `model` line is
enough. Delete it to be asked again.

Otherwise it prints nothing unless something fails. An empty file `\loader\blsboot-verbose` on the ESP
turns on a log of every step and a five-second pause before the kernel starts.

**One card boots with and without OpenABL.** OpenABL 1.3 and older boot the entries before they
look at `\EFI\BOOT\BOOTAA64.EFI`, so there the loader never runs. OpenABL 1.4 starts that file first,
and does not go on to the entries when it returns. It installs its Device model's DTB before that,
but looks for it only on the file's own partition, so the ESP carries the slots' `\dtbs` as well.
The loader finds that tree installed, sees from the firmware's ESRT that OpenABL started it, and
boots what OpenABL would have: the same entry, the Device model's DTB from the entry's partition,
one try counted, the splash handed over through OpenABL's own `EFI_DT_FIXUP_PROTOCOL`. It asks
nothing and ignores the volume keys, which are how OpenABL's menu is used. Only with no Device model
set, or one this build has no DTB for, does the picker come up.

The root carries it as `/usr/lib/retroforge/boot/blsbootaa64.efi`. The card image always has it. On
a device, the internal installer and the update hook (`bls_install_loader` in `lib-bls.sh`) put the
NEW root's loader and DTBs on the ESP where they differ, except on a device that runs on OpenABL and
has no loader: its entries boot straight from OpenABL, and stay that way. The ESP is both slots', so
the loader is the one boot file an update replaces for both slots at once: a loader that cannot boot
anything would take the fallback slot down with it.

The booted system mounts the ESP at `/esp` and the two boot partitions at
`/run/retroforge/bootfs/a` and `/run/retroforge/bootfs/b`, all from `/etc/fstab` (the boot partitions
by automount).

| File | Purpose |
|---|---|
| `gen-bls.sh <out>` | Generate `boards.tsv` (id⇥name⇥dtb⇥model⇥bootargs, one row per bootable board) and `cmdline` (the args every entry carries). No toolchain — `tests/test-bls.sh` runs it directly. Both are installed in the root under `/usr/lib/retroforge/boot/`. |
| `boards.map` | Build-time board catalog: `id⇥name⇥dtb⇥bootargs`. Cross-checked against the runtime device profiles by `tests/test-bls.sh`. |
| `splash-dtbs.sh <out> <dtb>...` | The DTBs with a splash region added where a tree has none: each boot partition's `dtbs\`, and the ESP's (see below). |

The entries themselves are written on the device, or into the card image, by one set of functions
in `rootfs/overlay/usr/lib/retroforge/install/lib-bls.sh`, because what goes in them is per disk
(the PARTUUIDs of the slot's partitions) and per device (the board).

## The slot state: three tries, then the other slot

The A/B state is in the entry file names, as in systemd's Automatic Boot Assessment, which OpenABL
implements. Before it boots a counted entry, OpenABL renames it: `retroforge-a+3.conf` becomes
`retroforge-a+2-1.conf`, then `+1-2`, then `+0-3`. An entry with no tries left is "bad": OpenABL
sorts it last and the `loader.conf` default no longer matches it, so the other slot boots.

Every boot is counted. `retroforge-boot-good.service` confirms a healthy boot with
`retroforge-bootctl mark-good`, which runs `rauc status mark-good booted` and so puts the booted
slot's counter back to `+3`. Three boots in a row that never get that far and the other slot takes
over. `systemd-bless-boot.service`, which would strip the counter and end the counting, is masked.

RAUC drives this through `bootloader=custom`, with `retroforge-bootctl` as the backend:

| RAUC asks | retroforge-bootctl does |
|---|---|
| `get-primary` | the `loader.conf` default if that slot is good, else the other slot if it is |
| `set-primary X` | X's counter back to `+3`, then `default retroforge-x.conf` |
| `get-state X` | `good` while X's entry has tries left, `bad` when it has none or there is no entry |
| `set-state X good` | X's counter back to `+3` |
| `set-state X bad` | X's counter to `+0`: OpenABL boots the other slot |
| `get-current` | the booted slot, from `retroforge.slot=` on the kernel command line |

## An update

RAUC writes the inactive slot's root, then runs `/usr/lib/rauc/post-install.sh`, which:

1. removes the target slot's entries from its boot partition, so nothing boots a half-written slot;
2. seeds the target's `/var`;
3. builds the new entries from the NEW root's `boards.tsv`, `cmdline` and `release` (build and
   kernel version), for the board the running devicetree names, and replaces the target's boot
   partition's kernel, initramfs and DTBs with the new root's;
4. writes `retroforge-<slot>+3.conf` there, and makes the slot the
   `loader.conf` default on the ESP.

The new slot then gets its three tries. If none reaches `mark-good`, OpenABL falls back to the old
slot, whose entry was never touched.

A root from before this boot chain has no `boards.tsv` or `release` to write an entry from, so the
hook refuses it, and the GRUB-era hook refuses a BLS root (it has no `grub-esp.efi`). Moving between
the two is a reflash.

## A fresh card, and the board

One image serves every board. So a card leaves the build with one entry per populated slot,
`retroforge-a+3.conf` (and `retroforge-b+3.conf` only when built with `RETROFORGE_SLOT_B=1`), on
that slot's own boot partition, and a `loader.conf` on the ESP saying `default retroforge-a.conf`. The
entries carry only the command line every board shares; the DTB is OpenABL's Device model setting.
The first healthy boot's `mark-good` then rewrites the booted slot's entry with the
board's own arguments added (looked up by the running devicetree's `model` in `boards.tsv`), in
place, so the counter is RAUC's to reset. On a board the root does not know it warns and confirms
the boot anyway.

A card moved to another board comes up on the arguments of the board it left (the SM8550 rows'
`fw_devlink.strict=1` on an SM8250, say). `retroforge-fit-board.service` runs
`retroforge-bootctl fit-board` early in every boot, before the session: when the board part of
`/proc/cmdline` is another board's row, it rewrites the booted slot's entry for this board (and the
other slot's, when this same build wrote it), then reboots at once (`reboot -ff` after a sync: an
orderly reboot this early in a boot powers the device off instead, measured on the Pocket Max). It
reboots only when it rewrote the entry, so it cannot loop, and the reboot spends one try that the
next confirmed boot puts back. The
shared command line alone (a fresh card, or a board with an empty row) and arguments no row carries
(an entry edited by hand) are left for `mark-good`, with no reboot. A normal boot costs it 40-50 ms
(Pocket Max, idle), alongside the session's other dependencies.

The internal installer and the update hook run on a device that has already booted, so they read
the board off the running devicetree and write the board's entries straight away.

The boot partitions' `\dtbs` are also what OpenABL lists its Device models from (the name, the
panel rotation). They are the real DTBs plus a `/reserved-memory/splash_region` where a tree has
none, because OpenABL 1.2 powers the display down at the hand-over when the tree it installed has no
splash region.

## The kernel command line

The EFI stub **overwrites** `/chosen/bootargs` with the loader's command line, so every argument
has to be on the entry's `options` line or it is silently dropped — which is why the board args are
not in the DTS `/chosen/bootargs`. They come together in `bls_cmdline`:

| Part | Source |
|---|---|
| common args | `BOOT_CMDLINE` + `SESSION_CMDLINE` in `gen-bls.sh`, shipped as `cmdline` |
| board args | the fourth column of `boards.map` |
| `root=` `retroforge.var=` | per slot, as `PARTUUID=`, read off the disk the entry is written for |
| `retroforge.slot=` `rauc.slot=` | per slot, stated outright — a PARTUUID carries no slot letter, and RAUC finds the booted slot from `rauc.slot=` |

The specs are `PARTUUID=` because every retroforge medium carries the same eight GPT names: with a
card inserted on a device installed to internal storage, `PARTLABEL=` resolves to whichever disk
enumerates first.

## Building

```sh
make bootdata
```

`boards.tsv`, `cmdline` and `release` reach the root through `rootfs/lib-assemble-boot.sh`, and a card through
`image/make-sdcard.sh`. An updated slot takes them from inside the root it just installed, so a
root and the entry that boots it always come from one build.
