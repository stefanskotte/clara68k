#!/bin/bash
# tb/eqv/run.sh [mmu] [core] [top] [ide] [mutants]: old and new side by side (session T2; tb/eqv/README.md).
# From the repository root.  With no argument: every part but the mutants.  Each part builds its benches with
# revision 10's MMU block, disk board and instruction cache inside the new ones (tb/eqv/gen.py; EQV=1) and runs
# lists of the regression on them: a run fails at the first clock in which an output of an old module is not the
# new one's, or a check of docs/MMU_SPEC.md 12.8 does not hold.  VJ: compilers at once (default 2).
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
cd "$(dirname "$0")/../.." || exit 1
VJ=${VJ:-2}; bad=0; parts=${*:-mmu core top ide}
python3 tb/eqv/gen.py > build/eqv_gen.txt || exit 1
EV="+define+TB_EQV -Ibuild/eqv"
say() { echo "$1"; [ "${1%% *}" = FAIL ] && bad=1; return 0; }
for part in $parts; do case $part in
mmu)    # the block alone: every vector, and the traffic test (random fetch addresses, changes of the supervisor
        # bit under a fetch, faults, commands, the caches' own answers), FAST 3 and FAST 1
  VOPT="-O2 $EV" tb/mmu/build.sh rtl/mmu build/eqv/mmu || exit 1
  VOPT="-O2 -GFAST=1 $EV" tb/mmu/build.sh rtl/mmu build/eqv/mmu1 || exit 1
  V="tests/mmu/vec/chip.vec tests/mmu/vec/directed.vec tests/mmu/vec/random.vec"; n=0; f=0
  for a in "-w 0" "-w 1 -s 1" "-w 3 -s 2 -i 100" "-w 7 -s 3" "-w 3 -s 4 -i 0" "-w 12 -s 5 -i 100"; do
    n=$((n + 1)); build/eqv/mmu/tb_mmu $a $V > build/eqv/mmu/v$n.txt 2>&1 || { f=$((f + 1)); tail -2 build/eqv/mmu/v$n.txt; }
  done
  # (seed 43 with -u is left out: revision 10's block alone fails it in the same clock with the same text, in the
  # bench's model of the entries, PTEST of level 0: question O-502 of docs/LOG.md, T2)
  for s in 1 2 3 4 5 6 7 8 9 10 11 12; do for o in "" "-p" "-p -u"; do
    [ "$s$o" = "3-p -u" ] && continue
    n=$((n + 1)); build/eqv/mmu/tb_mmu -w $((s % 6)) -s $((s + 40)) $o -x 500000 > build/eqv/mmu/x$n.txt 2>&1 || { f=$((f + 1)); echo "-s $((s + 40)) $o"; tail -2 build/eqv/mmu/x$n.txt; }
  done; done
  for s in 1 2 3 4; do for o in "-p" "-p -u"; do
    n=$((n + 1)); build/eqv/mmu1/tb_mmu -w $((s % 4)) -s $((s + 60)) $o -x 500000 > build/eqv/mmu1/x$n.txt 2>&1 || { f=$((f + 1)); echo "FAST 1 -s $((s + 60)) $o"; tail -2 build/eqv/mmu1/x$n.txt; }
  done; done
  [ $f = 0 ] && say "pass  eqv mmu: $n runs of the block alone, no difference" || say "FAIL  eqv mmu: $f of $n runs" ;;
