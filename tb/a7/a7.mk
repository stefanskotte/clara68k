# Session A7, the first bitstreams (rtl/a7, docs/PLAN.md "A7, step by step").  Included by tb/Makefile:
#   make a7        simulate the hello design, the pins design and the memory test
#   make memtest   the memory test's program into fw/memtest.hex (which is checked in)
# MMU=1 (session S5 of docs/MMU_SPEC.md): the same designs with the core as a 68030, in build/a7030.  These top
# levels have no MMU block (they are the first bitstreams' own designs), so the core has the registers-only stub
# inside (CR68030_STUB) and translation cannot be switched on in them.
A7D   := a7$(if $(MMU),030)
export A7DIR := build/$(A7D)
A7    := $(ROOT)/build/$(A7D)
A7X   := $(if $(MMU),+define+CR68030 +define+CR68030_STUB)
A7S   := $(if $(MMU),rtl/cr_mmu_stub.v)
CAD   := rtl/cr68020.v $(A7S) rtl/adapter/b64_sdram.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v
MTRTL := $(CAD) rtl/a7/a7_uart_tx.v rtl/a7/a7_memtest.v rtl/a7/a7_0_sdram.v tb/adapter/ecp5_sim.v tb/a7/ecp5_pll_sim.v
P7    := rtl/a7/a7_uart_tx.v rtl/adapter/b64_grid.v rtl/adapter/b64_reset.v rtl/a7/a7_pins.v tb/adapter/ecp5_sim.v
A7VF  := --cc --exe --build -j 8 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl --pins-inout-enables -CFLAGS "-O2 -std=c++17" $(A7X)
MTQ   := -GLOCK_BIT=6 -GRST_BIT=6 -GBAUD=8 -GMEM_BYTES=262144
MTDEP := a7/a7.mk a7/tb_memtest.cpp adapter/sdram_model.h $(addprefix $(ROOT)/,$(MTRTL)) $(ROOT)/fw/memtest.hex

.PHONY: memtest a7 a7full
memtest: $(ROOT)/fw/memtest.hex
$(ROOT)/fw/memtest.hex: $(ROOT)/fw/memtest.s $(ROOT)/fw/mkhex.py
	mkdir -p $(A7)
	m68k-elf-as -m68020 $(ROOT)/fw/memtest.s -o $(A7)/memtest.o
	m68k-elf-ld -Ttext 0 -e 0 $(A7)/memtest.o -o $(A7)/memtest.elf
	m68k-elf-objcopy -O binary -j .text $(A7)/memtest.elf $(A7)/memtest.bin
	python3 $(ROOT)/fw/mkhex.py $(A7)/memtest.bin $@ 8192

$(A7)/tb_hello: a7/tb_text.cpp $(ROOT)/rtl/a7/a7_uart_tx.v $(ROOT)/rtl/a7/a7_hello.v
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) -CFLAGS "-DHELLO" -GSEC=20000 -GBAUD=8 --top-module a7_hello rtl/a7/a7_uart_tx.v rtl/a7/a7_hello.v tb/a7/tb_text.cpp --Mdir build/$(A7D)/obj_hello -o ../tb_hello >/dev/null

$(A7)/tb_pins: a7/tb_text.cpp $(addprefix $(ROOT)/,$(P7))
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) -CFLAGS "-DPINS" -GPWRUP_BIT=12 -GBAUD=8 -GSEC7=2000 -GBL=6 --top-module a7_pins $(P7) tb/a7/tb_text.cpp --Mdir build/$(A7D)/obj_pins -o ../tb_pins >/dev/null

