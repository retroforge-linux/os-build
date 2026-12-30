#!/usr/bin/env bash
# retroforge read-only root assembler — stages `ucm`.
#
# SOURCED by rootfs/assemble-rootfs.sh, never executed.
#
# Runs on EVERY build, release included.
#
# Reads the assembler's $stage (the staged tree) rather than taking arguments.

# STAGE ucm — ALSA finds a card's profile by its long name, which the kernel makes from the firmware's
# SMBIOS when there is one: `retroidpocket-RetroidPocket5` under U-Boot, and nothing under OpenABL,
# where it is the card's own name. So look for conf.d/<driver>/<card name>.conf last, on any firmware.
ucm_conf="$stage/usr/share/alsa/ucm2/ucm.conf"
sed -i '/^\t*UseCasePath\.confd2 {$/,/^\t*}$/{
/^\t*}$/a\
				UseCasePath.confd3 {\
					Directory "conf.d/${var:Driver}"\
					File "${CardName}.conf"\
				}
}' "$ucm_conf"
[ "$(grep -c 'UseCasePath\.confd3 {' "$ucm_conf")" = 1 ] || {
  echo "ucm.conf has changed: no place found for the card-name lookup ($ucm_conf)" >&2
  exit 1
}
echo "  ALSA UCM: profiles are also found by the card's own name"
unset ucm_conf
