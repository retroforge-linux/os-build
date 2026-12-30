/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * blsboot - boots Boot Loader Specification entries the way OpenABL does, on firmware that can
 * only start \EFI\BOOT\BOOTAA64.EFI.
 *
 * OpenABL reads \loader\entries off every FAT partition of the boot disk and ranks them as one
 * list, so retroforge keeps each slot's entry, kernel, initramfs and DTBs on that slot's own
 * partition (boot-a, boot-b) and loader.conf on the ESP. Stock systemd-boot reads only the ESP
 * and one XBOOTLDR partition, so it cannot boot that disk; this program can. It is started from
 * the ESP, and does what OpenABL does with the same files:
 *
 *  - every FAT partition on its own disk is searched for Type #1 entries, ranked together in
 *    systemd-boot's order (OpenABL's Core/Bls.c, compiled in unchanged);
 *  - the default is the first entry with tries left that matches the first loader.conf on the
 *    disk that names one, else the first with tries left, else the first; the rest follow in
 *    order, so a slot that fails to start falls through to the other;
 *  - a counted entry is renamed before it boots (retroforge-a+3.conf -> retroforge-a+2-1.conf).
 *    U-Boot's FAT driver refuses renames, so there the entry is written under the new name and
 *    the old file deleted after;
 *  - the kernel is inflated when it is gzip (the plain Image.gz retroforge ships) and started
 *    through LoadImage, with the entry's options as its command line and its initrds served
 *    through the LINUX_EFI_INITRD_MEDIA LoadFile2 handle;
 *  - the devicetree is the entry's own `devicetree` if it has one, else, where OpenABL takes its
 *    Device model setting, the .dtb on the entry's partition (\boot\grub, \dtbs, \dtbs\qcom, \dtb,
 *    \dtb\qcom, OpenABL's folders, in its order) whose root model is the model of the tree the
 *    firmware installed, else one whose first compatible is that tree's first compatible. The
 *    firmware's fix-ups (EFI_DT_FIXUP_PROTOCOL) are applied to it. With no match the firmware's
 *    own tree stays.
 *
 * Not done: UKIs in \EFI\Linux, extlinux.conf, devicetree overlays, a menu, the loader.conf
 * timeout, and the Boot Loader Interface EFI variables. retroforge uses none of them.
 *
 * It prints nothing unless something fails, so it leaves the firmware's splash alone. A file
 * \loader\blsboot-verbose on the partition it was started from turns on a log of each step, and a
 * five-second pause before the kernel starts so the log can be read.
 */
#include "Base/Buffer.h"
#include "Base/Memory.h"
#include "Base/Print.h"
#include "Base/Text.h"
#include "Core/Bls.h"
#include "Core/BootEntry.h"

#include "efi.h"
#include "fdt.h"
#include "inflate.h"
#include "rt.h"

// Size limits for what is read whole.
#define TEXT_LIMIT   (64u << 10)
#define DTB_LIMIT    (8u << 20)
#define FILE_LIMIT   (512u << 20)
#define VERBOSE_FILE "\\loader\\blsboot-verbose"

#define SECONDS(n) ((UINTN)(n) * 1000 * 1000)

STATIC EFI_GUID mLoadedImageGuid = EFI_LOADED_IMAGE_PROTOCOL_GUID;
STATIC EFI_GUID mDevicePathGuid  = EFI_DEVICE_PATH_PROTOCOL_GUID;
STATIC EFI_GUID mFsGuid          = EFI_SIMPLE_FILE_SYSTEM_PROTOCOL_GUID;
STATIC EFI_GUID mFileInfoGuid    = EFI_FILE_INFO_GUID;
STATIC EFI_GUID mLoadFile2Guid   = EFI_LOAD_FILE2_PROTOCOL_GUID;
STATIC EFI_GUID mDtbGuid         = EFI_DTB_TABLE_GUID;
STATIC EFI_GUID mDtFixupGuid     = EFI_DT_FIXUP_PROTOCOL_GUID;
STATIC EFI_GUID mInitrdMediaGuid = LINUX_EFI_INITRD_MEDIA_GUID;

STATIC EFI_HANDLE mImage;
STATIC BOOLEAN    mVerbose;
// The root of the tree the firmware installed, which names the board.
STATIC FDT_ROOT mFirmwareTree;

// --- the console --------------------------------------------------------------------------------

STATIC VOID
PrintLine (IN CONST CHAR8 *Text)
{
  CHAR8  *Line;
  UINT16 *Wide;

  if (!gST->ConOut) {
    return;
  }
  Line = SPrintAlloc ("blsboot: %s\r\n", Text);
  Wide = Line ? Utf16FromStr (Line) : NULL;
  if (Wide) {
    gST->ConOut->OutputString (gST->ConOut, Wide);
  }
  FreePool (Wide);
  FreePool (Line);
}

STATIC VOID
VPrintLine (
  IN CONST CHAR8 *Format,
  IN va_list      Args
)
{
  CHAR8 *Text = VSPrintAlloc (Format, Args);

  if (Text) {
    PrintLine (Text);
  }
  FreePool (Text);
}

// What went wrong: always shown.
STATIC VOID __attribute__ ((format (printf, 1, 2)))
Warn (IN CONST CHAR8 *Format, ...)
{
  va_list Args;

  va_start (Args, Format);
  VPrintLine (Format, Args);
  va_end (Args);
}

// Each step: shown in verbose mode only.
STATIC VOID __attribute__ ((format (printf, 1, 2)))
Log (IN CONST CHAR8 *Format, ...)
{
  va_list Args;

  if (!mVerbose) {
    return;
  }
  va_start (Args, Format);
  VPrintLine (Format, Args);
  va_end (Args);
}

// --- device paths ------------------------------------------------------------------------------

STATIC UINTN
NodeLength (IN CONST EFI_DEVICE_PATH_PROTOCOL *Node)
{
  return (UINTN)Node->Length[0] | ((UINTN)Node->Length[1] << 8);
}

