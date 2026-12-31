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
# XDEF=+define+NAME: a trial of the pipeline study (docs/PIPELINE_STUDY.md); use a clean build/ for it
XDEF ?=
# CPU=030: the same benches for the core as a 68030 (docs/MMU_SPEC.md section 16, session S3: CR68030, with the
# registers-only MMU stub inside), built in build/tb030; `make CPU=030 ref opmap directed smoke`, and `make mmu-rx`
CPU  ?= 020
# Which processor a command tests is printed by every run of make in this directory.  Since 26 December 2026 the
# 68030 with its MMU is the design's default build (syn/cpu.sh, docs/MMU_SPEC.md 13.5); the test commands have
# kept their meaning, so that a command line of before tests what it tested (README.md has the table):
#   nothing, or CPU=020   the 68020: the core alone, and the whole design
#   CPU=030               the 68030's core alone, with the MMU's registers as a stub (ref, opmap, directed, smoke, kick)
#   MMU=1                 the 68030 with its MMU block in the whole design (adapter, prof, ide, a7); IDENT=1 with it
#   mmu, mmu-ref, mmu30, mmu-rx, mmu-top-mutants and fpu30 are the 68030's whatever is given
ifneq ($(filter-out 020 030,$(CPU)),)
$(error CPU=$(CPU): the processor is 020 or 030)
endif
ifneq ($(and $(MMU),$(filter 020,$(CPU)),$(filter command% environment%,$(origin CPU))),)
$(error CPU=020 with MMU=1: MMU=1 is the 68030 with its MMU block; leave one of the two out)
endif
P_020 := the 68020 (CPU=020 or nothing given)
P_030 := the core of the 68030 alone (CPU=030)
P_MMU := the 68030 with its MMU block (MMU=1$(if $(IDENT), IDENT=1))
$(info == tb: the processor under test is $(if $(MMU),$(P_MMU),$(if $(filter 030,$(CPU)),$(P_030),$(P_020))); the targets mmu mmu-ref mmu30 mmu-rx mmu-top-mutants and fpu30 are the 68030's in any case)
BD   := build/tb
CSRC := rtl/cr68020.v
ifeq ($(CPU),030)
# (exc.s: its line F word in user state is one of coprocessor number 7 and type 110; number 0 is the 68030's own, see mmu-rx)
DASF := --defsym CPU030=1
B    := $(ROOT)/build/tb030
BD   := build/tb030
XDEF += +define+CR68030 +define+CR68030_STUB
CSRC := rtl/cr68020.v rtl/cr_mmu_stub.v
endif
VFLAGS := -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Irtl --top-module cr68020 $(XDEF)
all: $(B)/tb_core $(B)/tb_ref

gen:
	cd $(ROOT) && python3 tools/ucode/ucode.py

$(B)/tb_ref: tb_ref.cpp $(ROOT)/rtl/cr68020.v $(ROOT)/tools/ucode/ucode.py
	mkdir -p $(B)/ref
	cd $(ROOT) && python3 tools/ucode/ucode.py
	cd $(ROOT) && verilator --cc --exe --build $(VFLAGS) --public-flat-rw \
	  $(CSRC) tb/tb_ref.cpp --Mdir $(BD)/ref -o ../tb_ref >/dev/null

# the test bench must be run from the repository root (the ROM images are read from rtl/gen)
ref: $(B)/tb_ref
	mkdir -p $(ROOT)/build/ref
	for f in $(REFS); do python3 select.py $(SCOPE) $$f; done > $(ROOT)/build/ref/$(SCOPE).t68
ifeq ($(CPU),030)
	# (a 68030: a word of line F with coprocessor number 0 and type 000 is privileged in user state, MMU_SPEC section 3;
	# ref030.py passes if those records, and no others, differ from the 68020 reference)
	cd $(ROOT) && ($(B)/tb_ref build/ref/$(SCOPE).t68 -w $(WAITS) $(ARGS) > build/ref/$(SCOPE).030.out || true)
	python3 mmu_rx/ref030.py $(ROOT)/build/ref/$(SCOPE).t68 $(ROOT)/build/ref/$(SCOPE).030.out
else
	cd $(ROOT) && $(B)/tb_ref build/ref/$(SCOPE).t68 -w $(WAITS) $(ARGS)
endif

$(B)/tb_core: tb_core.cpp $(ROOT)/rtl/cr68020.v $(wildcard $(ROOT)/rtl/gen/*)
	mkdir -p $(B)/obj
	cd $(ROOT) && verilator --cc --exe --build -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME \
	  -Irtl --top-module cr68020 $(XDEF) $(CSRC) tb/tb_core.cpp --Mdir $(BD)/obj -o ../tb_core >/dev/null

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
	python3 opmap_check.py check $(ROOT)/build/ref/opmap.out $(if $(filter 030,$(CPU)),--030)

# directed program tests (tests/directed): the log of the core must equal Musashi's
D := $(ROOT)/build/directed$(if $(filter 030,$(CPU)),030)
$(D)/%.bin: $(ROOT)/tests/directed/%.s
	mkdir -p $(D)
	m68k-elf-as -m68020 $(DASF) $< -o $(D)/$*.o
	m68k-elf-ld -T $(ROOT)/bench/bench_c.ld $(D)/$*.o -o $(D)/$*.elf
	m68k-elf-objcopy -O binary $(D)/$*.elf $@

directed: $(B)/tb_core $(D)/exc.bin $(D)/exc2.bin $(D)/berr.bin $(D)/pred.bin $(D)/aej.bin
	$(MAKE) -C $(ROOT)/tools/oracle ../../build/oracle/musashi_prog
	cd $(ROOT) && $(B)/tb_core $(D)/berr.bin -x 0 | grep -v '^#' > $(D)/berr.core
	cd $(ROOT) && $(B)/tb_core $(D)/berr.bin -x 3 | grep -v '^#' > $(D)/berr.core3
	# Musashi models only this much of a 68020 bus error: vector 2 is taken, and the SR and PC it stacks
	# (its frame is not the 68020's and its RTE does not accept it): the first fault's tag, SR pair and PC
	($(ROOT)/build/oracle/musashi_prog $(D)/berr.bin 2>/dev/null || true) | grep -E '^00[048c]:' > $(D)/berr.musashi
	grep -E '^00[048c]:' $(D)/berr.core | diff $(D)/berr.musashi - && echo "directed berr: first data fault (vector, SR, stacked SR and PC) equal to Musashi"
	# (S6: as a 68030 the frames are those of docs/MMU_SPEC.md section 9: berr030.exp is berr.exp with 18 lines changed,
	# the format word and the special status word of every fault: RC and RB say what the queue held, a fetch that
	# faults gives the long frame with FC and FB)
	diff $(ROOT)/tests/directed/$(if $(filter 030,$(CPU)),berr030.exp,berr.exp) $(D)/berr.core && diff $(ROOT)/tests/directed/$(if $(filter 030,$(CPU)),berr030.exp,berr.exp) $(D)/berr.core3 && echo "directed berr: equal to the spec-derived log ($$(wc -l < $(D)/berr.core) lines), with and without wait states"
	$(ROOT)/build/oracle/musashi_prog $(D)/exc.bin > $(D)/exc.musashi
	cd $(ROOT) && $(B)/tb_core $(D)/exc.bin -x 0 | grep -v '^#' > $(D)/exc.core
	cd $(ROOT) && $(B)/tb_core $(D)/exc.bin -x 3 | grep -v '^#' > $(D)/exc.core3
	diff $(D)/exc.musashi $(D)/exc.core && diff $(D)/exc.musashi $(D)/exc.core3 && echo "directed exc: equal to Musashi ($$(wc -l < $(D)/exc.core) lines), with and without wait states"
	cd $(ROOT) && $(B)/tb_core $(D)/exc2.bin -x 0 | grep -v '^#' > $(D)/exc2.core
	cd $(ROOT) && $(B)/tb_core $(D)/exc2.bin -x 3 | grep -v '^#' > $(D)/exc2.core3
	diff $(ROOT)/tests/directed/exc2.exp $(D)/exc2.core && diff $(ROOT)/tests/directed/exc2.exp $(D)/exc2.core3 && echo "directed exc2: equal to the manual-derived log ($$(wc -l < $(D)/exc2.core) lines), with and without wait states"
	# the branch predictor (docs/ARCH.md section 22): right and wrong guesses, code that changes, exceptions in guessed paths
	$(ROOT)/build/oracle/musashi_prog $(D)/pred.bin > $(D)/pred.musashi
	cd $(ROOT) && $(B)/tb_core $(D)/pred.bin -x 0 | grep -v '^#' > $(D)/pred.core
	cd $(ROOT) && $(B)/tb_core $(D)/pred.bin -x 3 | grep -v '^#' > $(D)/pred.core3
	cd $(ROOT) && $(B)/tb_core $(D)/pred.bin -x 12 | grep -v '^#' > $(D)/pred.core12
	diff $(D)/pred.musashi $(D)/pred.core && diff $(D)/pred.musashi $(D)/pred.core3 && diff $(D)/pred.musashi $(D)/pred.core12 && echo "directed pred: equal to Musashi ($$(wc -l < $(D)/pred.core) lines), without wait states and with 0 to 3 and 0 to 12"
	# an address error in the clock of a wrong guess's flush (O-205, docs/ARCH.md 26.8): the frame is written and the
	# vector read, for the 68020 and the 68030 alike (tests/directed/aej.s, its log written by hand)
	cd $(ROOT) && for w in 0 3 12; do $(B)/tb_core $(D)/aej.bin -x $$w | grep -v '^#' > $(D)/aej.core$$w; diff $(ROOT)/tests/directed/aej.exp $(D)/aej.core$$w || exit 1; done
	@echo "directed aej: equal to the hand-written log ($$(wc -l < $(D)/aej.core0) lines), without wait states and with 0 to 3 and 0 to 12"

# WinUAE cputest data (tests/WINUAE.md): make wuae SET=BASIC [WAITS=3]; the data is outside the repository
SET ?= BASIC
$(B)/tb_wuae: tb_wuae.cpp $(ROOT)/rtl/cr68020.v $(ROOT)/tools/ucode/ucode.py
	mkdir -p $(B)/wuae
	cd $(ROOT) && python3 tools/ucode/ucode.py
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(VFLAGS) --public-flat-rw -CFLAGS "-O2 -std=c++17" \
	  rtl/cr68020.v tb/tb_wuae.cpp --Mdir build/tb/wuae -o ../tb_wuae >/dev/null

.PHONY: wuae
wuae: $(B)/tb_wuae
	python3 $(ROOT)/tools/wuae/wuae_run.py $(SET) -w $(WAITS)

# ... and the sets for the FPU: make wuae-fpu SET=FBASIC DATA=directory (tests/WINUAE.md says how the data is made)
DATA ?= $(HOME)/Devel/m68k-ref/cputest-data/68020
$(B)/tb_wuae_fpu: tb_wuae.cpp $(ROOT)/rtl/cr68020.v $(ROOT)/rtl/cr_fpu.v $(ROOT)/tools/ucode/ucode.py
	mkdir -p $(B)/wuae_fpu
	cd $(ROOT) && python3 tools/ucode/ucode.py
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(VFLAGS) +define+CR68020_FPU --public-flat-rw -CFLAGS "-O2 -std=c++17 -DFPU" \
	  rtl/cr68020.v rtl/cr_fpu.v tb/tb_wuae.cpp --Mdir build/tb/wuae_fpu -o ../tb_wuae_fpu >/dev/null
.PHONY: wuae-fpu
wuae-fpu: $(B)/tb_wuae_fpu
	python3 $(ROOT)/tools/wuae/wuae_run.py $(SET) -w $(WAITS) -d $(DATA) -fpu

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

# ---------------------------------------------------------------------------
# Phase 2, the adapter (tb/adapter/README.md):  make adapter
#   the decoder against the memory map, then the test ROM on the adapter's top level with the
#   model of the Amiga side: all 12 phases of 7M, with and without random wait clocks, other
#   DTACK timings, interrupt line timings, and runs that must fail: the model misbehaves, or the
#   adapter is built with one of its rules broken, and a check must notice.
# MMU=1: the 68030 with its MMU block (rtl/mmu) in the design, in a build directory of its own (session S5 of
# docs/MMU_SPEC.md); the scripts take the directory from ADIR
# IDENT=1 (with MMU=1): the test ROMs switch an identity mapping on behind their first instructions
# (adapter/rom/ident.s); a build directory of its own again
# VJ: how many compilers a build of a bench may run at once (a shared machine: make VJ=2)
VJ    ?= 8
# EQV=1: revision 10's MMU block, disk board and instruction cache beside the new ones, every output compared in
# every clock (tb/eqv/README.md; after python3 tb/eqv/gen.py); a build directory of its own
# SI=1 (session SI1): the design as it is built for the SoftIce module: the memory with 32 data lines
# (rtl/softice/b64_sdram32.v, the defines B64_SD32 and B64_SOFTICE) and its model (tb/softice/sdram32_model.h);
# a build directory of its own.  `make MMU=1 SI=1 adapter`, `fast`, `ide` ...; tb/softice/README.md
AD    := adapter$(if $(MMU),030)$(if $(IDENT),id)$(if $(EQV),eqv)$(if $(SI),si)
SIDEF := $(if $(SI),+define+B64_SD32 +define+B64_SOFTICE -CFLAGS "-DTB_SD32")
SIRTL := $(if $(SI),rtl/softice/b64_sdram32.v)
SIDEP := $(if $(SI),$(ROOT)/rtl/softice/b64_sdram32.v softice/sdram32_model.h)
ROMAS := m68k-elf-as -m68020 $(if $(IDENT),--defsym IDENT=1) $(if $(IDENT32K),--defsym IDENT32K=1)
export ADIR := build/$(AD)
A     := $(ROOT)/build/$(AD)
ARTL  := $(if $(MMU),rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v) \
          rtl/cr68020.v rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v \
         rtl/adapter/b64_bus.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v tb/adapter/ecp5_sim.v tb/adapter/pll_sim.v $(SIRTL)
AVF   := -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl --pins-inout-enables \
         --public-flat-rw -CFLAGS "-O2 -std=c++17" $(XDEF) $(if $(MMU),+define+CR68030 -CFLAGS "-DTB_MMU") $(if $(EQV),+define+TB_EQV -Ibuild/eqv) $(SIDEF)
APWR  ?= 10
# the debug channel in the bench: 8 clocks a bit, a status line every 400,000 clocks
AGEN  := -GPWRUP_BIT=$(APWR) -GDBG_BAUD=8 -GDBG_SEC=400000

# the boot ROM of the control board (fw/bootrom.s): the hex file is checked in, and made again when the source changes
.PHONY: bootrom
bootrom: $(ROOT)/fw/bootrom.hex
$(ROOT)/fw/bootrom.hex: $(ROOT)/fw/bootrom.s $(ROOT)/fw/mkhex.py
	mkdir -p $(A)
	m68k-elf-as -m68020 $(ROOT)/fw/bootrom.s -o $(A)/bootrom.o
	m68k-elf-objcopy -O binary -j .text $(A)/bootrom.o $(A)/bootrom.bin
	python3 $(ROOT)/fw/mkhex.py $(A)/bootrom.bin $@

# the debug channel's text
$(ROOT)/fw/dbgtext.hex: $(ROOT)/fw/dbgtext.py
	python3 $< $@

$(A)/tb_adapter: adapter/tb_adapter.cpp adapter/prof.h adapter/amiga_model.h adapter/dbg_check.h adapter/link_check.h adapter/gap_check.h adapter/sdram_model.h $(SIDEP) $(addprefix $(ROOT)/,$(ARTL)) $(wildcard $(ROOT)/rtl/gen/*) $(ROOT)/fw/bootrom.hex $(ROOT)/fw/dbgtext.hex
	mkdir -p $(A)/obj
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) $(AGEN) --top-module b64_top $(ARTL) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj -o ../tb_adapter >/dev/null

# the same top level with the grid's phase constant three clocks early (4; the 12x default is 1): the bus checker must object
$(A)/tb_adapter_ofs: $(A)/tb_adapter
	mkdir -p $(A)/obj_ofs
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) $(AGEN) -GPHASE_OFS=4 --top-module b64_top $(ARTL) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_ofs -o ../tb_adapter_ofs >/dev/null

# the same top level with the bench's fault register (b64_top.v, B64_FAULTS): runs that break one
# rule of the adapter each, which a check of the regression must notice
$(A)/tb_adapter_flt: $(A)/tb_adapter
	mkdir -p $(A)/obj_flt
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) -CFLAGS "-DB64_FAULTS" -DB64_FAULTS $(AGEN) --top-module b64_top $(ARTL) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_flt -o ../tb_adapter_flt >/dev/null

# the same top level with the SDRAM's read data taken at the rising edge (b64_sdram.v, RD_EDGE)
$(A)/tb_adapter_re: $(A)/tb_adapter
	mkdir -p $(A)/obj_re
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) $(AGEN) -GSD_RD_EDGE=1 --top-module b64_top $(ARTL) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_re -o ../tb_adapter_re >/dev/null

# the neighbours of the 12x default pair of PHASE_OFS and DTACK_LAT (1 and 3; adapter/run.sh says why these), the
# build without boards, and one whose debug channel has a short watchdog, for the small ROM (rom/dbg.s)
VARS  := ofs0:-GPHASE_OFS=0 ofs2:-GPHASE_OFS=2 lat2:-GDTACK_LAT=2 lat4:-GDTACK_LAT=4 plain:-GPLAIN=1 wd:-GDBG_WD=13
VBIN  := $(foreach v,$(VARS),$(A)/tb_adapter_$(firstword $(subst :, ,$(v))))
$(VBIN): $(A)/tb_adapter_%: $(A)/tb_adapter
	mkdir -p $(A)/obj_$*
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) $(AGEN) $(patsubst $*:%,%,$(filter $*:%,$(VARS))) --top-module b64_top $(ARTL) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_$* -o ../tb_adapter_$* >/dev/null

# the same top level with the FPU, for its small ROM (rom/fpu.s) and the test ROM, at 12x and 14x
$(A)/tb_adapter_fpu: $(A)/tb_adapter $(ROOT)/rtl/cr_fpu.v
	mkdir -p $(A)/obj_fpu
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) -CFLAGS "-DTB_FPU" +define+CR68020_FPU $(AGEN) --top-module b64_top $(ARTL) rtl/cr_fpu.v \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_fpu -o ../tb_adapter_fpu >/dev/null
$(A)/tb_adapter_14fpu: $(A)/tb_adapter $(ROOT)/rtl/cr_fpu.v
	mkdir -p $(A)/obj_14fpu
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) +define+CR68020_FPU -CFLAGS "-DMUL=14 -DTB_FPU" $(AGEN) -GMUL=14 -GLOCK_BIT=4 --top-module b64_top $(ARTL) rtl/cr_fpu.v \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_14fpu -o ../tb_adapter_14fpu >/dev/null

# the same top level at 14x: the clock from the PLL (b64_clk.v), which the bench plays.  The variants:
# CAS latency 2, the read data at the falling edge, the grid a clock early, the new clock at another place against 7M
V14   := 14: 14cl2:-GSD_CL=2 14fall:-GSD_RD_EDGE=0 14ofs:-GPHASE_OFS=9 14ref3:-GREF_STEP=3 14ref5:-GREF_STEP=5 14lat4:-GDTACK_LAT=4
V14B  := $(foreach v,$(V14),$(A)/tb_adapter_$(firstword $(subst :, ,$(v))))
# (the Makefile too: a build whose parameters have changed must not be left over)
$(V14B): $(A)/tb_adapter_%: $(A)/tb_adapter Makefile
	mkdir -p $(A)/obj_$*
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) -CFLAGS "-DMUL=14" $(AGEN) -GMUL=14 -GLOCK_BIT=4 $(patsubst $*:%,%,$(filter $*:%,$(V14))) $(if $(filter 14ref3,$*),-GPHASE_OFS=7) $(if $(filter 14ref5,$*),-GPHASE_OFS=9) --top-module b64_top $(ARTL) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_$* -o ../tb_adapter_$* >/dev/null

# the caches without the core: random accesses at both ports against a plain memory model
CRTL  := rtl/adapter/b64_decode.v rtl/adapter/b64_ctl.v rtl/adapter/b64_sdram.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v tb/adapter/cache_rt.v $(SIRTL)
$(A)/tb_cache_rt: adapter/tb_cache_rt.cpp adapter/sdram_model.h $(addprefix $(ROOT)/,$(CRTL)) $(ROOT)/fw/bootrom.hex
	mkdir -p $(A)/obj_crt
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) -O3 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING \
	  --public-flat-rw -CFLAGS "-O2 -std=c++17 -Wno-format-security" $(if $(EQV),+define+TB_EQV -Ibuild/eqv) $(SIDEF) --top-module cache_rt $(CRTL) tb/adapter/tb_cache_rt.cpp --Mdir build/$(AD)/obj_crt -o ../tb_cache_rt >/dev/null

# ... with the memory of the 14x build: CAS latency 3, the period
$(A)/tb_cache_rt14: $(A)/tb_cache_rt
	mkdir -p $(A)/obj_crt14
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) -O3 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -GSD_CL=3 -GSD_REF=746 \
	  --public-flat-rw -CFLAGS "-O2 -std=c++17 -Wno-format-security -DMUL=14" $(SIDEF) $(if $(SI),-GSD_TRAS=5) --top-module cache_rt $(CRTL) tb/adapter/tb_cache_rt.cpp --Mdir build/$(AD)/obj_crt14 -o ../tb_cache_rt14 >/dev/null

$(A)/tb_decode: adapter/tb_decode.cpp $(ROOT)/rtl/adapter/b64_decode.v
	mkdir -p $(A)/obj_dec
	cd $(ROOT) && verilator --cc --exe --build -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME \
	  --top-module b64_decode rtl/adapter/b64_decode.v tb/adapter/tb_decode.cpp --Mdir build/$(AD)/obj_dec -o ../tb_decode >/dev/null

$(ROOT)/build/bench/bench_c.bin: $(ROOT)/bench/bench_c.c $(ROOT)/bench/bench_c.ld
	$(MAKE) -C $(ROOT)/tools/bench $@

$(A)/rom.bin: adapter/rom/rom.s adapter/rom/rom.ld $(ROOT)/build/bench/bench_c.bin adapter/rom/ident.s
	mkdir -p $(A)
	$(ROMAS) -I $(ROOT)/build/bench adapter/rom/rom.s -o $(A)/rom.o
	m68k-elf-ld -T adapter/rom/rom.ld $(A)/rom.o -o $(A)/rom.elf
	m68k-elf-objcopy -O binary $(A)/rom.elf $@

# The pipeline study's loads (docs/PIPELINE_STUDY.md): one small ROM per load of bench/loads, which copies
# it to fast RAM and calls it twice; tb_adapter with prof=1 says where the clocks of the second pass go.
PLOADS = bench_c cc copy os fp
$(ROOT)/build/loads/%.bin: $(wildcard $(ROOT)/bench/loads/*)
	$(MAKE) -C $(ROOT)/bench/loads
$(A)/prof_%.bin: adapter/rom/prof.s adapter/rom/rom.ld $(ROOT)/build/loads/%.bin adapter/rom/ident.s
	@mkdir -p $(A)/prof_$*
	cp $(ROOT)/build/loads/$*.bin $(A)/prof_$*/load.bin
	$(ROMAS) -I $(A)/prof_$* adapter/rom/prof.s -o $(A)/prof_$*.o
	m68k-elf-ld -T adapter/rom/rom.ld $(A)/prof_$*.o -o $(A)/prof_$*.elf
	m68k-elf-objcopy -O binary $(A)/prof_$*.elf $@
prof: $(A)/tb_adapter $(A)/tb_adapter_fpu $(foreach l,$(PLOADS),$(A)/prof_$(l).bin)
	@cd $(ROOT) && for l in bench_c cc copy os; do $(A)/tb_adapter $(A)/prof_$$l.bin prof=1 2>&1 | grep -E '^PROF|bench c from' ; done
	@cd $(ROOT) && $(A)/tb_adapter_fpu $(A)/prof_fp.bin prof=1 2>&1 | grep -E '^PROF|bench c from'
.PRECIOUS: $(ROOT)/build/loads/%.bin
.PHONY: prof
$(A)/dbg.bin $(A)/link.bin $(A)/fpu.bin $(A)/fputime.bin $(A)/irqoff.bin $(A)/nogap.bin: $(A)/%.bin: adapter/rom/%.s adapter/rom/rom.ld adapter/rom/ident.s
	mkdir -p $(A)
	$(ROMAS) adapter/rom/$*.s -o $(A)/$*.o
	m68k-elf-ld -T adapter/rom/rom.ld $(A)/$*.o -o $(A)/$*.elf
	m68k-elf-objcopy -O binary $(A)/$*.elf $@

# (S9) the 68030's faster form of translation: a program with translation tables of its own (pages that are not
# mapped onto themselves), only in the 68030 build
$(A)/xlat.bin: adapter/rom/xlat.s adapter/rom/rom.ld
	mkdir -p $(A)
	m68k-elf-as -m68030 adapter/rom/xlat.s -o $(A)/xlat.o
	m68k-elf-ld -T adapter/rom/rom.ld $(A)/xlat.o -o $(A)/xlat.elf
	m68k-elf-objcopy -O binary $(A)/xlat.elf $@

.PHONY: adapter
adapter: $(if $(MMU),$(A)/xlat.bin) $(A)/tb_adapter $(VBIN) $(V14B) $(A)/tb_adapter_fpu $(A)/tb_adapter_14fpu $(A)/dbg.bin $(A)/link.bin $(A)/fpu.bin $(A)/tb_adapter_ofs $(A)/tb_adapter_flt $(A)/tb_adapter_re $(A)/tb_decode $(A)/tb_cache_rt $(A)/tb_cache_rt14 $(A)/rom.bin $(A)/irqoff.bin $(A)/nogap.bin
	$(A)/tb_decode
	cd $(ROOT) && sh tb/adapter/run.sh

include a7/a7.mk
include softice/softice.mk

# ---------------------------------------------------------------------------
# The floating-point unit (session A10, docs/FPU_ARCH.md section 10; a build option of the core, off everywhere else):
#   make fpu          the unit against the reference model, then FP programs on the core with the unit
#   make fpu-broken   the must-fail runs of both
#   make fpu-int      the integer reference records and the decode of every operation word on the core with the unit
.PHONY: fpu fpu-broken fpu-int
$(B)/tb_ref_fpu: tb_ref.cpp $(ROOT)/rtl/cr68020.v $(ROOT)/rtl/cr_fpu.v $(ROOT)/tools/ucode/ucode.py
	mkdir -p $(B)/ref_fpu $(ROOT)/build/ref
	cd $(ROOT) && python3 tools/ucode/ucode.py
	cd $(ROOT) && verilator --cc --exe --build $(VFLAGS) +define+CR68020_FPU --public-flat-rw \
	  rtl/cr68020.v rtl/cr_fpu.v tb/tb_ref.cpp --Mdir build/tb/ref_fpu -o ../tb_ref_fpu >/dev/null
fpu-int: $(B)/tb_ref_fpu
	# (without the records that expect the line-F trap of a conditional, $$F240-$$F2FF: with the unit it runs; tb/fpu has them)
	for f in $(REFS); do python3 select.py $(SCOPE) $$f; done | awk '/^T /{if (NR > 1 && !x) printf "%s", r; r = ""; l = /line_f/; x = 0} \
	  l && /^C /{w = substr($$3, 1, 4); x = (w >= "F240" && w <= "F2FF"); n += x} {r = r $$0 "\n"} END {if (!x) printf "%s", r; print n " line-F records left out" > "/dev/stderr"}' \
	  > $(ROOT)/build/ref/$(SCOPE)_fpu.t68
	cd $(ROOT) && $(B)/tb_ref_fpu build/ref/$(SCOPE)_fpu.t68 -w $(WAITS) $(ARGS)
	python3 opmap_check.py gen > $(ROOT)/build/ref/opmap_fpu.t68
	cd $(ROOT) && $(B)/tb_ref_fpu build/ref/opmap_fpu.t68 -c > build/ref/opmap_fpu.out
	python3 opmap_check.py check $(ROOT)/build/ref/opmap_fpu.out --fpu
# ---------------------------------------------------------------------------
# The IDE board of row A12 (docs/IDE_SPEC.md; a build option, B64_IDE, off everywhere else):
#   make ide          the reference model's tests and lide.rom's own code on it; the RTL of the disk beside the
#                     model on a simulated SD card (tb/ide); then the whole design with the board (tb/ide/top.sh):
#                     the acceptance program, and the test ROM and the profiler's loads, whose clocks must be
#                     those of the build without the board
#   make ide-mutants  each deliberate fault of the model and of the RTL must be found
IRTL  := rtl/adapter/b64_ide.v rtl/adapter/b64_sdc.v rtl/adapter/b64_flash.v
# (the card's side with a short millisecond: its waits and time-outs are 85 times shorter; its clocks are not)
# (and the disk light's frame 1,024 counts of the divider and not 1,048,576: tb/led)
# (and the green LED's bit 12 and not 22: its four flashes are over after 393,216 clocks: ADAPTER_SPEC 15.3)
IGEN  := -GSDC_MS=1000 -GLED_BIT=9 -GGRN_BIT=12 -CFLAGS -DTB_LED_BIT=9 -CFLAGS -DTB_GRN_BIT=12
IDEP  := $(A)/tb_adapter $(addprefix $(ROOT)/,$(IRTL)) ide/flash_model.h ide/sdcard_model.h ide/sdcard4_model.h $(ROOT)/fw/dbgtext_ide.hex
$(ROOT)/fw/dbgtext_ide.hex: $(ROOT)/fw/dbgtext.py
	python3 $< $@ ide
$(A)/tb_adapter_ide: $(IDEP)
	mkdir -p $(A)/obj_ide
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) -CFLAGS "-DTB_IDE" +define+B64_IDE $(AGEN) $(IGEN) --top-module b64_top $(ARTL) $(IRTL) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_ide -o ../tb_adapter_ide >/dev/null
$(A)/tb_adapter_ideflt: $(IDEP)
	mkdir -p $(A)/obj_ideflt
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) -CFLAGS "-DTB_IDE -DB64_FAULTS" +define+B64_IDE -DB64_FAULTS $(AGEN) $(IGEN) --top-module b64_top $(ARTL) $(IRTL) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_ideflt -o ../tb_adapter_ideflt >/dev/null
$(A)/tb_adapter_idefpu: $(IDEP) $(ROOT)/rtl/cr_fpu.v
	mkdir -p $(A)/obj_idefpu
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) -CFLAGS "-DTB_IDE -DTB_FPU" +define+B64_IDE +define+CR68020_FPU $(AGEN) $(IGEN) --top-module b64_top $(ARTL) $(IRTL) rtl/cr_fpu.v \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_idefpu -o ../tb_adapter_idefpu >/dev/null
# the acceptance program (ide/fw/idetest.c) in its small ROM (adapter/rom/ide.s), one for each of its cases
IGCC  := -m68020 -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie -fno-tree-loop-distribute-patterns \
         -fno-asynchronous-unwind-tables -fno-common -fno-zero-initialized-in-bss -fno-delete-null-pointer-checks -w
