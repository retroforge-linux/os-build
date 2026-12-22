# retroforge-jpeg — a Godot extension that decodes JPEGs with the image's NEON libturbojpeg, for the
# OGUI plugin's art (see src/retroforge-jpeg.c; the plugin's art_paths.gd loads it).
#
# src/gdextension_interface.h is Godot 4.7.1's own (`godot --headless --dump-gdextension-interface`,
# MIT), OGUI's engine. A later Godot keeps the interface, so it only moves to use something newer.
#
# As retroforge-gptk-interpose, a shared library built against the container's newer glibc: `make`
# checks that no symbol it imports needs a glibc newer than 2.34 (dlopen's version since it moved into
# libc).
#
#   make            aarch64 -> build/libretroforge-jpeg.so
#   make host       this machine (for tests/test-jpeg-decoder.sh) -> $(HOSTDIR)/libretroforge-jpeg.so
#
# Run inside the build image:
#   docker run --rm -v "$PWD":/src -w /src retroforge-build -c 'make -C apps/retroforge-jpeg'

CROSS   ?= aarch64-linux-gnu-
CC      := $(CROSS)gcc
HOSTCC  ?= cc
STRIP   := $(CROSS)strip
OBJDUMP := $(CROSS)objdump

CFLAGS  := -O2 -std=c11 -Wall -Wextra -fPIC -shared -fvisibility=hidden
LDLIBS  := -ldl

LIB     := build/libretroforge-jpeg.so
HOSTDIR ?= build/host
SRC     := src/retroforge-jpeg.c
HDR     := src/gdextension_interface.h

.PHONY: all host clean

all: $(LIB)

$(LIB): $(SRC) $(HDR)
	@mkdir -p build
	$(CC) $(CFLAGS) -o $@ $(SRC) $(LDLIBS)
	$(STRIP) --strip-unneeded $@
	@newest=$$($(OBJDUMP) -T $@ | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1); \
	  echo "[retroforge] jpeg: $@ (needs $$newest)"; \
	  [ "$$(printf '%s\n' "$$newest" GLIBC_2.34 | sort -V | tail -1)" = GLIBC_2.34 ] \
	    || { echo "[retroforge] jpeg: $$newest is newer than GLIBC_2.34" >&2; rm -f $@; exit 1; }

host: $(HOSTDIR)/libretroforge-jpeg.so

$(HOSTDIR)/libretroforge-jpeg.so: $(SRC) $(HDR)
	@mkdir -p $(HOSTDIR)
	$(HOSTCC) $(CFLAGS) -o $@ $(SRC) $(LDLIBS)

clean:
	rm -rf build
