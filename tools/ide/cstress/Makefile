# cstress: code loaded from a disk and called at once, beside two tasks and a timer interrupt (session T2; main.c
# says what it does, tb/ide/stress.sh runs it under Kickstart on the whole design).
#   make            build/cstress/cstress (an AmigaDOS program, 68020 code) and build/cstress/blobs.dat (its pieces)
#   make selftest   every piece on the core alone against the generator's model (needs build/p30/tb_p30:
#                   sh tb/mmu30/build.sh), and a must-fail run: one constant of one piece changed must be noticed
ROOT := ../../..
B    := $(ROOT)/build/cstress
X    := m68k-elf-
export PATH := $(HOME)/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$(PATH)
CF   := -m68020 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
        -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -Wall -I$(B)
LIBGCC := $(shell $(X)gcc -m68020 -print-libgcc-file-name)

all: $(B)/cstress $(B)/blobs.dat
$(B)/gen.h: gen.py
	mkdir -p $(B)
	python3 gen.py $(B)
$(B)/blobs.o: $(B)/gen.h
	$(X)as -m68020 $(B)/blobs.s -o $@
$(B)/tasks.o: $(B)/gen.h
	$(X)as -m68020 $(B)/tasks.s -o $@
$(B)/blobs.dat: $(B)/blobs.o
	$(X)ld -Ttext 0 -e blobs $< -o $(B)/blobs.elf
	$(X)objcopy -O binary $(B)/blobs.elf $@
$(B)/cstress: start.s main.c $(B)/gen.h $(B)/tasks.o ../../fpu/probe/mkhunk.py
	$(X)as -m68020 start.s -o $(B)/start.o
	$(X)gcc $(CF) -c main.c -o $(B)/main.o
	$(X)ld -q -Ttext 0 -e _start $(B)/start.o $(B)/main.o $(B)/tasks.o $(LIBGCC) -o $(B)/cstress.elf
	python3 ../../fpu/probe/mkhunk.py $(B)/cstress.elf $@

selftest: $(B)/blobs.o $(B)/tasks.o selftest.c selftest.s
	$(X)as -m68020 selftest.s -o $(B)/st.o
	$(X)gcc $(CF) -c selftest.c -o $(B)/stc.o
	$(X)ld -Ttext 0 -e vec $(B)/st.o $(B)/stc.o $(B)/tasks.o $(B)/blobs.o $(LIBGCC) -o $(B)/st.elf
	$(X)objcopy -O binary $(B)/st.elf $(B)/st.bin
	cd $(ROOT) && build/p30/tb_p30 build/cstress/st.bin -o build/cstress/out -c 50000000 2>&1 | tail -1 | tee build/cstress/st.txt
	grep -q 'ended, status 00000000' $(B)/st.txt
	@# must fail: the first constant of piece 7 with one bit turned
	awk '/^b7:/ { on = 1 } on && /#0x[0-9A-F]+,%d0/ && !done { sub(/#0x/, "#1^0x"); done = 1 } { print }' $(B)/blobs.s > $(B)/blobs_bad.s
	$(X)as -m68020 $(B)/blobs_bad.s -o $(B)/blobs_bad.o
	$(X)ld -Ttext 0 -e vec $(B)/st.o $(B)/stc.o $(B)/tasks.o $(B)/blobs_bad.o $(LIBGCC) -o $(B)/st_bad.elf
	$(X)objcopy -O binary $(B)/st_bad.elf $(B)/st_bad.bin
	cd $(ROOT) && build/p30/tb_p30 build/cstress/st_bad.bin -o build/cstress/out -c 50000000 2>&1 | tail -1 | tee build/cstress/st_bad.txt
	grep -q 'ended, status 00000008' $(B)/st_bad.txt
	@echo "cstress selftest: pass (every piece gives the model's result; a changed constant in piece 7 is noticed)"
.PHONY: all selftest
