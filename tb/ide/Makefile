# The IDE board of row A12: the reference model, its tests, its mutants, and lide.rom's own code run on it.
# Everything is built into build/ide/ (ignored by git).  Nothing here is RTL.
#   make            the model's tests, the flash image tool's test, and the run of lide.rom if the file is there
#   make mutants    each of the model's deliberate faults must be found by the tests
ROOT    := ../..
# EQV=1: revision 10's disk board beside the new one (tb/eqv/README.md), in build/ideeqv
# SD4=1: the card with all its lines (b64_sdc.v, sdcard4_model.h, ide_unit4.v; revision 12), in build/ide4
E       := $(if $(EQV),eqv)$(if $(SD4),4)
B       := $(ROOT)/build/ide$(E)
MUSASHI ?= $(HOME)/Devel/m68k-ref/Musashi
OB      := $(ROOT)/build/oracle
LIDE_ROM ?= $(HOME)/Devel/m68k-docs/ide/lide-release-40.12/lide.rom
LIDE_SHA := e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
CC      ?= cc
# VJ: compilers at once in a build of a bench (a shared machine: make VJ=2)
VJ      ?= 8
CFLAGS  := -O2 -Wall -Wextra
MFLAGS  := -O2 -w -I$(OB) -I$(MUSASHI) -DM68K_EMULATE_TRACE=1 -DM68K_EMULATE_PMMU=0 -DM68K_EMULATE_INT_ACK=1 \
           -DM68K_INSTRUCTION_HOOK=1 -DM68K_EMULATE_RESET=1
MSRC    := $(MUSASHI)/m68kcpu.c $(OB)/m68kops.c $(MUSASHI)/m68kdasm.c $(MUSASHI)/softfloat/softfloat.c
# (25 to 27 are the rule of the ROM until the first write to a register: specification 2)
MUTANTS := 1 2 3 4 5 6 7 8 9 10 11 12 21 22 25 26 27

all: model lide

$(B)/test_model: test_model.c ide_model.c ide_model.h
	mkdir -p $(B)
	$(CC) $(CFLAGS) -o $@ test_model.c ide_model.c

model: $(B)/test_model
	$(B)/test_model
	$(B)/test_model 77
	python3 -I $(ROOT)/tools/ide/mkflash.py --self-test

$(OB)/m68kops.c:
	$(MAKE) -C $(ROOT)/tools/oracle ../../build/oracle/m68kops.c

$(B)/lide_run: lide_run.c ide_model.c ide_model.h $(OB)/m68kops.c
	mkdir -p $(B)
	$(CC) $(MFLAGS) -o $@ lide_run.c ide_model.c $(MSRC) -lm

# lide.rom is not in this repository (GPL-2.0-only, docs/IDE_SPEC.md section 10): the run is skipped without it
lide: $(B)/lide_run
	@if [ ! -f "$(LIDE_ROM)" ]; then echo "lide_run: SKIPPED, no file $(LIDE_ROM)"; \
	elif [ "$$(shasum -a 256 < "$(LIDE_ROM)" | cut -d' ' -f1)" != "$(LIDE_SHA)" ]; then echo "lide_run: FAIL, $(LIDE_ROM) is not Release-40.12"; exit 1; \
	else $(B)/lide_run "$(LIDE_ROM)"; fi

mutants: $(B)/test_model $(B)/lide_run
	@k=0; for n in $(MUTANTS); do \
	  $(CC) -O2 -w -DIDE_MUTANT=$$n -o $(B)/mut_$$n test_model.c ide_model.c; \
	  $(CC) $(MFLAGS) -DIDE_MUTANT=$$n -o $(B)/lmut_$$n lide_run.c ide_model.c $(MSRC) -lm; \
	  a=found; $(B)/mut_$$n > /dev/null 2>&1 && a=missed; \
	  b=found; if [ -f "$(LIDE_ROM)" ]; then $(B)/lmut_$$n "$(LIDE_ROM)" > /dev/null 2>&1 && b=missed; else b=skipped; fi; \
	  echo "mutant $$n: the tests $$a it, lide.rom's code $$b it"; \
	  [ $$a = found ] && k=$$((k+1)); \
	done; echo "$$k of $(words $(MUTANTS)) mutants found by the model's tests"; [ $$k = $(words $(MUTANTS)) ]

