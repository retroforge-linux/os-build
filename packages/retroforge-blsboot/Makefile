# SPDX-License-Identifier: GPL-3.0-or-later
#
# blsbootaa64.efi, built as OpenABL builds its own EFI program: clang for an aarch64 Windows target
# (a UEFI image is PE/COFF) and lld-link.
#
#   make OPENABL=<OpenABL source tree>
#
# OpenABL's Base/ (text, buffers, printf) and Core/Bls.c + Core/BootEntry.c (the Boot Loader
# Specification rules: entry files, boot counters, loader.conf, the order) are compiled in
# unchanged. Without OABL_UEFI, Base/OablBase.h defines edk2's base types itself, so no edk2
# headers are needed; efi.h has the rest.

ifeq ($(origin CC),default)
CC := clang
endif
ifeq ($(origin LD),default)
LD := lld-link
endif
OPENABL ?= OpenABL
OBJ     ?= obj

OWN_SRCS  := blsboot.c fdt.c inflate.c rt.c
OABL_SRCS := Base/Buffer.c Base/Print.c Base/Text.c Core/BootEntry.c Core/Bls.c

# -O2, not OpenABL's -Oz: the program has no size limit, and inflating the kernel is the one
# thing it does that takes time.
FLAGS := -target aarch64-unknown-windows -ffreestanding -fno-stack-protector -fshort-wchar \
	-fno-math-errno -O2 -ffunction-sections -fdata-sections -std=gnu11 -I. -I$(OPENABL)

.PHONY: all clean
all: blsbootaa64.efi

blsbootaa64.efi: $(OWN_SRCS:%.c=$(OBJ)/%.o) $(OABL_SRCS:%.c=$(OBJ)/openabl/%.o)
	$(LD) /entry:efi_main /subsystem:efi_application /nodefaultlib /machine:arm64 /opt:ref \
		/out:$@ $^

$(OBJ)/%.o: %.c efi.h fdt.h inflate.h rt.h
	@mkdir -p $(@D)
	$(CC) $(FLAGS) -Wall -Wextra -Wno-unused-parameter -Werror -c $< -o $@

# Not -Werror: a newer clang's new warning in OpenABL's code is not ours to fail on.
$(OBJ)/openabl/%.o: $(OPENABL)/%.c
	@mkdir -p $(@D)
	$(CC) $(FLAGS) -Wall -Wno-unused-parameter -c $< -o $@

clean:
	rm -rf $(OBJ) blsbootaa64.efi
