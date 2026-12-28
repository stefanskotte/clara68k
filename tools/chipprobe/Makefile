# chipprobe: drawing loops into Chip RAM that time themselves (session R1; README.md).
#   make        build/chipprobe/chipprobe (an AmigaDOS program, 68000 code) and build/chipprobe/rom.bin (the same
#               loops as a small ROM for tb/boot), rom_chip.bin (... run from Chip RAM)
#   make adf    build/chipprobe/chipprobe.adf: a floppy that starts by itself (needs amitools' xdftool; nothing of
#               Commodore's is on it; the boot block is the one xdftool writes)
ROOT := ../..
B    := $(ROOT)/build/chipprobe
X    := m68k-elf-
export PATH := $(HOME)/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$(PATH)
CF   := -m68000 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
        -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -Wall

all: $(B)/chipprobe $(B)/rom.bin $(B)/rom_chip.bin
$(B)/chipprobe: start.s tests.s main.c ../fpu/probe/mkhunk.py
	mkdir -p $(B)
	$(X)as -m68000 start.s -o $(B)/start.o
	$(X)gcc $(CF) -c main.c -o $(B)/main.o
	$(X)ld -q -Ttext 0 -e _start $(B)/start.o $(B)/main.o $(shell $(X)gcc -m68000 -print-libgcc-file-name) -o $(B)/chipprobe.elf
	python3 ../fpu/probe/mkhunk.py $(B)/chipprobe.elf $@
$(B)/rom.bin: rom.s tests.s
	mkdir -p $(B)
	$(X)as -m68000 rom.s -o $(B)/rom.o
	$(X)ld -Ttext 0xF80000 -e start --oformat binary $(B)/rom.o -o $@
$(B)/rom_chip.bin: rom.s tests.s
	mkdir -p $(B)
	$(X)as -m68000 --defsym CHIPCODE=1 rom.s -o $(B)/rom_chip.o
	$(X)ld -Ttext 0xF80000 -e start --oformat binary $(B)/rom_chip.o -o $@
adf: $(B)/chipprobe startup-sequence
	rm -f $(B)/chipprobe.adf
	xdftool $(B)/chipprobe.adf create + format CHIPPROBE ofs + boot install \
	  + write $(B)/chipprobe chipprobe + protect chipprobe rwed + makedir s + write startup-sequence s/startup-sequence
	xdftool $(B)/chipprobe.adf list
.PHONY: all adf
