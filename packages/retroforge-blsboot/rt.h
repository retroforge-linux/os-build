/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef BLSBOOT_RT_H
#define BLSBOOT_RT_H

#include "efi.h"

// Set by efi_main before anything else runs.
extern EFI_SYSTEM_TABLE  *gST;
extern EFI_BOOT_SERVICES *gBS;

#endif
