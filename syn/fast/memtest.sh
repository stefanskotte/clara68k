#!/bin/bash
# syn/fast/memtest.sh: the SDRAM memory test of a test speed as a bitstream (session F1; rtl/fast/fast_sdram.v,
# docs/ADAPTER_SPEC.md 12.5).  The owner loads it before a file with the processor of that speed: it shows
# whether the PLL locks, whether the SDRAM takes the controller's waits, and which read edge fits the board.
# From the repository root:
#   syn/fast/memtest.sh NAME [seeds...]      default seeds 1 to 4
#   NAME   fast_sdram_16x_rise, fast_sdram_16x_late, fast_sdram_20x_rise, fast_sdram_20x_late,
#          fast_sdram_22x_rise, fast_sdram_22x_late  (and _fall: the falling edge, as at 12x)
# The processor in it is the 68020, as in the files of row A7's steps.  The system clock's worst path is
# reported as a ratio to the period and is no reason to refuse the file (the owner's rule for the test speeds);
# the 12x clock's own logic must meet 11.75 ns.  The placement with the lowest ratio is packed, its pins are
# checked in the bitstream itself, and syn/fast/idcheck.py checks the name against what was built.
#   JOBS=n   placements at a time (default 3)
# Output: build/fast/NAME/NAME.bit and result.txt.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift || { echo "usage: syn/fast/memtest.sh NAME [seeds...]"; exit 1; }
SEEDS=${*:-1 2 3 4}; JOBS=${JOBS:-3}
[[ $N =~ ^fast_sdram_(16|20|22)x_(rise|fall|late)$ ]] || { echo "unknown bitstream $N"; exit 1; }
MUL=${BASH_REMATCH[1]}; EDGE=${BASH_REMATCH[2]}
case $EDGE in fall) E=0 ;; rise) E=1 ;; late) E=2 ;; esac
sh syn/busdef.sh > /dev/null || { sh syn/busdef.sh; exit 1; }
O=build/fast/$N; mkdir -p "$O"
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
FREQ=$(python3 -c "print('%.2f' % (1000 * $MUL / 140.97))")
SRC="rtl/cr68020.v rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_sdram.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/a7/a7_memtest.v rtl/fast/fast_sdram.v"
# the pins: step 2's table (syn/a7/a7_2_sdram.lpf) and the 7M pin from the board's table
{ cat syn/a7/a7_2_sdram.lpf; grep '"clk_7m"' syn/adapter/base64_revc.lpf; } > "$O/pins.lpf"
# what an earlier call left in this name's own directory under build/ goes first
( cd "${O:?}" && for f in result.txt "$N.bit" pins.txt seeds.txt paths.txt id.txt; do [ -f "$f" ] && rm -f -- "./$f"; done
  for s in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do for f in "report_$s.json" "s$s.config"; do [ -f "$f" ] && rm -f -- "./$f"; done; done; true )
git rev-parse HEAD > "$O/commit.txt"; git status --porcelain -- rtl syn fw >> "$O/commit.txt"
. syn/synth.sh
synth "$O/net" fast_sdram "chparam -set MUL $MUL fast_sdram; chparam -set SD_RD_EDGE $E fast_sdram;" -DB64_FAST $SRC
mv "$O/net.log" "$O/yosys.log"
python3 syn/fast/idcheck.py "$N" "$O/yosys.log" | tee "$O/id.txt"
python3 syn/fast/idcheck.py selftest "$O/yosys.log" "$N" > "$O/idself.txt" || { cat "$O/idself.txt"; exit 1; }
grep -q "^id ok: $N " "$O/id.txt"
for s in $SEEDS; do
  while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 5; done
  (nice -n 19 timeout 3600 yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "$O/pins.lpf" --freq "$FREQ" --seed "$s" \
    $PNR_OPT --timing-allow-fail --detailed-timing-report --report "$O/report_$s.json" --textcfg "$O/s$s.config" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
done
wait
python3 syn/fast/pick.py "$O" "$MUL" $SEEDS | tee "$O/seeds.txt"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed \([0-9]*\).*/\1/')
python3 syn/fast/paths.py "$O/report_$S.json" "$MUL" memtest > "$O/paths.txt" || { cat "$O/paths.txt"; exit 1; }
python3 syn/fast/paths.py selftest "$O/report_$S.json" "$MUL" memtest > /dev/null
ecppack --compress --input "$O/s$S.config" --bit "$O/$N.bit"
ecpunpack --input "$O/$N.bit" --textcfg "$O/unpacked.config"
python3 syn/a7/pincheck.py "$N" "$O/s$S.config" "$O/pins.lpf" > /dev/null
python3 syn/a7/pincheck.py "$N" "$O/unpacked.config" "$O/pins.lpf" | tee "$O/pins.txt"
grep -q '^pins ok' "$O/pins.txt"
{ echo "name $N"; head -1 "$O/id.txt"; echo "commit $(head -1 "$O/commit.txt")"
  grep "^used:" "$O/seeds.txt"; grep "^seed $S:" "$O/seeds.txt"; echo "bit $(sha "$O/$N.bit")"; } > "$O/result.txt"
cat "$O/result.txt"
