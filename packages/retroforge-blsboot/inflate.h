/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * A gzip (RFC 1952) member holding DEFLATE (RFC 1951) data, inflated whole: the kernel's own
 * Image.gz, which OpenABL inflates the same way before it starts the EFI stub.
 */
#ifndef BLSBOOT_INFLATE_H
#define BLSBOOT_INFLATE_H

#include "Base/OablBase.h"

// TRUE if Data starts like a gzip member with DEFLATE data.
BOOLEAN
GzipIs (
  IN CONST UINT8 *Data,
  IN UINTN        Size
);

// Inflates the one gzip member in Data, whose trailer is its last eight bytes, into a new pool
// buffer, and checks the trailer's size and CRC-32. On failure *Why says what was wrong.
BOOLEAN
GzipInflate (
  IN CONST UINT8   *Data,
  IN UINTN          Size,
  OUT UINT8       **Out,
  OUT UINTN        *OutSize,
  OUT CONST CHAR8 **Why
);

#endif
