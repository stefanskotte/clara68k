# bench c on the Musashi oracle: instruction trace and the clocks-per-instruction estimate.
#   make trace      build/bench/trace.txt (the timed second pass of run())
#   make estimate   the instruction mix and the estimate from tools/bench/estimate.py
ROOT    := $(abspath ../..)
B       := $(ROOT)/build/bench
OB      := $(ROOT)/build/oracle
MUSASHI ?= $(HOME)/Devel/m68k-ref/Musashi
CC      ?= cc
GCCFLAGS := -m68020 -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
  -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables

.PHONY: trace estimate
trace: $(B)/trace.txt
estimate: $(B)/trace.txt
	python3 estimate.py $(B)/trace.txt

$(B)/bench_c.bin: $(ROOT)/bench/bench_c.c $(ROOT)/bench/bench_c.ld
	mkdir -p $(B)
	m68k-elf-gcc $(GCCFLAGS) -c $(ROOT)/bench/bench_c.c -o $(B)/bench_c.o
	m68k-elf-ld -T $(ROOT)/bench/bench_c.ld $(B)/bench_c.o -o $(B)/bench_c.elf
	m68k-elf-objcopy -O binary $(B)/bench_c.elf $@

$(OB)/m68kops.c:
	$(MAKE) -C ../oracle

$(B)/musashi_bench: musashi_bench.c $(OB)/m68kops.c
	mkdir -p $(B)
	$(CC) -O2 -w -I$(OB) -I$(MUSASHI) -DM68K_SEPARATE_READS=1 -DM68K_INSTRUCTION_HOOK=1 \
	  -DM68K_EMULATE_PMMU=0 '-DM68K_INSTRUCTION_CALLBACK(pc)=bench_instr_hook(pc)' \
	  -o $@ musashi_bench.c $(MUSASHI)/m68kcpu.c $(OB)/m68kops.c $(MUSASHI)/m68kdasm.c \
	  $(MUSASHI)/softfloat/softfloat.c -lm

$(B)/trace.txt: $(B)/musashi_bench $(B)/bench_c.bin
	$(B)/musashi_bench $(B)/bench_c.bin $@