# the memory test's whole top level, with stand-ins for the PLL and the clock gate
$(A7)/mt_fall: $(MTDEP)
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) $(MTQ) -GSD_RD_EDGE=0 --top-module a7_0_sdram $(MTRTL) tb/a7/tb_memtest.cpp --Mdir build/$(A7D)/obj_fall -o ../mt_fall >/dev/null
$(A7)/mt_rise: $(MTDEP)
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) $(MTQ) -GSD_RD_EDGE=1 --top-module a7_0_sdram $(MTRTL) tb/a7/tb_memtest.cpp --Mdir build/$(A7D)/obj_rise -o ../mt_rise >/dev/null
# step 2's top level (the Amiga's clock, the switches off)
$(A7)/mt_s2: $(MTDEP) $(ROOT)/rtl/a7/a7_2_sdram.v
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) -CFLAGS "-DSTEP2" $(filter-out -GLOCK_BIT=6,$(MTQ)) -GSD_RD_EDGE=1 --top-module a7_2_sdram $(subst a7_0_sdram,a7_2_sdram,$(MTRTL)) tb/a7/tb_memtest.cpp --Mdir build/$(A7D)/obj_s2 -o ../mt_s2 >/dev/null
# a watchdog that is too impatient: its interrupt must come and be reported
$(A7)/mt_wd: $(MTDEP)
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) $(MTQ) -GWD_BIT=17 --top-module a7_0_sdram $(MTRTL) tb/a7/tb_memtest.cpp --Mdir build/$(A7D)/obj_wd -o ../mt_wd >/dev/null
# the bitstream's own parameters: all 32 MB, the real serial rate, the real waits
$(A7)/mt_full: $(MTDEP)
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) -O3 -GSD_RD_EDGE=1 --top-module a7_0_sdram $(MTRTL) tb/a7/tb_memtest.cpp --Mdir build/$(A7D)/obj_full -o ../mt_full >/dev/null

# ---- bench tests 0c (the configuration flash) and 0d (an SD card in SPI mode): rtl/a7/a7_bench.v with a
# program in C (fw/a7b/), and models of the flash and of a card (tb/a7/tb_bench.cpp).
#   make a7b-fw      the two programs into fw/a7_0c_flash.hex and fw/a7_0d_sd.hex (which are checked in)
#   make a7b         the runs of both tests and their must-fail runs (tb/a7/run_b.sh); part of `make a7`
BRTL  := rtl/cr68020.v $(A7S) rtl/a7/a7_uart_tx.v rtl/a7/a7_spi.v rtl/a7/a7_bench.v rtl/a7/a7_clk85.v tb/a7/ecp5_pll_sim.v
BQ    := -GLOCK_BIT=6 -GRST_BIT=6 -GBAUD=8
BDEP  := a7/a7.mk a7/tb_bench.cpp $(addprefix $(ROOT)/,$(BRTL))
BCC   := m68k-elf-gcc -m68020 -Os -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie \
         -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -Wall -Wextra
# CFG: bit 0 short waits; flash: bits 31-16 the bytes of a speed trial; card: bits 15-8 single reads, 31-16 sectors of the long read
CFG0C := 32'h10000001
CFG0D := 32'h00080401
.PHONY: a7b a7b-fw
a7b-fw: $(ROOT)/fw/a7_0c_flash.hex $(ROOT)/fw/a7_0d_sd.hex $(ROOT)/fw/a7_0e_sdwrite.hex $(ROOT)/fw/a7_0f_sdhs.hex
# $(1): the program's name; $(2): where the hex file goes; $(3): more compiler flags; $(4): another linker script
# and $(5): another size of the memory in bytes (bench test 0f since its revision 3: a7b_0f.ld, 32768)
define a7b_prog
	mkdir -p $(A7)/fw
	m68k-elf-as -m68020 $(if $(5),--defsym STACK=$(5)) $(ROOT)/fw/a7b/crt0.s -o $(A7)/fw/crt0$(5).o
	$(BCC) $(3) -c $(ROOT)/fw/a7b/$(1).c -o $(A7)/fw/$(notdir $(basename $(2))).o
	m68k-elf-ld -T $(ROOT)/fw/a7b/$(if $(4),$(4),a7b.ld) $(A7)/fw/crt0$(5).o $(A7)/fw/$(notdir $(basename $(2))).o -o $(A7)/fw/$(notdir $(basename $(2))).elf
	m68k-elf-objcopy -O binary $(A7)/fw/$(notdir $(basename $(2))).elf $(A7)/fw/$(notdir $(basename $(2))).bin
	python3 $(ROOT)/fw/mkhex.py $(A7)/fw/$(notdir $(basename $(2))).bin $(2) $(if $(5),$(5),16384)
