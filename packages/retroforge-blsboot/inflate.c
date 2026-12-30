/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * DEFLATE decoding after RFC 1951 and the structure of Mark Adler's puff.c, with a lookup table
 * for the short codes: a kernel is tens of megabytes, and decoding it a bit at a time would add
 * seconds to every boot.
 */
#include "inflate.h"

#include "Base/Buffer.h"
#include "Base/Memory.h"

#define MAXBITS   15
#define MAXLCODES 286
#define MAXDCODES 30
#define FIXLCODES 288
#define FAST_BITS 10

// The gzip header's flag bits.
#define FHCRC    0x02
#define FEXTRA   0x04
#define FNAME    0x08
#define FCOMMENT 0x10

typedef struct {
  UINT16 Count[MAXBITS + 1];
  UINT16 Symbol[FIXLCODES];
  // Indexed by the next FAST_BITS input bits: (symbol << 4) | code length, or 0 when the code is
  // longer than FAST_BITS (or those bits start no code) and the slow path decodes it.
  UINT16 Fast[1 << FAST_BITS];
} HUFF;

typedef struct {
  CONST UINT8 *In;
  UINTN        InLen;
  UINTN        InPos;
  UINT64       Bits;
  UINT32       Count;
  // Zero bytes fed in past the end of the input. The bit buffer reads ahead, so a few are normal
  // at the end; using them as data is a truncated stream.
  UINT32 Over;
  UINT8 *Out;
  UINTN  OutLen;
  UINTN  OutPos;
  HUFF   Lit, Dist, Lens, FixedLit, FixedDist;
  BOOLEAN FixedBuilt;
} STATE;

enum {
  OK = 0,
  ERR_FULL,       // more output than the trailer's size
  ERR_TRUNCATED,  // the input ended inside the stream
  ERR_STORED,     // a stored block's length check failed
  ERR_BLOCK,      // reserved block type
  ERR_CODES,      // bad Huffman code lengths
  ERR_SYMBOL,     // a code no table has, or a length/distance symbol out of range
  ERR_DISTANCE,   // a match reaching back before the output's start
};

STATIC CONST UINT16 mLenBase[29] = {
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258};
STATIC CONST UINT8 mLenExtra[29] = {
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0};
STATIC CONST UINT16 mDistBase[30] = {
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577};
STATIC CONST UINT8 mDistExtra[30] = {
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13};

STATIC inline VOID
Refill (IN OUT STATE *S)
{
  while (S->Count <= 56) {
    UINT64 Byte = 0;

    if (S->InPos < S->InLen) {
      Byte = S->In[S->InPos++];
    } else {
      S->Over++;
    }
    S->Bits |= Byte << S->Count;
    S->Count += 8;
  }
}

STATIC inline UINT32
GetBits (
  IN OUT STATE *S,
  IN UINT32     N
)
{
  UINT32 Value;

  if (S->Count < N) {
    Refill (S);
  }
  Value = (UINT32)(S->Bits & ((1ULL << N) - 1));
  S->Bits >>= N;
  S->Count -= N;
  return Value;
}

// Bytes of input the decoder has used past the end. Each pass of a loop checks it, so garbage
// past a truncated stream can't keep it decoding.
STATIC inline BOOLEAN
Overrun (IN CONST STATE *S)
{
  return S->Over > S->Count / 8;
}

// Builds the canonical code of Lengths[0..N). Returns 0 for a complete code, a positive number for
// an incomplete one and a negative one for an over-subscribed one, as puff's construct().
STATIC INT32
Build (
  OUT HUFF        *H,
  IN CONST UINT8  *Lengths,
  IN UINT32        N
)
{
  UINT16 Offs[MAXBITS + 1];
  UINT32 Next[MAXBITS + 1];
  INT32  Left = 1;
  UINT32 Code = 0;

  ZeroMem (H, sizeof (*H));
  for (UINT32 Sym = 0; Sym < N; Sym++) {
    H->Count[Lengths[Sym]]++;
  }
  if (H->Count[0] == N) {
    return 0;
  }
  for (UINT32 Len = 1; Len <= MAXBITS; Len++) {
    Left <<= 1;
    Left -= H->Count[Len];
    if (Left < 0) {
      return Left;
    }
  }
  Offs[1] = 0;
  for (UINT32 Len = 1; Len < MAXBITS; Len++) {
    Offs[Len + 1] = Offs[Len] + H->Count[Len];
  }
  for (UINT32 Sym = 0; Sym < N; Sym++) {
    if (Lengths[Sym]) {
      H->Symbol[Offs[Lengths[Sym]]++] = (UINT16)Sym;
    }
  }
  // First code of each length, then the fast table: a code's bits arrive first bit first, so the
  // index is the code reversed, with every value of the bits after it.
  Next[1] = 0;
  for (UINT32 Len = 1; Len < MAXBITS; Len++) {
    Code      = (Code + H->Count[Len]) << 1;
    Next[Len + 1] = Code;
  }
  for (UINT32 Sym = 0; Sym < N; Sym++) {
    UINT32 Len = Lengths[Sym];
    UINT32 C, Rev = 0;

    if (!Len) {
      continue;
    }
    C = Next[Len]++;
    if (Len > FAST_BITS) {
      continue;
    }
    for (UINT32 Bit = 0; Bit < Len; Bit++) {
      Rev = (Rev << 1) | ((C >> Bit) & 1);
    }
    for (UINT32 Index = Rev; Index < (1u << FAST_BITS); Index += 1u << Len) {
      H->Fast[Index] = (UINT16)((Sym << 4) | Len);
    }
  }
  return Left;
}

