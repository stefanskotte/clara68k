# maprom, the MapROM program for the Amiga side (session M1; docs/ADAPTER_SPEC.md 9.1 and 11).  `make` builds it,
# `make test` checks what it says about files (in vamos, amitools' AmigaOS run-time, which has no board),
# `make adf` makes the floppy and the hand-over folder build/handover/maprom (needs amitools' xdftool; nothing of
# Commodore's and no Kickstart is on the disk).
ROOT := ../..
B    := $(ROOT)/build/maprom
X    := m68k-elf-
export PATH := $(HOME)/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$(PATH)
# The C code is for the 68000: the program must be able to say "no board" on any Amiga.
CF   := -m68000 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
        -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -Wall

$(B)/maprom: start.s core.s main.c ../fpu/probe/mkhunk.py
	mkdir -p $(B)
	$(X)as -m68030 start.s -o $(B)/start.o
	$(X)gcc $(CF) -c main.c -o $(B)/main.o
	$(X)ld -q -Ttext 0 -e _start $(B)/start.o $(B)/main.o -o $(B)/maprom.elf
	python3 ../fpu/probe/mkhunk.py $(B)/maprom.elf $@

.PHONY: test adf
test: $(B)/maprom
	sh test.sh $(B)

# The floppy: OFS, so that Kickstart 1.3 reads it too; bootable (the boot block is the one amitools' xdftool
# writes); our program, its text and a start-up script of one line.  The hand-over folder is build/handover/maprom
# (gitignored): the disk, the text, README.txt, and SHA256SUMS.txt.
H := $(ROOT)/build/handover/maprom
adf: $(B)/maprom maprom.txt startup-sequence README.txt
	mkdir -p $(H)
	rm -f $(H)/maprom.adf
	xdftool $(H)/maprom.adf create + format MAPROM ofs + boot install \
	  + write $(B)/maprom maprom + protect maprom rwed + write maprom.txt maprom.txt \
	  + makedir s + write startup-sequence s/startup-sequence
	xdftool $(H)/maprom.adf list
	cp maprom.txt README.txt $(H)/
	cp $(B)/maprom $(H)/maprom
	cd $(H) && shasum -a 256 maprom.adf maprom maprom.txt README.txt > SHA256SUMS.txt && cat SHA256SUMS.txt
