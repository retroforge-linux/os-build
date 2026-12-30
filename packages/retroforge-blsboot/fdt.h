/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * Just enough of the flattened devicetree format to tell which board a tree is for: its root
 * node's model and first compatible, as OpenABL's DtInspect reads them.
 */
#ifndef BLSBOOT_FDT_H
#define BLSBOOT_FDT_H

#include "Base/OablBase.h"

typedef struct {
  CHAR8 *Model;      // up to the first NUL, or NULL if the root has none
  CHAR8 *Compatible; // the first string, or NULL
} FDT_ROOT;

// The tree's totalsize if Fdt holds a whole, plausible tree in Size bytes, else 0.
UINTN
FdtTotalSize (
  IN CONST VOID *Fdt,
  IN UINTN       Size
);

// Reads the root's model and first compatible. Fails on a malformed tree.
BOOLEAN
FdtRoot (
  IN CONST VOID *Fdt,
  IN UINTN       Size,
  OUT FDT_ROOT  *Out
);

VOID
FdtRootFree (IN OUT FDT_ROOT *Root);

#endif
