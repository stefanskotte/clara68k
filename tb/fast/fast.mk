# tb/fast/fast.mk: the benches of the test speeds 16x, 20x and 22x of 7M (session F1; docs/ADAPTER_SPEC.md 3.2
# and 12.5), included by tb/Makefile.  The whole design with the clock from the PLL (b64_clk.v, which the bench
# plays as it does at 14x), in the build directory of the processor (make MMU=1 for the 68030):
#   make MMU=1 fast             builds every variant and runs tb/fast/run.sh (all three speeds)
#   make MMU=1 fast FAST=16     one speed
# The variants of a speed S (tb_adapter_Sx):
#   S        the default settings of b64_top.v
#   Si       with the IDE board and the FPU (the build that goes to the board)
#   Sf       with the IDE board and the bench's fault registers: one rule broken at a time
#   Se, Sl   the neighbours: the bus edges one step of the reference earlier and later (REF_STEP with its PHASE_OFS)
#   Sfall, Slate   the SDRAM's read data at another edge (22lf: late, with the fault registers);  22lat5: the look at DTACK a clock later
#   Scl2     CAS latency 2, which the SDRAM does not allow at these periods: the model must object
# and the caches alone with the SDRAM controller of the speed (tb_cache_rtS; 22: also with the falling edge of
# before, tb_cache_rt22fall, which the model's data timing must reject when the loop delay is real).
FAST  ?= 16 20 22
FIDE  := -CFLAGS "-DTB_IDE" +define+B64_IDE $(IGEN)
# name, speed, parameters, further flags, further sources
define FASTV
FM_$(1) := $(2)
FP_$(1) := $(3)
FD_$(1) := $(4)
FS_$(1) := $(5)
FASTN_$(2) += $(1)
endef
$(eval $(call FASTV,16,16,,,))
$(eval $(call FASTV,16i,16,,$(FIDE) -CFLAGS "-DTB_FPU" +define+CR68020_FPU,$(IRTL) rtl/cr_fpu.v))
$(eval $(call FASTV,16f,16,,$(FIDE) -CFLAGS "-DB64_FAULTS" -DB64_FAULTS,$(IRTL)))
$(eval $(call FASTV,16e,16,-GREF_STEP=4 -GPHASE_OFS=2,,))
$(eval $(call FASTV,16l,16,-GREF_STEP=3 -GPHASE_OFS=0,,))
$(eval $(call FASTV,16fall,16,-GSD_RD_EDGE=0,,))
$(eval $(call FASTV,16late,16,-GSD_RD_EDGE=2,,))
$(eval $(call FASTV,16cl2,16,-GSD_CL=2,,))
$(eval $(call FASTV,20,20,,,))
$(eval $(call FASTV,20i,20,,$(FIDE) -CFLAGS "-DTB_FPU" +define+CR68020_FPU,$(IRTL) rtl/cr_fpu.v))
$(eval $(call FASTV,20f,20,,$(FIDE) -CFLAGS "-DB64_FAULTS" -DB64_FAULTS,$(IRTL)))
$(eval $(call FASTV,20e,20,-GREF_STEP=3 -GPHASE_OFS=2,,))
$(eval $(call FASTV,20l,20,-GREF_STEP=4 -GPHASE_OFS=3,,))
$(eval $(call FASTV,20fall,20,-GSD_RD_EDGE=0,,))
$(eval $(call FASTV,20late,20,-GSD_RD_EDGE=2,,))
$(eval $(call FASTV,22,22,,,))
$(eval $(call FASTV,22i,22,,$(FIDE) -CFLAGS "-DTB_FPU" +define+CR68020_FPU,$(IRTL) rtl/cr_fpu.v))
$(eval $(call FASTV,22f,22,,$(FIDE) -CFLAGS "-DB64_FAULTS" -DB64_FAULTS,$(IRTL)))
$(eval $(call FASTV,22e,22,-GREF_STEP=5 -GPHASE_OFS=9,,))
$(eval $(call FASTV,22l,22,-GREF_STEP=2 -GPHASE_OFS=3,,))
$(eval $(call FASTV,22fall,22,-GSD_RD_EDGE=0,,))
$(eval $(call FASTV,22late,22,-GSD_RD_EDGE=2,,))
$(eval $(call FASTV,22lf,22,-GSD_RD_EDGE=2,$(FIDE) -CFLAGS "-DB64_FAULTS" -DB64_FAULTS,$(IRTL)))
$(eval $(call FASTV,22lat5,22,-GDTACK_LAT=5,,))
FASTN := $(foreach s,$(FAST),$(FASTN_$(s)))
FASTB := $(foreach v,$(FASTN),$(A)/tb_adapter_$(v))
$(FASTB): $(A)/tb_adapter_%: $(A)/tb_adapter $(addprefix $(ROOT)/,$(IRTL)) ide/flash_model.h ide/sdcard_model.h $(ROOT)/fw/dbgtext_ide.hex $(ROOT)/rtl/cr_fpu.v Makefile fast/fast.mk
	mkdir -p $(A)/obj_$*
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) +define+B64_FAST -CFLAGS "-DMUL=$(FM_$*)" $(FD_$*) $(AGEN) -GMUL=$(FM_$*) -GLOCK_BIT=4 $(FP_$*) --top-module b64_top $(ARTL) $(FS_$*) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_$* -o ../tb_adapter_$* >/dev/null