endef
BFW := $(ROOT)/fw/a7b/a7b.h $(ROOT)/fw/a7b/crt0.s $(ROOT)/fw/a7b/a7b.ld $(ROOT)/fw/a7b/a7b_0f.ld $(ROOT)/fw/mkhex.py
$(ROOT)/fw/a7_0c_flash.hex: $(ROOT)/fw/a7b/a7_0c_flash.c $(BFW)
	$(call a7b_prog,a7_0c_flash,$@,)
$(ROOT)/fw/a7_0d_sd.hex: $(ROOT)/fw/a7b/a7_0d_sd.c $(BFW)
	$(call a7b_prog,a7_0d_sd,$@,)
# the programs with a deliberate attempt to write (must-fail runs: the guard has to refuse it)
$(A7)/fw/a7_0c_wr.hex: $(ROOT)/fw/a7b/a7_0c_flash.c $(BFW)
	$(call a7b_prog,a7_0c_flash,$@,-DTRY_WRITE)
$(A7)/fw/a7_0d_wr.hex: $(ROOT)/fw/a7b/a7_0d_sd.c $(BFW)
	$(call a7b_prog,a7_0d_sd,$@,-DTRY_WRITE)

# $(1): the binary's name; $(2): FLASH or SD; $(3): the top; $(4): more settings
define a7b_sim
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) -CFLAGS "-D$(2)" $(BQ) $(4) --top-module $(3) $(BRTL) rtl/a7/$(3).v \
	  $(if $(filter FLASH,$(2)),tb/a7/usrmclk_sim.v) tb/a7/tb_bench.cpp --Mdir build/$(A7D)/obj_$(1) -o ../$(1) >/dev/null
endef
B0C := $(BDEP) $(ROOT)/rtl/a7/a7_0c_flash.v $(ROOT)/tb/a7/usrmclk_sim.v $(ROOT)/fw/a7_0c_flash.hex
B0D := $(BDEP) $(ROOT)/rtl/a7/a7_0d_sd.v $(ROOT)/fw/a7_0d_sd.hex
$(A7)/tb_0c: $(B0C)
	$(call a7b_sim,tb_0c,FLASH,a7_0c_flash,-GCFG="$(CFG0C)")
$(A7)/tb_0d: $(B0D)
	$(call a7b_sim,tb_0d,SD,a7_0d_sd,-GCFG="$(CFG0D)")
# the SPI master's six deliberate faults (rtl/a7/a7_spi.v), and the programs that try to write
$(A7)/tb_0c_f%: $(B0C)
	$(call a7b_sim,tb_0c_f$*,FLASH,a7_0c_flash,-GCFG="$(CFG0C)" -GSPI_FAULT=$*)
$(A7)/tb_0d_f%: $(B0D)
	$(call a7b_sim,tb_0d_f$*,SD,a7_0d_sd,-GCFG="$(CFG0D)" -GSPI_FAULT=$*)
$(A7)/tb_0c_wr: $(B0C) $(A7)/fw/a7_0c_wr.hex
	$(call a7b_sim,tb_0c_wr,FLASH,a7_0c_flash,-GCFG="$(CFG0C)" -GFW='"build/$(A7D)/fw/a7_0c_wr.hex"')
$(A7)/tb_0c_wr1: $(B0C) $(A7)/fw/a7_0c_wr.hex
	$(call a7b_sim,tb_0c_wr1,FLASH,a7_0c_flash,-GCFG="$(CFG0C)" -GFW='"build/$(A7D)/fw/a7_0c_wr.hex"' -GSPI_FAULT=1)
$(A7)/tb_0d_wr: $(B0D) $(A7)/fw/a7_0d_wr.hex
	$(call a7b_sim,tb_0d_wr,SD,a7_0d_sd,-GCFG="$(CFG0D)" -GFW='"build/$(A7D)/fw/a7_0d_wr.hex"')
$(A7)/tb_0d_wr1: $(B0D) $(A7)/fw/a7_0d_wr.hex
	$(call a7b_sim,tb_0d_wr1,SD,a7_0d_sd,-GCFG="$(CFG0D)" -GFW='"build/$(A7D)/fw/a7_0d_wr.hex"' -GSPI_FAULT=1)
# ---- bench test 0e, the card write test (rtl/a7/a7_0e_sdwrite.v, fw/a7b/a7_0e_sdwrite.c)
$(ROOT)/fw/a7_0e_sdwrite.hex: $(ROOT)/fw/a7b/a7_0e_sdwrite.c $(BFW)
	$(call a7b_prog,a7_0e_sdwrite,$@,)