core)   # the core with its block: the directed programs, with no waits and with random waits
  [ -f build/p30/sx/sx.bin ] || sh tb/mmu30/build.sh || exit 1
  mkdir -p build/eqv/p30/obj; EQV=1 P30_DIR=build/eqv/p30 sh tb/mmu30/build.sh || exit 1
  n=0; f=0
  for d in c1 fl gw fr rc ir; do for w in 0 3; do
    n=$((n + 1)); build/eqv/p30/tb_p30 build/p30/$d/$d.bin -o build/eqv/p30/out -c 20000000 -w $w > build/eqv/p30/$d$w.txt 2>&1
    tail -1 build/eqv/p30/$d$w.txt | grep -q 'ended, status 00000000' || { f=$((f + 1)); echo "$d waits $w"; tail -2 build/eqv/p30/$d$w.txt; }
  done; done
  for w in 0 3; do
    n=$((n + 1)); build/eqv/p30/tb_p30 build/p30/us/us.bin -o build/eqv/p30/out -c 200000000 -w $w -s $((w + 7)) > build/eqv/p30/us$w.txt 2>&1
    tail -1 build/eqv/p30/us$w.txt | grep -q 'ended, status 00000000' || { f=$((f + 1)); echo "us waits $w"; tail -2 build/eqv/p30/us$w.txt; }
  done
  for w in 0 3; do   # sx: a bus error inside an exception's stacking from user state; its expected end is the halt
    n=$((n + 1)); build/eqv/p30/tb_p30 build/p30/sx/sx.bin -o build/eqv/p30/out -c 100000 -w $w > build/eqv/p30/sx$w.txt 2>&1
    { grep -q 'the processor halted' build/eqv/p30/sx$w.txt && grep -q ' 2 outside memory' build/eqv/p30/sx$w.txt && ! grep -q 'Error' build/eqv/p30/sx$w.txt; } || { f=$((f + 1)); echo "sx waits $w"; tail -3 build/eqv/p30/sx$w.txt; }
  done
  [ $f = 0 ] && say "pass  eqv core: $n programs on the core with its block, no difference" || say "FAIL  eqv core: $f of $n" ;;
top)    # the whole design, the 68030 build: the translation ROM, the test ROM, interrupts behind a write, and the
        # random test of the caches (clears, a second master, writes into lines being fetched)
  A=build/adapter030eqv
  nice make -C tb MMU=1 EQV=1 VJ=$VJ "$PWD/$A/tb_adapter" "$PWD/$A/xlat.bin" "$PWD/$A/rom.bin" "$PWD/$A/irqoff.bin" "$PWD/$A/tb_cache_rt" > $A.log 2>&1 || { say "FAIL  eqv top: not built ($A.log)"; continue; }
  n=0; f=0
  run() { n=$((n + 1)); if "$@" > $A/e$n.out 2> $A/e$n.err; then :; else f=$((f + 1)); echo "$*"; grep -m2 "side by side\|b64_\|cr_mmu\|cr68020" $A/e$n.out $A/e$n.err | cut -c1-200; fi; }
  run $A/tb_adapter $A/xlat.bin phase=0
  run $A/tb_adapter $A/xlat.bin phase=5 waits=3 seed=95
  run $A/tb_adapter $A/xlat.bin phase=9 waits=1 brrand=20 seed=96
  run $A/tb_adapter $A/xlat.bin phase=8 sdd=6 brrand=6 seed=97
  for p in 0 3 7 11; do run $A/tb_adapter $A/rom.bin phase=$p; run $A/tb_adapter $A/rom.bin phase=$p waits=3 seed=$((p + 2)); done
  run $A/tb_adapter $A/irqoff.bin phase=7 iplskew=60 seed=51 irqoff=1 sel=1 max=300000000
  for sd in 1 2 3; do run $A/tb_cache_rt n=5000000 seed=$sd; done
  run $A/tb_cache_rt n=5000000 seed=5 mix=1
  [ $f = 0 ] && say "pass  eqv top: $n runs of the whole design and of the caches, no difference" || say "FAIL  eqv top: $f of $n" ;;
ide)    # the disk board beside the model on a simulated card
  if nice make -C tb/ide rtl EQV=1 VJ=$VJ > build/eqv/ide.txt 2>&1; then say "pass  eqv ide: $(grep -c . build/eqv/ide.txt) lines, $(grep '^PASS' build/eqv/ide.txt | tail -1), no difference"
  else say "FAIL  eqv ide (build/eqv/ide.txt)"; tail -3 build/eqv/ide.txt; fi ;;
mutants) python3 tb/eqv/mutants.py || bad=1 ;;
*) echo "unknown part $part"; exit 1 ;;
esac; done
exit $bad
