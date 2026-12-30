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
 *  - the devicetree is the .dtb in \dtbs on the entry's partition whose root model is the board's:
 *    the device picked earlier, else the model of the tree the firmware installed. That tree itself is
 *    never booted with, unless OpenABL installed it. The firmware's fix-ups (EFI_DT_FIXUP_PROTOCOL) are
 *    applied to ours, and the memory it reserves is set aside before the kernel is loaded;
 *  - the kernel is unpacked when it is gzip, as retroforge's is, and started through LoadImage, with
 *    the entry's options as its command line and its initrds served through the
 *    LINUX_EFI_INITRD_MEDIA LoadFile2 handle.
 *
 * The device picker lists the models of those .dtb files when none is the board's, or when a volume or
 * arrow key is down at boot, which is also how a wrong pick is put right. The pick is kept in
 * \loader\blsboot-device on the partition this was started from, beside the name the firmware gives
 * the board, so a card moved to another board is asked again. Left alone it boots the match; with none
 * nothing is started, and the firmware goes on to its next boot option.
 *
 * Under OpenABL. 1.3 and older try the entries first and never get here. 1.4 starts BOOTAA64.EFI ahead
 * of the entries, and does not go on to them when it returns, so this has to boot what OpenABL would
 * have. OpenABL installs its Device model's tree before it starts a file, from the \dtbs of that file's
 * own partition, which is why the ESP carries the DTBs too: that tree names the board here, the
 * entry's partition has the DTB, and the setting being the user's word, nothing is asked.
 *
 * Not done: UKIs in \EFI\Linux, entries that start an EFI program, the devicetree and overlay keys,
 * extlinux.conf, a menu of entries, the loader.conf timeout, and the Boot Loader Interface EFI
 * variables. retroforge uses none of them.
 *
 * Otherwise it prints nothing unless something fails, so it leaves the firmware's splash alone. A file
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
#include "rt.h"

#include "libdeflate.h"

// Size limits for what is read whole.
#define TEXT_LIMIT   (64u << 10)
#define DTB_LIMIT    (8u << 20)
#define FILE_LIMIT   (512u << 20)
#define VERBOSE_FILE "\\loader\\blsboot-verbose"
#define DEVICE_FILE  "\\loader\\blsboot-device"
#define DTB_DIR      "\\dtbs"

#define FDT_PROP 3
#define FDT_NOP  4

#define SECONDS(n) ((UINTN)(n) * 1000 * 1000)

STATIC EFI_GUID mLoadedImageGuid = EFI_LOADED_IMAGE_PROTOCOL_GUID;
STATIC EFI_GUID mDevicePathGuid  = EFI_DEVICE_PATH_PROTOCOL_GUID;
STATIC EFI_GUID mFsGuid          = EFI_SIMPLE_FILE_SYSTEM_PROTOCOL_GUID;
STATIC EFI_GUID mFileInfoGuid    = EFI_FILE_INFO_GUID;
STATIC EFI_GUID mLoadFile2Guid   = EFI_LOAD_FILE2_PROTOCOL_GUID;
STATIC EFI_GUID mDtbGuid         = EFI_DTB_TABLE_GUID;
STATIC EFI_GUID mDtFixupGuid     = EFI_DT_FIXUP_PROTOCOL_GUID;
STATIC EFI_GUID mInitrdMediaGuid = LINUX_EFI_INITRD_MEDIA_GUID;
STATIC EFI_GUID mEsrtGuid        = EFI_SYSTEM_RESOURCE_TABLE_GUID;
// OpenABL's firmware class (Efi/Handover.c). Its last four bytes are the chip's id.
STATIC EFI_GUID mOpenAblClass = {0xc02d2ab2, 0x3223, 0x42be, {0x96, 0x08, 0xe2, 0x80, 0, 0, 0, 0}};

