#!/bin/bash
# Build one bitstream with the IDE board (row A19 of docs/PLAN.md, docs/IDE_SPEC.md): today's b64_top at 12x with
# B64_IDE, with or without the FPU, as syn/a16/build.sh builds the files without it.  The debug channel says which
# file it is, in its item b, revision 9: b=92 (68030, no FPU), b=93 (68030 with the FPU); with CPU=020 b=90 and b=91.
#   CPU=020  the 68020 in the 68030's place (syn/cpu.sh: the 68030 with its MMU is the default since 26 December
#            2026; the script prints which processor it builds and writes it to build/a19/NAME/cpu.txt)
#   syn/a19/build.sh NAME [seeds...]     NAME: a19_1_fpu_fall, a19_1_fpu_rise, a19_1_nofpu_fall, a19_1_nofpu_rise
#   LIDE=/path/to/lide.rom syn/a19/build.sh ...     also writes NAME_flash.bin: the bitstream with lide.rom behind it
# The pin table is the board's (syn/adapter/base64_revc.lpf) with three changes, written to build/a19/NAME/pins.lpf:
# the SD socket's D3 is the card's chip select in SPI mode (sd_cs_n, the same ball G12), and the configuration
# flash's chip select, data in and data out are pins of the design (N8, T8, T7; its clock is USRMCLK and has no pin).
# Every seed is placed; the one with the shortest worst path is packed into build/a19/NAME/NAME.bit and its pins
# are checked in the bitstream itself (syn/a7/pincheck.py).
#   JOBS=n   place at most n seeds at a time (default: all of them at once), for a machine that is shared
#   STEP=synth, place or pack   only that step (default: all three, in this order); `place` needs the netlist of
#            `synth` and `pack` the reports of `place`, so the four builds' steps can be spread over a few jobs
set -e -o pipefail
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift; SEEDS=${*:-1 2 3 4 5 6 7 8}
JOBS=${JOBS:-0}; STEP=${STEP:-all}
case $STEP in all|synth|place|pack) ;; *) echo "unknown step $STEP"; exit 1 ;; esac
. syn/cpu.sh
O=build/a19/$N; mkdir -p "$O"
if [ $STEP = all ] || [ $STEP = synth ]; then echo "$CPU" > "$O/cpu.txt"
elif [ "$(cat "$O/cpu.txt" 2>/dev/null)" != "$CPU" ]; then echo "$N was synthesised as another processor than CPU=$CPU (build/a19/$N/cpu.txt)"; exit 1; fi
SRC="rtl/cr68020.v $CPUSRC rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_flash.v rtl/adapter/b64_sdc.v rtl/adapter/b64_ide.v rtl/adapter/b64_top.v"
case $N in
  a19_1_fpu_*)   DEF="-DB64_IDE $CPUDEF -DCR68020_FPU"; SRC="$SRC rtl/cr_fpu.v" ;;
  a19_1_nofpu_*) DEF="-DB64_IDE $CPUDEF" ;;
  *) echo "unknown bitstream $N"; exit 1 ;;
esac
case $N in *_rise) E=1 ;; *_fall) E=0 ;; *) echo "unknown bitstream $N"; exit 1 ;; esac
sed -e '/IOBUF PORT "sd_d\[[012]\]"/s/IO_TYPE=LVCMOS33/IO_TYPE=LVCMOS33 SLEWRATE=FAST/' syn/adapter/base64_revc.lpf > "$O/pins.lpf"
cat >> "$O/pins.lpf" <<'PINS'
LOCATE COMP "flash_cs_n" SITE "N8" ;
IOBUF PORT "flash_cs_n" IO_TYPE=LVCMOS33 PULLMODE=UP ;
LOCATE COMP "flash_mosi" SITE "T8" ;
IOBUF PORT "flash_mosi" IO_TYPE=LVCMOS33 ;
LOCATE COMP "flash_miso" SITE "T7" ;
IOBUF PORT "flash_miso" IO_TYPE=LVCMOS33 PULLMODE=UP ;
PINS
. syn/synth.sh
if [ $STEP = all ] || [ $STEP = synth ]; then
synth "$O/net" b64_top "chparam -set SD_RD_EDGE $E b64_top; $PAR" $DEF $SRC
mv "$O/net.log" "$O/yosys.log"
fi
[ $STEP = synth ] && exit 0
if [ $STEP = all ] || [ $STEP = place ]; then
for s in $SEEDS; do rm -f "$O/report_$s.json"; done
for s in $SEEDS; do
  while [ "$JOBS" -gt 0 ] && [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 5; done
  (yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "$O/pins.lpf" --freq 85.13 --seed "$s" \
    $PNR_OPT --report "$O/report_$s.json" --textcfg "$O/s$s.config" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
done
wait
fi
[ $STEP = place ] && exit 0
python3 syn/a7/pick.py "$O" $SEEDS | tee "$O/seeds.txt"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
python3 syn/report.py "$O/report_$S.json" "$S" paths > "$O/worst.txt"
ecppack --compress --input "$O/s$S.config" --bit "$O/$N.bit"
ecpunpack --input "$O/$N.bit" --textcfg "$O/unpacked.config"
python3 syn/a7/pincheck.py "$N" "$O/s$S.config" "$O/pins.lpf" > /dev/null      # the router's own file, then the bitstream
python3 syn/a7/pincheck.py "$N" "$O/unpacked.config" "$O/pins.lpf" | tee "$O/pins.txt"
shasum -a 256 "$O/$N.bit"
if [ -n "$LIDE" ]; then
  python3 -I tools/ide/mkflash.py --bit "$O/$N.bit" --rom "$LIDE" -o "$O/${N}_flash.bin"
  python3 -I tools/ide/mkflash.py --check "$O/${N}_flash.bin"
  shasum -a 256 "$O/${N}_flash.bin"
fi