$(A)/ide_%.bin: ide/fw/idetest.c ide/fw/glue.s adapter/rom/ide.s adapter/rom/rom.ld adapter/rom/ident.s
	@mkdir -p $(A)/ide_$*
	m68k-elf-gcc $(IGCC) -DCASE=$* -c ide/fw/idetest.c -o $(A)/ide_$*/t.o
	m68k-elf-as -m68020 ide/fw/glue.s -o $(A)/ide_$*/glue.o
	m68k-elf-ld -T $(ROOT)/bench/bench_c.ld $(A)/ide_$*/t.o $(A)/ide_$*/glue.o -o $(A)/ide_$*/t.elf
	m68k-elf-objcopy -O binary $(A)/ide_$*/t.elf $(A)/ide_$*/load.bin
	$(ROMAS) -I $(A)/ide_$* adapter/rom/ide.s -o $(A)/ide_$*.o
	m68k-elf-ld -T adapter/rom/rom.ld $(A)/ide_$*.o -o $(A)/ide_$*.elf
	m68k-elf-objcopy -O binary $(A)/ide_$*.elf $@
IDEBIN := $(A)/tb_adapter_ide $(A)/tb_adapter_ideflt $(A)/tb_adapter_idefpu $(A)/tb_adapter_fpu $(A)/ide_0.bin $(A)/ide_1.bin $(A)/ide_2.bin \
          $(A)/rom.bin $(foreach l,$(PLOADS),$(A)/prof_$(l).bin)
