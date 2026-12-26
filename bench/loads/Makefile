# The loads of the pipeline study (docs/PIPELINE_STUDY.md): make -C bench/loads
# Each is linked like bench c (bench/bench_c.ld, $08010000, entry run) and run twice; the second pass is timed.
ROOT := $(abspath ../..)
B    := $(ROOT)/build/loads
export PATH := /opt/homebrew/bin:$(PATH)
GCCFLAGS := -m68020 -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
  -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -fno-common -fno-zero-initialized-in-bss
# dhry and mem: session P1 (27 December 2026), for the measurements of docs/LOG.md of that day
LOADS := bench_c cc copy os fp dhry mem
all: $(foreach l,$(LOADS),$(B)/$(l).bin)
$(B)/bench_c.o: $(ROOT)/bench/bench_c.c
	mkdir -p $(B)
	m68k-elf-gcc $(GCCFLAGS) -c $< -o $@
$(B)/cc.o: load_cc.c
	mkdir -p $(B)
	m68k-elf-gcc $(GCCFLAGS) -c $< -o $@
$(B)/dhry.o: load_dhry.c
	mkdir -p $(B)
	m68k-elf-gcc $(GCCFLAGS) -c $< -o $@
$(B)/fp.o: load_fp.c
	mkdir -p $(B)
	m68k-elf-gcc $(GCCFLAGS) -m68881 -fno-math-errno -c $< -o $@
$(B)/%.o: load_%.s
	mkdir -p $(B)
	m68k-elf-as -m68020 $< -o $@
$(B)/%.bin: $(B)/%.o
	m68k-elf-ld -T $(ROOT)/bench/bench_c.ld $< -o $(B)/$*.elf
	m68k-elf-objcopy -O binary $(B)/$*.elf $@
