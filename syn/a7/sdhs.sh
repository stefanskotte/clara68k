#!/bin/bash
# Build the bitstream of bench test 0f (docs/SDHS_TEST.md), from the repository root:
#   syn/a7/sdhs.sh [seeds...]          (seeds 1 to 8 if none are given; JOBS=n placements at a time, 1 if not set)
# Every seed is placed and must meet 11.75 ns.  The seed that is packed into build/a7/a7_0f_sdhs/a7_0f_sdhs.bit
# has 0.5 ns or more to spare, and its sampling flip-flops lie as syn/a7/sdhs_check.py asks (since revision 3
# they are fixed in place: syn/a7/a7_0f_sdhs.bels); that script
# prints the wires' delays from the two pins to the twelve flip-flops for every seed.  The pins are checked
# in the bitstream itself (syn/a7/pincheck.py).
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=a7_0f_sdhs; SEEDS=${*:-1 2 3 4 5 6 7 8}; O=build/a7/$N; mkdir -p "$O"
SRC="rtl/cr68020.v rtl/a7/a7_uart_tx.v rtl/a7/a7_sdhs_spi.v rtl/a7/a7_sdhs_sys.v rtl/a7/a7_clk85p.v rtl/a7/$N.v"
echo "== a7/sdhs.sh $N: the processor in this file is the 68020, as in the other files of row A7's bench tests"
[ -n "$SKIP_SYNTH" ] || nice -n 19 yowasp-yosys -q -l "$O/yosys.log" -p "read_verilog -Irtl $SRC; synth_ecp5 -abc9 -top $N -json $O/net.json"
python3 syn/a7/sdhs_bels.py "$O/net.json" "syn/a7/$N.bels" "$O/net_b.json"     # the twelve sampling flip-flops' places
one() {
  nice -n 19 yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net_b.json" --lpf "syn/a7/$N.lpf" --freq 85.13 --seed "$1" \
    --report "$O/report_$1.json" --detailed-timing-report --textcfg "$O/s$1.config" > "$O/nextpnr_$1.log" 2>&1 || echo "seed $1 failed: $(grep -m1 ERROR "$O/nextpnr_$1.log")"
}
export -f one; export O N
echo $SEEDS | tr ' ' '\n' | xargs -P "${JOBS:-1}" -I{} bash -c 'one {}'
python3 syn/a7/sdhs_check.py "$O" $SEEDS | tee "$O/seeds.txt"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
ecppack --compress --input "$O/s$S.config" --bit "$O/$N.bit"
ecpunpack --input "$O/$N.bit" --textcfg "$O/unpacked.config"
python3 syn/a7/pincheck.py "$N" "$O/s$S.config" > /dev/null      # the router's own file, then the bitstream
python3 syn/a7/pincheck.py "$N" "$O/unpacked.config" | tee "$O/pins.txt"
shasum -a 256 "$O/$N.bit"