// Decodes one symbol, or returns -1 if the bits start no code.
STATIC INT32
Decode (
  IN OUT STATE    *S,
  IN CONST HUFF   *H
)
{
  UINT16 Entry;
  INT32  Code = 0, First = 0, Index = 0;
  UINT64 Bits;

  if (S->Count < MAXBITS) {
    Refill (S);
  }
  Entry = H->Fast[S->Bits & ((1u << FAST_BITS) - 1)];
  if (Entry) {
    S->Bits >>= Entry & 15;
    S->Count -= Entry & 15;
    return Entry >> 4;
  }
  Bits = S->Bits;
  for (UINT32 Len = 1; Len <= MAXBITS; Len++) {
    INT32 Count = H->Count[Len];

    Code |= (INT32)(Bits & 1);
    Bits >>= 1;
    if (Code - Count < First) {
      S->Bits >>= Len;
      S->Count -= Len;
      return H->Symbol[Index + (Code - First)];
    }
    Index += Count;
    First += Count;
    First <<= 1;
    Code <<= 1;
  }
  return -1;
}

STATIC INT32
Codes (
  IN OUT STATE  *S,
  IN CONST HUFF *Lit,
  IN CONST HUFF *Dist
)
{
  for (;;) {
    INT32 Sym = Decode (S, Lit);

    if (Sym < 0 || Overrun (S)) {
      return Sym < 0 ? ERR_SYMBOL : ERR_TRUNCATED;
    }
    if (Sym < 256) {
      if (S->OutPos >= S->OutLen) {
        return ERR_FULL;
      }
      S->Out[S->OutPos++] = (UINT8)Sym;
    } else if (Sym == 256) {
      return OK;
    } else {
      UINTN        Len, Distance;
      UINT8       *To;
      CONST UINT8 *From;

      Sym -= 257;
      if (Sym >= 29) {
        return ERR_SYMBOL;
      }
      Len = mLenBase[Sym] + GetBits (S, mLenExtra[Sym]);
      Sym = Decode (S, Dist);
      if (Sym < 0 || Sym >= 30) {
        return ERR_SYMBOL;
      }
      Distance = mDistBase[Sym] + GetBits (S, mDistExtra[Sym]);
      if (Distance > S->OutPos) {
        return ERR_DISTANCE;
      }
      if (Len > S->OutLen - S->OutPos) {
        return ERR_FULL;
      }
      To   = S->Out + S->OutPos;
      From = To - Distance;
      S->OutPos += Len;
      // Forward, a byte at a time: a match may overlap the bytes it writes.
      while (Len--) {
        *To++ = *From++;
      }
    }
  }
}

STATIC INT32
Stored (IN OUT STATE *S)
{
  UINT32 Len, NLen;
  UINTN  Buffered;

  // To the byte boundary, then LEN and its complement.
  S->Bits >>= S->Count & 7;
  S->Count -= S->Count & 7;
  Len  = GetBits (S, 16);
  NLen = GetBits (S, 16);
  if (Len != (~NLen & 0xFFFF)) {
    return ERR_STORED;
  }
  if (Len > S->OutLen - S->OutPos) {
    return ERR_FULL;
  }
  // The bit buffer holds whole bytes now, the last S->Over of them past the input's end.
  Buffered = S->Count / 8 > S->Over ? S->Count / 8 - S->Over : 0;
  if (Len > Buffered + (S->InLen - S->InPos)) {
    return ERR_TRUNCATED;
  }
  while (Len && S->Count >= 8) {
    S->Out[S->OutPos++] = (UINT8)S->Bits;
    S->Bits >>= 8;
    S->Count -= 8;
    Len--;
  }
  if (Len) {
    CopyMem (S->Out + S->OutPos, S->In + S->InPos, Len);
    S->InPos += Len;
    S->OutPos += Len;
  }
  return OK;
}

STATIC INT32
Fixed (IN OUT STATE *S)
{
  if (!S->FixedBuilt) {
    UINT8  Lengths[FIXLCODES];
    UINT32 Sym = 0;

    for (; Sym < 144; Sym++) {
      Lengths[Sym] = 8;
    }
    for (; Sym < 256; Sym++) {
      Lengths[Sym] = 9;
    }
    for (; Sym < 280; Sym++) {
      Lengths[Sym] = 7;
    }
    for (; Sym < FIXLCODES; Sym++) {
      Lengths[Sym] = 8;
    }
    Build (&S->FixedLit, Lengths, FIXLCODES);
    for (Sym = 0; Sym < MAXDCODES; Sym++) {
      Lengths[Sym] = 5;
    }
    Build (&S->FixedDist, Lengths, MAXDCODES);
    S->FixedBuilt = TRUE;
  }
  return Codes (S, &S->FixedLit, &S->FixedDist);
}

