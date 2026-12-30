#!/bin/bash
# syn/carol/build.sh: one bitstream of Carol68k for a board (row A20, session S10): the whole design at 12x with
# the IDE board, as syn/a19/build.sh builds it, under the name that is handed over.  From the repository root:
#   syn/carol/build.sh NAME [seeds...]     default seeds 1 to 8
#   NAME   carol68k_030_fpu_rise, carol68k_030_fpu_fall     Carol68k 030: the 68030 with its MMU, with the FPU
#          carol68k_020_fpu_rise, carol68k_020_fpu_fall     Carol68k 020: the 68020, with the FPU
#          _rise and _fall: the SDRAM's read data taken at the rising or the falling edge (step 2 of A7 chooses)
#          (no file without the FPU: question O-321 of the log comes first)
# THE NAME DECIDES WHAT IS BUILT.  The processor is the name's, through the one shared rule (syn/cpu.sh, which
# also runs syn/busdef.sh for the bus timing pair): a CPU= from outside that says otherwise is refused, and so is
# any PAR, TOPPAR or BUSDEF_OK, because a file for a board has the default pair and nothing else.  After the
# synthesis syn/carol/idcheck.py reads from Yosys' own log what was built (the debug channel's id= and b=, the
# pair, the edge, the modules) and compares it with the name; `place` and `pack` need its line in id.txt and the
# netlist it was written for.
#   STEP=synth, place or pack   only that step (default: all three in this order)
#   JOBS=n     placements at a time (default 8); every placement runs with nice and stops after TLIMIT seconds (5400)
#   LIDE=      lide.rom of Release-40.12 (default: the copy under ~/Devel/m68k-docs/ide/; SHA-256 checked by
#              tools/ide/mkflash.py).  It is taken by path and never enters this repository.
#   MARGIN=    what the placement that is packed must have to spare of 11.75 ns (default 0.5 ns, the owner's rule)
# Every seed is placed.  The one with the shortest worst path is packed, if it has the margin: build/carol/NAME/
# NAME.bit, its pins checked in the bitstream itself (syn/a7/pincheck.py, the pin table of syn/a19/build.sh),
# NAME_flash.bin (the bitstream with lide.rom behind it at $100000) and result.txt (seed, worst path, cells,
# SHA-256).  If no placement has the margin nothing is packed and the script fails.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift || { echo "usage: syn/carol/build.sh NAME [seeds...]"; exit 1; }
SEEDS=${*:-1 2 3 4 5 6 7 8}
JOBS=${JOBS:-8}; STEP=${STEP:-all}; TLIMIT=${TLIMIT:-5400}; MARGIN=${MARGIN:-0.5}
LIDE=${LIDE:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
ROOT=${CAROL_OUT:-build/carol}                 # (CAROL_OUT: another place for the output, for syn/carol/mustfail.sh)
case $STEP in all|synth|place|pack) ;; *) echo "unknown step $STEP"; exit 1 ;; esac
case $N in
  carol68k_030_fpu_rise|carol68k_030_fpu_fall) WANT=030 ;;
  carol68k_020_fpu_rise|carol68k_020_fpu_fall) WANT=020 ;;
  carol68k_*_nofpu_*) echo "$N: no file without the FPU is built for a board yet (docs/LOG.md, O-321)"; exit 1 ;;
  *) echo "unknown bitstream $N"; exit 1 ;;
esac
case ${CPU:-$WANT} in $WANT|68$WANT) ;; *) echo "$N is a file of the 68$WANT and CPU=$CPU says another processor: refused (the name decides)"; exit 1 ;; esac
[ -z "$PAR$TOPPAR$BUSDEF_OK$FAST" ] || { echo "$N: PAR, TOPPAR, FAST and BUSDEF_OK are not for a file that goes to a board (the default bus timing pair and the default FAST, and nothing else): refused"; exit 1; }
CPU=$WANT
. syn/cpu.sh
O=$ROOT/$N; mkdir -p "$O"
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
SRC="rtl/cr68020.v $CPUSRC rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_flash.v rtl/adapter/b64_sdc.v rtl/adapter/b64_ide.v rtl/adapter/b64_top.v rtl/cr_fpu.v"
DEF="-DB64_IDE $CPUDEF -DCR68020_FPU"
case $N in *_rise) E=1 ;; *_fall) E=0 ;; esac
. syn/synth.sh
if [ $STEP = all ] || [ $STEP = synth ]; then
  rm -f "$O/id.txt" "$O/result.txt" "$O/$N.bit" "$O/${N}_flash.bin" "$O/pins.txt" "$O/seeds.txt" "$O"/report_*.json "$O"/s*.config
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
  synth "$O/net" b64_top "chparam -set SD_RD_EDGE $E b64_top;" $DEF $SRC
  mv "$O/net.log" "$O/yosys.log"
  python3 syn/carol/idcheck.py "$N" "$O/yosys.log" > "$O/id.tmp" || { cat "$O/id.tmp"; rm -f "$O/id.tmp"; exit 1; }
  echo "netlist $(sha "$O/net.json")" >> "$O/id.tmp"; mv "$O/id.tmp" "$O/id.txt"
