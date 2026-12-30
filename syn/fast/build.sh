#!/bin/bash
# syn/fast/build.sh: one bitstream of a test speed (session F1; docs/ADAPTER_SPEC.md 3.2 and 12.5): the whole
# design with the IDE board and the FPU, as syn/carol/build.sh builds it at 12x, with the system clock at 16, 20
# or 22 times 7M from the PLL (the define B64_FAST).  From the repository root:
#   syn/fast/build.sh NAME [seeds...]     default seeds 1 to 8
#   NAME   carol68k_030_fpu_16x_rise, carol68k_030_fpu_20x_rise, carol68k_030_fpu_20x_late, carol68k_030_fpu_22x_late,
#          carol68k_030_fpu_22x_rise, and the same with 020: processor, speed, the SDRAM's read edge (rise; late:
#          the falling edge a clock later; fall).  A name that ends in _e or _l is the neighbour of the grid's
#          settings with the bus edges a step earlier or later (specification 3.2).
# THESE FILES ARE OUTSIDE THE DESIGN RULE, by the owner's decision of 27 December 2026: a placement is not
# refused because its worst path is longer than the clock's period.  Every seed is placed; for each the script
# prints the worst path of the system clock and its ratio to the period, and the placement with the lowest
# ratio is packed (since session T2: where files have run on a board at that speed, the lowest ratio among the
# placements inside the rule of syn/fast/iside.py; pick.py says which it was).  What is NOT allowed to miss is everything else, and the script fails if it does:
#   - the 12x clock's own logic (the grid in front of the PLL, the reference): 11.75 ns;
#   - the name against what was built: syn/fast/idcheck.py reads the id, the grid's settings and every constant
#     that is a time from Yosys' log and checks the times in nanoseconds;
#   - the pins, in the bitstream itself (syn/a7/pincheck.py).
# syn/fast/paths.py lists, for the packed placement, the worst paths that are not register to register on the
# system clock: the pins, the two crossings between the 12x clock and the system clock, with their real limits.
#   STEP=synth, place or pack   only that step (default: all three in this order)
#   JOBS=n     placements at a time (default 3); every placement runs with nice and stops after TLIMIT seconds (7200)
#   LIDE=      lide.rom of Release-40.12 (default: the copy under ~/Devel/m68k-docs/ide/; SHA-256 checked by
#              tools/ide/mkflash.py).  It is taken by path and never enters this repository.
# Output: build/fast/NAME/NAME.bit, NAME_flash.bin (the bitstream with lide.rom behind it at $100000), result.txt.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift || { echo "usage: syn/fast/build.sh NAME [seeds...]"; exit 1; }
SEEDS=${*:-1 2 3 4 5 6 7 8}
JOBS=${JOBS:-3}; STEP=${STEP:-all}; TLIMIT=${TLIMIT:-7200}
LIDE=${LIDE:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
ROOT=${FAST_OUT:-build/fast}
case $STEP in all|synth|place|pack) ;; *) echo "unknown step $STEP"; exit 1 ;; esac
[[ $N =~ ^carol68k_(030|020)_fpu_(16|20|22)x_(rise|fall|late)(_(e|l))?$ ]] || { echo "unknown bitstream $N"; exit 1; }
WANT=${BASH_REMATCH[1]}; MUL=${BASH_REMATCH[2]}; EDGE=${BASH_REMATCH[3]}; NB=${BASH_REMATCH[5]}
case ${CPU:-$WANT} in $WANT|68$WANT) ;; *) echo "$N is a file of the 68$WANT and CPU=$CPU says another processor: refused (the name decides)"; exit 1 ;; esac
[ -z "$PAR$TOPPAR$FAST" ] || { echo "$N: PAR, TOPPAR and FAST are not for this script: the name decides"; exit 1; }
CPU=$WANT
. syn/cpu.sh
case $EDGE in fall) E=0 ;; rise) E=1 ;; late) E=2 ;; esac
P="chparam -set MUL $MUL b64_top; chparam -set SD_RD_EDGE $E b64_top;"
# the neighbours (specification 3.2; syn/fast/idcheck.py has the same table and checks what was built)
case $MUL$NB in
  16e) P="$P chparam -set REF_STEP 4 b64_top; chparam -set PHASE_OFS 4'd2 b64_top;" ;;
  16l) P="$P chparam -set REF_STEP 3 b64_top; chparam -set PHASE_OFS 4'd0 b64_top;" ;;
  20e) P="$P chparam -set REF_STEP 3 b64_top; chparam -set PHASE_OFS 4'd2 b64_top;" ;;
  20l) P="$P chparam -set REF_STEP 4 b64_top; chparam -set PHASE_OFS 4'd3 b64_top;" ;;
  22e) P="$P chparam -set REF_STEP 5 b64_top; chparam -set PHASE_OFS 4'd9 b64_top;" ;;
  22l) P="$P chparam -set REF_STEP 2 b64_top; chparam -set PHASE_OFS 4'd3 b64_top;" ;;
