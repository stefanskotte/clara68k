# tb/softice/softice.mk: the benches of the build for the SoftIce module (session SI1; docs/SOFTICE.md),
# included by tb/Makefile.  NO SOFTICE BOARD EXISTS: these are simulations.  With SI=1 the whole design has the
# memory with 32 data lines (rtl/softice/b64_sdram32.v) and its model (tb/softice/sdram32_model.h), in a build
# directory of its own (build/adapter030si): `make MMU=1 SI=1 adapter`, `make MMU=1 SI=1 fast` and so on.
# Further, only with SI=1:
#   make MMU=1 SI=1 si-forms    the forms of the memory's read that were measured (SD32_SEQ, SD32_WHOLD), at 12x
#                               and 22x, for tb/softice/forms.py
#   make si-loads               the loads of tb/softice/loads (build/loads_si)
SIL   := sird siwr sicp sicode
SILB  := $(ROOT)/build/loads_si
$(SILB)/%.bin: softice/loads/load_%.s $(ROOT)/bench/bench_c.ld
	mkdir -p $(SILB)
	m68k-elf-as -m68020 $< -o $(SILB)/$*.o
	m68k-elf-ld -T $(ROOT)/bench/bench_c.ld $(SILB)/$*.o -o $(SILB)/$*.elf
	m68k-elf-objcopy -O binary $(SILB)/$*.elf $@
.PHONY: si-loads si-forms
si-loads: $(foreach l,$(SIL),$(SILB)/$(l).bin)
ifneq ($(SI),)
# name:parameters; a name that starts with 22 is built at 22x
SIF   := q0:-GSD32_SEQ=0 q1:-GSD32_SEQ=1 q2:-GSD32_SEQ=2 q2w:-GSD32_SEQ=2@-GSD32_WHOLD=1 \
         22q0:-GSD32_SEQ=0 22q1:-GSD32_SEQ=1 22q2:-GSD32_SEQ=2 22q2w:-GSD32_SEQ=2@-GSD32_WHOLD=1
SIFB  := $(foreach v,$(SIF),$(A)/tb_adapter_$(firstword $(subst :, ,$(v))))
$(SIFB): $(A)/tb_adapter_%: $(A)/tb_adapter softice/softice.mk
	mkdir -p $(A)/obj_$*
	cd $(ROOT) && verilator --cc --exe --build -j $(VJ) $(AVF) $(if $(filter 22%,$*),+define+B64_FAST -CFLAGS "-DMUL=22") $(AGEN) \
	  $(if $(filter 22%,$*),-GMUL=22 -GLOCK_BIT=4) $(subst @, ,$(patsubst $*:%,%,$(filter $*:%,$(SIF)))) --top-module b64_top $(ARTL) \
	  tb/adapter/tb_adapter.cpp --Mdir build/$(AD)/obj_$* -o ../tb_adapter_$* >/dev/null
si-forms: $(SIFB) si-loads
endif