.PHONY: ide ide-mutants ide-top
ide-bins: $(IDEBIN)
ide-top: $(IDEBIN)
	cd $(ROOT) && sh tb/ide/top.sh
ide: $(IDEBIN)
	$(MAKE) -C ide
	$(MAKE) -C ide rtl
	cd $(ROOT) && sh tb/ide/top.sh
ide-mutants: $(IDEBIN)
	$(MAKE) -C ide mutants
	$(MAKE) -C ide rtl-mutants
	cd $(ROOT) && sh tb/ide/top.sh mutants
# The disk light (session L1; docs/ADAPTER_SPEC.md 15.2; tb/led/README.md).  led-unit: b64_led alone and its seven
# deliberate faults (a minute).  led: that, and the light in the whole design with the IDE board (tb/led/top.sh).
.PHONY: led led-unit
led-unit:
	cd $(ROOT) && sh tb/led/run.sh
led: $(A)/tb_adapter_ide $(A)/tb_adapter_ideflt $(A)/ide_0.bin $(A)/ide_1.bin $(A)/ide_2.bin $(A)/dbg.bin
	cd $(ROOT) && sh tb/led/run.sh
	cd $(ROOT) && sh tb/led/top.sh
# the test speeds 16x, 20x and 22x (session F1): make MMU=1 fast
include fast/fast.mk
# Kickstart 3.1 on the whole design with the IDE board, lide.rom in the flash and a card with a bootable partition
# (ide/kick.sh; session I1): always the 68030 with its MMU and the FPU.  About 45 minutes on one core.
.PHONY: ide-kick
ide-kick:
	$(MAKE) -C boot MMU=1 FPU=1 IDE=1 VJ=$(VJ)
	cd $(ROOT) && sh tb/ide/kick.sh