// The bytes of Path before its end node, or 0 if it is malformed.
STATIC UINTN
PathLength (IN CONST EFI_DEVICE_PATH_PROTOCOL *Path)
{
  CONST UINT8 *At = (CONST UINT8 *)Path;
  UINTN        Len;

  for (UINTN Total = 0; Total < (1u << 16);) {
    CONST EFI_DEVICE_PATH_PROTOCOL *Node = (CONST EFI_DEVICE_PATH_PROTOCOL *)(At + Total);

    if (Node->Type == DP_TYPE_END && Node->SubType == DP_END_ENTIRE) {
      return Total;
    }
    Len = NodeLength (Node);
    if (Len < 4) {
      return 0;
    }
    Total += Len;
  }
  return 0;
}

// The bytes of Path before its last HD() node: the path of the disk the partition is on. FALSE
// if it has no HD() node.
STATIC BOOLEAN
DiskPrefix (
  IN CONST EFI_DEVICE_PATH_PROTOCOL *Path,
  OUT UINTN                         *Prefix
)
{
  CONST UINT8 *At    = (CONST UINT8 *)Path;
  UINTN        Total = PathLength (Path);
  BOOLEAN      Found = FALSE;

  for (UINTN Offset = 0; Offset < Total; Offset += NodeLength ((CONST VOID *)(At + Offset))) {
    CONST EFI_DEVICE_PATH_PROTOCOL *Node = (CONST VOID *)(At + Offset);

    if (Node->Type == DP_TYPE_MEDIA && Node->SubType == DP_MEDIA_HARD_DRIVE) {
      *Prefix = Offset;
      Found   = TRUE;
    }
  }
  return Found;
}

STATIC EFI_DEVICE_PATH_PROTOCOL *
HandlePath (IN EFI_HANDLE Handle)
{
  EFI_DEVICE_PATH_PROTOCOL *Path = NULL;

  if (!Handle || EFI_ERROR (gBS->HandleProtocol (Handle, &mDevicePathGuid, (VOID **)&Path))) {
    return NULL;
  }
  return Path && PathLength (Path) ? Path : NULL;
}

// Device, then FilePath(Path), then the end: the path LoadImage records for a file.
STATIC EFI_DEVICE_PATH_PROTOCOL *
FilePathOn (
  IN CONST EFI_DEVICE_PATH_PROTOCOL *Device,
  IN CONST CHAR8                    *Path
)
{
  UINTN    DevLen = PathLength (Device);
  UINTN    Units  = 0;
  UINT16  *Wide   = Utf16FromText (TextOf (Path), &Units);
  UINTN    NodeLen;
  UINT8   *Out;

  if (!Wide) {
    return NULL;
  }
  NodeLen = 4 + (Units + 1) * 2;
  Out     = NodeLen < (1u << 16) ? AllocateZeroPool (DevLen + NodeLen + 4) : NULL;
  if (Out) {
    CopyMem (Out, Device, DevLen);
    Out[DevLen]     = DP_TYPE_MEDIA;
    Out[DevLen + 1] = DP_MEDIA_FILE_PATH;
    Out[DevLen + 2] = (UINT8)NodeLen;
    Out[DevLen + 3] = (UINT8)(NodeLen >> 8);
    CopyMem (Out + DevLen + 4, Wide, (Units + 1) * 2);
    Out[DevLen + NodeLen]     = DP_TYPE_END;
    Out[DevLen + NodeLen + 1] = DP_END_ENTIRE;
    Out[DevLen + NodeLen + 2] = 4;
  }
  FreePool (Wide);
  return (EFI_DEVICE_PATH_PROTOCOL *)Out;
}

// --- files -------------------------------------------------------------------------------------

STATIC EFI_FILE_PROTOCOL *
OpenPath (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Path,
  IN UINT64       Mode
)
{
  EFI_SIMPLE_FILE_SYSTEM_PROTOCOL *Volume = NULL;
  EFI_FILE_PROTOCOL               *Root   = NULL;
  EFI_FILE_PROTOCOL               *File   = NULL;
  UINT16                          *Wide;
  EFI_STATUS                       Status;

  if (EFI_ERROR (gBS->HandleProtocol (Fs, &mFsGuid, (VOID **)&Volume)) ||
      EFI_ERROR (Volume->OpenVolume (Volume, &Root))) {
    return NULL;
  }
  Wide = Utf16FromStr (Path);
  Status = Wide ? Root->Open (Root, &File, (CHAR16 *)Wide, Mode, 0) : EFI_OUT_OF_RESOURCES;
  FreePool (Wide);
  Root->Close (Root);
  return EFI_ERROR (Status) ? NULL : File;
}

// The file's EFI_FILE_INFO, or NULL. Caller frees.
STATIC EFI_FILE_INFO *
InfoOf (IN EFI_FILE_PROTOCOL *File)
{
  UINTN          Size = sizeof (EFI_FILE_INFO) + 256;
  EFI_FILE_INFO *Info = AllocatePool (Size);
  EFI_STATUS     Status;

  if (!Info) {
    return NULL;
  }
  Status = File->GetInfo (File, &mFileInfoGuid, &Size, Info);
  if (Status == EFI_BUFFER_TOO_SMALL) {
    FreePool (Info);
    Info   = AllocatePool (Size);
    Status = Info ? File->GetInfo (File, &mFileInfoGuid, &Size, Info) : EFI_OUT_OF_RESOURCES;
  }
  if (EFI_ERROR (Status)) {
    FreePool (Info);
    return NULL;
  }
  return Info;
}

