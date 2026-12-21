# tools/aibb: running AIBB 6.5 (the owner's floating-point benchmark, O-55) as a black box in an emulator, and
# the floppy for the owner.  AIBB itself is not in this repository: its archive is under ~/Devel/m68k-docs/aibb65/.
ROOT := ../..
B    := $(ROOT)/build/aibb
X    := m68k-elf-
CF   := -m68020 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
        -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -Wall

$(B)/mouse: start.s mouse.c ../fpu/probe/mkhunk.py
	mkdir -p $(B)
	$(X)as -m68020 start.s -o $(B)/start.o
	$(X)gcc $(CF) -c mouse.c -o $(B)/mouse.o
	$(X)ld -q -Ttext 0 -e _start $(B)/start.o $(B)/mouse.o -o $(B)/mouse.elf
	python3 ../fpu/probe/mkhunk.py $(B)/mouse.elf $@

# The floppy for the owner: AIBB's archive as it is, a startup-sequence, two empty drawers and our read-me.
# AIBB's files are not ours and not in this repository; SRC is the unpacked archive.  Needs xdftool (amitools).
SRC := $(HOME)/Devel/m68k-docs/aibb65/unpacked
OUT := $(HOME)/Devel/cleanroom-68020-bitstreams/aibb65
FILES := !Readme.First !Readme.IMPORTANT +33-1-6003-7015 +33-1-6003-7015.info 68040_Notes AIBB AIBB.guide AIBB.info \
         AIBB_Bug_Report_Form AIBB_Users_Manual Comparison_Systems Distribution_License System_Requirements Version_Changes
adf: startup-sequence README.txt
	mkdir -p $(B) $(OUT)
	rm -f $(B)/aibb65.adf
	xdftool $(B)/aibb65.adf create + format AIBB ofs + boot install + makedir S + makedir Libs + makedir Results \
	  + write startup-sequence S/startup-sequence + write README.txt README.cleanroom
	for f in $(FILES); do xdftool $(B)/aibb65.adf write "$(SRC)/$$f" "$$f" || exit 1; done
	xdftool $(B)/aibb65.adf protect AIBB rwed
	cp $(B)/aibb65.adf README.txt $(OUT)/
	xdftool $(OUT)/aibb65.adf list
.PHONY: adf