# the caches with the SDRAM controller of each speed: latency 3, the waits and the refresh count of b64_top.v,
# the rising read edge (the files' default at all three speeds)
FC_16 := -GSD_REF=853  -GSD_TRP=3 -GSD_TRCD=3 -GSD_TRC=7  -GSD_TWRX=0 -GSD_RD_EDGE=1
FC_20 := -GSD_REF=1066 -GSD_TRP=3 -GSD_TRCD=3 -GSD_TRC=9  -GSD_TWRX=1 -GSD_RD_EDGE=1
FC_22 := -GSD_REF=1173 -GSD_TRP=3 -GSD_TRCD=3 -GSD_TRC=10 -GSD_TWRX=1 -GSD_RD_EDGE=1
FC_22fall := $(filter-out -GSD_RD_EDGE=1,$(FC_22))
FM_22fall := 22
FASTC := $(foreach s,$(FAST),$(A)/tb_cache_rt$(s)) $(if $(filter 22,$(FAST)),$(A)/tb_cache_rt22fall)
$(FASTC): $(A)/tb_cache_rt%: $(A)/tb_cache_rt Makefile fast/fast.mk
	mkdir -p $(A)/obj_crt$*
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) -O3 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -GSD_CL=3 $(FC_$*) \
	  --public-flat-rw -CFLAGS "-O2 -std=c++17 -Wno-format-security -DMUL=$(or $(FM_$*),$*)" $(SIDEF) $(if $(SI),-GSD_TRAS=$(if $(filter 16,$*),5,7)) --top-module cache_rt $(CRTL) tb/adapter/tb_cache_rt.cpp --Mdir build/$(AD)/obj_crt$* -o ../tb_cache_rt$* >/dev/null

.PHONY: fast fast-bins
fast-bins: $(FASTB) $(FASTC) $(A)/nogap.bin $(A)/rom.bin $(A)/dbg.bin $(A)/link.bin $(A)/fpu.bin $(if $(MMU),$(A)/xlat.bin) $(A)/ide_0.bin $(A)/ide_1.bin $(A)/ide_2.bin
fast: fast-bins
	cd $(ROOT) && FAST="$(FAST)" sh tb/fast/run.sh

# ---- the memory test at each speed (rtl/fast/fast_sdram.v): make fastmem
#   mt_fastSrise, mt_fastSlate, (16: also fall)   256 KB, a short serial bit, short waits: the read edges
#   mt_fastSreal    the file's own constants (the serial rate, the SDRAM's start, the PLL's wait), 1 MB
FMD   := $(ROOT)/build/fastmem$(if $(MMU),030)
FMRTL := rtl/cr68020.v $(A7S) rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_sdram.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v \
         rtl/a7/a7_uart_tx.v rtl/a7/a7_memtest.v rtl/fast/fast_sdram.v tb/adapter/ecp5_sim.v tb/adapter/pll_sim.v
FMQ   := -GLOCK_BIT=6 -GRST_BIT=6 -GBAUD=8 -GMEM_BYTES=262144
FME_rise := 1
FME_late := 2
FME_fall := 0
FMB   := $(foreach s,$(FAST),$(FMD)/mt_fast$(s)rise $(FMD)/mt_fast$(s)late $(FMD)/mt_fast$(s)real) $(if $(filter 16,$(FAST)),$(FMD)/mt_fast16fall)
$(ROOT)/fw/memtest_fast.hex: $(ROOT)/fw/memtest.s $(ROOT)/fw/mkhex.py
	mkdir -p $(FMD)
	m68k-elf-as -m68020 --defsym FAST=1 $(ROOT)/fw/memtest.s -o $(FMD)/memtest.o
	m68k-elf-ld -Ttext 0 -e 0 $(FMD)/memtest.o -o $(FMD)/memtest.elf
	m68k-elf-objcopy -O binary -j .text $(FMD)/memtest.elf $(FMD)/memtest.bin
	python3 $(ROOT)/fw/mkhex.py $(FMD)/memtest.bin $@ 8192
fmspeed = $(firstword $(foreach s,16 20 22,$(if $(findstring fast$(s),$(1)),$(s))))
fmedge  = $(firstword $(foreach e,rise late fall,$(if $(findstring $(e),$(1)),$(e))))
$(FMB): $(FMD)/mt_%: fast/tb_fastmem.cpp fast/fast.mk adapter/sdram_model.h $(addprefix $(ROOT)/,$(FMRTL)) $(ROOT)/fw/memtest_fast.hex
	mkdir -p $(FMD)
	cd $(ROOT) && verilator $(A7VF) +define+B64_FAST -CFLAGS "-DMUL=$(call fmspeed,$*)" -GMUL=$(call fmspeed,$*) \
	  $(if $(findstring real,$*),-GMEM_BYTES=1048576,$(FMQ) -GSD_RD_EDGE=$(FME_$(call fmedge,$*))) \
	  --public-flat-rw --top-module fast_sdram $(FMRTL) tb/fast/tb_fastmem.cpp --Mdir build/fastmem$(if $(MMU),030)/obj_$* -o ../mt_$* >/dev/null
.PHONY: fastmem
fastmem: $(FMB)
	cd $(ROOT) && FAST="$(FAST)" FMDIR=build/fastmem$(if $(MMU),030) sh tb/fast/mem.sh
