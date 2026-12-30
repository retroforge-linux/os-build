/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * What OpenABL's Base/Memory.h leaves to the program: pool allocation on boot services, and the
 * memcpy family the compiler may call on its own in a freestanding build.
 */
#include "Base/Memory.h"

#include "rt.h"

EFI_SYSTEM_TABLE  *gST;
EFI_BOOT_SERVICES *gBS;

// Every allocation carries its size in front, so ResizePool can work like realloc. 128 bytes keep what
// follows on a cache line, as U-Boot's pool has it: its FAT driver reads into anything else one
// 512-byte sector at a time.
typedef struct {
  UINTN Size;
  UINTN Pad[15];
} POOL_HEAD;

VOID *
AllocatePool (IN UINTN Size)
{
  POOL_HEAD *Head = NULL;

  if (Size > MAX_UINTN - sizeof (POOL_HEAD) ||
      EFI_ERROR (gBS->AllocatePool (EfiLoaderData, sizeof (POOL_HEAD) + Size, (VOID **)&Head))) {
    return NULL;
  }
  Head->Size = Size;
  return Head + 1;
}

VOID
FreePool (IN VOID *Buffer OPTIONAL)
{
  if (Buffer) {
    gBS->FreePool ((POOL_HEAD *)Buffer - 1);
  }
}

VOID *
AllocateZeroArray (
  IN UINTN Count,
  IN UINTN Size
)
{
  VOID *Buffer;

  if (Size && Count > MAX_UINTN / Size) {
    return NULL;
  }
  Buffer = AllocatePool (Count * Size);
  if (Buffer) {
    ZeroMem (Buffer, Count * Size);
  }
  return Buffer;
}

VOID *
ResizePool (
  IN VOID *Buffer OPTIONAL,
  IN UINTN Size
)
{
  VOID *New;
  UINTN Old;

  if (!Buffer) {
    return AllocatePool (Size);
  }
  if (!Size) {
    FreePool (Buffer);
    return NULL;
  }
  Old = ((POOL_HEAD *)Buffer - 1)->Size;
  New = AllocatePool (Size);
  if (New) {
    CopyMem (New, Buffer, Old < Size ? Old : Size);
    FreePool (Buffer);
  }
  return New;
}

// The compiler emits calls to these for struct copies and large initialisers.

VOID *
memcpy (VOID *Dest, CONST VOID *Src, UINTN Length)
{
  UINT8       *D = Dest;
  CONST UINT8 *S = Src;

  while (Length--) {
    *D++ = *S++;
  }
  return Dest;
}

VOID *
memmove (VOID *Dest, CONST VOID *Src, UINTN Length)
{
  UINT8       *D = Dest;
  CONST UINT8 *S = Src;

  if (D < S) {
    while (Length--) {
      *D++ = *S++;
    }
  } else if (D > S) {
    D += Length;
    S += Length;
    while (Length--) {
      *--D = *--S;
    }
  }
  return Dest;
}

VOID *
memset (VOID *Dest, INT32 Value, UINTN Length)
{
  UINT8 *D = Dest;

  while (Length--) {
    *D++ = (UINT8)Value;
  }
  return Dest;
}

INT32
memcmp (CONST VOID *A, CONST VOID *B, UINTN Length)
{
  CONST UINT8 *X = A;
  CONST UINT8 *Y = B;

  for (; Length; Length--, X++, Y++) {
    if (*X != *Y) {
      return *X < *Y ? -1 : 1;
    }
  }
  return 0;
}