# the program's deliberate faults: it tries to write outside its block; it does not put the old contents back
$(A7)/fw/a7_0e_out.hex: $(ROOT)/fw/a7b/a7_0e_sdwrite.c $(BFW)
	$(call a7b_prog,a7_0e_sdwrite,$@,-DTRY_OUTSIDE)
$(A7)/fw/a7_0e_nor.hex: $(ROOT)/fw/a7b/a7_0e_sdwrite.c $(BFW)
	$(call a7b_prog,a7_0e_sdwrite,$@,-DMUT_NO_RESTORE)
CFG0E := 32'h00000001
B0E := $(BDEP) $(ROOT)/rtl/a7/a7_0e_sdwrite.v $(ROOT)/fw/a7_0e_sdwrite.hex
$(A7)/tb_0e: $(B0E)
	$(call a7b_sim,tb_0e,SDW,a7_0e_sdwrite,-GCFG="$(CFG0E)")
$(A7)/tb_0e_f%: $(B0E)
	$(call a7b_sim,tb_0e_f$*,SDW,a7_0e_sdwrite,-GCFG="$(CFG0E)" -GSPI_FAULT=$*)
$(A7)/tb_0e_out: $(B0E) $(A7)/fw/a7_0e_out.hex
	$(call a7b_sim,tb_0e_out,SDW,a7_0e_sdwrite,-GCFG="$(CFG0E)" -GFW='"build/$(A7D)/fw/a7_0e_out.hex"')
$(A7)/tb_0e_out1: $(B0E) $(A7)/fw/a7_0e_out.hex
	$(call a7b_sim,tb_0e_out1,SDW,a7_0e_sdwrite,-GCFG="$(CFG0E)" -GFW='"build/$(A7D)/fw/a7_0e_out.hex"' -GSPI_FAULT=1)
$(A7)/tb_0e_nor: $(B0E) $(A7)/fw/a7_0e_nor.hex
	$(call a7b_sim,tb_0e_nor,SDW,a7_0e_sdwrite,-GCFG="$(CFG0E)" -GFW='"build/$(A7D)/fw/a7_0e_nor.hex"')
# ---- bench test 0f, an SD card read at half the system clock (docs/SDHS_TEST.md; rtl/a7/a7_0f_sdhs.v,
# fw/a7b/a7_0f_sdhs.c): its own SPI master and system (six sampling phases), its own bench with a card that
# has the high speed function and a settable output delay (tb/a7/tb_sdhs.cpp, tb/a7/run_f.sh).
#   make a7f       its runs and must-fail runs; part of `make a7`
FRTL  := rtl/cr68020.v $(A7S) rtl/a7/a7_uart_tx.v rtl/a7/a7_sdhs_spi.v rtl/a7/a7_sdhs_sys.v rtl/a7/a7_clk85p.v rtl/a7/a7_0f_sdhs.v tb/a7/ecp5_sdhs_sim.v
FDEP  := a7/a7.mk a7/tb_sdhs.cpp $(addprefix $(ROOT)/,$(FRTL))
# CFG: bit 0 short waits; bits 3-1: the longer check's places (2^n; 0: 64); bits 7-4: sectors in a block of the second check sum (2^n); 15-8: sectors of the first look; 31-16: the test area
CFG0F := 32'h00600435
$(ROOT)/fw/a7_0f_sdhs.hex: $(ROOT)/fw/a7b/a7_0f_sdhs.c $(BFW)
	$(call a7b_prog,a7_0f_sdhs,$@,,a7b_0f.ld,32768)
$(A7)/fw/a7_0f_try%.hex: $(ROOT)/fw/a7b/a7_0f_sdhs.c $(BFW)
	$(call a7b_prog,a7_0f_sdhs,$@,-DTRY=$*,a7b_0f.ld,32768)
$(A7)/fw/a7_0f_nolong.hex: $(ROOT)/fw/a7b/a7_0f_sdhs.c $(BFW)
	$(call a7b_prog,a7_0f_sdhs,$@,-DMUT_NOLONG,a7b_0f.ld,32768)
