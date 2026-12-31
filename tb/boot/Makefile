# tb/boot: a real Kickstart on the complete design (b64_top.v), row A7, branch a7-kick.  See README.md.
#   make -C tb/boot                 build build/boot/tb_boot (the 68020, the build of step 3: no FPU, no IDE board)
#   make -C tb/boot run             Kickstart 3.1 by its path, ARGS="key=value ..."
#   MMU=1                           the 68030 with its MMU block (CR68030), in build/boot030
#   FPU=1                           with the FPU (CR68020_FPU); IDE=1: with the IDE board (B64_IDE), the flash model and
#                                   the SD card model of tb/ide (the bench's lide= card= ...); build/boot030fpuide
#   FAST=16 (20, 22)                (B1) a test speed: the design with B64_FAST and MUL, the clock from the PLL, which the
#                                   bench plays; build/...x16.  Every clock count of the bench is then in clocks of that speed
#   FLT=1                           with the bench's fault register (B64_FAULTS; the bench's fault2=), build/...flt
#   SI=1                            (SI1) the build for the SoftIce module: the memory with 32 data lines, its model, the
#                                   ROM's place and check in the flash (B64_SD32, B64_SOFTICE); build/...si.  No such board exists.
#   VJ=N                            compilers at once (default 4)
#   MODEL=path/amiga_model.h        another model of the Amiga side (branch a7-cia's)
#   SRC=path                        the design of another tree (the worktree of 2247d61); OUT=name: its build directory
ROOT  := $(abspath ../..)
SRC   ?= $(ROOT)
OUT   ?= boot$(if $(MMU),030)$(if $(FPU),fpu)$(if $(IDE),ide)$(if $(FLT),flt)$(if $(FAST),x$(FAST))$(if $(SI),si)
B     := $(ROOT)/build/$(OUT)
MODEL ?= $(SRC)/tb/adapter/amiga_model.h
KICK  ?= $(HOME)/Devel/m68k-docs/rom/kick40063.rom
KSHA  ?= 8c8a0cf04f91b88eaf0c4f1126041987067e2286a8ee590bdbae447a8000c5ee
export PATH := $(HOME)/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$(PATH)
ARTL  := rtl/cr68020.v rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v \
         rtl/adapter/b64_bus.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v tb/adapter/ecp5_sim.v tb/adapter/pll_sim.v
AVF   := -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl --pins-inout-enables --public-flat-rw
VPAR  ?=
XDEF  ?=
# XCF: flags for the bench's own compile (-DOLD_Z2 with SRC= a tree of commit 2247d61, whose file list is given as ARTL=)
XCF   ?=
ifdef MMU
ARTL  := rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v $(ARTL)
XDEF  += +define+CR68030
endif
BDEP  :=
BCF   :=
ifdef MMU
BCF   += -DTB_MMU
endif
ifdef FPU
ARTL  += rtl/cr_fpu.v
XDEF  += +define+CR68020_FPU
endif
ifdef IDE
ARTL  += rtl/adapter/b64_ide.v rtl/adapter/b64_sdc.v rtl/adapter/b64_flash.v
XDEF  += +define+B64_IDE
BCF   += -DTB_IDE
BDEP  += $(ROOT)/tb/ide/flash_model.h $(ROOT)/tb/ide/sdcard_model.h $(ROOT)/tb/ide/sdcard4_model.h
endif
ifdef FLT
XDEF  += -DB64_FAULTS
BCF   += -DB64_FAULTS
endif
ifdef FAST
XDEF  += +define+B64_FAST -GMUL=$(FAST) -GLOCK_BIT=4
BCF   += -DMUL=$(FAST)
endif
ifdef SI
ARTL  += rtl/softice/b64_sdram32.v
XDEF  += +define+B64_SD32 +define+B64_SOFTICE
BCF   += -DTB_SD32
BDEP  += $(ROOT)/tb/softice/sdram32_model.h
endif
VJ    ?= 4
# Which processor a run of this bench has is said in its first line (as tb/Makefile does): without MMU=1 it is the
# 68020, also now that the 68030 is the build scripts' default (README.md)
$(info == tb/boot: the processor under test is $(if $(MMU),the 68030 with its MMU block (MMU=1),the 68020 (without MMU=1; the 68030 is MMU=1))$(if $(FPU), with the FPU)$(if $(IDE), and the IDE board))

.PHONY: all run check
.DEFAULT_GOAL := all
# check: the design's default takes a DTACK that a 68000 takes (check.sh); the build with 3 and 3 must fail
$(B)/slot.bin: rom/slot.s
	mkdir -p $(B)
	m68k-elf-as -m68020 rom/slot.s -o $(B)/slot.o
	m68k-elf-ld -Ttext 0xF80000 --oformat binary $(B)/slot.o -o $@
$(B)/irqs.bin: rom/irqs.s
	mkdir -p $(B)
	m68k-elf-as -m68020 rom/irqs.s -o $(B)/irqs.o
	m68k-elf-ld -Ttext 0xF80000 --oformat binary $(B)/irqs.o -o $@
$(B)/ae.bin: rom/ae.s
	mkdir -p $(B)
	m68k-elf-as -m68020 rom/ae.s -o $(B)/ae.o
	m68k-elf-ld -Ttext 0xF80000 --oformat binary $(B)/ae.o -o $@