// Reads the whole file into Out, with a NUL after it. Fails on a directory or past Limit.
STATIC BOOLEAN
ReadFile (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Path,
  IN UINTN        Limit,
  OUT OABL_BUFFER *Out
)
{
  EFI_FILE_PROTOCOL *File = OpenPath (Fs, Path, EFI_FILE_MODE_READ);
  EFI_FILE_INFO     *Info;
  UINTN              Size, Done = 0;
  BOOLEAN            Ok = FALSE;

  *Out = (OABL_BUFFER){0};
  if (!File) {
    return FALSE;
  }
  Info = InfoOf (File);
  if (Info && !(Info->Attribute & EFI_FILE_DIRECTORY) && Info->FileSize <= Limit &&
      BufferReserve (Out, (UINTN)Info->FileSize + 1)) {
    Size = (UINTN)Info->FileSize;
    Ok   = TRUE;
    while (Ok && Done < Size) {
      UINTN Chunk = Size - Done;

      // Some FAT drivers balk at one huge read.
      if (Chunk > (16u << 20)) {
        Chunk = 16u << 20;
      }
      Ok = !EFI_ERROR (File->Read (File, &Chunk, Out->Data + Done)) && Chunk;
      Done += Chunk;
    }
    if (Ok) {
      Out->Data[Size] = 0;
      Out->Len        = Size;
    }
  }
  FreePool (Info);
  File->Close (File);
  if (!Ok) {
    BufferFree (Out);
  }
  return Ok;
}

STATIC CHAR8 *
ReadText (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Path
)
{
  OABL_BUFFER Data;

  return ReadFile (Fs, Path, TEXT_LIMIT, &Data) ? (CHAR8 *)Data.Data : NULL;
}

STATIC BOOLEAN
Exists (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Path
)
{
  EFI_FILE_PROTOCOL *File = OpenPath (Fs, Path, EFI_FILE_MODE_READ);

  if (File) {
    File->Close (File);
  }
  return File != NULL;
}

typedef struct {
  CHAR8  *Name;
  BOOLEAN IsDir;
} DIR_ENTRY;

typedef struct OABL_VEC (DIR_ENTRY) DIR_LIST;

STATIC VOID
DirFree (IN OUT DIR_LIST *List)
{
  for (UINTN Index = 0; Index < List->Count; Index++) {
    FreePool (List->Items[Index].Name);
  }
  VecFree (List);
}

// The names in a folder, in the order the filesystem gives them, without . and ..
STATIC VOID
ListDir (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Path,
  OUT DIR_LIST   *Out
)
{
  EFI_FILE_PROTOCOL *Dir  = OpenPath (Fs, Path, EFI_FILE_MODE_READ);
  UINTN              Cap  = sizeof (EFI_FILE_INFO) + 512;
  EFI_FILE_INFO     *Info = Dir ? AllocatePool (Cap) : NULL;

  *Out = (DIR_LIST){0};
  while (Info) {
    UINTN      Size   = Cap;
    EFI_STATUS Status = Dir->Read (Dir, &Size, Info);
    CHAR8     *Name;

    if (Status == EFI_BUFFER_TOO_SMALL) {
      FreePool (Info);
      Cap  = Size;
      Info = AllocatePool (Cap);
      continue;
    }
    if (EFI_ERROR (Status) || !Size) {
      break;
    }
    Name = Utf16ToStr ((CONST UINT16 *)Info->FileName);
    if (!Name || AsciiStrEq (Name, ".") || AsciiStrEq (Name, "..") ||
        !VecPush (Out, (DIR_ENTRY){Name, (Info->Attribute & EFI_FILE_DIRECTORY) != 0})) {
      FreePool (Name);
    }
  }
  FreePool (Info);
  if (Dir) {
    Dir->Close (Dir);
  }
}

// Deletes Path. FALSE if it is still there.
STATIC BOOLEAN
Delete (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Path
)
{
  EFI_FILE_PROTOCOL *File = OpenPath (Fs, Path, EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE);

  // A file that won't delete answers EFI_WARN_DELETE_FAILURE, which isn't an error.
  return !File || File->Delete (File) == EFI_SUCCESS;
}

// Renames by copying, for firmware whose SetInfo won't rename (U-Boot answers
// EFI_ACCESS_DENIED): writes the contents under the new name, then deletes the old file. The old
// file stays until the new one is whole, so a power cut leaves the entry under its old name, or
// under both, never under neither. On failure only the old name is left, as if SetInfo had said no.
STATIC EFI_STATUS
RenameByCopy (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Path,
  IN CONST CHAR8 *NewPath
)
{
  OABL_BUFFER        Data;
  EFI_FILE_PROTOCOL *File;
  EFI_STATUS         Status;
  UINTN              Size;

  if (!ReadFile (Fs, Path, TEXT_LIMIT, &Data)) {
    return EFI_NOT_FOUND;
  }
  // A copy that a power cut left half written goes first: writing over it could keep its tail.
  if (!Delete (Fs, NewPath)) {
    BufferFree (&Data);
    return EFI_ACCESS_DENIED;
  }
  File   = OpenPath (Fs, NewPath, EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE | EFI_FILE_MODE_CREATE);
  Status = File ? EFI_SUCCESS : EFI_ACCESS_DENIED;
  if (File) {
    Size   = Data.Len;
    Status = File->Write (File, &Size, Data.Data);
    if (!EFI_ERROR (Status) && Size != Data.Len) {
      Status = EFI_VOLUME_FULL;
    }
    if (!EFI_ERROR (Status)) {
      Status = File->Flush (File);
    }
    File->Close (File);
  }
  BufferFree (&Data);
  if (!EFI_ERROR (Status) && !Delete (Fs, Path)) {
    Status = EFI_ACCESS_DENIED;
  }
  if (EFI_ERROR (Status)) {
    Delete (Fs, NewPath);
  }
  return Status;
}

