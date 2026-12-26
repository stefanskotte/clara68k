#!/bin/bash
# Build one bitstream of the timing round of 20 December 2026 (docs/ADAPTER_ARCH.md section 9.19): today's b64_top at
# 12x with the debug channel, with or without the FPU, as syn/a10/build.sh built step 4's files, but with the placer's
# options of syn/synth.sh (PNR_OPT).  The debug channel says which file it is: id 33C4 or 33E4, b=10 or b=11.
#   syn/a16/build.sh NAME [seeds...]     NAME: a16_1_fpu_fall, a16_1_fpu_rise, a16_1_nofpu_fall, a16_1_nofpu_rise
#   PAR="chparam -set DTACK_LAT 4'd2 b64_top;" syn/a16/build.sh ...    a step-3 variant's constant, if step 3 asks for one
# Every seed is placed; the one with the shortest worst path is packed into build/a16/NAME/NAME.bit and
# its pins are checked in the bitstream itself (syn/a7/pincheck.py).
set -e -o pipefail
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift; SEEDS=${*:-1 2 3 4 5 6 7 8}
. syn/cpu.sh        # CPU=020 for the 68020; the 68030 with its MMU is the default since 26 December 2026
O=build/a16/$N; mkdir -p "$O"
SRC="rtl/cr68020.v $CPUSRC rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v"
case $N in
  a16_1_fpu_*)   DEF="$CPUDEF -DCR68020_FPU"; SRC="$SRC rtl/cr_fpu.v" ;;
  a16_1_nofpu_*) DEF="$CPUDEF" ;;
  *) echo "unknown bitstream $N"; exit 1 ;;
esac
case $N in *_rise) E=1 ;; *_fall) E=0 ;; *) echo "unknown bitstream $N"; exit 1 ;; esac
. syn/synth.sh
synth "$O/net" b64_top "chparam -set SD_RD_EDGE $E b64_top; $PAR" $DEF $SRC
mv "$O/net.log" "$O/yosys.log"
for s in $SEEDS; do rm -f "$O/report_$s.json"; done
for s in $SEEDS; do
  (yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf syn/adapter/base64_revc.lpf --freq 85.13 --seed "$s" \
    $PNR_OPT --report "$O/report_$s.json" --textcfg "$O/s$s.config" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
done
wait
python3 syn/a7/pick.py "$O" $SEEDS | tee "$O/seeds.txt"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
python3 syn/report.py "$O/report_$S.json" "$S" paths > "$O/worst.txt"
ecppack --compress --input "$O/s$S.config" --bit "$O/$N.bit"
ecpunpack --input "$O/$N.bit" --textcfg "$O/unpacked.config"
python3 syn/a7/pincheck.py "$N" "$O/s$S.config" > /dev/null      # the router's own file, then the bitstream
python3 syn/a7/pincheck.py "$N" "$O/unpacked.config" | tee "$O/pins.txt"
shasum -a 256 "$O/$N.bit"