# mapcore: the small ROM that runs the hardware part of the `maprom` program (rom/mapcore.s; tools/maprom/core.s).
# The file is 512 KB with a Kickstart's last eight words (the autovectors' numbers, which an A500 reads in an
# interrupt acknowledge).  MUT=NAME leaves one rule of core.s out (MUT_NAME there): build/.../mapcore_NAME.bin
MAPC  := $(B)/mapcore$(if $(MUT),_$(MUT)).bin
.PHONY: mapcore
mapcore: $(MAPC)
$(MAPC): rom/mapcore.s $(ROOT)/tools/maprom/core.s $(ROOT)/tb/adapter/rom/ident.s
	mkdir -p $(B)
	m68k-elf-as -m68030 -I $(ROOT)/tools/maprom -I $(ROOT)/tb/adapter/rom $(if $(MUT),--defsym MUT_$(MUT)=1) rom/mapcore.s -o $(MAPC:.bin=.o)
	m68k-elf-ld -Ttext 0xF80000 --oformat binary $(MAPC:.bin=.o) -o $(MAPC:.bin=.raw)
	python3 -c "import sys; d=open(sys.argv[1],'rb').read(); assert len(d) < 0x7FFF0; open(sys.argv[2],'wb').write(d + bytes([255]) * (0x7FFF0 - len(d)) + b''.join(bytes([0, 0x18 + i]) for i in range(8)))" $(MAPC:.bin=.raw) $(MAPC)
# fdcheck: the floppy model by itself (fd_check.cpp): every track of an image through the model's disk DMA and a
# decoder of its own.  ADF=path of a disk image of 901,120 bytes (none is in the repository).
.PHONY: fdcheck
fdcheck: $(B)/inc/amiga_model_boot.h
	c++ -std=c++17 -O2 -w -I$(B)/inc -I$(SRC)/tb/adapter fd_check.cpp -o $(B)/fd_check
	$(B)/fd_check $(ADF)
check: $(B)/tb_boot $(B)/slot.bin
	$(MAKE) OUT=$(OUT)_o3l3 VPAR="-GPHASE_OFS=3 -GDTACK_LAT=3"
	cd $(ROOT) && sh tb/boot/check.sh build/$(OUT)
all: $(B)/tb_boot

# The base class: the adapter bench's model with its device functions made virtual and its private part
# protected.  Every substitution must hit exactly once, or the build stops.
$(B)/inc/amiga_model_boot.h: $(MODEL) Makefile
	mkdir -p $(B)/inc
	for p in '^private:' '    int kind_of(uint32_t a) const {' '    uint16_t read16(uint32_t a) {' '    void write16(uint32_t a, uint16_t v, bool uds, bool lds) {' \
	         '    uint8_t cia_rd(int n, int reg) {' '    void cia_wr(int n, int reg, uint8_t v) {' '    void reset_chips() {' \
	         '    void as_fall(double t, const AdapterPins &p, bool a_vis, bool rw) {' '    uint16_t amiga_data(double t) {'; do \
	  test "$$(grep -c -- "$$p" $(MODEL))" = 1 || { echo "amiga_model.h: '$$p' is not there exactly once"; exit 1; }; done
	sed -e 's/^private:/protected:/' -e 's/^    int kind_of(uint32_t a) const {/    virtual int kind_of(uint32_t a) const {/' \
	    -e 's/^    uint16_t read16(uint32_t a) {/    virtual uint16_t read16(uint32_t a) {/' \
	    -e 's/^    void write16(uint32_t a, uint16_t v, bool uds, bool lds) {/    virtual void write16(uint32_t a, uint16_t v, bool uds, bool lds) {/' \
	    -e 's/^    uint8_t cia_rd(int n, int reg) {/    virtual uint8_t cia_rd(int n, int reg) {/' \
	    -e 's/^    void cia_wr(int n, int reg, uint8_t v) {/    virtual void cia_wr(int n, int reg, uint8_t v) {/' \
	    -e 's/^    void reset_chips() {/    virtual void reset_chips() {/' \
	    -e 's/^    void as_fall(double t, const AdapterPins &p, bool a_vis, bool rw) {/    virtual void as_fall(double t, const AdapterPins \&p, bool a_vis, bool rw) {/' \
	    -e 's/^    uint16_t amiga_data(double t) {/    virtual uint16_t amiga_data(double t) {/' $(MODEL) > $@

$(B)/tb_boot: tb_boot.cpp boot_model.h $(B)/inc/amiga_model_boot.h $(SRC)/tb/adapter/sdram_model.h $(SRC)/tb/adapter/irq_check.h $(addprefix $(SRC)/,$(ARTL)) $(BDEP)
	mkdir -p $(B)/obj
	cd $(SRC) && verilator --cc --exe --build -j $(VJ) $(AVF) -CFLAGS "-O2 -std=c++17 $(XCF) $(BCF) -I$(B)/inc -I$(SRC)/tb/adapter -I$(ROOT)/tb/boot" $(XDEF) \
	  -GPWRUP_BIT=10 $(VPAR) --top-module b64_top $(ARTL) $(ROOT)/tb/boot/tb_boot.cpp --Mdir $(B)/obj -o ../tb_boot >/dev/null

run: $(B)/tb_boot
	test "$$(shasum -a 256 < $(KICK) | cut -d' ' -f1)" = "$(KSHA)"
	cd $(ROOT) && nice $(B)/tb_boot $(KICK) $(ARGS)
