#!/bin/bash
# The window builds of 24 December 2026 (row A7, branch a7-kick; docs/LOG.md): step 3's full design with
# nothing changed but PHASE_OFS and DTACK_LAT, the SDRAM's rising capture edge.  Run from the root of a
# tree of commit 2247d61 (the source of the tester's step 3 files):
#   syn/a7/window.sh NAME OFS LAT [seeds...]      NAME: a7_3_o2l2_rise, a7_3_o1l3_rise, a7_3_o1l2_rise
# As syn/a7/build.sh does it, but two placements at a time (the machine is shared).
set -e -o pipefail
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; OFS=$2; LAT=$3; shift 3; SEEDS=${*:-1 2 3 4 5 6 7 8}
O=build/a7/$N; mkdir -p "$O"
FULL="rtl/cr68020.v rtl/adapter/b64_grid.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v"
PAR="chparam -set SD_RD_EDGE 1 b64_top; chparam -set PHASE_OFS 4'd$OFS b64_top; chparam -set DTACK_LAT 4'd$LAT b64_top;"
nice yowasp-yosys -q -l "$O/yosys.log" -p "read_verilog -Irtl $FULL; $PAR synth_ecp5 -abc9 -top b64_top -json $O/net.json"
set -- $SEEDS
while [ $# -gt 0 ]; do
  for s in $1 $2; do
    (nice yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "syn/adapter/base64_revc.lpf" --freq 85.13 --seed "$s" \
      --report "$O/report_$s.json" --textcfg "$O/s$s.config" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
  done
  wait
  shift; [ $# -gt 0 ] && shift
done
python3 syn/a7/pick.py "$O" $SEEDS | tee "$O/seeds.txt"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
ecppack --compress --input "$O/s$S.config" --bit "$O/$N.bit"
ecpunpack --input "$O/$N.bit" --textcfg "$O/unpacked.config"
python3 syn/a7/pincheck.py "$N" "$O/s$S.config" > /dev/null
python3 syn/a7/pincheck.py "$N" "$O/unpacked.config" | tee "$O/pins.txt"
shasum -a 256 "$O/$N.bit"
