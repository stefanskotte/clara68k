#!/bin/bash
# The 68030 build without the MMU block, measured (row A20, session S3 of docs/MMU_SPEC.md section 16): today's
# b64_top at 12x with the IDE board and CR68030, the registers-only stub (rtl/cr_mmu_stub.v) at the MMU's place,
# with or without the FPU.  A measurement of cells and of the worst path over the seeds; no bitstream is packed
# and nothing here is for a board.
#   syn/a20/build.sh NAME [seeds...]     NAME: a20_s3_fpu, a20_s3_nofpu; default seeds 1 to 8
#   JOBS=n   placements at a time (default 3: the machine is shared)
# The pin table is the one of syn/a19/build.sh.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift; SEEDS=${*:-1 2 3 4 5 6 7 8}; JOBS=${JOBS:-3}
O=build/a20/$N; mkdir -p "$O"
SRC="rtl/cr68020.v rtl/cr_mmu_stub.v rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_flash.v rtl/adapter/b64_sdspi.v rtl/adapter/b64_ide.v rtl/adapter/b64_top.v"
case $N in
  a20_s3_fpu)   DEF="-DB64_IDE -DCR68030 -DCR68020_FPU"; SRC="$SRC rtl/cr_fpu.v" ;;
  a20_s3_nofpu) DEF="-DB64_IDE -DCR68030" ;;
  *) echo "unknown build $N"; exit 1 ;;
esac
sed -e 's/"sd_d\[3\]"/"sd_cs_n"/' syn/adapter/base64_revc.lpf > "$O/pins.lpf"
cat >> "$O/pins.lpf" <<'PINS'
LOCATE COMP "flash_cs_n" SITE "N8" ;
IOBUF PORT "flash_cs_n" IO_TYPE=LVCMOS33 PULLMODE=UP ;
LOCATE COMP "flash_mosi" SITE "T8" ;
IOBUF PORT "flash_mosi" IO_TYPE=LVCMOS33 ;
LOCATE COMP "flash_miso" SITE "T7" ;
IOBUF PORT "flash_miso" IO_TYPE=LVCMOS33 PULLMODE=UP ;
PINS
. syn/synth.sh
if [ -z "$NOSYNTH" ]; then
  synth "$O/net" b64_top "chparam -set SD_RD_EDGE 0 b64_top;" $DEF $SRC
  mv "$O/net.log" "$O/yosys.log"
fi
[ -n "$SYNTHONLY" ] && exit 0
for s in $SEEDS; do rm -f "$O/report_$s.json"; done
n=0
for s in $SEEDS; do
  (nice yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "$O/pins.lpf" --freq 85.13 --seed "$s" \
    $PNR_OPT --report "$O/report_$s.json" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
  n=$((n + 1)); if [ $((n % JOBS)) = 0 ]; then wait; fi
done
wait
python3 syn/a7/pick.py "$O" $SEEDS | tee "$O/seeds.txt" || true