STATIC EFI_HANDLE mImage;
STATIC BOOLEAN    mVerbose;
STATIC BOOLEAN    mOpenAbl;
// The partition this program was started from, which holds its own files. May be NULL.
STATIC EFI_HANDLE mOwnFs;
// The root model of the tree the firmware installed, or NULL.
STATIC CHAR8 *mFirmwareModel;
// The model picked for this board, now or at an earlier boot, or NULL.
STATIC CHAR8  *mDevice;
STATIC BOOLEAN mAsked;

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

// Writes Path anew. What a power cut left half written goes first: writing over it could keep its
// tail. On failure nothing is left.
STATIC EFI_STATUS
WriteNew (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Path,
  IN CONST VOID  *Data,
  IN UINTN        Len
)
{
  EFI_FILE_PROTOCOL *File;
  EFI_STATUS         Status;
  UINTN              Size = Len;

  if (!Delete (Fs, Path)) {
    return EFI_ACCESS_DENIED;
  }
  File = OpenPath (Fs, Path, EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE | EFI_FILE_MODE_CREATE);
  if (!File) {
    return EFI_ACCESS_DENIED;
  }
  Status = File->Write (File, &Size, (VOID *)Data);
  if (!EFI_ERROR (Status) && Size != Len) {
    Status = EFI_VOLUME_FULL;
  }
  if (!EFI_ERROR (Status)) {
    Status = File->Flush (File);
  }
  File->Close (File);
  if (EFI_ERROR (Status)) {
    Delete (Fs, Path);
  }
  return Status;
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
  OABL_BUFFER Data;
  EFI_STATUS  Status;

  if (!ReadFile (Fs, Path, TEXT_LIMIT, &Data)) {
    return EFI_NOT_FOUND;
  }
  Status = WriteNew (Fs, NewPath, Data.Data, Data.Len);
  BufferFree (&Data);
  if (!EFI_ERROR (Status) && !Delete (Fs, Path)) {
    Delete (Fs, NewPath);
    Status = EFI_ACCESS_DENIED;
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
      if (Entry.Action.Kind != BOOT_ENTRY_ACTION_LINUX || !VecPush (&V->Entries, Entry)) {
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

// The FAT volumes on the disk this program was started from, in firmware order, scanned. Every FAT
// volume when the firmware does not say which disk that is.
STATIC VOID
ScanDisk (OUT VOLUMES *Out)
{
  EFI_DEVICE_PATH_PROTOCOL *Own     = HandlePath (mOwnFs);
  EFI_HANDLE               *Handles = NULL;
  UINTN                     Count   = 0, DiskLen, Len;
  BOOLEAN                   Known   = Own && DiskPrefix (Own, &DiskLen);

  *Out = (VOLUMES){0};
  if (EFI_ERROR (gBS->LocateHandleBuffer (ByProtocol, &mFsGuid, NULL, &Count, &Handles))) {
    return;
  }
  for (UINTN Index = 0; Index < Count; Index++) {
    VOLUME V = {.Fs = Handles[Index], .Path = HandlePath (Handles[Index])};

    if (V.Path && (!Known || (DiskPrefix (V.Path, &Len) && Len == DiskLen && CompareMem (V.Path, Own, Len) == 0))) {
      ScanVolume (&V);
      VecPush (Out, V);
    }
  }
  gBS->FreePool (Handles);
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
FirmwareTable (IN CONST EFI_GUID *Guid)
{
  for (UINTN Index = 0; Index < gST->NumberOfTableEntries; Index++) {
    EFI_CONFIGURATION_TABLE *T = &gST->ConfigurationTable[Index];

    if (CompareMem (&T->VendorGuid, Guid, sizeof (EFI_GUID)) == 0) {
      return T->VendorTable;
    }
  }
  return NULL;
}

STATIC BOOLEAN
StartedByOpenAbl (VOID)
{
  EFI_SYSTEM_RESOURCE_TABLE *Esrt = FirmwareTable (&mEsrtGuid);

  return Esrt && Esrt->FwResourceCount &&
         CompareMem (&Esrt->FwClass, &mOpenAblClass, sizeof (EFI_GUID) - 4) == 0;
}

// The model in the root node of the flattened devicetree at Fdt, which is at most Limit bytes, or NULL
// if there is none or it isn't a devicetree. Caller frees.
STATIC CHAR8 *
FdtModel (
  IN CONST VOID *Fdt,
  IN UINTN       Limit
)
{
  CONST UINT8 *H = Fdt;
  UINTN        Total, Strings, At, Len, Name;

  if (Limit < 40 || ReadBe32 (H) != 0xd00dfeed || ReadBe32 (H + 4) > Limit) {
    return NULL;
  }
  Total   = ReadBe32 (H + 4);
  Strings = ReadBe32 (H + 12);
  // Past the root's begin token and its empty name, to its properties, which come before any child.
  for (At = (UINTN)ReadBe32 (H + 8) + 8; InBounds (Total, At, 12); At = AlignUp (At + Len, 4)) {
    UINT32 Token = ReadBe32 (H + At);

    Len = 4;
    if (Token == FDT_NOP) {
      continue;
    }
    Len  = ReadBe32 (H + At + 4);
    Name = Strings + ReadBe32 (H + At + 8);
    At  += 12;
    if (Token != FDT_PROP || !InBounds (Total, At, Len) || !InBounds (Total, Name, sizeof ("model"))) {
      break;
    }
    if (CompareMem (H + Name, "model", sizeof ("model")) == 0) {
      return Len && !H[At + Len - 1] ? TextDup (TextOf ((CONST CHAR8 *)H + At)) : NULL;
    }
  }
  return NULL;
}

// Calls Visit with each .dtb file in Fs's DTB_DIR and its root model, until it returns TRUE. Visit may
// take Data by emptying it.
typedef BOOLEAN (*DTB_VISIT) (
  IN OUT VOID        *Context,
  IN CONST CHAR8     *Model,
  IN OUT OABL_BUFFER *Data
);

STATIC VOID
VisitDtbs (
  IN EFI_HANDLE Fs,
  IN DTB_VISIT  Visit,
  IN OUT VOID  *Context
)
{
  BOOLEAN  Stop = FALSE;
  DIR_LIST List;

  ListDir (Fs, DTB_DIR, &List);
  for (UINTN Index = 0; Index < List.Count && !Stop; Index++) {
    CHAR8      *File = SPrintAlloc ("%s\\%s", DTB_DIR, List.Items[Index].Name);
    CHAR8      *Model;
    OABL_BUFFER Data = {0};

    if (File && TextEndsWithNoCase (TextOf (File), ".dtb") && ReadFile (Fs, File, DTB_LIMIT, &Data)) {
      Model = FdtModel (Data.Data, Data.Len);
      Stop  = Model && Visit (Context, Model, &Data);
      if (Stop) {
        Log ("devicetree for \"%s\": %s", Model, File);
      }
      FreePool (Model);
    }
    BufferFree (&Data);
    FreePool (File);
  }
  DirFree (&List);
}

typedef struct {
  CONST CHAR8 *Model;
  OABL_BUFFER  Dtb;
} DTB_FIND;

STATIC BOOLEAN
FindVisit (
  IN OUT VOID        *Context,
  IN CONST CHAR8     *Model,
  IN OUT OABL_BUFFER *Data
)
{
  DTB_FIND *Find = Context;

  if (!AsciiStrEq (Model, Find->Model)) {
    return FALSE;
  }
  Find->Dtb = *Data;
  *Data     = (OABL_BUFFER){0};
  return TRUE;
}

// The first .dtb on Fs whose root model is Model, which may be NULL.
STATIC BOOLEAN
FindDtb (
  IN EFI_HANDLE    Fs,
  IN CONST CHAR8  *Model OPTIONAL,
  OUT OABL_BUFFER *Out
)
{
  DTB_FIND Find = {.Model = Model};

  if (Model) {
    VisitDtbs (Fs, FindVisit, &Find);
  }
  *Out = Find.Dtb;
  return Out->Data != NULL;
}

// Copies Dtb into memory the kernel keeps, applies the firmware's fix-ups if it offers them, and
// installs it as the system's devicetree.
STATIC VOID
DtbInstall (IN CONST OABL_BUFFER *Dtb)
{
  EFI_DT_FIXUP_PROTOCOL *Fixup;
  EFI_PHYSICAL_ADDRESS   Tree;
  // Room for the fix-ups: U-Boot asks for 12 KB.
  UINTN      Pages = (Dtb->Len + (64u << 10) + 4095) / 4096, Size = Pages * 4096;
  EFI_STATUS Status;

  // Reclaim memory, as the UEFI specification asks for a devicetree.
  if (EFI_ERROR (gBS->AllocatePages (AllocateAnyPages, EfiACPIReclaimMemory, Pages, &Tree))) {
    Warn ("no memory for the devicetree");
    return;
  }
  CopyMem ((VOID *)(UINTN)Tree, Dtb->Data, Dtb->Len);
  if (!EFI_ERROR (gBS->LocateProtocol (&mDtFixupGuid, NULL, (VOID **)&Fixup))) {
    Status = Fixup->Fixup (Fixup, (VOID *)(UINTN)Tree, &Size, EFI_DT_APPLY_FIXUPS | EFI_DT_RESERVE_MEMORY);
    if (EFI_ERROR (Status)) {
      // They may have left the copy half edited.
      Warn ("the firmware's devicetree fix-ups failed (0x%llx); using the tree as it is", (UINT64)Status);
      CopyMem ((VOID *)(UINTN)Tree, Dtb->Data, Dtb->Len);
    }
  }
  if (EFI_ERROR (gBS->InstallConfigurationTable (&mDtbGuid, (VOID *)(UINTN)Tree))) {
    Warn ("installing the devicetree failed");
  }
}

// --- the device picker -------------------------------------------------------------------------

typedef struct OABL_VEC (CHAR8 *) NAMES;

typedef enum { KeyNone, KeyUp, KeyDown, KeyPick } KEY;

// The next key the picker uses, skipping others. The volume keys may come as themselves or as
// arrows, and Qualcomm's keypad reports the power key as SCAN_SUSPEND.
STATIC KEY
ReadKey (VOID)
{
  EFI_INPUT_KEY Key;

  while (gST->ConIn && gST->ConIn->ReadKeyStroke (gST->ConIn, &Key) == EFI_SUCCESS) {
    switch (Key.ScanCode) {
    case SCAN_UP:
    case SCAN_VOLUME_UP:
      return KeyUp;
    case SCAN_DOWN:
    case SCAN_VOLUME_DOWN:
      return KeyDown;
    case SCAN_SUSPEND:
      return KeyPick;
    }
    if (Key.UnicodeChar == '\r' || Key.UnicodeChar == ' ') {
      return KeyPick;
    }
  }
  return KeyNone;
}

// TRUE if a volume or arrow key was pressed, and empties the queue. Not the power key: it is what
// switched the device on.
STATIC BOOLEAN
MoveKeyWaiting (VOID)
{
  BOOLEAN Move = FALSE;

  for (UINTN Index = 0; Index < 64; Index++) {
    KEY Key = ReadKey ();

    if (Key == KeyNone) {
      break;
    }
    Move = Move || Key == KeyUp || Key == KeyDown;
  }
  return Move;
}

// What the firmware calls this board, so a pick is only used on the board it was made for. Caller
// frees.
STATIC CHAR8 *
FirmwareName (VOID)
{
  CHAR8 *Vendor, *Name;

  if (mFirmwareModel) {
    return AsciiStrDup (mFirmwareModel);
  }
  Vendor = Utf16ToStr ((CONST UINT16 *)gST->FirmwareVendor);
  Name   = SPrintAlloc ("unnamed board, %s", Vendor ? Vendor : "");
  FreePool (Vendor);
  return Name;
}

// Reads DEVICE_FILE into mDevice. One without a firmware line, written by hand, is for any board.
STATIC VOID
DeviceLoad (VOID)
{
  CHAR8    *Text = mOwnFs ? ReadText (mOwnFs, DEVICE_FILE) : NULL;
  CHAR8    *Name = FirmwareName ();
  OABL_TEXT Rest = TextOf (Text), Line, Key, Value, Model = {0};
  BOOLEAN   Mine = TRUE;

  while (Text && TextNextLine (&Rest, &Line)) {
    BootEntryKeyValue (Line, &Key, &Value);
    if (TextEqStr (Key, "firmware")) {
      Mine = Name && TextEq (Value, TextTrim (TextOf (Name)));
    } else if (TextEqStr (Key, "model")) {
      Model = Value;
    }
  }
  if (Model.Len && Mine) {
    mDevice = TextDup (Model);
    Log ("device picked for this board: %s", mDevice);
  } else if (Model.Len) {
    Log ("the device picked in %s is for another board", DEVICE_FILE);
  }
  FreePool (Name);
  FreePool (Text);
}

// The firmware line comes first: a file cut short has no model, and is no pick.
STATIC VOID
DeviceSave (VOID)
{
  CHAR8     *Name   = FirmwareName ();
  CHAR8     *Text   = Name ? SPrintAlloc ("# The device blsboot starts as. Delete this file to be asked again.\n"
                                          "firmware %s\nmodel %s\n", Name, mDevice) : NULL;
  EFI_STATUS Status = Text && mOwnFs ? WriteNew (mOwnFs, DEVICE_FILE, Text, AsciiStrLen (Text)) : EFI_NOT_FOUND;

  if (EFI_ERROR (Status)) {
    Warn ("saving the device in %s failed (0x%llx); it will be asked for again", DEVICE_FILE, (UINT64)Status);
  }
  FreePool (Text);
  FreePool (Name);
}

STATIC BOOLEAN
NameVisit (
  IN OUT VOID        *Context,
  IN CONST CHAR8     *Model,
  IN OUT OABL_BUFFER *Data
)
{
  NAMES *Names = Context;
  CHAR8 *Copy  = AsciiStrDup (Model);

  if (Copy && !VecPush (Names, Copy)) {
    FreePool (Copy);
  }
  return FALSE;
}

STATIC BOOLEAN
NameLess (
  IN CONST VOID *A,
  IN CONST VOID *B,
  IN VOID       *Context
)
{
  CONST UINT8 *Na = *(CONST UINT8 *CONST *)A, *Nb = *(CONST UINT8 *CONST *)B;

  (VOID)Context;
  for (;; Na++, Nb++) {
    UINT8 Ca = *Na >= 'A' && *Na <= 'Z' ? *Na + 32 : *Na;
    UINT8 Cb = *Nb >= 'A' && *Nb <= 'Z' ? *Nb + 32 : *Nb;

    if (Ca != Cb || !Ca) {
      return Ca < Cb;
    }
  }
}

#define TEXT_NORMAL 0x07 // light grey on black
#define TEXT_CHOSEN 0x70 // the reverse

// One line of the picker, cut or padded to Columns so that it covers what was there.
STATIC VOID __attribute__ ((format (printf, 3, 4)))
PutLine (
  IN UINTN        Columns,
  IN UINTN        Attribute,
  IN CONST CHAR8 *Format,
  ...
)
{
  OABL_STRING Line = {0};
  UINT16     *Wide;
  va_list     Args;

  va_start (Args, Format);
  StringVPrint (&Line, Format, Args);
  va_end (Args);
  while (!Line.Failed && Line.Len < Columns) {
    StringAppendChar (&Line, ' ');
  }
  Wide = Line.Failed ? NULL : Utf16FromText (TextSub (TextOf (StringGet (&Line)), 0, Columns), NULL);
  gST->ConOut->SetAttribute (gST->ConOut, Attribute);
  if (Wide) {
    gST->ConOut->OutputString (gST->ConOut, Wide);
  }
  gST->ConOut->SetAttribute (gST->ConOut, TEXT_NORMAL);
  gST->ConOut->OutputString (gST->ConOut, L"\r\n");
  FreePool (Wide);
  StringFree (&Line);
}

// The lines around the list.
#define PICKER_FRAME   8
#define PICKER_SECONDS 60

// Asks which of the devices the .dtb files on Fs are for this is. TRUE if one was picked, which
// mDevice then names; FALSE if there was nothing to ask, or no key for a minute. Current is the model
// that boots without a pick, or NULL if there is none.
STATIC BOOLEAN
PickDevice (
  IN EFI_HANDLE   Fs,
  IN CONST CHAR8 *Current OPTIONAL
)
{
  EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *Out     = gST->ConOut;
  UINTN                            Columns = 80, Rows = 25, Window, Top = 0, At = 0, Idle = 0;
  NAMES                            Names   = {0};
  BOOLEAN                          Picked  = FALSE, Draw = TRUE;

  if (gST->ConIn && Out) {
    VisitDtbs (Fs, NameVisit, &Names);
  }
  if (!Names.Count) {
    return FALSE;
  }
  SortBy (Names.Items, Names.Count, sizeof (*Names.Items), NameLess, NULL);
  for (UINTN Index = 0; Current && Index < Names.Count; Index++) {
    At = AsciiStrEq (Names.Items[Index], Current) ? Index : At;
  }
  if (Out->Mode && (EFI_ERROR (Out->QueryMode (Out, (UINTN)Out->Mode->Mode, &Columns, &Rows)) ||
                    Columns < 20 || Rows < PICKER_FRAME + 3)) {
    Columns = 80;
    Rows    = 25;
  }
  // The last column and row stay empty: writing there scrolls some consoles.
  Columns--;
  Window = Rows - PICKER_FRAME - 1;
  Window = Window < Names.Count ? Window : Names.Count;
  // The firmware resets the machine five minutes after starting a boot option.
  gBS->SetWatchdogTimer (0, 0, 0, NULL);
  Out->SetAttribute (Out, TEXT_NORMAL);
  Out->ClearScreen (Out);
  while (!Picked && Idle < PICKER_SECONDS * 1000) {
    if (Draw) {
      Top  = At < Top ? At : At >= Top + Window ? At + 1 - Window : Top;
      Draw = FALSE;
      Out->SetCursorPosition (Out, 0, 0);
      PutLine (Columns, TEXT_NORMAL, "Which device is this?");
      if (mFirmwareModel) {
        PutLine (Columns, TEXT_NORMAL, "Its firmware says: %s", mFirmwareModel);
      } else {
        PutLine (Columns, TEXT_NORMAL, "Its firmware does not say.");
      }
      PutLine (Columns, TEXT_NORMAL, "%s", Top ? "  ..." : "");
      for (UINTN Index = Top; Index < Top + Window; Index++) {
        PutLine (Columns, Index == At ? TEXT_CHOSEN : TEXT_NORMAL, "%s %s", Index == At ? ">" : " ",
                 Names.Items[Index]);
      }
      PutLine (Columns, TEXT_NORMAL, "%s", Top + Window < Names.Count ? "  ..." : "");
      PutLine (Columns, TEXT_NORMAL, "Volume or arrow keys: move    Power or Enter: pick");
      PutLine (Columns, TEXT_NORMAL, "With no key for %d seconds it %s", PICKER_SECONDS,
               Current ? "starts as:" : mOpenAbl ? "starts with OpenABL's devicetree." : "does not start.");
      PutLine (Columns, TEXT_NORMAL, "%s", Current ? Current : "");
    }
    switch (ReadKey ()) {
    case KeyUp:
      At   = At ? At - 1 : Names.Count - 1;
      Draw = TRUE;
      Idle = 0;
      break;
    case KeyDown:
      At   = At + 1 < Names.Count ? At + 1 : 0;
      Draw = TRUE;
      Idle = 0;
      break;
    case KeyPick:
      Picked = TRUE;
      break;
    case KeyNone:
      gBS->Stall (20 * 1000);
      Idle += 20;
      break;
    }
  }
  if (Picked) {
    CHAR8 *Device = AsciiStrDup (Names.Items[At]);

    Picked = Device != NULL;
    if (Device) {
      FreePool (mDevice);
      mDevice = Device;
    }
  }
  Out->ClearScreen (Out);
  gBS->SetWatchdogTimer (300, 0, 0, NULL);
  for (UINTN Index = 0; Index < Names.Count; Index++) {
    FreePool (Names.Items[Index]);
  }
  VecFree (&Names);
  return Picked;
}

// The devicetree to start an entry on Fs with, asking which board this is if need be. Asks once: the
// entries after the first go by the same pick. FALSE if there is none, and the entry can't be started;
// under OpenABL Dtb is then left empty, to keep the tree it installed.
STATIC BOOLEAN
ChooseDtb (
  IN EFI_HANDLE    Fs,
  OUT OABL_BUFFER *Dtb
)
{
  CHAR8  *Current;
  BOOLEAN Key;

  // Its Device model setting decides, ahead of a pick made here and of any key: the volume keys are
  // how its menu is used.
  if (mOpenAbl && FindDtb (Fs, mFirmwareModel, Dtb)) {
    return TRUE;
  }
  Key = MoveKeyWaiting ();
  if ((FindDtb (Fs, mDevice, Dtb) || FindDtb (Fs, mFirmwareModel, Dtb)) && !Key) {
    return TRUE;
  }
  if (!mAsked) {
    mAsked  = TRUE;
    Current = Dtb->Data ? FdtModel (Dtb->Data, Dtb->Len) : NULL;
    if (PickDevice (Fs, Current)) {
      DeviceSave ();
      BufferFree (Dtb);
      FindDtb (Fs, mDevice, Dtb);
    }
    FreePool (Current);
  }
  if (!Dtb->Data && mOpenAbl) {
    Log ("no devicetree on the entry's partition for this board; keeping OpenABL's");
  }
  return Dtb->Data || mOpenAbl;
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

// Unpacks the gzip file in Data, whose last four bytes are the unpacked size, into a new pool buffer.
// libdeflate checks the size and the CRC-32.
STATIC UINT8 *
Gunzip (
  IN CONST UINT8 *Data,
  IN UINTN        Size,
  OUT UINTN      *OutSize
)
{
  CONST struct libdeflate_options Options = {
    .sizeof_options = sizeof (Options), .malloc_func = Allocate, .free_func = Release};
  struct libdeflate_decompressor *Decoder = libdeflate_alloc_decompressor_ex (&Options);
  UINT8                          *Out;

  *OutSize = ReadLe32 (Data + Size - 4);
  Out      = Decoder ? AllocatePool (*OutSize) : NULL;
  if (Out && libdeflate_gzip_decompress (Decoder, Data, Size, Out, *OutSize, NULL) != LIBDEFLATE_SUCCESS) {
    FreePool (Out);
    Out = NULL;
  }
  libdeflate_free_decompressor (Decoder);
  return Out;
}

// The entry's kernel, unpacked if it is gzip, in a new pool buffer, or NULL.
STATIC UINT8 *
ReadKernel (
  IN CONST VOLUME     *V,
  IN CONST BOOT_ENTRY *E,
  OUT UINTN           *Size
)
{
  OABL_BUFFER File;
  UINT8      *Kernel;

  if (!ReadFile (V->Fs, E->Action.Kernel, FILE_LIMIT, &File)) {
    Warn ("can't read the kernel %s", E->Action.Kernel);
    return NULL;
  }
  if (File.Len < 18 || File.Data[0] != 0x1f || File.Data[1] != 0x8b) {
    return BufferTake (&File, Size);
  }
  Kernel = Gunzip (File.Data, File.Len, Size);
  BufferFree (&File);
  if (Kernel) {
    Log ("kernel %s unpacked: %zu bytes", E->Action.Kernel, *Size);
  } else {
    Warn ("unpacking the kernel %s failed", E->Action.Kernel);
  }
  return Kernel;
}

// Loads Kernel, read from the entry's file, as an image.
STATIC EFI_HANDLE
LoadKernel (
  IN CONST VOLUME     *V,
  IN CONST BOOT_ENTRY *E,
  IN UINT8            *Kernel,
  IN UINTN             Size
)
{
  EFI_DEVICE_PATH_PROTOCOL *Path;
  EFI_HANDLE                Handle = NULL;
  EFI_STATUS                Status;

  if (!IsPe (Kernel, Size)) {
    Warn ("the kernel %s isn't an EFI image (it needs CONFIG_EFI_STUB)", E->Action.Kernel);
    return NULL;
  }
  Path   = FilePathOn (V->Path, E->Action.Kernel);
  Status = Path ? gBS->LoadImage (FALSE, mImage, Path, Kernel, Size, &Handle) : EFI_OUT_OF_RESOURCES;
  FreePool (Path);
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
  OABL_BUFFER  Tree;
  UINTN        Size;
  UINT8       *Kernel;
  EFI_HANDLE   Image   = NULL;
  INITRD      *Initrd  = NULL;
  UINT16      *Options = NULL;
  BOOLEAN      Ok      = TRUE;
  EFI_STATUS   Status;

  Log ("entry %s \"%s\"", E->Id, E->Title);
  // The slow part first, so that a key pressed or held meanwhile opens the picker; and the picker before
  // the try is counted: switching the device off there is not a failed boot.
  Kernel = ReadKernel (V, E, &Size);
  if (!ChooseDtb (V->Fs, &Tree)) {
    Warn ("%s: no devicetree for this device in %s, not starting it", E->Title, DTB_DIR);
    FreePool (Kernel);
    return;
  }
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
  // Before the kernel gets its place, so that it stays clear of the memory the tree reserves.
  if (Tree.Data) {
    DtbInstall (&Tree);
  }
  BufferFree (&Tree);
  Image  = Kernel ? LoadKernel (V, E, Kernel, Size) : NULL;
  FreePool (Kernel);
  Initrd = Image ? InitrdInstall (V, E, &Ok) : NULL;
  if (!Image || !Ok) {
    goto Done;
  }
  if (!SetOptions (Image, E->Action.Cmdline, &Options)) {
    Warn ("out of memory for the command line");
    goto Done;
  }
  Log ("command line: %s", E->Action.Cmdline ? E->Action.Cmdline : "");
  if (mVerbose) {
    Log ("starting %s in 5 s", E->Title);
    gBS->Stall (SECONDS (5));
  }
  Status = gBS->StartImage (Image, NULL, NULL);
  Warn ("%s returned 0x%llx", E->Title, (UINT64)Status);
  Image = NULL; // StartImage unloads an image that returns
Done:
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
    mOwnFs   = Self->DeviceHandle;
    mVerbose = Exists (mOwnFs, VERBOSE_FILE);
  }
  mOpenAbl = StartedByOpenAbl ();
  if (mOpenAbl) {
    Log ("started by OpenABL");
  }
  Tree           = FirmwareTable (&mDtbGuid);
  mFirmwareModel = Tree ? FdtModel (Tree, DTB_LIMIT) : NULL;
  Log ("the firmware's devicetree: %s", mFirmwareModel ? mFirmwareModel : "none, or without a model");
  DeviceLoad ();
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
