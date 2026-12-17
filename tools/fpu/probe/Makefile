# The FPU probe for a real MC68882 (session A10, part 2).  `make` builds it, `make test` runs it on a pretend Amiga.
# `make table PY=...` writes probes.s again; that needs a Python with mpmath.
ROOT := ../../..
B    := $(ROOT)/build/probe
MUS  ?= $(HOME)/Devel/m68k-ref/Musashi
ORA  := $(ROOT)/build/oracle
X    := m68k-elf-
PY   ?= python3
CF   := -m68020 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
        -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -Wall -Wno-array-bounds

$(B)/fpuprobe: harness.s main.c probes.s probe.h mkhunk.py
	mkdir -p $(B)
	$(X)as -m68020 -m68882 harness.s -o $(B)/harness.o
	$(X)as -m68020 probes.s -o $(B)/probes.o
	$(X)gcc $(CF) -c main.c -o $(B)/main.o
	$(X)ld -q -Ttext 0 -e _start $(B)/harness.o $(B)/main.o $(B)/probes.o -o $(B)/fpuprobe.elf
	python3 mkhunk.py $(B)/fpuprobe.elf $@

table:
	$(PY) mkprobes.py

$(B)/libsim.dylib: simcpu.c Makefile
	$(MAKE) -C $(ROOT)/tools/oracle >/dev/null
	cc -O2 -w -shared -I$(ORA) -I$(MUS) -DM68K_INSTRUCTION_HOOK=1 -DM68K_EMULATE_TRACE=1 \
	  -DM68K_EMULATE_PMMU=0 -o $@ simcpu.c $(MUS)/m68kcpu.c $(ORA)/m68kops.c $(MUS)/m68kdasm.c $(MUS)/softfloat/softfloat.c -lm

# the pretend 68882 is our own model: no difference allowed; then nine broken ones, each must be noticed
test: $(B)/fpuprobe $(B)/libsim.dylib
	$(PY) sim.py $(B)/fpuprobe $(B)/libsim.dylib $(B)/sim.txt
	sh testbroken.sh $(PY) $(B)

# a floppy disk that starts the Amiga and runs the probe twice, once from each of two drawers; needs xdftool (amitools).
# One copy of the program: two would leave no room for the two result files.
adf: $(B)/fpuprobe startup-sequence
	rm -f $(B)/fpuprobe.adf
	xdftool $(B)/fpuprobe.adf create + format FPUPROBE ffs + boot install \
	  + write $(B)/fpuprobe fpuprobe + protect fpuprobe rwed + makedir run1 + makedir run2 \
	  + makedir s + write startup-sequence s/startup-sequence
.PHONY: table test adf
