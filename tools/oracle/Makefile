# Builds the Musashi reference runner into build/oracle/.
# Musashi's sources stay in the reference tree; nothing is copied into
# this repository.  Its options are set with -D (m68kconf.h has #ifndef
# guards around every option).
MUSASHI ?= $(HOME)/Devel/m68k-ref/Musashi
B       := ../../build/oracle
CC      ?= cc
CFLAGS  := -O2 -g -w -I$(B) -I$(MUSASHI) \
  -DM68K_EMULATE_TRACE=1 \
  -DM68K_EMULATE_PMMU=0 \
  -DM68K_EMULATE_INT_ACK=1 \
  -DM68K_INSTRUCTION_HOOK=1 \
  -DM68K_EMULATE_RESET=1

all: $(B)/musashi_run

$(B)/m68kmake: $(MUSASHI)/m68kmake.c
	mkdir -p $(B)
	$(CC) -w -o $@ $<

$(B)/m68kops.c: $(B)/m68kmake $(MUSASHI)/m68k_in.c
	$(B)/m68kmake $(B) $(MUSASHI)/m68k_in.c

$(B)/musashi_run: musashi_run.c $(B)/m68kops.c
	$(CC) $(CFLAGS) -o $@ musashi_run.c $(MUSASHI)/m68kcpu.c $(B)/m68kops.c \
	  $(MUSASHI)/m68kdasm.c $(MUSASHI)/softfloat/softfloat.c -lm

clean:
	rm -rf $(B)

# the directed-program runner (tests/directed), built with trace emulation
$(B)/musashi_prog: musashi_prog.c $(B)/m68kops.c
	$(CC) $(CFLAGS) -o $@ musashi_prog.c $(MUSASHI)/m68kcpu.c $(B)/m68kops.c \
	  $(MUSASHI)/m68kdasm.c $(MUSASHI)/softfloat/softfloat.c -lm
