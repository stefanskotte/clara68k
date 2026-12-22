#!/bin/bash
# syn/a20/pnr1.sh NAME SEED: one placement of build/a20/NAME/net.json at 12x, as syn/a19/build.sh places it
# (no bitstream is written).  The report goes to build/a20/NAME/report_SEED.json.
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
. syn/synth.sh
O=build/a20/$1; s=$2
rm -f "$O/report_$s.json"
yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "$O/pins.lpf" --freq 85.13 --seed "$s" \
    $PNR_OPT --report "$O/report_$s.json" > "$O/nextpnr_$s.log" 2>&1 || echo "$1 seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")"
echo "$1 seed $s done"
