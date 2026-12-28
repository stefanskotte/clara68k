#!/bin/sh
# The disk light alone (docs/ADAPTER_SPEC.md section 15.2), from the repository root: make -C tb led
#   sh tb/led/run.sh            builds tb_led and runs its tests; then each deliberate fault of b64_led (its
#                               fault input, 1 to 7) must make the run fail, and the script says which rules saw it
# b64_led is at the end of rtl/adapter/b64_top.v; only that module is built here.
# The light in the whole design is checked by the adapter's bench in every run of a build with the IDE board
# (tb/adapter/tb_adapter.cpp with TB_IDE, the same led_check.h): make -C tb ide-top, and its mutants.
set -e
export PATH="/opt/homebrew/bin:$PATH"
O=build/led
mkdir -p $O/obj
verilator --cc --exe --build -j 2 -O2 -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED +define+B64_IDE --top-module b64_led \
  rtl/adapter/b64_top.v tb/led/tb_led.cpp -CFLAGS "-O2 -std=c++17 -I$PWD/tb/led" --Mdir $O/obj -o ../tb_led > $O/build.log 2>&1 \
  || { cat $O/build.log; echo "FAIL: tb_led was not built"; exit 1; }
bad=0
if $O/tb_led > $O/run.out 2> $O/run.err; then tail -1 $O/run.err; else cat $O/run.err; echo "FAIL: the light's tests"; bad=1; fi
# must-fail: 1 always on, 2 never on, 3 a flash hides the steady light, 4 no fixed length, 5 no dark half,
# 6 activity in the first clock of a frame lost, 7 activity never forgotten
for f in 1 2 3 4 5 6 7; do
  if $O/tb_led fault=$f > $O/fault$f.out 2> $O/fault$f.err; then echo "FAIL: fault $f was not found"; bad=1
  else echo "fault $f found: $(grep -c '^FAIL' $O/fault$f.err) of $(grep -c -E '^(pass|FAIL) ' $O/fault$f.err) tests fail; rules $(grep -o 'rule [1-4] broken' $O/fault$f.err | sort -u | cut -d' ' -f2 | tr '\n' ' ')"; fi
done
[ $bad = 0 ] && echo "the disk light: its tests pass and 7 of 7 deliberate faults are found" || { echo "FAIL"; exit 1; }
# the green LED (b64_green, specification 15.3; session D2): its tests, then its three deliberate faults
# (1 it blinks for ever, 2 it stops after two flashes, 3 it stays lit when it stops)
mkdir -p $O/objg
verilator --cc --exe --build -j 2 -O2 -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSED +define+B64_IDE --top-module b64_green \
  rtl/adapter/b64_top.v tb/led/tb_green.cpp -CFLAGS "-O2 -std=c++17 -I$PWD/tb/led" --Mdir $O/objg -o ../tb_green > $O/buildg.log 2>&1 \
  || { cat $O/buildg.log; echo "FAIL: tb_green was not built"; exit 1; }
if $O/tb_green > $O/green.out 2> $O/green.err; then tail -1 $O/green.err; else cat $O/green.err; echo "FAIL: the green light's tests"; bad=1; fi
for f in 1 2 3; do
  if $O/tb_green fault=$f > $O/gfault$f.out 2> $O/gfault$f.err; then echo "FAIL: the green light's fault $f was not found"; bad=1
  else echo "the green light's fault $f found: $(grep -c '^FAIL  ' $O/gfault$f.err) of $(grep -c -E '^(pass|FAIL)  ' $O/gfault$f.err) tests fail"; fi
done
[ $bad = 0 ] && echo "the green light: its tests pass and 3 of 3 deliberate faults are found" || { echo "FAIL"; exit 1; }
