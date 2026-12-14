# Verilator test bench for the core.
#   make            build ../build/tb/tb_core
#   make smoke      assemble tests/smoke/smoke.s, run it on the core and on Musashi, compare D0
#   make ref        run the reference records of the current step (SCOPE=s4b; s4a is a subset) against the core
#   make ref WAITS=3   the same with random wait states on both ports
ROOT := $(abspath ..)
B    := $(ROOT)/build/tb
S    := $(ROOT)/build/smoke
export PATH := $(ROOT)/.venv/bin:/opt/homebrew/bin:$(PATH)

.PHONY: all smoke ref gen
SCOPE ?= s4b
WAITS ?= 0
REFS  ?= $(wildcard $(ROOT)/tests/ref/random-*.t68.gz)
VFLAGS := -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Irtl --top-module cr68020
all: $(B)/tb_core $(B)/tb_ref

gen:
	cd $(ROOT) && python3 tools/ucode/ucode.py

$(B)/tb_ref: tb_ref.cpp $(ROOT)/rtl/cr68020.v $(ROOT)/tools/ucode/ucode.py
	mkdir -p $(B)/ref
	cd $(ROOT) && python3 tools/ucode/ucode.py
	cd $(ROOT) && verilator --cc --exe --build $(VFLAGS) --public-flat-rw \
	  rtl/cr68020.v tb/tb_ref.cpp --Mdir build/tb/ref -o ../tb_ref >/dev/null

# the test bench must be run from the repository root (the ROM images are read from rtl/gen)
ref: $(B)/tb_ref
	mkdir -p $(ROOT)/build/ref
	for f in $(REFS); do python3 select.py $(SCOPE) $$f; done > $(ROOT)/build/ref/$(SCOPE).t68
	cd $(ROOT) && $(B)/tb_ref build/ref/$(SCOPE).t68 -w $(WAITS) $(ARGS)

$(B)/tb_core: tb_core.cpp $(ROOT)/rtl/cr68020.v $(wildcard $(ROOT)/rtl/gen/*)
	mkdir -p $(B)/obj
	cd $(ROOT) && verilator --cc --exe --build -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME \
	  -Irtl --top-module cr68020 rtl/cr68020.v tb/tb_core.cpp --Mdir build/tb/obj -o ../tb_core >/dev/null

$(S)/smoke.bin: $(ROOT)/tests/smoke/smoke.s
	mkdir -p $(S)
	m68k-elf-as -m68020 $< -o $(S)/smoke.o
	m68k-elf-ld -T $(ROOT)/bench/bench_c.ld $(S)/smoke.o -o $(S)/smoke.elf
	m68k-elf-objcopy -O binary $(S)/smoke.elf $@

# the test bench must be run from the repository root (the ROM images are read from rtl/gen)
smoke: $(B)/tb_core $(S)/smoke.bin
	$(MAKE) -C $(ROOT)/tools/bench $(ROOT)/build/bench/musashi_bench
	$(ROOT)/build/bench/musashi_bench $(S)/smoke.bin $(S)/trace.txt
	cd $(ROOT) && $(B)/tb_core $(S)/smoke.bin 2