# ---- the RTL beside the model
#   make rtl          the RTL of the disk (b64_ide.v, b64_sdspi.v) beside the model, on a simulated SD card: the
#                     model's tests on three kinds of card, and lide.rom's code (tb_ide.cpp)
#   make rtl-mutants  each of the RTL's fault bits (README.md) must be found by the runs of `make rtl`
VF      := -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -CFLAGS "-O2 -std=c++17 -I$(abspath .) $(if $(SD4),-DSD4)" $(if $(EQV),+define+TB_EQV -Ibuild/eqv) $(SD4G)
RTLV    := rtl/adapter/b64_ide.v $(if $(SD4),rtl/adapter/b64_sdc.v tb/ide/ide_unit4.v,rtl/adapter/b64_sdspi.v tb/ide/ide_unit.v) tb/adapter/ecp5_sim.v
REN     := -DIDE_RTL -Dide_init=rt_init -Dide_reset=rt_reset -Dide_read=rt_read -Dide_write=rt_write
BA      := $(abspath $(B))
OBA     := $(abspath $(OB))
# (D2) rtl_test and rtl_lide are built as a board is: writes at the fast clock too (WFAST = 1); the timing bench
# has both settings (rtl_time and rtl_time_wf)
$(B)/rtl_test: tb_ide.cpp sdcard_model.h sdcard4_model.h sdpins.h ide_unit.v ide_unit4.v test_model.c ide_model.c ide_model.h $(addprefix $(ROOT)/,$(RTLV))
	mkdir -p $(B)/obj_t
	$(CC) -O2 -w -c $(REN) -o $(B)/test_rtl.o test_model.c
	$(CC) -O2 -w -c -o $(B)/ide_model.o ide_model.c
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(VF) -GWFAST=1 --top-module ide_unit $(RTLV) tb/ide/tb_ide.cpp \
	  $(BA)/test_rtl.o $(BA)/ide_model.o --Mdir build/ide$(E)/obj_t -o ../rtl_test >/dev/null
$(B)/rtl_lide: $(B)/rtl_test lide_run.c $(OB)/m68kops.c
	mkdir -p $(B)/obj_l $(B)/mus
	$(CC) $(MFLAGS) -c $(REN) -o $(B)/lide_rtl.o lide_run.c
	cd $(B)/mus && $(CC) $(MFLAGS) -I$(OBA) -c $(MUSASHI)/m68kcpu.c $(OBA)/m68kops.c $(MUSASHI)/m68kdasm.c $(MUSASHI)/softfloat/softfloat.c
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(VF) -GWFAST=1 --top-module ide_unit $(RTLV) tb/ide/tb_ide.cpp \
	  $(BA)/lide_rtl.o $(BA)/ide_model.o $(BA)/mus/m68kcpu.o $(BA)/mus/m68kops.o $(BA)/mus/m68kdasm.o $(BA)/mus/softfloat.o \
	  --Mdir build/ide$(E)/obj_l -o ../rtl_lide >/dev/null

# the time of an access, in clocks (tb_ide_time.cpp): the board's inputs are behind registers (O-100)
$(B)/rtl_time: tb_ide_time.cpp sdcard_model.h sdcard4_model.h sdpins.h ide_unit.v ide_unit4.v $(addprefix $(ROOT)/,$(RTLV))
	mkdir -p $(B)/obj_time
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(VF) --top-module ide_unit $(RTLV) tb/ide/tb_ide_time.cpp \
	  --Mdir build/ide$(E)/obj_time -o ../rtl_time >/dev/null

# (B1) the same with the held read's bound of a test speed (b64_ide.v with B64_FAST; b64_top.v's IDE_HOLD):
# 1,364 clocks at 16x, 1,705 at 20x, 1,876 at 22x
THOLD   := 1364 1705 1876
# (D2) ... and with the card's clocks of that speed: 8 clocks in a bit of the slow clock, the system clock's period
TCK_1364 := 8.8125
TCK_1705 := 7.05
TCK_1876 := 6.4091
TFAST   := $(foreach h,$(THOLD),$(B)/rtl_time_h$(h))
$(TFAST): $(B)/rtl_time_h%: tb_ide_time.cpp sdcard_model.h sdcard4_model.h sdpins.h ide_unit.v ide_unit4.v $(addprefix $(ROOT)/,$(RTLV))
	mkdir -p $(B)/obj_time_h$*
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(VF) +define+B64_FAST -GHOLD=$* -GNS=8 -CFLAGS "-DIDE_HOLD=$* -DIDE_NS=8 -DIDE_TCK=$(TCK_$*)" --top-module ide_unit $(RTLV) tb/ide/tb_ide_time.cpp \
	  --Mdir build/ide$(E)/obj_time_h$* -o ../rtl_time_h$* >/dev/null

