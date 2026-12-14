# Test oracle and generator: see tests/README.md.
#   make oracle            build the Musashi runner into build/oracle/
#   make ref               regenerate tests/ref/random-$(SEED).t68.gz
#   make ref SEED=2 N=8000 GENARGS="--modes $(FULLFMT)"   the full-format addressing modes only (S4c)
#   make opmap             regenerate tests/ref/opmap.txt and check it against Musashi
#   make soak SEED=9 N=200000   a bigger comparison, nothing written to tests/
ROOT := $(abspath ..)
B    := $(ROOT)/build
REF  := $(ROOT)/tests/ref
PY   ?= python3
SEED ?= 1
N    ?= 20000
RUN  := $(B)/oracle/musashi_run
GENARGS ?=
FULLFMT := ixf,ixpre,ixpost,ixind,pcixf,pcixpre,pcixpost,pcixind

.PHONY: oracle ref opmap soak

oracle:
	$(MAKE) -C oracle

ref: oracle
	mkdir -p $(REF)
	cd testgen && $(PY) gen.py --seed $(SEED) --count $(N) $(GENARGS) > $(B)/random-$(SEED).in
	$(RUN) $(B)/random-$(SEED).in $(B)/random-$(SEED).out
	cd testgen && $(PY) disasm_check.py $(B)/random-$(SEED).out $(B)
	cd testgen && $(PY) compare.py $(B)/random-$(SEED).out --out $(REF)/random-$(SEED).t68
	gzip -9 -n -f $(REF)/random-$(SEED).t68

soak: oracle
	cd testgen && $(PY) gen.py --seed $(SEED) --count $(N) > $(B)/soak-$(SEED).in
	$(RUN) $(B)/soak-$(SEED).in $(B)/soak-$(SEED).out
	cd testgen && $(PY) compare.py $(B)/soak-$(SEED).out

opmap: oracle
	mkdir -p $(REF)
	cd testgen && $(PY) opmap.py gen > $(B)/opmap.in
	$(RUN) $(B)/opmap.in $(B)/opmap.out
	cd testgen && $(PY) opmap.py check $(B)/opmap.out > $(REF)/opmap-vs-musashi.txt
	cd testgen && $(PY) opmap.py table > $(REF)/opmap.txt
	cat $(REF)/opmap-vs-musashi.txt
