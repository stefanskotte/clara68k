# The IDE board of row A12: the reference model, its tests, its mutants, and lide.rom's own code run on it.
# Everything is built into build/ide/ (ignored by git).  Nothing here is RTL.
#   make            the model's tests, the flash image tool's test, and the run of lide.rom if the file is there
#   make mutants    each of the model's deliberate faults must be found by the tests
ROOT    := ../..
B       := $(ROOT)/build/ide
MUSASHI ?= $(HOME)/Devel/m68k-ref/Musashi
OB      := $(ROOT)/build/oracle
LIDE_ROM ?= $(HOME)/Devel/m68k-docs/ide/lide-release-40.12/lide.rom
LIDE_SHA := e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
CC      ?= cc
CFLAGS  := -O2 -Wall -Wextra
MFLAGS  := -O2 -w -I$(OB) -I$(MUSASHI) -DM68K_EMULATE_TRACE=1 -DM68K_EMULATE_PMMU=0 -DM68K_EMULATE_INT_ACK=1 \
           -DM68K_INSTRUCTION_HOOK=1 -DM68K_EMULATE_RESET=1
MSRC    := $(MUSASHI)/m68kcpu.c $(OB)/m68kops.c $(MUSASHI)/m68kdasm.c $(MUSASHI)/softfloat/softfloat.c
MUTANTS := 1 2 3 4 5 6 7 8 9 10 11 12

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

.PHONY: all model lide mutants
