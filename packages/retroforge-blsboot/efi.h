/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * The few UEFI definitions blsboot uses, from the UEFI 2.10 specification, so the build needs no
 * edk2 or gnu-efi headers. Struct layouts follow the specification's member order exactly; a
 * table is never declared shorter than the last member used.
 */
#ifndef BLSBOOT_EFI_H
#define BLSBOOT_EFI_H

#include "Base/OablBase.h"

#define EFIAPI

typedef UINTN EFI_STATUS;
typedef VOID *EFI_HANDLE;
typedef UINT64 EFI_PHYSICAL_ADDRESS;

typedef struct {
  UINT32 Data1;
  UINT16 Data2;
  UINT16 Data3;
  UINT8  Data4[8];
} EFI_GUID;

#define EFI_ERR(n) ((EFI_STATUS)((1ULL << 63) | (n)))
#define EFI_SUCCESS           ((EFI_STATUS)0)
#define EFI_LOAD_ERROR        EFI_ERR (1)
#define EFI_INVALID_PARAMETER EFI_ERR (2)
#define EFI_UNSUPPORTED       EFI_ERR (3)
#define EFI_BUFFER_TOO_SMALL  EFI_ERR (5)
#define EFI_WRITE_PROTECTED   EFI_ERR (8)
#define EFI_OUT_OF_RESOURCES  EFI_ERR (9)
#define EFI_VOLUME_CORRUPTED  EFI_ERR (10)
#define EFI_VOLUME_FULL       EFI_ERR (11)
#define EFI_NOT_FOUND         EFI_ERR (14)
#define EFI_ACCESS_DENIED     EFI_ERR (15)
#define EFI_ABORTED           EFI_ERR (21)
#define EFI_ERROR(s)          (((INT64)(s)) < 0)

typedef enum {
  EfiReservedMemoryType,
  EfiLoaderCode,
  EfiLoaderData,
  EfiBootServicesCode,
  EfiBootServicesData,
  EfiRuntimeServicesCode,
  EfiRuntimeServicesData,
  EfiConventionalMemory,
  EfiUnusableMemory,
  EfiACPIReclaimMemory,
} EFI_MEMORY_TYPE;

typedef enum { AllocateAnyPages, AllocateMaxAddress, AllocateAddress } EFI_ALLOCATE_TYPE;
typedef enum { AllHandles, ByRegisterNotify, ByProtocol } EFI_LOCATE_SEARCH_TYPE;
typedef enum { EFI_NATIVE_INTERFACE } EFI_INTERFACE_TYPE;

typedef struct {
  UINT64 Signature;
  UINT32 Revision;
  UINT32 HeaderSize;
  UINT32 CRC32;
  UINT32 Reserved;
} EFI_TABLE_HEADER;

typedef struct {
  UINT8 Type;
  UINT8 SubType;
  UINT8 Length[2];
} EFI_DEVICE_PATH_PROTOCOL;

#define DP_TYPE_MEDIA       0x04
#define DP_MEDIA_HARD_DRIVE 0x01
#define DP_MEDIA_VENDOR     0x03
#define DP_MEDIA_FILE_PATH  0x04
#define DP_TYPE_END         0x7f
#define DP_END_ENTIRE       0xff

typedef struct {
  UINT16 ScanCode;
  CHAR16 UnicodeChar;
} EFI_INPUT_KEY;

#define SCAN_UP          0x0001
#define SCAN_DOWN        0x0002
#define SCAN_VOLUME_UP   0x0080
#define SCAN_VOLUME_DOWN 0x0081
#define SCAN_SUSPEND     0x0102

typedef struct _EFI_SIMPLE_TEXT_INPUT_PROTOCOL EFI_SIMPLE_TEXT_INPUT_PROTOCOL;
struct _EFI_SIMPLE_TEXT_INPUT_PROTOCOL {
  EFI_STATUS (EFIAPI *Reset) (EFI_SIMPLE_TEXT_INPUT_PROTOCOL *This, BOOLEAN Extended);
  EFI_STATUS (EFIAPI *ReadKeyStroke) (EFI_SIMPLE_TEXT_INPUT_PROTOCOL *This, EFI_INPUT_KEY *Key);
  VOID *WaitForKey;
};

typedef struct {
  INT32   MaxMode;
  INT32   Mode;
  INT32   Attribute;
  INT32   CursorColumn;
  INT32   CursorRow;
  BOOLEAN CursorVisible;
} EFI_SIMPLE_TEXT_OUTPUT_MODE;

