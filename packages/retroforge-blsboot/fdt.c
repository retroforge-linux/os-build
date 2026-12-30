/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "fdt.h"

#include "Base/Buffer.h"
#include "Base/Memory.h"
#include "Base/Text.h"

#define FDT_MAGIC      0xd00dfeed
#define FDT_BEGIN_NODE 1
#define FDT_END_NODE   2
#define FDT_PROP       3
#define FDT_NOP        4
#define FDT_END        9
// A tree bigger than this is not a devicetree we would boot.
#define FDT_LIMIT      (16u << 20)

UINTN
FdtTotalSize (
  IN CONST VOID *Fdt,
  IN UINTN       Size
)
{
  CONST UINT8 *H = Fdt;
  UINT32       Total;

  if (!Fdt || Size < 40 || ReadBe32 (H) != FDT_MAGIC) {
    return 0;
  }
  Total = ReadBe32 (H + 4);
  // version 16 and 17 are the ones in use; 17 is compatible back to 16.
  if (Total < 40 || Total > Size || Total > FDT_LIMIT || ReadBe32 (H + 24) > 17 ||
      ReadBe32 (H + 20) < 16) {
    return 0;
  }
  return Total;
}

// A copy of the property value up to its first NUL, or all of it if it has none.
STATIC CHAR8 *
FirstString (
  IN CONST UINT8 *Value,
  IN UINTN        Len
)
{
  UINTN End = 0;

  while (End < Len && Value[End]) {
    End++;
  }
  return TextDup ((OABL_TEXT){(CONST CHAR8 *)Value, End});
}

// TRUE if the NUL-terminated Name, which has at most Max bytes left in the strings block, is Want.
STATIC BOOLEAN
NameIs (
  IN CONST CHAR8 *Name,
  IN UINTN        Max,
  IN CONST CHAR8 *Want
)
{
  UINTN Len = AsciiStrLen (Want);

  return Len < Max && CompareMem (Name, Want, Len + 1) == 0;
}

BOOLEAN
FdtRoot (
  IN CONST VOID *Fdt,
  IN UINTN       Size,
  OUT FDT_ROOT  *Out
)
{
  CONST UINT8 *H     = Fdt;
  UINTN        Total = FdtTotalSize (Fdt, Size);
  UINT32       Struct, Strings, StringsSize;
  UINTN        At;

  *Out = (FDT_ROOT){0};
  if (!Total) {
    return FALSE;
  }
  Struct      = ReadBe32 (H + 8);
  Strings     = ReadBe32 (H + 12);
  StringsSize = ReadBe32 (H + 32);
  if (!InBounds (Total, Strings, StringsSize) || Struct >= Total || (Struct & 3)) {
    return FALSE;
  }
  At = Struct;
  // The root node: a BEGIN_NODE with an empty name, padded to four bytes.
  while (InBounds (Total, At, 4) && ReadBe32 (H + At) == FDT_NOP) {
    At += 4;
  }
  if (!InBounds (Total, At, 8) || ReadBe32 (H + At) != FDT_BEGIN_NODE) {
    return FALSE;
  }
  At += 4;
  while (At < Total && H[At]) {
    At++;
  }
  At = AlignUp (At + 1, 4);
  // Its properties come before any child node.
  while (InBounds (Total, At, 4)) {
    UINT32       Token = ReadBe32 (H + At);
    UINT32       Len, NameOff;
    CONST CHAR8 *Name;
    UINTN        NameMax;

    if (Token == FDT_NOP) {
      At += 4;
      continue;
    }
    if (Token == FDT_BEGIN_NODE || Token == FDT_END_NODE || Token == FDT_END) {
      return TRUE;
    }
    if (Token != FDT_PROP) {
      break;
    }
    if (!InBounds (Total, At, 12)) {
      break;
    }
    Len     = ReadBe32 (H + At + 4);
    NameOff = ReadBe32 (H + At + 8);
    At += 12;
    if (!InBounds (Total, At, Len) || NameOff >= StringsSize) {
      break;
    }
    Name    = (CONST CHAR8 *)H + Strings + NameOff;
    NameMax = StringsSize - NameOff;
    if (!Out->Model && NameIs (Name, NameMax, "model")) {
      Out->Model = FirstString (H + At, Len);
    } else if (!Out->Compatible && NameIs (Name, NameMax, "compatible")) {
      Out->Compatible = FirstString (H + At, Len);
    }
    At = AlignUp (At + Len, 4);
  }
  FdtRootFree (Out);
  return FALSE;
}

VOID
FdtRootFree (IN OUT FDT_ROOT *Root)
{
  FreePool (Root->Model);
  FreePool (Root->Compatible);
  *Root = (FDT_ROOT){0};
}
