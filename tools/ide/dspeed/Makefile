# dspeed: a file written to and read from a disk through the file system, timed (session D1; main.c says what it
# does).  `make` builds build/dspeed/dspeed, an AmigaDOS program for any Amiga (68000 code).
ROOT := ../../..
B    := $(ROOT)/build/dspeed
X    := m68k-elf-
export PATH := $(HOME)/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$(PATH)
CF   := -m68000 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
        -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -Wall

$(B)/dspeed: start.s main.c ../../fpu/probe/mkhunk.py
	mkdir -p $(B)
	$(X)as -m68000 start.s -o $(B)/start.o
	$(X)gcc $(CF) -c main.c -o $(B)/main.o
	$(X)ld -q -Ttext 0 -e _start $(B)/start.o $(B)/main.o $(shell $(X)gcc -m68000 -print-libgcc-file-name) -o $(B)/dspeed.elf
	python3 ../../fpu/probe/mkhunk.py $(B)/dspeed.elf $@