esac
FREQ=$(python3 -c "print('%.2f' % (1000 * $MUL / 140.97))")       # PAL: 113.50, 141.87, 156.06 MHz
O=$ROOT/$N; mkdir -p "$O"
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
SRC="rtl/cr68020.v $CPUSRC rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_flash.v rtl/adapter/b64_sdc.v rtl/adapter/b64_ide.v rtl/adapter/b64_top.v rtl/cr_fpu.v"
DEF="-DB64_FAST -DB64_IDE $CPUDEF -DCR68020_FPU"
. syn/synth.sh
# what an earlier call left in this name's own directory under build/ goes first
clean() { ( cd "${O:?}" && for f in "$@"; do [ -f "$f" ] && rm -f -- "./$f"; done; true ); }
if [ $STEP = all ] || [ $STEP = synth ]; then
  clean id.txt result.txt "$N.bit" "${N}_flash.bin" pins.txt seeds.txt paths.txt
  for s in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do clean "report_$s.json" "s$s.config"; done
  echo "$CPU" > "$O/cpu.txt"
  git rev-parse HEAD > "$O/commit.txt"; git status --porcelain -- rtl syn tools/ide >> "$O/commit.txt"
  sed -e '/IOBUF PORT "sd_d\[[012]\]"/s/IO_TYPE=LVCMOS33/IO_TYPE=LVCMOS33 SLEWRATE=FAST/' syn/adapter/base64_revc.lpf > "$O/pins.lpf"
  cat >> "$O/pins.lpf" <<'PINS'
LOCATE COMP "flash_cs_n" SITE "N8" ;
IOBUF PORT "flash_cs_n" IO_TYPE=LVCMOS33 PULLMODE=UP ;
LOCATE COMP "flash_mosi" SITE "T8" ;
IOBUF PORT "flash_mosi" IO_TYPE=LVCMOS33 ;
LOCATE COMP "flash_miso" SITE "T7" ;
IOBUF PORT "flash_miso" IO_TYPE=LVCMOS33 PULLMODE=UP ;
PINS
  synth "$O/net" b64_top "$P" $DEF $SRC
  mv "$O/net.log" "$O/yosys.log"
  python3 syn/fast/idcheck.py "$N" "$O/yosys.log" > "$O/id.tmp" || { cat "$O/id.tmp"; exit 1; }
  python3 syn/fast/idcheck.py selftest "$O/yosys.log" "$N" > "$O/idself.txt" || { cat "$O/idself.txt"; exit 1; }
  echo "netlist $(sha "$O/net.json")" >> "$O/id.tmp"; mv "$O/id.tmp" "$O/id.txt"
fi
# what was synthesised must be what the name says, and the netlist the one the check was made for
checked() {
  [ "$(cat "$O/cpu.txt" 2>/dev/null)" = "$CPU" ] || { echo "$N was synthesised as another processor than the 68$CPU ($O/cpu.txt)"; exit 1; }
  python3 syn/fast/idcheck.py "$N" "$O/yosys.log" > /dev/null
  grep -q "^id ok: $N " "$O/id.txt" && [ "$(sed -n 's/^netlist //p' "$O/id.txt")" = "$(sha "$O/net.json")" ] || { echo "$N: $O/id.txt does not belong to this name and netlist"; exit 1; }
}
checked; head -1 "$O/id.txt"
[ $STEP = synth ] && exit 0
if [ $STEP = all ] || [ $STEP = place ]; then
  for s in $SEEDS; do clean "report_$s.json" "s$s.config"; done
  for s in $SEEDS; do
    while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 5; done
    (nice -n 19 timeout "$TLIMIT" yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "$O/pins.lpf" --freq "$FREQ" --seed "$s" \
      $PNR_OPT --timing-allow-fail --detailed-timing-report --report "$O/report_$s.json" --textcfg "$O/s$s.config" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
  done
  wait
fi
[ $STEP = place ] && exit 0
checked
python3 syn/fast/pick.py "$O" "$MUL" $SEEDS | tee "$O/seeds.txt"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed \([0-9]*\).*/\1/')
python3 syn/fast/paths.py "$O/report_$S.json" "$MUL" > "$O/paths.txt" || { cat "$O/paths.txt"; exit 1; }
python3 syn/fast/paths.py selftest "$O/report_$S.json" "$MUL" > /dev/null
ecppack --compress --input "$O/s$S.config" --bit "$O/$N.bit"
ecpunpack --input "$O/$N.bit" --textcfg "$O/unpacked.config"
python3 syn/a7/pincheck.py "$N" "$O/s$S.config" "$O/pins.lpf" > /dev/null      # the router's own file, then the bitstream
python3 syn/a7/pincheck.py "$N" "$O/unpacked.config" "$O/pins.lpf" | tee "$O/pins.txt"
grep -q '^pins ok' "$O/pins.txt"
python3 -I tools/ide/mkflash.py --bit "$O/$N.bit" --rom "$LIDE" -o "$O/${N}_flash.bin"
python3 -I tools/ide/mkflash.py --check "$O/${N}_flash.bin"
{ echo "name $N"; head -1 "$O/id.txt"; echo "commit $(head -1 "$O/commit.txt")"
  grep "^chosen by:" "$O/seeds.txt"
  grep "^used:" "$O/seeds.txt"
  grep "^seed $S:" "$O/seeds.txt"
  echo "bit $(sha "$O/$N.bit")"; echo "flash $(sha "$O/${N}_flash.bin")"; } > "$O/result.txt"
cat "$O/result.txt"