typedef struct _EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL;
struct _EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL {
  EFI_STATUS (EFIAPI *Reset) (EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *This, BOOLEAN Extended);
  EFI_STATUS (EFIAPI *OutputString) (EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *This, CHAR16 *String);
  VOID *TestString;
  EFI_STATUS (EFIAPI *QueryMode) (
    EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *This, UINTN ModeNumber, UINTN *Columns, UINTN *Rows
  );
  VOID *SetMode;
  EFI_STATUS (EFIAPI *SetAttribute) (EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *This, UINTN Attribute);
  EFI_STATUS (EFIAPI *ClearScreen) (EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *This);
  EFI_STATUS (EFIAPI *SetCursorPosition) (
    EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *This, UINTN Column, UINTN Row
  );
  VOID *EnableCursor;
  EFI_SIMPLE_TEXT_OUTPUT_MODE *Mode;
};

typedef struct {
  EFI_GUID VendorGuid;
  VOID    *VendorTable;
} EFI_CONFIGURATION_TABLE;

typedef struct {
  EFI_TABLE_HEADER Hdr;

  VOID *RaiseTPL;
  VOID *RestoreTPL;

  EFI_STATUS (EFIAPI *AllocatePages) (
    EFI_ALLOCATE_TYPE Type, EFI_MEMORY_TYPE MemoryType, UINTN Pages,
    EFI_PHYSICAL_ADDRESS *Memory
  );
  EFI_STATUS (EFIAPI *FreePages) (EFI_PHYSICAL_ADDRESS Memory, UINTN Pages);
  VOID *GetMemoryMap;
  EFI_STATUS (EFIAPI *AllocatePool) (EFI_MEMORY_TYPE PoolType, UINTN Size, VOID **Buffer);
  EFI_STATUS (EFIAPI *FreePool) (VOID *Buffer);

  VOID *CreateEvent;
  VOID *SetTimer;
  VOID *WaitForEvent;
  VOID *SignalEvent;
  VOID *CloseEvent;
  VOID *CheckEvent;

  EFI_STATUS (EFIAPI *InstallProtocolInterface) (
    EFI_HANDLE *Handle, EFI_GUID *Protocol, EFI_INTERFACE_TYPE InterfaceType, VOID *Interface
  );
  VOID *ReinstallProtocolInterface;
  EFI_STATUS (EFIAPI *UninstallProtocolInterface) (
    EFI_HANDLE Handle, EFI_GUID *Protocol, VOID *Interface
  );
  EFI_STATUS (EFIAPI *HandleProtocol) (EFI_HANDLE Handle, EFI_GUID *Protocol, VOID **Interface);
  VOID *Reserved;
  VOID *RegisterProtocolNotify;
  VOID *LocateHandle;
  EFI_STATUS (EFIAPI *LocateDevicePath) (
    EFI_GUID *Protocol, EFI_DEVICE_PATH_PROTOCOL **DevicePath, EFI_HANDLE *Device
  );
  EFI_STATUS (EFIAPI *InstallConfigurationTable) (EFI_GUID *Guid, VOID *Table);

  EFI_STATUS (EFIAPI *LoadImage) (
    BOOLEAN BootPolicy, EFI_HANDLE ParentImageHandle, EFI_DEVICE_PATH_PROTOCOL *DevicePath,
    VOID *SourceBuffer, UINTN SourceSize, EFI_HANDLE *ImageHandle
  );
  EFI_STATUS (EFIAPI *StartImage) (EFI_HANDLE ImageHandle, UINTN *ExitDataSize, CHAR16 **ExitData);
  VOID *Exit;
  EFI_STATUS (EFIAPI *UnloadImage) (EFI_HANDLE ImageHandle);
  VOID *ExitBootServices;

  VOID *GetNextMonotonicCount;
  EFI_STATUS (EFIAPI *Stall) (UINTN Microseconds);
  EFI_STATUS (EFIAPI *SetWatchdogTimer) (
    UINTN Timeout, UINT64 WatchdogCode, UINTN DataSize, CHAR16 *WatchdogData
  );

  VOID *ConnectController;
  VOID *DisconnectController;

  VOID *OpenProtocol;
  VOID *CloseProtocol;
  VOID *OpenProtocolInformation;

  VOID *ProtocolsPerHandle;
  EFI_STATUS (EFIAPI *LocateHandleBuffer) (
    EFI_LOCATE_SEARCH_TYPE SearchType, EFI_GUID *Protocol, VOID *SearchKey, UINTN *NoHandles,
    EFI_HANDLE **Buffer
  );
  EFI_STATUS (EFIAPI *LocateProtocol) (EFI_GUID *Protocol, VOID *Registration, VOID **Interface);
} EFI_BOOT_SERVICES;