// Renames Path, keeping its folder, as boot counting does. Name is the new file name only.
STATIC EFI_STATUS
Rename (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Path,
  IN CONST CHAR8 *Name
)
{
  EFI_FILE_PROTOCOL *File = OpenPath (Fs, Path, EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE);
  EFI_FILE_INFO     *Old, *New;
  UINTN              Units = 0, Size, Slash;
  UINT16            *Wide;
  EFI_STATUS         Status;

  if (!File) {
    return EFI_NOT_FOUND;
  }
  Old  = InfoOf (File);
  Wide = Utf16FromText (TextOf (Name), &Units);
  // The header and the new name with its NUL, padded to eight bytes.
  Size = AlignUp (sizeof (EFI_FILE_INFO) + (Units + 1) * 2, 8);
  New  = Old && Wide ? AllocateZeroPool (Size) : NULL;
  if (!New) {
    Status = EFI_OUT_OF_RESOURCES;
  } else {
    CopyMem (New, Old, sizeof (EFI_FILE_INFO));
    New->Size = Size;
    CopyMem (New->FileName, Wide, (Units + 1) * 2);
    Status = File->SetInfo (File, &mFileInfoGuid, Size, New);
    if (!EFI_ERROR (Status)) {
      Status = File->Flush (File);
    }
  }
  FreePool (New);
  FreePool (Wide);
  FreePool (Old);
  File->Close (File);
  if ((Status == EFI_ACCESS_DENIED || Status == EFI_UNSUPPORTED) &&
      TextFindLastChar (TextOf (Path), '\\', &Slash)) {
    OABL_STRING NewPath = {0};

    StringAppendText (&NewPath, TextSub (TextOf (Path), 0, Slash + 1));
    StringAppend (&NewPath, Name);
    Status = NewPath.Failed ? EFI_OUT_OF_RESOURCES : RenameByCopy (Fs, Path, StringGet (&NewPath));
    if (!EFI_ERROR (Status)) {
      Log ("boot counting: the firmware can't rename; copied the entry instead");
    }
    StringFree (&NewPath);
  }
  return Status;
}

// --- the disk's entries ------------------------------------------------------------------------

typedef struct {
  EFI_HANDLE                Fs;
  EFI_DEVICE_PATH_PROTOCOL *Path;
  // loader.conf's default pattern, or NULL.
  CHAR8          *LoaderDefault;
  BOOT_ENTRY_LIST Entries;
} VOLUME;

typedef struct OABL_VEC (VOLUME) VOLUMES;

typedef struct {
  UINTN Volume;
  UINTN Entry;
} REF;

typedef struct OABL_VEC (REF) REFS;

STATIC VOID
ScanVolume (IN OUT VOLUME *V)
{
  DIR_LIST List;
  CHAR8   *Conf;

  ListDir (V->Fs, BLS_ENTRIES_DIR, &List);
  for (UINTN Index = 0; Index < List.Count; Index++) {
    CONST CHAR8 *Name = List.Items[Index].Name;
    CHAR8       *Path, *Text;
    BOOT_ENTRY   Entry;

    if (List.Items[Index].IsDir || !TextEndsWithNoCase (TextOf (Name), ".conf")) {
      continue;
    }
    Path = SPrintAlloc ("%s\\%s", BLS_ENTRIES_DIR, Name);
    Text = Path ? ReadText (V->Fs, Path) : NULL;
    if (Text && BlsType1Entry (Name, TextOf (Text), BLS_ARCH, &Entry)) {
      if (!VecPush (&V->Entries, Entry)) {
        BootEntryFree (&Entry);
      }
    } else if (Text) {
      Log ("%s: skipped (another architecture, or nothing to start)", Path);
    }
    FreePool (Text);
    FreePool (Path);
  }
  DirFree (&List);
  Conf = ReadText (V->Fs, BLS_LOADER_CONF);
  if (Conf) {
    V->LoaderDefault = BlsLoaderConfDefault (TextOf (Conf));
  }
  FreePool (Conf);
}

// The FAT volumes on the disk this program was started from, in firmware order, scanned. When
// that disk is unknown (started from memory), the disk of the first volume with any entry.
STATIC VOID
ScanDisk (OUT VOLUMES *Out)
{
  EFI_LOADED_IMAGE_PROTOCOL *Self    = NULL;
  EFI_DEVICE_PATH_PROTOCOL  *Own     = NULL;
  EFI_HANDLE                *Handles = NULL;
  UINTN                      Count   = 0;
  VOLUMES                    All     = {0};
  UINTN                      DiskLen = 0;
  CONST UINT8               *Disk    = NULL;

  *Out = (VOLUMES){0};
  if (!EFI_ERROR (gBS->HandleProtocol (mImage, &mLoadedImageGuid, (VOID **)&Self)) && Self) {
    Own = HandlePath (Self->DeviceHandle);
  }
  if (Own && DiskPrefix (Own, &DiskLen)) {
    Disk = (CONST UINT8 *)Own;
  }
  if (EFI_ERROR (gBS->LocateHandleBuffer (ByProtocol, &mFsGuid, NULL, &Count, &Handles))) {
    return;
  }
  for (UINTN Index = 0; Index < Count; Index++) {
    VOLUME V = {.Fs = Handles[Index], .Path = HandlePath (Handles[Index])};

    if (V.Path && VecPush (&All, V)) {
      continue;
    }
  }
  gBS->FreePool (Handles);
  for (UINTN Index = 0; Index < All.Count; Index++) {
    VOLUME *V = &All.Items[Index];
    UINTN   Len;
    BOOLEAN Mine;

    if (Disk) {
      Mine = DiskPrefix (V->Path, &Len) && Len == DiskLen && CompareMem (V->Path, Disk, Len) == 0;
    } else if (Own) {
      // A disk without partitions: only the volume this program came from.
      Mine = PathLength (V->Path) == PathLength (Own) &&
             CompareMem (V->Path, Own, PathLength (Own)) == 0;
    } else {
      ScanVolume (V);
      Mine = V->Entries.Count && DiskPrefix (V->Path, &Len);
      BootEntryListFree (&V->Entries);
      FreePool (V->LoaderDefault);
      V->LoaderDefault = NULL;
      if (Mine) {
        // Start over now that the disk is known.
        Disk    = (CONST UINT8 *)V->Path;
        DiskLen = Len;
        Index   = (UINTN)-1;
      }
      continue;
    }
    if (Mine) {
      ScanVolume (V);
      VecPush (Out, *V);
    }
  }
  VecFree (&All);
}

STATIC BOOLEAN
RefLess (
  IN CONST VOID *A,
  IN CONST VOID *B,
  IN VOID       *Context
)
{
  CONST VOLUMES *Volumes = Context;
  CONST REF     *Ra = A, *Rb = B;

  return BlsCompare (
           &Volumes->Items[Ra->Volume].Entries.Items[Ra->Entry],
           &Volumes->Items[Rb->Volume].Entries.Items[Rb->Entry]
         ) < 0;
}

