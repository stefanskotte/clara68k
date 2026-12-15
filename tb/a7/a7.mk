# Session A7, the first bitstreams (rtl/a7, docs/PLAN.md "A7, step by step").  Included by tb/Makefile:
#   make a7        simulate the hello design, the pins design and the memory test
#   make memtest   the memory test's program into fw/memtest.hex (which is checked in)
A7    := $(ROOT)/build/a7
CAD   := rtl/cr68020.v rtl/adapter/b64_sdram.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v
MTRTL := $(CAD) rtl/a7/a7_uart_tx.v rtl/a7/a7_memtest.v rtl/a7/a7_0_sdram.v tb/adapter/ecp5_sim.v tb/a7/ecp5_pll_sim.v
P7    := rtl/a7/a7_uart_tx.v rtl/adapter/b64_grid.v rtl/adapter/b64_reset.v rtl/a7/a7_pins.v tb/adapter/ecp5_sim.v
A7VF  := --cc --exe --build -j 8 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl --pins-inout-enables -CFLAGS "-O2 -std=c++17"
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
	cd $(ROOT) && verilator $(A7VF) -CFLAGS "-DHELLO" -GSEC=20000 -GBAUD=8 --top-module a7_hello rtl/a7/a7_uart_tx.v rtl/a7/a7_hello.v tb/a7/tb_text.cpp --Mdir build/a7/obj_hello -o ../tb_hello >/dev/null

$(A7)/tb_pins: a7/tb_text.cpp $(addprefix $(ROOT)/,$(P7))
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) -CFLAGS "-DPINS" -GPWRUP_BIT=12 -GBAUD=8 -GSEC7=2000 -GBL=6 --top-module a7_pins $(P7) tb/a7/tb_text.cpp --Mdir build/a7/obj_pins -o ../tb_pins >/dev/null

# the memory test's whole top level, with stand-ins for the PLL and the clock gate
$(A7)/mt_fall: $(MTDEP)
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) $(MTQ) -GSD_RD_EDGE=0 --top-module a7_0_sdram $(MTRTL) tb/a7/tb_memtest.cpp --Mdir build/a7/obj_fall -o ../mt_fall >/dev/null
$(A7)/mt_rise: $(MTDEP)
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) $(MTQ) -GSD_RD_EDGE=1 --top-module a7_0_sdram $(MTRTL) tb/a7/tb_memtest.cpp --Mdir build/a7/obj_rise -o ../mt_rise >/dev/null
# step 2's top level (the Amiga's clock, the switches off)
$(A7)/mt_s2: $(MTDEP) $(ROOT)/rtl/a7/a7_2_sdram.v
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) -CFLAGS "-DSTEP2" $(filter-out -GLOCK_BIT=6,$(MTQ)) -GSD_RD_EDGE=1 --top-module a7_2_sdram $(subst a7_0_sdram,a7_2_sdram,$(MTRTL)) tb/a7/tb_memtest.cpp --Mdir build/a7/obj_s2 -o ../mt_s2 >/dev/null
# a watchdog that is too impatient: its interrupt must come and be reported
$(A7)/mt_wd: $(MTDEP)
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) $(MTQ) -GWD_BIT=17 --top-module a7_0_sdram $(MTRTL) tb/a7/tb_memtest.cpp --Mdir build/a7/obj_wd -o ../mt_wd >/dev/null
# the bitstream's own parameters: all 32 MB, the real serial rate, the real waits
$(A7)/mt_full: $(MTDEP)
	mkdir -p $(A7)
	cd $(ROOT) && verilator $(A7VF) -O3 -GSD_RD_EDGE=1 --top-module a7_0_sdram $(MTRTL) tb/a7/tb_memtest.cpp --Mdir build/a7/obj_full -o ../mt_full >/dev/null

a7: $(A7)/tb_hello $(A7)/tb_pins $(A7)/mt_fall $(A7)/mt_rise $(A7)/mt_s2 $(A7)/mt_wd
	cd $(ROOT) && sh tb/a7/run.sh
a7full: $(A7)/mt_full
	cd $(ROOT) && $(A7)/mt_full passes=1 sdd=5 baud=738