# (D2) ... with writes at the fast clock too (the parameter WFAST: 1 in a build for a board since 28 December
# 2026, b64_top's SDC_WFAST), at 12x and at the three test speeds
TFASTW  := $(foreach h,$(THOLD),$(B)/rtl_time_wf_h$(h))
$(TFASTW): $(B)/rtl_time_wf_h%: tb_ide_time.cpp sdcard_model.h sdcard4_model.h sdpins.h ide_unit.v ide_unit4.v $(addprefix $(ROOT)/,$(RTLV))
	mkdir -p $(B)/obj_time_wf_h$*
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(VF) +define+B64_FAST -GHOLD=$* -GNS=8 -GWFAST=1 -CFLAGS "-DIDE_HOLD=$* -DIDE_NS=8 -DIDE_TCK=$(TCK_$*) -DIDE_WFAST=1" --top-module ide_unit $(RTLV) tb/ide/tb_ide_time.cpp \
	  --Mdir build/ide$(E)/obj_time_wf_h$* -o ../rtl_time_wf_h$* >/dev/null
$(B)/rtl_time_wf: tb_ide_time.cpp sdcard_model.h sdcard4_model.h sdpins.h ide_unit.v ide_unit4.v $(addprefix $(ROOT)/,$(RTLV))
	mkdir -p $(B)/obj_time_wf
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(VF) -GWFAST=1 -CFLAGS "-DIDE_WFAST=1" --top-module ide_unit $(RTLV) tb/ide/tb_ide_time.cpp \
	  --Mdir build/ide$(E)/obj_time_wf -o ../rtl_time_wf >/dev/null

# (S4) the card's own mode: tb_sd4.cpp, with the card model with all its lines.  Only with SD4=1 (build/ide4):
#   make SD4=1 sd4           the bench at 12x and with the clocks of 22x (a bit of 8 clocks, 6.41 ns)
#   make SD4=1 sd4-mutants   each fault bit of the card's side and of reading ahead must be found by it
#   make SD4=1 sd4-speed     the table of transfer times: SPI mode without reading ahead (as revision 11), the
#                            card's own mode with one line and with four, without and with reading ahead
S4DEP   := tb_sd4.cpp sdcard_model.h sdcard4_model.h ide_unit4.v $(addprefix $(ROOT)/,$(RTLV))
S4FAST  := +define+B64_FAST -GHOLD=1876 -GNS=8 -CFLAGS "-DIDE_NS=8 -DIDE_TCK=6.4091"
# for the table: the same engine held to SPI mode, without reading ahead (what revision 11 does); and each step
SD4P_12     :=
SD4P_22     := $(S4FAST)
SD4P_spi    := -GOWN=0 -GRA=0
SD4P_spira  := -GOWN=0 -GRA=1
SD4P_nora   := -GRA=0
# at 22x the bench's 200,000 clocks of the read limit are 1.28 ms: the table's builds get the 2.35 ms of 12x
SD4P_22spi  := $(S4FAST) -GOWN=0 -GRA=0 -GT_RD=366700
SD4P_22nora := $(S4FAST) -GRA=0 -GT_RD=366700
SD4P_22ra   := $(S4FAST) -GT_RD=366700
$(B)/rtl_sd4_%: $(S4DEP)
	mkdir -p $(B)/obj_sd4_$*
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(VF) -GWFAST=1 $(SD4P_$*) --top-module ide_unit $(RTLV) tb/ide/tb_sd4.cpp --Mdir build/ide$(E)/obj_sd4_$* -o ../rtl_sd4_$* >/dev/null
sd4: $(B)/rtl_sd4_12 $(B)/rtl_sd4_22
	$(B)/rtl_sd4_12
	$(B)/rtl_sd4_22
sd4-speed: $(B)/rtl_sd4_12 $(B)/rtl_sd4_22 $(B)/rtl_sd4_spi $(B)/rtl_sd4_spira $(B)/rtl_sd4_nora $(B)/rtl_sd4_22spi $(B)/rtl_sd4_22nora $(B)/rtl_sd4_22ra
	@for x in "spi:SPI mode, no reading ahead (as revision 11), 12x" "spira:SPI mode, reading ahead, 12x" "nora:own mode, four lines, no reading ahead, 12x" "12:own mode, four lines, reading ahead, 12x" \
	          "22spi:SPI mode, no reading ahead (as revision 11), 22x" "22nora:own mode, four lines, no reading ahead, 22x" "22ra:own mode, four lines, reading ahead, 22x"; do \
	  n=$${x%%:*}; SD4_SPEED=1 SD4_LABEL="$${x#*:}" $(B)/rtl_sd4_$$n 2>/dev/null || exit 1; done
	@SD4_SPEED=1 SD4_W4=1 SD4_LABEL="own mode, one line, reading ahead, 12x" $(B)/rtl_sd4_12 2>/dev/null