// Every entry of the disk in boot order, as OpenABL's BootEntriesDiskOrder: ranked together, then
// the default moved to the front.
STATIC VOID
BootOrder (
  IN CONST VOLUMES *Volumes,
  OUT REFS         *Out
)
{
  CONST CHAR8 *Pattern = NULL;
  BOOLEAN      Found   = FALSE;
  UINTN        Default = 0;

  *Out = (REFS){0};
  for (UINTN V = 0; V < Volumes->Count; V++) {
    if (!Pattern) {
      Pattern = Volumes->Items[V].LoaderDefault;
    }
    for (UINTN E = 0; E < Volumes->Items[V].Entries.Count; E++) {
      VecPush (Out, (REF){V, E});
    }
  }
  SortBy (Out->Items, Out->Count, sizeof (*Out->Items), RefLess, (VOID *)Volumes);
  for (UINTN Pass = Pattern ? 0 : 1; Pass < 2 && !Found; Pass++) {
    for (UINTN Index = 0; Index < Out->Count && !Found; Index++) {
      CONST REF        *R = &Out->Items[Index];
      CONST BOOT_ENTRY *E = &Volumes->Items[R->Volume].Entries.Items[R->Entry];

      if (!BootEntryIsBad (E) && (Pass == 1 || BlsGlob (Pattern, E->Id))) {
        Default = Index;
        Found   = TRUE;
      }
    }
  }
  if (Default) {
    REF R = Out->Items[Default];

    for (UINTN Index = Default; Index > 0; Index--) {
      Out->Items[Index] = Out->Items[Index - 1];
    }
    Out->Items[0] = R;
  }
  if (mVerbose) {
    Log ("loader.conf default: %s", Pattern ? Pattern : "(none)");
    for (UINTN Index = 0; Index < Out->Count; Index++) {
      CONST REF        *R = &Out->Items[Index];
      CONST BOOT_ENTRY *E = &Volumes->Items[R->Volume].Entries.Items[R->Entry];

      Log ("  %zu. %s on volume %zu%s", Index + 1, E->File, R->Volume,
           BootEntryIsBad (E) ? " (no tries left)" : "");
    }
  }
}

// --- the devicetree ----------------------------------------------------------------------------

STATIC VOID *
FirmwareTree (VOID)
{
  for (UINTN Index = 0; Index < gST->NumberOfTableEntries; Index++) {
    EFI_CONFIGURATION_TABLE *T = &gST->ConfigurationTable[Index];

    if (CompareMem (&T->VendorGuid, &mDtbGuid, sizeof (EFI_GUID)) == 0) {
      return T->VendorTable;
    }
  }
  return NULL;
}

STATIC CONST CHAR8 *mDtbFolders[] = {
  "\\boot\\grub", "\\dtbs", "\\dtbs\\qcom", "\\dtb", "\\dtb\\qcom",
};

// The .dtb for the firmware's board on Fs: the first whose root model is the firmware tree's,
// else the first whose first compatible is.
STATIC BOOLEAN
BoardDtb (
  IN EFI_HANDLE    Fs,
  OUT OABL_BUFFER *Out,
  OUT CHAR8      **Path
)
{
  OABL_BUFFER ByCompat     = {0};
  CHAR8      *ByCompatPath = NULL;

  *Out  = (OABL_BUFFER){0};
  *Path = NULL;
  for (UINTN F = 0; F < sizeof (mDtbFolders) / sizeof (*mDtbFolders); F++) {
    DIR_LIST List;

    ListDir (Fs, mDtbFolders[F], &List);
    for (UINTN Index = 0; Index < List.Count && !*Path; Index++) {
      CHAR8      *File;
      OABL_BUFFER Data;
      FDT_ROOT    Root;

      if (List.Items[Index].IsDir || !TextEndsWithNoCase (TextOf (List.Items[Index].Name), ".dtb")) {
        continue;
      }
      File = SPrintAlloc ("%s\\%s", mDtbFolders[F], List.Items[Index].Name);
      if (!File || !ReadFile (Fs, File, DTB_LIMIT, &Data)) {
        FreePool (File);
        continue;
      }
      if (FdtRoot (Data.Data, Data.Len, &Root)) {
        if (mFirmwareTree.Model && Root.Model && AsciiStrEq (Root.Model, mFirmwareTree.Model)) {
          *Out  = Data;
          *Path = File;
          Data  = (OABL_BUFFER){0};
          File  = NULL;
        } else if (!ByCompatPath && mFirmwareTree.Compatible && Root.Compatible &&
                   AsciiStrEq (Root.Compatible, mFirmwareTree.Compatible)) {
          ByCompat     = Data;
          ByCompatPath = File;
          Data         = (OABL_BUFFER){0};
          File         = NULL;
        }
        FdtRootFree (&Root);
      }
      BufferFree (&Data);
      FreePool (File);
    }
    DirFree (&List);
    if (*Path) {
      break;
    }
  }
  if (*Path) {
    BufferFree (&ByCompat);
    FreePool (ByCompatPath);
    Log ("devicetree for model \"%s\": %s", mFirmwareTree.Model, *Path);
    return TRUE;
  }
  if (ByCompatPath) {
    *Out  = ByCompat;
    *Path = ByCompatPath;
    Log ("devicetree for compatible \"%s\": %s", mFirmwareTree.Compatible, *Path);
    return TRUE;
  }
  return FALSE;
}

typedef struct {
  BOOLEAN              Installed;
  VOID                *Previous;
  EFI_PHYSICAL_ADDRESS Pages;
  UINTN                PageCount;
} DTB_INSTALL;

STATIC VOID
DtbUndo (IN OUT DTB_INSTALL *D)
{
  if (D->Installed) {
    gBS->InstallConfigurationTable (&mDtbGuid, D->Previous);
  }
  if (D->PageCount) {
    gBS->FreePages (D->Pages, D->PageCount);
  }
  *D = (DTB_INSTALL){0};
}