# MapROM (session M1; tb/maprom/README.md).  maprom-core: the hardware part of the `maprom` program on the whole
# design with its must-fail cases, the 68030 (MMU=1) or the 68020, about 40 minutes on one core.  maprom-kick: real
# Kickstarts, always the 68030 with the FPU and the IDE board: the image filled by the bench (40 minutes), then by
# the program itself (about 2.5 hours).
.PHONY: maprom-core maprom-kick
maprom-core:
	$(MAKE) -C boot $(if $(MMU),MMU=1) FPU=1 IDE=1 VJ=$(VJ)
	cd $(ROOT) && sh tb/maprom/core.sh $(if $(MMU),030,020) all
maprom-kick:
	$(MAKE) -C boot MMU=1 FPU=1 IDE=1 VJ=$(VJ)
	$(MAKE) -C $(ROOT)/tools/maprom
	cd $(ROOT) && sh tb/maprom/kick.sh image && sh tb/maprom/kick.sh program

fpu:
	cd $(ROOT) && tb/fpu/run.sh 200000 1
	cd $(ROOT) && tb/fpu/core.sh 40 400
# (S7) the same programs on the core as a 68030: the FPU's fault tests of docs/MMU_SPEC.md section 16
fpu30:
	cd $(ROOT) && FP_CPU=030 tb/fpu/core.sh 40 400