$(A7)/fw/a7_0f_leave.hex: $(ROOT)/fw/a7b/a7_0f_sdhs.c $(BFW)
	$(call a7b_prog,a7_0f_sdhs,$@,-DMUT_LEAVE,a7b_0f.ld,32768)
$(A7)/fw/a7_0f_notail.hex: $(ROOT)/fw/a7b/a7_0f_sdhs.c $(BFW)
	$(call a7b_prog,a7_0f_sdhs,$@,-DMUT_NOTAIL,a7b_0f.ld,32768)
# session H3 (revision 3): a card with the function that is not switched; the longer check's errors not
# counted; good without the switch called GOOD
$(A7)/fw/a7_0f_noswitch.hex: $(ROOT)/fw/a7b/a7_0f_sdhs.c $(BFW)
	$(call a7b_prog,a7_0f_sdhs,$@,-DMUT_NOSWITCH,a7b_0f.ld,32768)
$(A7)/fw/a7_0f_longok.hex: $(ROOT)/fw/a7b/a7_0f_sdhs.c $(BFW)
	$(call a7b_prog,a7_0f_sdhs,$@,-DMUT_LONGOK,a7b_0f.ld,32768)
$(A7)/fw/a7_0f_saygood.hex: $(ROOT)/fw/a7b/a7_0f_sdhs.c $(BFW)
	$(call a7b_prog,a7_0f_sdhs,$@,-DMUT_SAYGOOD,a7b_0f.ld,32768)
# $(1): the binary's name; $(2): more settings
define a7f_sim
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) $(BQ) -GCFG="$(CFG0F)" $(2) --top-module a7_0f_sdhs $(FRTL) tb/a7/tb_sdhs.cpp --Mdir build/$(A7D)/obj_$(1) -o ../$(1) >/dev/null
endef
B0F := $(FDEP) $(ROOT)/fw/a7_0f_sdhs.hex
$(A7)/tb_0f: $(B0F)
	$(call a7f_sim,tb_0f,)
$(A7)/tb_0f_f%: $(B0F)
	$(call a7f_sim,tb_0f_f$*,-GSPI_FAULT=$*)
# the whole test area of the real file (32,768 sectors), for a card that is smaller than it
$(A7)/tb_0f_big: $(B0F)
	$(call a7f_sim,tb_0f_big,-GCFG="32'h08000401")
$(A7)/tb_0f_nolong: $(B0F) $(A7)/fw/a7_0f_nolong.hex
	$(call a7f_sim,tb_0f_nolong,-GFW='"build/$(A7D)/fw/a7_0f_nolong.hex"')
# session H2: revision 1's way of leaving a read that went wrong (a must-fail run), and the program with the
# waits of the real file (CFG bit 0 clear; the areas stay short), for a card that takes the 100 ms it may
$(A7)/tb_0f_leave: $(B0F) $(A7)/fw/a7_0f_leave.hex
	$(call a7f_sim,tb_0f_leave,-GFW='"build/$(A7D)/fw/a7_0f_leave.hex"')
$(A7)/tb_0f_notail: $(B0F) $(A7)/fw/a7_0f_notail.hex
	$(call a7f_sim,tb_0f_notail,-GFW='"build/$(A7D)/fw/a7_0f_notail.hex"')
$(A7)/tb_0f_noswitch: $(B0F) $(A7)/fw/a7_0f_noswitch.hex
	$(call a7f_sim,tb_0f_noswitch,-GFW='"build/$(A7D)/fw/a7_0f_noswitch.hex"')
$(A7)/tb_0f_longok: $(B0F) $(A7)/fw/a7_0f_longok.hex
	$(call a7f_sim,tb_0f_longok,-GFW='"build/$(A7D)/fw/a7_0f_longok.hex"')
$(A7)/tb_0f_saygood: $(B0F) $(A7)/fw/a7_0f_saygood.hex
	$(call a7f_sim,tb_0f_saygood,-GFW='"build/$(A7D)/fw/a7_0f_saygood.hex"')
$(A7)/tb_0f_real: $(B0F)
	$(call a7f_sim,tb_0f_real,-GCFG="32'h00600434")
# the programs that try what the guard must refuse, with the guard as it is and with the fault that lets each through
$(A7)/tb_0f_try%: $(B0F) $(A7)/fw/a7_0f_try%.hex
	$(call a7f_sim,tb_0f_try$*,-GFW='"build/$(A7D)/fw/a7_0f_try$*.hex"')