// Copies Dtb into memory the kernel keeps, applies the firmware's fix-ups if it offers them, and
// installs it as the system's devicetree.
STATIC BOOLEAN
DtbInstall (
  IN CONST OABL_BUFFER *Dtb,
  OUT DTB_INSTALL      *D
)
{
  EFI_DT_FIXUP_PROTOCOL *Fixup = NULL;
  UINTN                  Size  = FdtTotalSize (Dtb->Data, Dtb->Len);
  // Room for the fix-ups; U-Boot says how much more when it needs it, once.
  UINTN   Want  = Size + (64u << 10);
  BOOLEAN Grown = FALSE;

  *D = (DTB_INSTALL){0};
  if (!Size) {
    return FALSE;
  }
  if (EFI_ERROR (gBS->LocateProtocol (&mDtFixupGuid, NULL, (VOID **)&Fixup))) {
    Fixup = NULL;
  }
  for (;;) {
    UINTN      Buffer;
    EFI_STATUS Status;

    D->PageCount = (Want + 4095) / 4096;
    // Reclaim memory, as the UEFI specification asks for a devicetree.
    if (EFI_ERROR (gBS->AllocatePages (AllocateAnyPages, EfiACPIReclaimMemory, D->PageCount, &D->Pages))) {
      D->PageCount = 0;
      Warn ("no memory for the devicetree");
      return FALSE;
    }
    ZeroMem ((VOID *)(UINTN)D->Pages, D->PageCount * 4096);
    CopyMem ((VOID *)(UINTN)D->Pages, Dtb->Data, Size);
    if (!Fixup) {
      break;
    }
    Buffer = D->PageCount * 4096;
    Status = Fixup->Fixup (Fixup, (VOID *)(UINTN)D->Pages, &Buffer, EFI_DT_APPLY_FIXUPS | EFI_DT_RESERVE_MEMORY);
    if (!EFI_ERROR (Status)) {
      Log ("firmware devicetree fix-ups applied");
      break;
    }
    gBS->FreePages (D->Pages, D->PageCount);
    D->PageCount = 0;
    if (Status == EFI_BUFFER_TOO_SMALL && !Grown && Buffer > Want) {
      Want  = Buffer;
      Grown = TRUE;
      continue;
    }
    // Without them the tree still boots; the firmware's own would have had them. A failed fix-up
    // may have left the copy half edited, so the next pass starts from the file again.
    Warn ("the firmware's devicetree fix-ups failed (0x%llx); using the tree as it is", (UINT64)Status);
    Fixup = NULL;
    Want  = Size;
  }
  D->Previous = FirmwareTree ();
  if (EFI_ERROR (gBS->InstallConfigurationTable (&mDtbGuid, (VOID *)(UINTN)D->Pages))) {
    Warn ("installing the devicetree failed");
    DtbUndo (D);
    return FALSE;
  }
  D->Installed = TRUE;
  return TRUE;
}

// The entry's own devicetree, else the board's from its partition, installed. FALSE leaves the
// firmware's tree, which is also what happens when there is nothing to match it by.
STATIC VOID
Devicetree (
  IN CONST VOLUME     *V,
  IN CONST BOOT_ENTRY *E,
  OUT DTB_INSTALL     *D
)
{
  OABL_BUFFER Dtb  = {0};
  CHAR8      *Path = NULL;
  BOOLEAN     Have = FALSE;

  *D = (DTB_INSTALL){0};
  if (E->Action.Devicetree) {
    Have = ReadFile (V->Fs, E->Action.Devicetree, DTB_LIMIT, &Dtb) && FdtTotalSize (Dtb.Data, Dtb.Len);
    if (Have) {
      Log ("devicetree from the entry: %s", E->Action.Devicetree);
    } else {
      BufferFree (&Dtb);
      Warn ("the entry's devicetree %s is missing or invalid", E->Action.Devicetree);
    }
  }
  if (!Have && (mFirmwareTree.Model || mFirmwareTree.Compatible)) {
    Have = BoardDtb (V->Fs, &Dtb, &Path);
    if (!Have) {
      Log ("no devicetree on the entry's partition for \"%s\"; keeping the firmware's",
           mFirmwareTree.Model ? mFirmwareTree.Model : mFirmwareTree.Compatible);
    }
  }
  if (Have) {
    DtbInstall (&Dtb, D);
  }
  BufferFree (&Dtb);
  FreePool (Path);
}

// --- the initrd --------------------------------------------------------------------------------

// Proto comes first, so LoadFile's This is the whole struct.
typedef struct {
  EFI_LOAD_FILE2_PROTOCOL Proto;
  EFI_HANDLE              Handle;
  UINT8                   Path[24]; // VenMedia(LINUX_EFI_INITRD_MEDIA_GUID)/End
  OABL_BUFFER             Data;
} INITRD;

STATIC EFI_STATUS EFIAPI
InitrdLoadFile (
  IN EFI_LOAD_FILE2_PROTOCOL  *This,
  IN EFI_DEVICE_PATH_PROTOCOL *FilePath,
  IN BOOLEAN                   BootPolicy,
  IN OUT UINTN                *BufferSize,
  IN VOID                     *Buffer OPTIONAL
)
{
  CONST INITRD *Initrd = (CONST INITRD *)This;

  (VOID)FilePath;
  if (!This || !BufferSize) {
    return EFI_INVALID_PARAMETER;
  }
  if (BootPolicy) {
    return EFI_UNSUPPORTED;
  }
  if (!Buffer || *BufferSize < Initrd->Data.Len) {
    *BufferSize = Initrd->Data.Len;
    return EFI_BUFFER_TOO_SMALL;
  }
  CopyMem (Buffer, Initrd->Data.Data, Initrd->Data.Len);
  *BufferSize = Initrd->Data.Len;
  return EFI_SUCCESS;
}

