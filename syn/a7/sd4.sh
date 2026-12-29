#!/bin/bash
# Bench test 0h (rtl/a7/a7_0h_sd4.v; session D2): the bitstream and its hand-over folder, from the repository
# root:
#   syn/a7/sd4.sh [seeds...]           builds build/a7/a7_0h_sd4 (syn/a7/build.sh; seeds 1 and 2 if none given)
#                                      and writes build/handover/a7_0h_sd4: the bitstream, README.txt, SHA256.txt
#   SKIP_BUILD=1 syn/a7/sd4.sh         the folder from the build that is there
# The placement that is packed must meet 11.75 ns with 0.5 ns to spare; the command line and the four data lines
# must have their input registers in the pads (IDDRX1F), and the pin check of syn/a7/build.sh must have found the
# four data lines to be INPUTS in the bitstream itself (the test never writes: syn/a7/pincheck.py, a7_0h).
# Nothing is sent and nothing enters the repository.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=a7_0h_sd4; O=build/a7/$N; D=build/handover/$N
if [ -z "$SKIP_BUILD" ]; then if [ $# = 0 ]; then syn/a7/build.sh $N 1 2; else syn/a7/build.sh $N "$@"; fi; fi
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
W=$(python3 - "$O/report_$S.json" <<'EOF'
import json, sys
r = json.load(open(sys.argv[1]))
w = max(1000 / v['achieved'] for k, v in r['fmax'].items() if abs(1000 / v['constraint'] - 11.75) < 0.1)
if w > 11.25: sys.exit('the system clock: worst path %.2f ns: less than 0.5 ns to spare' % w)
print('%.2f' % w)
EOF
)
echo "the system clock: worst path $W ns of 11.75"
for c in u_ic 'gd\[0\].u_id' 'gd\[1\].u_id' 'gd\[2\].u_id' 'gd\[3\].u_id'; do
  grep -q "IOLOGIC component u_t.$c connected to PIO" "$O/nextpnr_$S.log" || { echo "$c is not in its pad"; exit 1; }
done
echo "the command line's and the four data lines' input registers are in the pads"
grep -q '^pins ok' "$O/pins.txt" || { echo "the pin check did not pass"; exit 1; }
C=$(grep "^seed $S:" "$O/seeds.txt" | sed 's/.*cells \([0-9]*\).*/\1/')
mkdir -p "$D"
cp "$O/$N.bit" "$D/"
python3 syn/a7/sd4_readme.py "$(wc -c < "$O/$N.bit" | tr -d ' ')" "$(date '+%-d %B %Y')" "$(git rev-parse --short HEAD)" "$S" "$W" "$C" > "$D/README.txt"
( cd "$D" && shasum -a 256 $N.bit README.txt > SHA256.txt )
echo "written: $D"; cat "$D/SHA256.txt"
