#!/bin/sh
# The disk light in the whole design (docs/ADAPTER_SPEC.md section 15.2), from the repository root: make -C tb led
# The adapter's bench in a build with the IDE board checks the light's four rules in every clock of every run
# (tb/adapter/tb_adapter.cpp with TB_IDE; tb/led/led_check.h), so make -C tb ide-top checks them too.  The runs here
# are the ones that are about the light, and the deliberate faults in the whole design.  In these builds the frame
# is 1,024 counts of the divider (LED_BIT=9; tb/Makefile), 12,288 clocks, so that a run sees thousands of frames.
#   1  the acceptance program of the IDE board with a card (tb/ide/fw/idetest.c: reads and writes of one sector and
#      of many): the rules hold, there are flashes, and the disk asked for sectors to read, to write and for
#      streams' ends
#   2  no card; no ROM in the flash (the board is not there), with and without a card: red never on.  With the card
#      that also shows that the card's start-up gives no light
#   3  the core halts (the debug ROM's double bus fault): steady red
#   4  the grid's "slipped" set by the bench in the middle of the program's work with the card: steady red from
#      that clock on, and the card's work goes on behind it
#   5  must-fail, the build with B64_FAULTS, b64_led's fault input (fault2 bits 31 to 29): 1 always on, 2 never on,
#      3 a flash hides the steady light (with the slip of 4), 4 no fixed length, 5 no dark half, 7 activity never
#      forgotten.  (6, activity in the first clock of a frame lost, cannot show here: the disk's requests last
#      thousands of clocks.  The light's own bench finds it.)
# lide.rom is not in this repository (docs/IDE_SPEC.md section 10): without the file the runs that need it are
# skipped and the script says so.  TBJ=N: at most N runs at once (default 1).
A=${ADIR:-build/adapter}
O=$A/ledtop
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
SHA=e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
TBJ=${TBJ:-1}
mkdir -p $O; rm -f $O/*.rc
have=1
if [ ! -f "$LIDE" ]; then have=0; echo "SKIPPED: no file $LIDE; the runs with lide.rom are left out";
elif [ "$(shasum -a 256 < "$LIDE" | cut -d' ' -f1)" != "$SHA" ]; then echo "FAIL: $LIDE is not Release-40.12"; exit 1; fi
go() { while [ "$(jobs -pr | wc -l)" -ge "$TBJ" ]; do sleep 2; done; }
run() { n=$1; b=$2; r=$3; shift 3; $A/$b $A/$r "$@" > $O/$n.out 2> $O/$n.err; echo $? > $O/$n.rc; }
# the numbers of the bench's two lines about the light
flashes() { sed -n 's/^disk light: [0-9]* clocks with activity, \([0-9]*\) flashes.*/\1/p' $O/$1.err; }
onclk()   { sed -n 's/^disk light: .* on in \([0-9]*\) clocks of.*/\1/p' $O/$1.err; }
fltclk()  { sed -n 's/^disk light: .* a fault in \([0-9]*\); rules.*/\1/p' $O/$1.err; }
broken()  { sed -n 's/^disk light: .* rules broken \([0-9]*\) times.*/\1/p' $O/$1.err; }
k=0; t=0
res() { t=$((t + 1)); if [ "$1" = pass ]; then k=$((k + 1)); fi; echo "$1  $2"; }

if [ $have = 1 ]; then
  run card tb_adapter_ide ide_0.bin lide=$LIDE card=8192 cardcheck=1 max=400e6
  rd=$(sed -n 's/^disk light: the disk asked the card \([0-9]*\) times for a sector to read.*/\1/p' $O/card.err)
  wr=$(sed -n 's/^disk light: .* read, \([0-9]*\) times for one to write.*/\1/p' $O/card.err)
  cl=$(sed -n 's/^disk light: .* write, \([0-9]*\) times for a stream.s end.*/\1/p' $O/card.err)
  first=$(sed -n 's/^disk light: .* first at clock \([0-9-]*\), last.*/\1/p' $O/card.err)
  last=$(sed -n 's/^disk light: .* last at clock \([0-9-]*\)$/\1/p' $O/card.err)
  if [ "$(cat $O/card.rc)" = 0 ] && [ "$(broken card)" = 0 ] && [ "${rd:-0}" -gt 0 ] && [ "${wr:-0}" -gt 0 ] && [ "${cl:-0}" -gt 0 ] && [ "$(flashes card)" -gt 0 ]; then
    res pass "the acceptance program with a card: $(flashes card) flashes for $rd sectors read, $wr written and $cl streams' ends; no rule broken"
  else res FAIL "the acceptance program with a card"; grep -E '^FAIL|rule . broken' $O/card.err | head -5; fi
  mid=$(( (${first:-0} + ${last:-0}) / 2 ))