typedef struct {
  EFI_TABLE_HEADER                 Hdr;
  CHAR16                          *FirmwareVendor;
  UINT32                           FirmwareRevision;
  EFI_HANDLE                       ConsoleInHandle;
  EFI_SIMPLE_TEXT_INPUT_PROTOCOL  *ConIn;
  EFI_HANDLE                       ConsoleOutHandle;
  EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *ConOut;
  EFI_HANDLE                       StandardErrorHandle;
  EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL *StdErr;
  VOID                            *RuntimeServices;
  EFI_BOOT_SERVICES               *BootServices;
  UINTN                            NumberOfTableEntries;
  EFI_CONFIGURATION_TABLE         *ConfigurationTable;
} EFI_SYSTEM_TABLE;

typedef struct {
  UINT32                    Revision;
  EFI_HANDLE                ParentHandle;
  EFI_SYSTEM_TABLE         *SystemTable;
  EFI_HANDLE                DeviceHandle;
  EFI_DEVICE_PATH_PROTOCOL *FilePath;
  VOID                     *Reserved;
  UINT32                    LoadOptionsSize;
  VOID                     *LoadOptions;
  VOID                     *ImageBase;
  UINT64                    ImageSize;
  EFI_MEMORY_TYPE           ImageCodeType;
  EFI_MEMORY_TYPE           ImageDataType;
  VOID                     *Unload;
} EFI_LOADED_IMAGE_PROTOCOL;

typedef struct {
  UINT16 Year;
  UINT8  Month;
  UINT8  Day;
  UINT8  Hour;
  UINT8  Minute;
  UINT8  Second;
  UINT8  Pad1;
  UINT32 Nanosecond;
  INT16  TimeZone;
  UINT8  Daylight;
  UINT8  Pad2;
} EFI_TIME;

typedef struct {
  UINT64   Size;
  UINT64   FileSize;
  UINT64   PhysicalSize;
  EFI_TIME CreateTime;
  EFI_TIME LastAccessTime;
  EFI_TIME ModificationTime;
  UINT64   Attribute;
  CHAR16   FileName[];
} EFI_FILE_INFO;

#define EFI_FILE_MODE_READ  0x1ULL
#define EFI_FILE_MODE_WRITE 0x2ULL
#define EFI_FILE_MODE_CREATE 0x8000000000000000ULL
#define EFI_FILE_DIRECTORY  0x10ULL

typedef struct _EFI_FILE_PROTOCOL EFI_FILE_PROTOCOL;
struct _EFI_FILE_PROTOCOL {
  UINT64 Revision;
  EFI_STATUS (EFIAPI *Open) (
    EFI_FILE_PROTOCOL *This, EFI_FILE_PROTOCOL **NewHandle, CHAR16 *FileName, UINT64 OpenMode,
    UINT64 Attributes
  );
  EFI_STATUS (EFIAPI *Close) (EFI_FILE_PROTOCOL *This);
  // Closes the handle, whatever it returns.
  EFI_STATUS (EFIAPI *Delete) (EFI_FILE_PROTOCOL *This);
  EFI_STATUS (EFIAPI *Read) (EFI_FILE_PROTOCOL *This, UINTN *BufferSize, VOID *Buffer);
  EFI_STATUS (EFIAPI *Write) (EFI_FILE_PROTOCOL *This, UINTN *BufferSize, VOID *Buffer);
  VOID *GetPosition;
  VOID *SetPosition;
  EFI_STATUS (EFIAPI *GetInfo) (
    EFI_FILE_PROTOCOL *This, EFI_GUID *InformationType, UINTN *BufferSize, VOID *Buffer
  );
  EFI_STATUS (EFIAPI *SetInfo) (
    EFI_FILE_PROTOCOL *This, EFI_GUID *InformationType, UINTN BufferSize, VOID *Buffer
  );
  EFI_STATUS (EFIAPI *Flush) (EFI_FILE_PROTOCOL *This);
};