fpu-broken:
	cd $(ROOT) && tb/fpu/broken.sh
	cd $(ROOT) && P=3 tb/fpu/broken_core.sh

# (S8, O-203) the micro-code's reads against the bus fault record's six values, counted from tools/ucode/ucode.py for
# every flow, with its must-fail cases (tools/ucode/reads.py, reads_check.sh; docs/MMU_SPEC.md 10.4)
.PHONY: ucode-reads
ucode-reads:
	cd $(ROOT) && sh tools/ucode/reads_check.sh

# The restart sweep (row A15; tb/restart/README.md): bus errors injected at every bus cycle of 248 instruction forms
.PHONY: restart
restart:
	sh restart/run.sh

# Interrupts that arrive at any clock (session A7-guru; tests/irqt/README.md, tb/irqt/run.sh):
#   make late   the reference records with a request raised at a random clock of the instruction
#   make irqt   compiled programs under requests at random clocks whose handler only counts
.PHONY: late irqt
late: $(B)/tb_ref
	B=$(B) ROOT=$(ROOT) CPU=$(CPU) sh irqt/run.sh late
irqt: $(B)/tb_core
	B=$(B) ROOT=$(ROOT) sh irqt/run.sh irqt

# ---------------------------------------------------------------------------
# The 68030 personality (docs/MMU_SPEC.md section 16, session S3):  make mmu-rx
#   the chip's groups R and X (tests/mmu/chip, the first probe's recorded answers) and the bench's own group S as
#   one program on the core as a 68030 with the registers-only MMU stub, with and without wait states; then the
#   must-fail checks: every field of the log changed in turn, and the same program on the core as a 68020.
RX := $(ROOT)/build/mmu_rx
.PHONY: mmu-rx
mmu-rx:
	$(MAKE) CPU=030 $(ROOT)/build/tb030/tb_core
	$(MAKE) CPU=020 $(ROOT)/build/tb/tb_core
	mkdir -p $(RX)
	python3 mmu_rx/rx_prog.py gen $(RX)/rx.s
	m68k-elf-as -m68030 $(RX)/rx.s -o $(RX)/rx.o
	m68k-elf-ld -T $(ROOT)/bench/bench_c.ld $(RX)/rx.o -o $(RX)/rx.elf 2>/dev/null
	m68k-elf-objcopy -O binary $(RX)/rx.elf $(RX)/rx.bin
	cd $(ROOT) && build/tb030/tb_core $(RX)/rx.bin -x 0 > $(RX)/rx.core
	cd $(ROOT) && build/tb030/tb_core $(RX)/rx.bin -x 3 > $(RX)/rx.core3
	python3 mmu_rx/rx_prog.py check $(RX)/rx.core
	python3 mmu_rx/rx_prog.py check $(RX)/rx.core3
	python3 mmu_rx/rx_prog.py mutants $(RX)/rx.core
	cd $(ROOT) && (build/tb/tb_core $(RX)/rx.bin -x 0 > $(RX)/rx.core020 || true)
	! python3 mmu_rx/rx_prog.py check $(RX)/rx.core020 > $(RX)/rx.check020 && tail -1 $(RX)/rx.check020 && echo "mmu-rx: the core as a 68020 fails the same program, as it must"

