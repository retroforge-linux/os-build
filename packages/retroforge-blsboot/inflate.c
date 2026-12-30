/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * The gzip container around the kernel. The DEFLATE data inside is libdeflate's to decode (MIT, built
 * from its release tarball beside this): its NEON loops unpack our 41 MB kernel in 0.2 s on a little
 * core, where a plain decoder took 0.7 s.
 */
#include "inflate.h"

#include "Base/Buffer.h"
#include "Base/Memory.h"
#include "libdeflate.h"

// The gzip header's flag bits.
#define FHCRC    0x02
#define FEXTRA   0x04
#define FNAME    0x08
#define FCOMMENT 0x10

BOOLEAN
GzipIs (
  IN CONST UINT8 *Data,
  IN UINTN        Size
)
{
  return Size >= 18 && Data[0] == 0x1f && Data[1] == 0x8b && Data[2] == 8;
}

// The offset of the DEFLATE data, past the header's optional fields, or 0 if they don't fit.
STATIC UINTN
Payload (
  IN CONST UINT8 *Data,
  IN UINTN        Size
)
{
  UINT8 Flags = Data[3];
  UINTN At    = 10;

  if (Flags & 0xE0) {
    return 0;
  }
  if (Flags & FEXTRA) {
    if (!InBounds (Size, At, 2) || !InBounds (Size, At + 2, ReadLe16 (Data + At))) {
      return 0;
    }
    At += 2 + ReadLe16 (Data + At);
  }
  for (UINT8 Field = FNAME; Field <= FCOMMENT; Field <<= 1) {
    if (Flags & Field) {
      while (At < Size && Data[At]) {
        At++;
      }
      At++;
    }
  }
  if (Flags & FHCRC) {
    At += 2;
  }
  return At + 8 <= Size ? At : 0;
}

STATIC VOID *
Allocate (size_t Size)
{
  return AllocatePool (Size);
}

STATIC VOID
Release (VOID *Buffer)
{
  FreePool (Buffer);
}

BOOLEAN
GzipInflate (
  IN CONST UINT8   *Data,
  IN UINTN          Size,
  OUT UINT8       **Out,
  OUT UINTN        *OutSize,
  OUT CONST CHAR8 **Why
)
{
  CONST struct libdeflate_options Options = {
    .sizeof_options = sizeof (Options), .malloc_func = Allocate, .free_func = Release};
  struct libdeflate_decompressor *Decoder;
  enum libdeflate_result          Result;
  UINT8                          *Image;
  UINTN                           At;
  size_t                          Length = 0;
  UINT32                          Crc, ISize;

  *Out     = NULL;
  *OutSize = 0;
  *Why     = NULL;
  if (!GzipIs (Data, Size)) {
    *Why = "not a gzip file";
    return FALSE;
  }
  At = Payload (Data, Size);
  if (!At) {
    *Why = "bad gzip header";
    return FALSE;
  }
  Crc     = ReadLe32 (Data + Size - 8);
  ISize   = ReadLe32 (Data + Size - 4);
  Decoder = libdeflate_alloc_decompressor_ex (&Options);
  if (!Decoder) {
    *Why = "out of memory";
    return FALSE;
  }
  Image = AllocatePool (ISize ? ISize : 1);
  if (!Image) {
    libdeflate_free_decompressor (Decoder);
    *Why = "out of memory for the inflated file";
    return FALSE;
  }
  Result = libdeflate_deflate_decompress (Decoder, Data + At, Size - 8 - At, Image, ISize, &Length);
  libdeflate_free_decompressor (Decoder);
  if (Result == LIBDEFLATE_INSUFFICIENT_SPACE) {
    *Why = "more data than the gzip trailer's size";
  } else if (Result != LIBDEFLATE_SUCCESS) {
    *Why = "corrupt or cut-off compressed data";
  } else if (Length != ISize) {
    *Why = "the inflated size isn't the one the gzip trailer gives";
  } else if (CalculateCrc32 (Image, Length) != Crc) {
    *Why = "CRC-32 mismatch: the file is corrupt";
  }
  if (*Why) {
    FreePool (Image);
    return FALSE;
  }
  *Out     = Image;
  *OutSize = Length;
  return TRUE;
}
