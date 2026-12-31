#!/bin/bash
# syn/softice/build.sh: the whole design (the 68030 with its MMU, the FPU and the disk on the SD card) for the
# SoftIce module: LFE5UM-45F-8BG381C, one 32-bit SDRAM (session SI1, row A31; docs/SOFTICE.md).
# NO SOFTICE BOARD EXISTS.  Nothing this script makes has run on hardware.  From the repository root:
#   syn/softice/build.sh NAME [seeds...]     default seeds 1 to 8
#   NAME   softice_030_fpu_12x_rise, softice_030_fpu_16x_rise, softice_030_fpu_20x_rise, softice_030_fpu_22x_rise
#          and the same with 020; the last word is the edge at which the SDRAM's read data are taken (rise; fall;
#          late: the falling edge a clock later; late only above 12x), a build setting because the board's delays
#          are not measured.  A name that ends in _m16 is the first form of the session: the present 16-bit
#          controller on the lower half of the memory's data lines (without it: the 32-bit controller).
# The pin file is the module's own, generated from the routed board and taken by path (PINS=), never copied into
# this repository and never changed there.  syn/softice/pins.py writes the build's copy and says what it changed.
# 12x must meet 11.75 ns; 16x, 20x and 22x are outside the design rule as on the present module (the owner's
# decision of 27 December 2026): every placement is reported with the worst path's ratio to the period.  What
# may not miss at any speed is the 12x clock's own logic in front of the PLL (11.75 ns).
#   STEP=synth, place or pack   only that step (default: all three in this order)
#   JOBS=n     placements at a time (default 2); every placement runs with nice -n 19 and stops after TLIMIT seconds (7200)
#   LIDE=      lide.rom of Release-40.12 (SHA-256 checked by tools/softice/mkimage.py); taken by path
#   SI_OUT=    another place for the output (default build/softice)
# Output: build/softice/NAME/: net.json, yosys.log, report_N.json, seeds.txt; after `pack` NAME.bit (the file for
# the module: the configuration with the disk's ROM behind it, see tools/softice/mkimage.py) and result.txt.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift || { echo "usage: syn/softice/build.sh NAME [seeds...]"; exit 1; }
SEEDS=${*:-1 2 3 4 5 6 7 8}
JOBS=${JOBS:-2}; STEP=${STEP:-all}; TLIMIT=${TLIMIT:-7200}
LIDE=${LIDE:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
PINS=${PINS:-$HOME/Devel/clara-module/gateware/softice.lpf}
ROOT=${SI_OUT:-build/softice}
case $STEP in all|synth|place|pack) ;; *) echo "unknown step $STEP"; exit 1 ;; esac
[[ $N =~ ^softice_(030|020)_fpu_(12|16|20|22)x_(rise|fall|late)(_m16)?$ ]] || { echo "unknown file $N"; exit 1; }
WANT=${BASH_REMATCH[1]}; MUL=${BASH_REMATCH[2]}; EDGE=${BASH_REMATCH[3]}; M16=${BASH_REMATCH[4]}
case ${CPU:-$WANT} in $WANT|68$WANT) ;; *) echo "$N is a file of the 68$WANT and CPU=$CPU says another processor: refused (the name decides)"; exit 1 ;; esac
[ -z "$PAR$TOPPAR$FAST$BUSDEF_OK" ] || { echo "$N: PAR, TOPPAR, FAST and BUSDEF_OK are not for this script: the name decides"; exit 1; }
[ "$MUL$EDGE" != 12late ] || { echo "$N: the late edge is for the speeds above 12x"; exit 1; }
CPU=$WANT
. syn/cpu.sh
case $EDGE in fall) E=0 ;; rise) E=1 ;; late) E=2 ;; esac
P="chparam -set MUL $MUL si_top; chparam -set SD_RD_EDGE $E si_top;"
FREQ=$(python3 -c "print('%.2f' % (1000 * $MUL / 140.97))")       # PAL: 85.13, 113.50, 141.87, 156.06 MHz
O=$ROOT/$N; mkdir -p "$O"
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
SRC="rtl/cr68020.v $CPUSRC rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_flash.v rtl/adapter/b64_sdc.v rtl/adapter/b64_ide.v rtl/adapter/b64_top.v rtl/cr_fpu.v rtl/softice/si_top.v"
DEF="-DB64_IDE $CPUDEF -DCR68020_FPU -DB64_SOFTICE"
[ "$MUL" = 12 ] || DEF="-DB64_FAST $DEF"
[ -n "$M16" ] || { DEF="$DEF -DB64_SD32"; SRC="$SRC rtl/softice/b64_sdram32.v"; }
. syn/synth.sh
clean() { ( cd "${O:?}" && for f in "$@"; do [ -f "$f" ] && rm -f -- "./$f"; done; true ); }
if [ $STEP = all ] || [ $STEP = synth ]; then
  clean result.txt "$N.bit" pins.txt seeds.txt paths.txt
  for s in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do clean "report_$s.json" "s$s.config"; done
  echo "$CPU" > "$O/cpu.txt"
  git rev-parse HEAD > "$O/commit.txt"; git status --porcelain -- rtl syn tools/ide tools/softice >> "$O/commit.txt"
  python3 syn/softice/pins.py "$PINS" "$O/pins.lpf" > "$O/pinfile.txt"
  synth "$O/net" si_top "$P" $DEF $SRC
  mv "$O/net.log" "$O/yosys.log"
fi
[ "$(cat "$O/cpu.txt" 2>/dev/null)" = "$CPU" ] || { echo "$N was synthesised as another processor than the 68$CPU ($O/cpu.txt)"; exit 1; }
[ $STEP = synth ] && exit 0
if [ $STEP = all ] || [ $STEP = place ]; then
  for s in $SEEDS; do clean "report_$s.json" "s$s.config"; done
  ALLOW="--timing-allow-fail"
  for s in $SEEDS; do
    while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 5; done
    (nice -n 19 timeout "$TLIMIT" yowasp-nextpnr-ecp5 --um-45k --package CABGA381 --speed 8 --json "$O/net.json" --lpf "$O/pins.lpf" --freq "$FREQ" --seed "$s" \
      $PNR_OPT $ALLOW --detailed-timing-report --report "$O/report_$s.json" --textcfg "$O/s$s.config" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
  done
  wait
fi
python3 syn/softice/pick.py "$O" "$MUL" $SEEDS | tee "$O/seeds.txt"
[ $STEP = place ] && exit 0
syn/softice/pack.sh "$N" "$O" "$MUL" "$LIDE"