# ---------------------------------------------------------------------------
# A Kickstart on the core, in a small model of an Amiga 500 (tb/kick/tb_kick.cpp; docs/MMU_SPEC.md section 16, S3):
#   make kick KICK=/path/to/kickstart.rom [CPU=030] [KFPU=1] [KARGS="clocks=N chip=KB"]
# The ROM is outside the repository and is read by its path; it is never copied.  KSHA: the SHA-256 it must have.
KICK ?= $(HOME)/Devel/m68k-docs/rom/kick40063.rom
KSHA ?= 8c8a0cf04f91b88eaf0c4f1126041987067e2286a8ee590bdbae447a8000c5ee
# KMMU=1 (with CPU=030): the core with its MMU block (rtl/mmu/cr68030.v) in place of the core with the stub
KDIR := build/kick$(CPU)$(if $(KMMU),m)$(if $(KFPU),fpu)
KSRC := $(if $(KMMU),rtl/mmu/cr68030.v rtl/mmu/cr030_mmu.v rtl/mmu/cr_mmu.v rtl/cr68020.v,$(CSRC))
KXD  := $(if $(KMMU),+define+CR68030,$(XDEF))
KTOP := $(if $(KMMU),cr68030 --prefix Vcr68020,cr68020)
.PHONY: kick
kick:
	test "$$(shasum -a 256 < $(KICK) | cut -d' ' -f1)" = "$(KSHA)"
	mkdir -p $(ROOT)/$(KDIR)
	cd $(ROOT) && verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS "-O2 -std=c++17$(if $(filter 030,$(CPU)), -DK030)" \
	  -Irtl --top-module $(KTOP) $(KXD) $(if $(KFPU),+define+CR68020_FPU) $(KSRC) $(if $(KFPU),rtl/cr_fpu.v) tb/kick/tb_kick.cpp --Mdir $(KDIR)/obj -o ../tb_kick >/dev/null
	cd $(ROOT) && $(KDIR)/tb_kick $(KICK) $(KARGS)