STATIC INT32
Dynamic (IN OUT STATE *S)
{
  STATIC CONST UINT8 Order[19] = {16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15};
  UINT8  Lengths[MAXLCODES + MAXDCODES];
  UINT32 NLen, NDist, NCode, Index;
  INT32  Err;

  NLen  = GetBits (S, 5) + 257;
  NDist = GetBits (S, 5) + 1;
  NCode = GetBits (S, 4) + 4;
  if (NLen > MAXLCODES || NDist > MAXDCODES) {
    return ERR_CODES;
  }
  ZeroMem (Lengths, sizeof (Lengths));
  for (Index = 0; Index < NCode; Index++) {
    Lengths[Order[Index]] = (UINT8)GetBits (S, 3);
  }
  if (Build (&S->Lens, Lengths, 19) != 0) {
    return ERR_CODES;
  }
  Index = 0;
  while (Index < NLen + NDist) {
    INT32 Sym = Decode (S, &S->Lens);
    UINT8 Len = 0;

    if (Sym < 0 || Overrun (S)) {
      return Sym < 0 ? ERR_CODES : ERR_TRUNCATED;
    }
    if (Sym < 16) {
      Lengths[Index++] = (UINT8)Sym;
      continue;
    }
    if (Sym == 16) {
      if (!Index) {
        return ERR_CODES;
      }
      Len = Lengths[Index - 1];
      Sym = 3 + (INT32)GetBits (S, 2);
    } else if (Sym == 17) {
      Sym = 3 + (INT32)GetBits (S, 3);
    } else {
      Sym = 11 + (INT32)GetBits (S, 7);
    }
    if (Index + (UINT32)Sym > NLen + NDist) {
      return ERR_CODES;
    }
    while (Sym--) {
      Lengths[Index++] = Len;
    }
  }
  // Without an end-of-block code no block could end. An incomplete code is only allowed when it
  // has a single code of one bit, as puff allows.
  if (!Lengths[256]) {
    return ERR_CODES;
  }
  Err = Build (&S->Lit, Lengths, NLen);
  if (Err && (Err < 0 || NLen != (UINT32)S->Lit.Count[0] + S->Lit.Count[1])) {
    return ERR_CODES;
  }
  Err = Build (&S->Dist, Lengths + NLen, NDist);
  if (Err && (Err < 0 || NDist != (UINT32)S->Dist.Count[0] + S->Dist.Count[1])) {
    return ERR_CODES;
  }
  return Codes (S, &S->Lit, &S->Dist);
}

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

BOOLEAN
GzipInflate (
  IN CONST UINT8   *Data,
  IN UINTN          Size,
  OUT UINT8       **Out,
  OUT UINTN        *OutSize,
  OUT CONST CHAR8 **Why
)
{
  STATE *S;
  UINTN  At;
  UINT32 Crc, ISize;
  INT32  Err  = OK;
  BOOLEAN Last = FALSE;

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
  Crc   = ReadLe32 (Data + Size - 8);
  ISize = ReadLe32 (Data + Size - 4);
  S     = AllocateZeroPool (sizeof (*S));
  if (!S) {
    *Why = "out of memory";
    return FALSE;
  }
  S->In     = Data + At;
  S->InLen  = Size - 8 - At;
  S->OutLen = ISize;
  S->Out    = AllocatePool (ISize ? ISize : 1);
  if (!S->Out) {
    FreePool (S);
    *Why = "out of memory for the inflated file";
    return FALSE;
  }
  while (!Last && Err == OK) {
    UINT32 Type;

    Last = (BOOLEAN)GetBits (S, 1);
    Type = GetBits (S, 2);
    if (Type == 0) {
      Err = Stored (S);
    } else if (Type == 1) {
      Err = Fixed (S);
    } else if (Type == 2) {
      Err = Dynamic (S);
    } else {
      Err = ERR_BLOCK;
    }
    if (Err == OK && Overrun (S)) {
      Err = ERR_TRUNCATED;
    }
  }
  if (Err == OK && S->OutPos != ISize) {
    *Why = "the inflated size isn't the one the gzip trailer gives";
  } else if (Err == OK && CalculateCrc32 (S->Out, S->OutPos) != Crc) {
    *Why = "CRC-32 mismatch: the file is corrupt";
  } else if (Err != OK) {
    *Why = Err == ERR_FULL      ? "more data than the gzip trailer's size"
           : Err == ERR_TRUNCATED ? "the file ends inside the compressed data"
                                  : "corrupt compressed data";
  }
  if (*Why) {
    FreePool (S->Out);
    FreePool (S);
    return FALSE;
  }
  *Out     = S->Out;
  *OutSize = S->OutPos;
  FreePool (S);
  return TRUE;
}