# 14 to 17, 20 to 22 and 36 to 46 are b64_sdc.v's (its fault[0] to [17]: README.md), 47 to 49 b64_ide.v's reading
# ahead; 15 is SPI mode's (a block's check sum is not looked at) and 36 needs a bit of 8 clocks
S4MUT   := 14 15 16 17 20 21 22 37 38 39 40 41 42 43 44 45 46 47 48 49
sd4-mutants: $(B)/rtl_sd4_12 $(B)/rtl_sd4_22
	@k=0; for n in $(S4MUT); do \
	  a=missed; IDE_FAULT=$$n $(B)/rtl_sd4_12 > /dev/null 2>&1 || a=found; \
	  echo "fault bit $$n: the own mode's bench $$a it"; [ $$a = found ] && k=$$((k+1)); \
	done; echo "$$k of $(words $(S4MUT)) fault bits found by the own mode's bench"; [ $$k = $(words $(S4MUT)) ]
	@a=missed; IDE_FAULT=36 $(B)/rtl_sd4_22 > /dev/null 2>&1 || a=found; echo "fault bit 36 with a bit of 8 clocks: the own mode's bench $$a it"; [ $$a = found ]

# (S4) the model's tests on b64_ide.v with b64_sdc.v, with the kinds of card the own mode knows (SD4=1 only)
rtl4: $(B)/rtl_test
	python3 $(ROOT)/tools/ide/sdprog.py --check
	IDE_CARD=0 $(B)/rtl_test
	IDE_CARD=1 IDE_SEED=5 $(B)/rtl_test 77
	IDE_CARD=2 IDE_SEED=9 $(B)/rtl_test 3
	SD4_W4=1 $(B)/rtl_test
	SD4_W4=2 $(B)/rtl_test
	SD4_SPI=1 $(B)/rtl_test
	for p in 1 2 3 4; do SD4_PRE=$$p $(B)/rtl_test || exit 1; done
	SD4_EARLY=1 $(B)/rtl_test
	IDE_FLIPRD=40 $(B)/rtl_test
	IDE_FLIPWR=40 $(B)/rtl_test
	IDE_HS=0 $(B)/rtl_test
	IDE_HS=-1 IDE_CARD=1 $(B)/rtl_test
	IDE_MAXMHZ=25 $(B)/rtl_test

rtl: $(B)/rtl_test $(B)/rtl_lide $(B)/rtl_time $(B)/rtl_time_wf $(TFAST) $(TFASTW)
	python3 $(ROOT)/tools/ide/sdrom.py --check
	python3 $(ROOT)/tools/ide/sdprog.py --check
	$(B)/rtl_time
	$(B)/rtl_time_wf
	for h in $(THOLD); do $(B)/rtl_time_h$$h || exit 1; done
	for h in $(THOLD); do $(B)/rtl_time_wf_h$$h || exit 1; done
	IDE_CARD=0 $(B)/rtl_test
	IDE_CARD=1 IDE_SEED=5 $(B)/rtl_test 77
	IDE_CARD=2 IDE_SEED=9 $(B)/rtl_test 3
	IDE_CARD=0 IDE_HS=0 IDE_WANT_PT=3 $(B)/rtl_test
	IDE_CARD=1 IDE_NOCRC=1 IDE_SEED=3 $(B)/rtl_test 5
	IDE_CARD=0 IDE_MAXMHZ=25 IDE_WANT_PT=-1 $(B)/rtl_test
	IDE_CARD=0 IDE_FLIPRD=40 IDE_WANT_FB=1 $(B)/rtl_test
	@if [ ! -f "$(LIDE_ROM)" ]; then echo "rtl_lide: SKIPPED, no file $(LIDE_ROM)"; \
	elif [ "$$(shasum -a 256 < "$(LIDE_ROM)" | cut -d' ' -f1)" != "$(LIDE_SHA)" ]; then echo "rtl_lide: FAIL, $(LIDE_ROM) is not Release-40.12"; exit 1; \
	else $(B)/rtl_lide "$(LIDE_ROM)" && IDE_CARD=1 $(B)/rtl_lide "$(LIDE_ROM)"; fi