# ---------------------------------------------------------------------------
# The core with its MMU block (row A20, session S5): rtl/mmu/cr68030.v under the core's benches.
#   mmu-ref   the reference records with translation off, under an identity mapping and with the pages scattered
#             (tb_ref.cpp with TB_MMU; tb/mmu30/ref.sh)
#   mmu30     the two probes of the owner's chip, their sources unchanged behind an OS stand-in, and the comparison
#             of every group with the chip's files (since S6 also F, and the second probe's Q, R and F), and
#             group Z's times (tb/mmu30; about 25 minutes each); and, since S9f, tb/mmu30/us.s on the whole design
#             as it is, with FAST 3 and with FAST 1 (tb/mmu30/us_whole.sh: one page with other code for user and supervisor)
#             and, since T1, tb/mmu30/lf.s (a data fault taken while the words behind the instruction are on their
#             way) on core and block with line fills and on the whole design, and the owner's board's result files
#             against the chip's (tb/mmu30/lf.sh, tb/mmu30/whole.sh build lf)
#   mmu30-whole  both probes on the whole design where the owner's board had them (tb/mmu30/whole.sh build p1 p2)
#   mmu-top-mutants  the rules around the block in the whole design, broken on purpose (after MMU=1 IDENT=1 adapter and mmu30; two of them with tb/mmu30/gw.s)
#             and the must-fail runs of tb/mmu30/fl.s on core and block (tb/mmu30/mutants_fl.sh; after mmu30)
#             and those of tb/mmu30/fr.s, the frames and the stream of session S6 (tb/mmu30/mutants_s6.sh)
#             and those of tb/mmu30/rc.s, the record of session S7 (tb/mmu30/mutants_s7.sh)
#             and those of the fetch request and NOP's wait of session S8 (tb/mmu30/mutants_s8.sh)
#             and those of the data port's registers, the core's late load and the flash loader's compares of session S9b
#             (tb/mmu30/mutants_s9b.sh; its two flash copies after MMU=1 IDENT=1 ide)
#             and those of the marks' address space on the whole design of session S9f (tb/mmu30/us_whole.sh mutants)
#             and those of the rerun bits of session T1 (tb/mmu30/lf.sh mutants)
#             and those of the block's last pages of session P1 (tb/mmu30/mutants_p1.sh)
.PHONY: mmu-ref mmu30 mmu30-whole mmu-top-mutants
MSRC := rtl/mmu/cr68030.v rtl/mmu/cr030_mmu.v rtl/mmu/cr_mmu.v rtl/cr68020.v
mmu-ref:
	mkdir -p $(ROOT)/build/tb30 $(ROOT)/build/ref
	for f in $(REFS); do python3 select.py all $$f; done > $(ROOT)/build/ref/all.t68
	cd $(ROOT) && verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Irtl --top-module cr68030 \
	  +define+CR68030 --public-flat-rw -CFLAGS "-O2 -std=c++17 -DTB_MMU" $(MSRC) tb/tb_ref.cpp --Mdir build/tb30/ref -o ../tb_ref30 >/dev/null
	cd $(ROOT) && sh tb/mmu30/ref.sh