STATIC VOID
InitrdFree (IN INITRD *Initrd OPTIONAL)
{
  if (!Initrd) {
    return;
  }
  if (Initrd->Handle) {
    gBS->UninstallProtocolInterface (Initrd->Handle, &mLoadFile2Guid, &Initrd->Proto);
    gBS->UninstallProtocolInterface (Initrd->Handle, &mDevicePathGuid, Initrd->Path);
  }
  BufferFree (&Initrd->Data);
  FreePool (Initrd);
}

// The entry's initrds, one after another (each padded to four bytes, as OpenABL does), served
// to the kernel's EFI stub. NULL with *Ok TRUE when there are none.
STATIC INITRD *
InitrdInstall (
  IN CONST VOLUME     *V,
  IN CONST BOOT_ENTRY *E,
  OUT BOOLEAN         *Ok
)
{
  CONST BOOT_ENTRY_STRINGS *Paths  = &E->Action.Initrds;
  INITRD                   *Initrd;
  EFI_DEVICE_PATH_PROTOCOL *Probe;
  EFI_HANDLE                Other  = NULL;
  VOID                     *OtherProto;

  *Ok = Paths->Count == 0;
  if (!Paths->Count) {
    return NULL;
  }
  Initrd = AllocateZeroPool (sizeof (*Initrd));
  if (!Initrd) {
    return NULL;
  }
  for (UINTN Index = 0; Index < Paths->Count; Index++) {
    OABL_BUFFER File;
    BOOLEAN     Read = ReadFile (V->Fs, Paths->Items[Index], FILE_LIMIT, &File);

    if (!Read || !BufferAppend (&Initrd->Data, File.Data, File.Len) ||
        !BufferAppendZeros (&Initrd->Data, AlignUp (Initrd->Data.Len, 4) - Initrd->Data.Len)) {
      Warn ("can't read the initrd %s", Paths->Items[Index]);
      BufferFree (&File);
      InitrdFree (Initrd);
      return NULL;
    }
    Log ("initrd %s: %zu bytes", Paths->Items[Index], (UINTN)File.Len);
    BufferFree (&File);
  }
  Initrd->Path[0] = DP_TYPE_MEDIA;
  Initrd->Path[1] = DP_MEDIA_VENDOR;
  Initrd->Path[2] = 20;
  CopyMem (Initrd->Path + 4, &mInitrdMediaGuid, sizeof (EFI_GUID));
  Initrd->Path[20] = DP_TYPE_END;
  Initrd->Path[21] = DP_END_ENTIRE;
  Initrd->Path[22] = 4;
  Initrd->Proto.LoadFile = InitrdLoadFile;
  // The firmware may have registered an initrd of its own (U-Boot does for a boot option that
  // names one). The kernel would take whichever it finds first, so it goes.
  Probe = (EFI_DEVICE_PATH_PROTOCOL *)Initrd->Path;
  if (!EFI_ERROR (gBS->LocateDevicePath (&mLoadFile2Guid, &Probe, &Other)) && Other &&
      !EFI_ERROR (gBS->HandleProtocol (Other, &mLoadFile2Guid, &OtherProto))) {
    if (EFI_ERROR (gBS->UninstallProtocolInterface (Other, &mLoadFile2Guid, OtherProto))) {
      Warn ("the firmware has an initrd registered that can't be removed");
      InitrdFree (Initrd);
      return NULL;
    }
    Log ("removed the firmware's own initrd");
  }
  if (EFI_ERROR (gBS->InstallProtocolInterface (&Initrd->Handle, &mDevicePathGuid,
                                                EFI_NATIVE_INTERFACE, Initrd->Path))) {
    Initrd->Handle = NULL;
  } else if (EFI_ERROR (gBS->InstallProtocolInterface (&Initrd->Handle, &mLoadFile2Guid,
                                                       EFI_NATIVE_INTERFACE, &Initrd->Proto))) {
    gBS->UninstallProtocolInterface (Initrd->Handle, &mDevicePathGuid, Initrd->Path);
    Initrd->Handle = NULL;
  }
  if (!Initrd->Handle) {
    Warn ("can't register the initrd with the firmware");
    InitrdFree (Initrd);
    return NULL;
  }
  *Ok = TRUE;
  return Initrd;
}

// --- starting an entry -------------------------------------------------------------------------

// TRUE for a PE image: what LoadImage takes, and what a kernel with the EFI stub is.
STATIC BOOLEAN
IsPe (
  IN CONST UINT8 *Data,
  IN UINTN        Size
)
{
  UINT32 Pe;

  if (Size < 0x40 || Data[0] != 'M' || Data[1] != 'Z') {
    return FALSE;
  }
  Pe = ReadLe32 (Data + 0x3c);
  return InBounds (Size, Pe, 4) && CompareMem (Data + Pe, "PE\0\0", 4) == 0;
}

// Loads the entry's kernel, inflated if it is gzip, as an image.
STATIC EFI_HANDLE
LoadKernel (
  IN CONST VOLUME     *V,
  IN CONST BOOT_ENTRY *E
)
{
  OABL_BUFFER               File;
  UINT8                    *Image = NULL;
  UINTN                     Size  = 0;
  EFI_DEVICE_PATH_PROTOCOL *Path;
  EFI_HANDLE                Handle = NULL;
  EFI_STATUS                Status;
  CONST CHAR8              *Why;

  if (!ReadFile (V->Fs, E->Action.Kernel, FILE_LIMIT, &File)) {
    Warn ("can't read the kernel %s", E->Action.Kernel);
    return NULL;
  }
  if (GzipIs (File.Data, File.Len)) {
    if (!GzipInflate (File.Data, File.Len, &Image, &Size, &Why)) {
      Warn ("inflating the kernel %s failed: %s", E->Action.Kernel, Why);
      BufferFree (&File);
      return NULL;
    }
    Log ("kernel %s inflated: %zu -> %zu bytes", E->Action.Kernel, (UINTN)File.Len, Size);
    BufferFree (&File);
  } else {
    Image = BufferTake (&File, &Size);
  }
  if (!IsPe (Image, Size)) {
    Warn ("the kernel %s isn't an EFI image (it needs CONFIG_EFI_STUB)", E->Action.Kernel);
    FreePool (Image);
    return NULL;
  }
  Path   = FilePathOn (V->Path, E->Action.Kernel);
  Status = Path ? gBS->LoadImage (FALSE, mImage, Path, Image, Size, &Handle) : EFI_OUT_OF_RESOURCES;
  FreePool (Path);
  FreePool (Image);
  if (EFI_ERROR (Status)) {
    Warn ("LoadImage %s: 0x%llx", E->Action.Kernel, (UINT64)Status);
    return NULL;
  }
  return Handle;
}

