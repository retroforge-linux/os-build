/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * What OpenABL's Base/Memory.h leaves to the program: pool allocation on boot services, CRC-32,
 * and the memcpy family the compiler may call on its own in a freestanding build.
 */
#include "Base/Memory.h"

#include "rt.h"

EFI_SYSTEM_TABLE  *gST;
EFI_BOOT_SERVICES *gBS;

// Every allocation carries its size in front, so ResizePool can work like realloc. 16 bytes keep
// the pool's alignment for what follows.
typedef struct {
  UINTN Size;
  UINTN Pad;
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

// The CRC32 instructions are optional in ARMv8.0; ID_AA64ISAR0_EL1 bits 19:16 say if this CPU has them.
STATIC BOOLEAN
HasCrc32 (VOID)
{
  UINT64 Isar0;

  __asm__ ("mrs %0, ID_AA64ISAR0_EL1" : "=r" (Isar0));
  return ((Isar0 >> 16) & 0xF) != 0;
}

__attribute__ ((target ("crc"))) STATIC UINT32
Crc32Hw (
  IN UINT32       Crc,
  IN CONST UINT8 *Bytes,
  IN UINTN        Length
)
{
  for (; Length >= 8; Length -= 8, Bytes += 8) {
    UINT64 Word;

    __builtin_memcpy (&Word, Bytes, sizeof (Word));
    Crc = __builtin_arm_crc32d (Crc, Word);
  }
  while (Length--) {
    Crc = __builtin_arm_crc32b (Crc, *Bytes++);
  }
  return Crc;
}

STATIC UINT32 mCrcTable[256];

UINT32
CalculateCrc32 (
  IN CONST VOID *Buffer,
  IN UINTN       Length
)
{
  CONST UINT8 *Bytes = Buffer;
  UINT32       Crc   = 0xFFFFFFFF;

  if (HasCrc32 ()) {
    return Crc32Hw (Crc, Bytes, Length) ^ 0xFFFFFFFF;
  }
  if (!mCrcTable[1]) {
    for (UINT32 N = 0; N < 256; N++) {
      UINT32 C = N;

      for (UINT32 K = 0; K < 8; K++) {
        C = (C & 1) ? 0xEDB88320 ^ (C >> 1) : C >> 1;
      }
      mCrcTable[N] = C;
    }
  }
  while (Length--) {
    Crc = mCrcTable[(Crc ^ *Bytes++) & 0xFF] ^ (Crc >> 8);
  }
  return Crc ^ 0xFFFFFFFF;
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