mmu30:
	cd $(ROOT) && sh tb/mmu30/build.sh
	cd $(ROOT) && sh tb/mmu30/run.sh
	cd $(ROOT) && sh tb/mmu30/lf.sh
	cd $(ROOT) && sh tb/mmu30/us_whole.sh fast3 nolast fast1
	cd $(ROOT) && sh tb/mmu30/whole.sh build lf
# (T1) both probes on the whole design, their slot where the owner's board had it, compared with the chip's files
# and with the board's own (tb/mmu30/whole.sh; after mmu30; since C1 the probes run with the caches off, as their write
# of CACR asks: about five and six and a half hours, at once; the rerun bits are in the cases of tb/mmu30/rerun*.off.txt)
mmu30-whole:
	cd $(ROOT) && sh tb/mmu30/whole.sh build p1 p2
mmu-top-mutants:
	cd $(ROOT) && sh tb/mmu30/mutants_top.sh
	cd $(ROOT) && sh tb/mmu30/mutants_fl.sh
	cd $(ROOT) && sh tb/mmu30/mutants_s6.sh
	cd $(ROOT) && sh tb/mmu30/mutants_s7.sh
	cd $(ROOT) && sh tb/mmu30/mutants_s8.sh
	cd $(ROOT) && sh tb/mmu30/mutants_s9.sh
	cd $(ROOT) && sh tb/mmu30/mutants_s9b.sh
	cd $(ROOT) && sh tb/mmu30/mutants_p1.sh
	cd $(ROOT) && sh tb/mmu30/us_whole.sh mutants
	cd $(ROOT) && sh tb/mmu30/lf.sh mutants

# ---------------------------------------------------------------------------
# The MMU block alone (row A20, session S4): rtl/mmu/cr_mmu.v on its own ports.  mmu: every vector of tests/mmu/vec
# and the traffic test; mmu-mutants: the must-fail runs (tb/mmu/mutants.py).
.PHONY: mmu mmu-mutants
mmu:
	cd .. && tb/mmu/run.sh
mmu-mutants:
	cd .. && python3 tb/mmu/mutants.py -j 3