fi
# what was synthesised must be what the name says, and the netlist the one the check was made for
checked() {
  [ "$(cat "$O/cpu.txt" 2>/dev/null)" = "$CPU" ] || { echo "$N was synthesised as another processor than the 68$CPU ($O/cpu.txt)"; exit 1; }
  python3 syn/carol/idcheck.py "$N" "$O/yosys.log" > /dev/null
  grep -q "^id ok: $N " "$O/id.txt" && [ "$(sed -n 's/^netlist //p' "$O/id.txt")" = "$(sha "$O/net.json")" ] || { echo "$N: $O/id.txt does not belong to this name and netlist"; exit 1; }
}
checked; head -1 "$O/id.txt"
[ $STEP = synth ] && exit 0
if [ $STEP = all ] || [ $STEP = place ]; then
  for s in $SEEDS; do rm -f "$O/report_$s.json" "$O/s$s.config"; done
  for s in $SEEDS; do
    while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 5; done
    (nice timeout "$TLIMIT" yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "$O/pins.lpf" --freq 85.13 --seed "$s" \
      $PNR_OPT --report "$O/report_$s.json" --textcfg "$O/s$s.config" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
  done
  wait
fi
[ $STEP = place ] && exit 0
checked
python3 syn/a7/pick.py "$O" $SEEDS | tee "$O/seeds.txt"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
W=$(grep "^seed $S:" "$O/seeds.txt" | sed 's/.*IO_IN \([0-9.]*\) ns.*/\1/')
python3 -c "import sys; w, m = float(sys.argv[1]), float(sys.argv[2]); sys.exit(0 if w <= 11.75 - m + 1e-9 else 'NO PLACEMENT OF $N HAS %.2f ns OF MARGIN (the best: seed $S, %.2f ns of 11.75): nothing is packed' % (m, w))" "$W" "$MARGIN"
python3 syn/report.py "$O/report_$S.json" "$S" paths > "$O/worst.txt"
ecppack --compress --input "$O/s$S.config" --bit "$O/$N.bit"
ecpunpack --input "$O/$N.bit" --textcfg "$O/unpacked.config"
python3 syn/a7/pincheck.py "$N" "$O/s$S.config" "$O/pins.lpf" > /dev/null      # the router's own file, then the bitstream
python3 syn/a7/pincheck.py "$N" "$O/unpacked.config" "$O/pins.lpf" | tee "$O/pins.txt"
grep -q '^pins ok' "$O/pins.txt"
python3 -I tools/ide/mkflash.py --bit "$O/$N.bit" --rom "$LIDE" -o "$O/${N}_flash.bin"
python3 -I tools/ide/mkflash.py --check "$O/${N}_flash.bin"
{ echo "name $N"; head -1 "$O/id.txt"; echo "commit $(head -1 "$O/commit.txt")"
  echo "seed $S"; echo "worst $W ns of 11.75 ns"
  grep "^seed $S:" "$O/seeds.txt" | sed 's/.*cells \([0-9]*\), flip-flops \([0-9]*\), block RAMs \([0-9]*\), DSPs \([0-9]*\).*/cells \1 of 24288, flip-flops \2, block RAMs \3 of 56, multipliers \4 of 28/'
  echo "bit $(sha "$O/$N.bit")"; echo "flash $(sha "$O/${N}_flash.bin")"; } > "$O/result.txt"
cat "$O/result.txt"
