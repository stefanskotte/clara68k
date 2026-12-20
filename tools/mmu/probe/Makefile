# The MMU probe for a real MC68030 (row A15, step 1 of docs/STUDY_68030.md 8.2).  `make` builds it, `make adf` the floppy.
ROOT := ../../..
B    := $(ROOT)/build/mmuprobe
X    := m68k-elf-
CF   := -m68020 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
        -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -Wall -Wno-array-bounds

$(B)/mmuprobe: harness.s main.c probe.h ../../fpu/probe/mkhunk.py
	mkdir -p $(B)
	$(X)as -m68030 harness.s -o $(B)/harness.o
	$(X)gcc $(CF) -c main.c -o $(B)/main.o
	$(X)ld -q -Ttext 0 -e _start $(B)/harness.o $(B)/main.o -o $(B)/mmuprobe.elf
	python3 ../../fpu/probe/mkhunk.py $(B)/mmuprobe.elf $@

# a floppy disk that starts the Amiga and runs the probe twice, once from each of two drawers; needs xdftool (amitools)
adf: $(B)/mmuprobe startup-sequence
	rm -f $(B)/mmuprobe.adf
	xdftool $(B)/mmuprobe.adf create + format MMUPROBE ffs + boot install \
	  + write $(B)/mmuprobe mmuprobe + protect mmuprobe rwed + makedir run1 + makedir run2 \
	  + makedir s + write startup-sequence s/startup-sequence
.PHONY: adf
