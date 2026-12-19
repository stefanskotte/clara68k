# fpucheck: a short program for the owner's Amiga that shows the FPU is there and right (19 December 2026).
#   make          build/check/fpucheck (an AmigaOS load file)
#   make cases    choose the cases again from tests/fpu/chip/unit.vec (needs the FPU unit's bench: tb/fpu/run.sh)
#   make test     the cases on the core with the FPU (Verilator), 0 and 3 wait states; the whole program on the
#                 pretend Amiga of the probe (Musashi and the reference model), with and without an FPU
#   make adf      build/check/fpucheck.adf: a floppy that starts by itself (needs xdftool)
ROOT := ../../..
B    := $(ROOT)/build/check
X    := m68k-elf-
PY   ?= python3
CF   := -m68020 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
        -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -Wall -Wno-array-bounds

$(B)/fpucheck: check.s main.c cases.s ../probe/mkhunk.py ../probe/harness.s
	mkdir -p $(B)
	$(X)as -m68020 -m68882 check.s -o $(B)/check.o
	$(X)as -m68020 cases.s -o $(B)/cases.o
	$(X)gcc $(CF) -c main.c -o $(B)/main.o
	$(X)ld -q -Ttext 0 -e _start $(B)/check.o $(B)/main.o $(B)/cases.o -o $(B)/fpucheck.elf
	python3 ../probe/mkhunk.py $(B)/fpucheck.elf $@
	$(X)as -m68020 -m68882 ../probe/harness.s -o $(B)/harness.o
	python3 loops.py $(B)/harness.o $(B)/check.o

cases:
	cd $(ROOT) && python3 tools/fpu/check/mkcheck.py

# the same cases and the same routine that runs them, without an Amiga, on the RTL
$(B)/bare.bin: check.s bare.s cases.s
	mkdir -p $(B)
	$(X)as -m68020 -m68882 check.s -o $(B)/check.o
	$(X)as -m68020 cases.s -o $(B)/cases.o
	$(X)as -m68020 -m68882 bare.s -o $(B)/bare.o
	echo 'ENTRY(run) SECTIONS { . = 0x08010000; .text : { *(.text) } .data : { *(.data) *(.bss) } }' > $(B)/bare.ld
	$(X)ld --no-warn-rwx-segments -T $(B)/bare.ld $(B)/bare.o $(B)/check.o $(B)/cases.o -o $(B)/bare.elf
	$(X)objcopy -O binary $(B)/bare.elf $@

$(B)/tb_core: $(ROOT)/rtl/cr68020.v $(ROOT)/rtl/cr_fpu.v $(ROOT)/tb/tb_core.cpp
	mkdir -p $(B)/obj
	cd $(ROOT) && verilator --cc --exe --build -j 8 -O3 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS -O2 +define+CR_CHECK \
	  +define+CR68020_FPU -Irtl --top-module cr68020 rtl/cr68020.v rtl/cr_fpu.v tb/tb_core.cpp --Mdir build/check/obj -o ../tb_core > build/check/tb_core.log 2>&1

test: $(B)/fpucheck $(B)/bare.bin $(B)/tb_core
	cd $(ROOT) && for w in 0 3; do build/check/tb_core build/check/bare.bin -x $$w > build/check/core$$w.log 2>&1; \
	  python3 tools/fpu/check/cmp.py tools/fpu/check/cases.exp build/check/core$$w.log || exit 1; done
	$(MAKE) -C ../probe $(ROOT)/build/probe/libsim.dylib
	$(PY) simcheck.py $(B)/fpucheck $(ROOT)/build/probe/libsim.dylib $(B)

adf: $(B)/fpucheck startup-sequence
	rm -f $(B)/fpucheck.adf
	xdftool $(B)/fpucheck.adf create + format FPUCHECK ofs + boot install \
	  + write $(B)/fpucheck fpucheck + protect fpucheck rwed + makedir s + write startup-sequence s/startup-sequence
.PHONY: cases test adf