fi

go; run norom tb_adapter_ide ide_2.bin &
go; run noromcard tb_adapter_ide ide_2.bin card=8192 &
[ $have = 1 ] && { go; run nocard tb_adapter_ide ide_1.bin lide=$LIDE & }
go; run halt tb_adapter_ide dbg.bin sel=1 trig=H &
if [ $have = 1 ]; then
  go; run slip tb_adapter_ide ide_0.bin lide=$LIDE card=8192 ledslip=$mid max=400e6 &
  M=$((last + 2000000))
  go; run f0 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardcheck=1 max=400e6 &
  for f in 1 2 4 5 7; do go; run f$f tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=$((f << 29)) max=$M & done
  go; run f3 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=$((3 << 29)) ledslip=$mid max=$M &
fi
wait

for n in norom noromcard nocard; do
  [ -f $O/$n.rc ] || continue
  case $n in norom) w="no ROM in the flash, no card" ;; noromcard) w="no ROM in the flash, a card in the socket (its start-up runs)" ;; nocard) w="no card in the socket" ;; esac
  if [ "$(cat $O/$n.rc)" = 0 ] && [ "$(broken $n)" = 0 ] && [ "$(onclk $n)" = 0 ] && [ "$(flashes $n)" = 0 ]; then res pass "$w: red is never on"
  else res FAIL "$w"; grep -E '^FAIL|rule . broken|^disk light' $O/$n.err | head -5; fi
done
# the halt: the core has halted at the end, red was on in every clock of the fault (rule 1) and in no other
if [ "$(cat $O/halt.rc)" = 0 ] && [ "$(broken halt)" = 0 ] && [ "$(fltclk halt)" -gt 0 ] && [ "$(onclk halt)" = "$(fltclk halt)" ]; then
  res pass "the core halts: red is steady from that clock on ($(fltclk halt) clocks to the end of the run) and was dark before"
else res FAIL "the core halts"; grep -E '^FAIL|rule . broken|^disk light|DEBUG CHANNEL' $O/halt.err | head -5; fi
if [ $have = 1 ]; then
  # the slip: the run must end with the bench's complaint about the red LED and nothing else of the light; the
  # card's work went on behind the steady light
  l2=$(sed -n 's/^disk light: .* last at clock \([0-9-]*\)$/\1/p' $O/slip.err)
  if [ "$(broken slip)" = 0 ] && [ "$(fltclk slip)" -gt 0 ] && grep -q 'FAIL: the red LED is on' $O/slip.err && [ "${l2:-0}" -gt "$mid" ]; then
    res pass "the grid slips at clock $mid, in the middle of the card's work: red is steady for the $(fltclk slip) clocks from there on, and the disk goes on asking the card (last at clock $l2)"
  else res FAIL "the grid slips during the card's work"; grep -E '^FAIL|rule . broken|^disk light' $O/slip.err | head -5; fi
  if [ "$(cat $O/f0.rc)" = 0 ] && [ "$(broken f0)" = 0 ]; then res pass "the build with the fault bits and none set passes"; else res FAIL "the build with the fault bits and none set"; fi
  for f in 1 2 3 4 5 7; do
    if [ "$(cat $O/f$f.rc)" != 0 ] && grep -q 'FAIL: the disk light breaks its rules' $O/f$f.err; then
      res pass "fault $f is found (rules $(grep -o 'rule [1-4] broken' $O/f$f.err | sort -u | cut -d' ' -f2 | tr '\n' ' '| sed 's/ $//'); the run fails, as it must)"
    else res FAIL "fault $f was not found"; fi
  done
fi
echo "the disk light in the whole design: $k of $t runs as they must be"
[ $k = $t ]
