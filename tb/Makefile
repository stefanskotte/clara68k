# Verilator test bench for the core.
#   make            build ../build/tb/tb_core
#   make smoke      assemble tests/smoke/smoke.s, run it on the core and on Musashi, compare D0
#   make ref        run the reference records of the current step (SCOPE=all: the whole reference; s4a to s4d are subsets) against the core
#   make ref WAITS=3   the same with random wait states on both ports
ROOT := $(abspath ..)
B    := $(ROOT)/build/tb
S    := $(ROOT)/build/smoke
export PATH := $(ROOT)/.venv/bin:/opt/homebrew/bin:$(PATH)

.PHONY: all smoke ref gen opmap directed
SCOPE ?= all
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

# directed test of the operation-word decode against tests/ref/opmap.txt
opmap: $(B)/tb_ref
	mkdir -p $(ROOT)/build/ref
	python3 opmap_check.py gen > $(ROOT)/build/ref/opmap.t68
	cd $(ROOT) && $(B)/tb_ref build/ref/opmap.t68 -c > build/ref/opmap.out
	python3 opmap_check.py check $(ROOT)/build/ref/opmap.out

# directed program tests (tests/directed): the log of the core must equal Musashi's
D := $(ROOT)/build/directed
$(D)/%.bin: $(ROOT)/tests/directed/%.s
	mkdir -p $(D)
	m68k-elf-as -m68020 $< -o $(D)/$*.o
	m68k-elf-ld -T $(ROOT)/bench/bench_c.ld $(D)/$*.o -o $(D)/$*.elf
	m68k-elf-objcopy -O binary $(D)/$*.elf $@

directed: $(B)/tb_core $(D)/exc.bin $(D)/exc2.bin $(D)/berr.bin
	cd $(ROOT) && $(B)/tb_core $(D)/berr.bin -x 0 | grep -v '^#' > $(D)/berr.core
	cd $(ROOT) && $(B)/tb_core $(D)/berr.bin -x 3 | grep -v '^#' > $(D)/berr.core3
	# Musashi models only this much of a 68020 bus error: vector 2 is taken, and the SR and PC it stacks
	# (its frame is not the 68020's and its RTE does not accept it): the first fault's tag, SR pair and PC
	($(ROOT)/build/oracle/musashi_prog $(D)/berr.bin 2>/dev/null || true) | grep -E '^00[048c]:' > $(D)/berr.musashi
	grep -E '^00[048c]:' $(D)/berr.core | diff $(D)/berr.musashi - && echo "directed berr: first data fault (vector, SR, stacked SR and PC) equal to Musashi"
	diff $(ROOT)/tests/directed/berr.exp $(D)/berr.core && diff $(ROOT)/tests/directed/berr.exp $(D)/berr.core3 && echo "directed berr: equal to the spec-derived log ($$(wc -l < $(D)/berr.core) lines), with and without wait states"
	$(MAKE) -C $(ROOT)/tools/oracle ../../build/oracle/musashi_prog
	$(ROOT)/build/oracle/musashi_prog $(D)/exc.bin > $(D)/exc.musashi
	cd $(ROOT) && $(B)/tb_core $(D)/exc.bin -x 0 | grep -v '^#' > $(D)/exc.core
	cd $(ROOT) && $(B)/tb_core $(D)/exc.bin -x 3 | grep -v '^#' > $(D)/exc.core3
	diff $(D)/exc.musashi $(D)/exc.core && diff $(D)/exc.musashi $(D)/exc.core3 && echo "directed exc: equal to Musashi ($$(wc -l < $(D)/exc.core) lines), with and without wait states"
	cd $(ROOT) && $(B)/tb_core $(D)/exc2.bin -x 0 | grep -v '^#' > $(D)/exc2.core
	cd $(ROOT) && $(B)/tb_core $(D)/exc2.bin -x 3 | grep -v '^#' > $(D)/exc2.core3
	diff $(ROOT)/tests/directed/exc2.exp $(D)/exc2.core && diff $(ROOT)/tests/directed/exc2.exp $(D)/exc2.core3 && echo "directed exc2: equal to the manual-derived log ($$(wc -l < $(D)/exc2.core) lines), with and without wait states"

# WinUAE cputest data (tests/WINUAE.md): make wuae SET=BASIC [WAITS=3]; the data is outside the repository
SET ?= BASIC
$(B)/tb_wuae: tb_wuae.cpp $(ROOT)/rtl/cr68020.v $(ROOT)/tools/ucode/ucode.py
	mkdir -p $(B)/wuae
	cd $(ROOT) && python3 tools/ucode/ucode.py
	cd $(ROOT) && verilator --cc --exe --build -j 8 $(VFLAGS) --public-flat-rw -CFLAGS "-O2 -std=c++17" \
	  rtl/cr68020.v tb/tb_wuae.cpp --Mdir build/tb/wuae -o ../tb_wuae >/dev/null

.PHONY: wuae
wuae: $(B)/tb_wuae
	python3 $(ROOT)/tools/wuae/wuae_run.py $(SET) -w $(WAITS)

# Session A1: bench c on the core behind a latency model of the adapter's caches and SDRAM
# (tb_est.cpp; the keys and their defaults are at the top of that file).  make est ARGS="cold=1"
$(B)/tb_est: tb_est.cpp $(ROOT)/rtl/cr68020.v $(wildcard $(ROOT)/rtl/gen/*)
	mkdir -p $(B)/est
	cd $(ROOT) && verilator --cc --exe --build -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME \
	  -Irtl --top-module cr68020 rtl/cr68020.v tb/tb_est.cpp --Mdir build/tb/est -o ../tb_est >/dev/null

.PHONY: est
est: $(B)/tb_est
	$(MAKE) -C $(ROOT)/tools/bench $(ROOT)/build/bench/bench_c.bin
	cd $(ROOT) && $(B)/tb_est build/bench/bench_c.bin $(ARGS)