# bits 1 to 13 are b64_ide.v's (1 to 12 are the model's mutants), 14 to 17 and 20 to 22 b64_sdspi.v's (21 and 22
# are the model's mutants of the same numbers; 18 and 19 are b64_flash.v's and are tried by top.sh); 25 to 27 are
# b64_ide.v's again and the model's mutants of the same numbers (the ROM until the first write to a register)
RMUT    := 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 20 21 22 25 26 27
# bits 23 and 24 are the input registers' (b64_ide.v): the time of an access, which only rtl_time counts; 28 to 31
# are the held read of the status register (specification 2, revision 7), which is time and nothing else
TMUT    := 23 24 28 29 30 31
# (D2) 32 to 35 are the ring's (b64_ide.v: 32 no read ahead while the host has a block, 33 no block taken while
# one is with the card, 34 DRQ a sector early, 35 the room for a block is counted wrongly); 36 to 42 are the
# card's clock and check sums (b64_sdspi.v: 36 every bit half as long, at the test speeds only, 37 the start-up
# at full speed, 38 a block's check sum is not looked at, 39 the first right point of a row is taken, 40 no
# second try at the slow clock, 41 a sector is sent with FFFF for its check sum, 42 a row one too short is
# enough).  tb_ide_time.cpp's section G finds them, and the card model's rules
DMUT    := 32 33 34 35 37 38 39 40 41 42
DMUT8   := 36 37 39 42
rtl-mutants: $(B)/rtl_test $(B)/rtl_lide $(B)/rtl_time $(TFAST)
	@k=0; for n in $(DMUT); do \
	  a=missed; IDE_FAULT=$$n $(B)/rtl_time > /dev/null 2>&1 || a=found; \
	  echo "fault bit $$n: the ring's and the card clock's tests $$a it"; [ $$a = found ] && k=$$((k+1)); \
	done; echo "$$k of $(words $(DMUT)) fault bits of the ring and of the card's clock found"; [ $$k = $(words $(DMUT)) ]
	@k=0; for n in $(DMUT8); do \
	  a=missed; IDE_FAULT=$$n $(B)/rtl_time_h1364 > /dev/null 2>&1 || a=found; \
	  echo "fault bit $$n with a bit of 8 clocks (16x): the card clock's tests $$a it"; [ $$a = found ] && k=$$((k+1)); \
	done; echo "$$k of $(words $(DMUT8)) fault bits of the card's clock found at a test speed"; [ $$k = $(words $(DMUT8)) ]
	@k=0; t=0; for h in $(THOLD); do for n in 28 29 30 31; do t=$$((t+1)); \
	  a=missed; IDE_FAULT=$$n $(B)/rtl_time_h$$h > /dev/null 2>&1 || a=found; \
	  echo "fault bit $$n with the bound of $$h clocks: the count of an access's clocks $$a it"; [ $$a = found ] && k=$$((k+1)); \
	done; done; echo "$$k of $$t fault bits of the held read found with the bounds of the test speeds"; [ $$k = $$t ]
	@k=0; for n in $(TMUT); do \
	  a=missed; IDE_FAULT=$$n $(B)/rtl_time > /dev/null 2>&1 || a=found; \
	  b=missed; IDE_FAULT=$$n $(B)/rtl_test > /dev/null 2>&1 || b=found; \
	  echo "fault bit $$n: the count of an access's clocks $$a it (the model's tests, which have no clock, $$b it)"; \
	  [ $$a = found ] && k=$$((k+1)); \
	done; echo "$$k of $(words $(TMUT)) fault bits of the input registers and of the held read found by the count of clocks"; [ $$k = $(words $(TMUT)) ]
	@k=0; for n in $(RMUT); do \
	  a=missed; for c in 0 1; do IDE_FAULT=$$n IDE_CARD=$$c $(B)/rtl_test > /dev/null 2>&1 || a=found; done; \
	  b=skipped; if [ -f "$(LIDE_ROM)" ]; then b=missed; IDE_FAULT=$$n IDE_CARD=1 $(B)/rtl_lide "$(LIDE_ROM)" > /dev/null 2>&1 || b=found; fi; \
	  echo "fault bit $$n: the model's tests $$a it, lide.rom's code $$b it"; \
	  [ $$a = found ] && k=$$((k+1)); \
	done; echo "$$k of $(words $(RMUT)) fault bits found by the model's tests on the RTL"; [ $$k = $(words $(RMUT)) ]

.PHONY: all model lide mutants rtl rtl4 rtl-mutants sd4 sd4-speed sd4-mutants