// Sets Text, as UTF-16, as the image's command line. Options must outlive the image.
STATIC BOOLEAN
SetOptions (
  IN EFI_HANDLE   Image,
  IN CONST CHAR8 *Text OPTIONAL,
  OUT UINT16    **Options
)
{
  EFI_LOADED_IMAGE_PROTOCOL *Loaded = NULL;
  UINTN                      Units  = 0;

  *Options = NULL;
  if (!Text || !*Text) {
    return TRUE;
  }
  *Options = Utf16FromText (TextOf (Text), &Units);
  if (!*Options || EFI_ERROR (gBS->HandleProtocol (Image, &mLoadedImageGuid, (VOID **)&Loaded))) {
    return FALSE;
  }
  Loaded->LoadOptions     = *Options;
  Loaded->LoadOptionsSize = (UINT32)((Units + 1) * 2);
  return TRUE;
}

// Boots one entry. Returns only if it could not be started, or the image it started returned.
STATIC VOID
Boot (
  IN OUT VOLUME *V,
  IN UINTN       Index
)
{
  BOOT_ENTRY  *E       = &V->Entries.Items[Index];
  EFI_HANDLE   Image   = NULL;
  INITRD      *Initrd  = NULL;
  UINT16      *Options = NULL;
  DTB_INSTALL  Dtb     = {0};
  BOOLEAN      Ok      = TRUE;
  CONST CHAR8 *Cmdline;
  EFI_STATUS   Status;

  Log ("entry %s \"%s\"", E->Id, E->Title);
  // Automatic Boot Assessment: the try is recorded before the boot.
  if (E->HasCounter) {
    BLS_COUNTER Next = BlsCounterBumped (E->Counter);
    CHAR8      *Name = BlsCountedName (E->Id, Next);

    Status = Name ? Rename (V->Fs, E->File, Name) : EFI_OUT_OF_RESOURCES;
    if (EFI_ERROR (Status)) {
      Warn ("boot counting: renaming %s failed (0x%llx); booting anyway", E->File, (UINT64)Status);
    } else {
      Log ("boot counting: %s -> %s", E->File, Name);
    }
    FreePool (Name);
  }
  if (E->Action.Kind == BOOT_ENTRY_ACTION_LINUX) {
    Image   = LoadKernel (V, E);
    Initrd  = Image ? InitrdInstall (V, E, &Ok) : NULL;
    Cmdline = E->Action.Cmdline;
    if (E->Action.Overlays.Count) {
      Log ("devicetree overlays aren't applied; ignoring them");
    }
  } else {
    EFI_DEVICE_PATH_PROTOCOL *Path = FilePathOn (V->Path, E->Action.Path);

    Status = Path ? gBS->LoadImage (FALSE, mImage, Path, NULL, 0, &Image) : EFI_OUT_OF_RESOURCES;
    FreePool (Path);
    if (EFI_ERROR (Status)) {
      Warn ("LoadImage %s: 0x%llx", E->Action.Path, (UINT64)Status);
      Image = NULL;
    }
    Cmdline = E->Action.Options;
  }
  if (!Image || !Ok) {
    goto Done;
  }
  if (!SetOptions (Image, Cmdline, &Options)) {
    Warn ("out of memory for the command line");
    goto Done;
  }
  Log ("command line: %s", Cmdline ? Cmdline : "");
  Devicetree (V, E, &Dtb);
  if (mVerbose) {
    Log ("starting %s in 5 s", E->Title);
    gBS->Stall (SECONDS (5));
  }
  Status = gBS->StartImage (Image, NULL, NULL);
  Warn ("%s returned 0x%llx", E->Title, (UINT64)Status);
  Image = NULL; // StartImage unloads an image that returns
Done:
  DtbUndo (&Dtb);
  InitrdFree (Initrd);
  if (Image) {
    gBS->UnloadImage (Image);
  }
  FreePool (Options);
}

EFI_STATUS EFIAPI
efi_main (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE *SystemTable
)
{
  EFI_LOADED_IMAGE_PROTOCOL *Self = NULL;
  VOLUMES                    Volumes;
  REFS                       Order;
  VOID                      *Tree;

  gST    = SystemTable;
  gBS    = SystemTable->BootServices;
  mImage = ImageHandle;
  if (!EFI_ERROR (gBS->HandleProtocol (ImageHandle, &mLoadedImageGuid, (VOID **)&Self)) && Self &&
      Self->DeviceHandle) {
    mVerbose = Exists (Self->DeviceHandle, VERBOSE_FILE);
  }
  Tree = FirmwareTree ();
  if (Tree && FdtRoot (Tree, FdtTotalSize (Tree, DTB_LIMIT), &mFirmwareTree)) {
    Log ("firmware devicetree: model \"%s\", compatible \"%s\"",
         mFirmwareTree.Model ? mFirmwareTree.Model : "",
         mFirmwareTree.Compatible ? mFirmwareTree.Compatible : "");
  } else {
    Log ("the firmware installed no devicetree");
  }
  ScanDisk (&Volumes);
  BootOrder (&Volumes, &Order);
  if (!Order.Count) {
    Warn ("no boot entries (\\loader\\entries\\*.conf) on this disk");
  }
  for (UINTN Index = 0; Index < Order.Count; Index++) {
    Boot (&Volumes.Items[Order.Items[Index].Volume], Order.Items[Index].Entry);
  }
  if (Order.Count) {
    Warn ("no entry could be started");
  }
  // Leave the message up, then let the firmware try its next boot option.
  gBS->Stall (SECONDS (10));
  return EFI_NOT_FOUND;
}