typedef struct _EFI_SIMPLE_FILE_SYSTEM_PROTOCOL EFI_SIMPLE_FILE_SYSTEM_PROTOCOL;
struct _EFI_SIMPLE_FILE_SYSTEM_PROTOCOL {
  UINT64 Revision;
  EFI_STATUS (EFIAPI *OpenVolume) (EFI_SIMPLE_FILE_SYSTEM_PROTOCOL *This, EFI_FILE_PROTOCOL **Root);
};

typedef struct _EFI_LOAD_FILE2_PROTOCOL EFI_LOAD_FILE2_PROTOCOL;
struct _EFI_LOAD_FILE2_PROTOCOL {
  EFI_STATUS (EFIAPI *LoadFile) (
    EFI_LOAD_FILE2_PROTOCOL *This, EFI_DEVICE_PATH_PROTOCOL *FilePath, BOOLEAN BootPolicy,
    UINTN *BufferSize, VOID *Buffer
  );
};

// U-Boot's EFI_DT_FIXUP_PROTOCOL, which OpenABL also offers. It edits a devicetree the loader
// brings the way the firmware edits its own (memory reservations, serial numbers, the splash).
typedef struct _EFI_DT_FIXUP_PROTOCOL EFI_DT_FIXUP_PROTOCOL;
struct _EFI_DT_FIXUP_PROTOCOL {
  UINT64 Revision;
  EFI_STATUS (EFIAPI *Fixup) (EFI_DT_FIXUP_PROTOCOL *This, VOID *Fdt, UINTN *BufferSize, UINT32 Flags);
};

#define EFI_DT_APPLY_FIXUPS   0x1
#define EFI_DT_RESERVE_MEMORY 0x2

#define EFI_LOADED_IMAGE_PROTOCOL_GUID \
  { 0x5b1b31a1, 0x9562, 0x11d2, { 0x8e, 0x3f, 0x00, 0xa0, 0xc9, 0x69, 0x72, 0x3b } }
#define EFI_DEVICE_PATH_PROTOCOL_GUID \
  { 0x09576e91, 0x6d3f, 0x11d2, { 0x8e, 0x39, 0x00, 0xa0, 0xc9, 0x69, 0x72, 0x3b } }
#define EFI_SIMPLE_FILE_SYSTEM_PROTOCOL_GUID \
  { 0x964e5b22, 0x6459, 0x11d2, { 0x8e, 0x39, 0x00, 0xa0, 0xc9, 0x69, 0x72, 0x3b } }
#define EFI_FILE_INFO_GUID \
  { 0x09576e92, 0x6d3f, 0x11d2, { 0x8e, 0x39, 0x00, 0xa0, 0xc9, 0x69, 0x72, 0x3b } }
#define EFI_LOAD_FILE2_PROTOCOL_GUID \
  { 0x4006c0c1, 0xfcb3, 0x403e, { 0x99, 0x6d, 0x4a, 0x6c, 0x87, 0x24, 0xe0, 0x6d } }
#define EFI_DTB_TABLE_GUID \
  { 0xb1b621d5, 0xf19c, 0x41a5, { 0x83, 0x0b, 0xd9, 0x15, 0x2c, 0x69, 0xaa, 0xe0 } }
// The firmware's update table (UEFI 2.11, 23.4). OpenABL names itself in its first entry's class.
typedef struct {
  UINT32   FwResourceCount;
  UINT32   FwResourceCountMax;
  UINT64   FwResourceVersion;
  EFI_GUID FwClass; // of the first entry
} EFI_SYSTEM_RESOURCE_TABLE;

#define EFI_SYSTEM_RESOURCE_TABLE_GUID \
  { 0xb122a263, 0x3661, 0x4f68, { 0x99, 0x29, 0x78, 0xf8, 0xb0, 0xd6, 0x21, 0x80 } }

#define EFI_DT_FIXUP_PROTOCOL_GUID \
  { 0xe617d64c, 0xfe08, 0x46da, { 0xf4, 0xdc, 0xbb, 0xd5, 0x87, 0x0c, 0x73, 0x00 } }
// The kernel's EFI stub asks the handle with VenMedia(this)/End for its initrd (Linux 5.8+).
#define LINUX_EFI_INITRD_MEDIA_GUID \
  { 0x5568e427, 0x68fc, 0x4f3d, { 0xac, 0x74, 0xca, 0x55, 0x52, 0x31, 0xcc, 0x68 } }

#endif