$(A7)/tb_0f_try1_off: $(B0F) $(A7)/fw/a7_0f_try1.hex
	$(call a7f_sim,tb_0f_try1_off,-GFW='"build/$(A7D)/fw/a7_0f_try1.hex"' -GSPI_FAULT=1)
$(A7)/tb_0f_try2_off: $(B0F) $(A7)/fw/a7_0f_try2.hex
	$(call a7f_sim,tb_0f_try2_off,-GFW='"build/$(A7D)/fw/a7_0f_try2.hex"' -GSPI_FAULT=6)
$(A7)/tb_0f_try3_off: $(B0F) $(A7)/fw/a7_0f_try3.hex
	$(call a7f_sim,tb_0f_try3_off,-GFW='"build/$(A7D)/fw/a7_0f_try3.hex"' -GSPI_FAULT=7)
$(A7)/tb_0f_try4_off: $(B0F) $(A7)/fw/a7_0f_try4.hex
	$(call a7f_sim,tb_0f_try4_off,-GFW='"build/$(A7D)/fw/a7_0f_try4.hex"' -GSPI_FAULT=1)
A7F := $(A7)/tb_0f $(A7)/tb_0f_big $(foreach f,2 3 4 5,$(A7)/tb_0f_f$(f)) $(A7)/tb_0f_nolong $(A7)/tb_0f_leave $(A7)/tb_0f_notail $(A7)/tb_0f_real $(A7)/tb_0f_noswitch $(A7)/tb_0f_longok $(A7)/tb_0f_saygood \
       $(foreach t,1 2 3 4,$(A7)/tb_0f_try$(t) $(A7)/tb_0f_try$(t)_off)
.PHONY: a7f
a7f: $(A7F)
	cd $(ROOT) && sh tb/a7/run_f.sh
# ---- bench test 0g (session D2): an SD card written at 42.5 MHz by the design's own card side
# (rtl/a7/a7_0g_sdfast.v, rtl/adapter/b64_sdspi.v with WFAST = 1); the script builds its own benches
.PHONY: a7g
a7g:
	cd $(ROOT) && VJ=$(VJ) sh tb/a7/run_g.sh
# bench test 0i (session S4): an SD card written in its own mode with four data lines by the design's own card
# side (rtl/a7/a7_0i_sd4w.v, rtl/adapter/b64_sdc.v); the script builds its own benches
.PHONY: a7i
a7i:
	cd $(ROOT) && VJ=$(VJ) sh tb/a7/run_i.sh
# bench test 0h (session D2): an SD card read in its own mode with one data line and with four, read only
# (rtl/a7/a7_0h_sd4.v) on a model of a card in that mode (tb/a7/sdmode_model.h)
.PHONY: a7h
a7h:
	cd $(ROOT) && VJ=$(VJ) sh tb/a7/run_h.sh
# (faults 3 and 6, the CRC and the burst's length, cannot show in the flash test: it compares two CRCs of its own)
A7B := $(A7)/tb_0c $(A7)/tb_0d $(foreach f,2 4 5,$(A7)/tb_0c_f$(f)) $(foreach f,2 3 4 5 6,$(A7)/tb_0d_f$(f)) \
       $(A7)/tb_0c_wr $(A7)/tb_0c_wr1 $(A7)/tb_0d_wr $(A7)/tb_0d_wr1 \
       $(A7)/tb_0e $(foreach f,2 3 4 5 6 7,$(A7)/tb_0e_f$(f)) $(A7)/tb_0e_out $(A7)/tb_0e_out1 $(A7)/tb_0e_nor
a7b: $(A7B)
	cd $(ROOT) && sh tb/a7/run_b.sh

a7: $(A7)/tb_hello $(A7)/tb_pins $(A7)/mt_fall $(A7)/mt_rise $(A7)/mt_s2 $(A7)/mt_wd $(A7B) $(A7F)
	cd $(ROOT) && sh tb/a7/run.sh && sh tb/a7/run_b.sh && sh tb/a7/run_f.sh
a7full: $(A7)/mt_full
	cd $(ROOT) && $(A7)/mt_full passes=1 sdd=5 baud=738
