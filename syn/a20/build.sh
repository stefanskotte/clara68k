#!/bin/bash
# The 68030 build with its MMU block, measured (row A20, session S5 of docs/MMU_SPEC.md section 16): b64_top at
# 12x with the IDE board and CR68030, the block (rtl/mmu/cr_mmu.v behind rtl/mmu/cr030_mmu.v) between the core
# and the adapter, with or without the FPU.  A measurement of cells and of the worst path over the seeds; no
# bitstream is packed and nothing here is for a board.  (Session S3 measured the same design with the
# registers-only stub at the block's place, as a20_s3_fpu and a20_s3_nofpu; b64_top no longer has the stub.)
#   syn/a20/build.sh NAME [seeds...]     NAME: a20_<step>_fpu, a20_<step>_nofpu (a20_s5_fpu, a20_s7a_nofpu, ...); default seeds 1 to 8
#   JOBS=n   placements at a time (default 3: the machine is shared)
#   FAST=n   the block's parameter FAST for this build (session S9c: 1 is step A alone, the way back from step B;
#            without it the source's own setting, 3).  Use a NAME of its own: a20_<step>f1_fpu, ...
#   TOPPAR="PHASE_OFS 1 DTACK_LAT 3 ..."   parameters of b64_top for this build, as name and value pairs (session S9g:
#            the bus timing pairs that may become the default); without it the source's own
#   PNR_MORE="--detailed-timing-report"   more options for place and route (S9g: the report then holds every net's
#            arrival times, for syn/a20/fam.py)
#   CPU=020  the 68020 in the 68030's place, the same design otherwise (syn/cpu.sh: the 68030 is the default; the
#            script prints which processor it builds and writes it to build/a20/NAME/cpu.txt).  Use a NAME of its
#            own: a20_<step>020_fpu, ...  The 68030's file list and defines are those of every session since S5.
#   BUSDEF_OK=1   with TOPPAR's PHASE_OFS or DTACK_LAT: another pair than the default, on purpose (syn/busdef.sh)
# The pin table is the one of syn/a19/build.sh.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift; SEEDS=${*:-1 2 3 4 5 6 7 8}; JOBS=${JOBS:-3}
. syn/cpu.sh
O=build/a20/$N; mkdir -p "$O"
echo "$CPU" > "$O/cpu.txt"
SRC="rtl/cr68020.v $CPUSRC rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_flash.v rtl/adapter/b64_sdc.v rtl/adapter/b64_ide.v rtl/adapter/b64_top.v"
case $N in
  a20_*_fpu)    DEF="-DB64_IDE $CPUDEF -DCR68020_FPU"; SRC="$SRC rtl/cr_fpu.v" ;;
  a20_*_nofpu)  DEF="-DB64_IDE $CPUDEF" ;;
  *) echo "unknown build $N"; exit 1 ;;
esac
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
if [ -z "$NOSYNTH" ]; then
  TP=""; set -- $TOPPAR; while [ $# -ge 2 ]; do TP="$TP chparam -set $1 $2 b64_top;"; shift 2; done
  synth "$O/net" b64_top "chparam -set SD_RD_EDGE 0 b64_top;$TP${FAST:+ chparam -set FAST $FAST cr030_mmu;}" $DEF $SRC
  mv "$O/net.log" "$O/yosys.log"
fi
[ -n "$SYNTHONLY" ] && exit 0
for s in $SEEDS; do rm -f "$O/report_$s.json"; done
n=0
for s in $SEEDS; do
  (nice yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "$O/pins.lpf" --freq 85.13 --seed "$s" \
    $PNR_OPT $PNR_MORE --report "$O/report_$s.json" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
  n=$((n + 1)); if [ $((n % JOBS)) = 0 ]; then wait; fi
done
wait
python3 syn/a7/pick.py "$O" $SEEDS | tee "$O/seeds.txt" || true
