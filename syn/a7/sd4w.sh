#!/bin/bash
# Bench test 0i (rtl/a7/a7_0i_sd4w.v; session S4): the bitstream and its hand-over folder, from the repository
# root:
#   syn/a7/sd4w.sh [seeds...]          builds build/a7/a7_0i_sd4w (syn/a7/build.sh; seeds 1 to 4 if none given)
#                                      and writes build/handover/a7_0i_sd4w: the bitstream, README.txt, SHA256.txt
# The placement that is packed must meet 11.75 ns with 0.5 ns to spare, and the card's clock and the five inputs
# from the card must have their flip-flops in the pads (the same rule as in the design: b64_sdc.v's inputs are
# IDDRX1F cells and its clock a register at the pad; what it drives on the command line and the data lines comes
# from registers beside the pads, as in the design, because a pad's cell cannot hold both).
# Nothing is sent and nothing enters the repository.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=a7_0i_sd4w; O=build/a7/$N; D=build/handover/$N
[ -n "$SKIP_BUILD" ] || syn/a7/build.sh $N "$@"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
python3 - "$O/report_$S.json" <<'EOF'
import json, sys
r = json.load(open(sys.argv[1]))
w = max(1000 / v['achieved'] for k, v in r['fmax'].items() if abs(1000 / v['constraint'] - 11.75) < 0.1)
print('the system clock: worst path %.2f ns of 11.75' % w)
if w > 11.25: sys.exit('less than 0.5 ns to spare')
EOF
for c in 'u_sdc.u_inc' 'u_sdc.g_ind\[0\].u_in' 'u_sdc.g_ind\[1\].u_in' 'u_sdc.g_ind\[2\].u_in' 'u_sdc.g_ind\[3\].u_in' 'u_sdc.sd_clk_TRELLIS_FF_Q'; do
  grep -q "IOLOGIC component u_t.$c connected to PIO" "$O/nextpnr_$S.log" || { echo "$c is not in its pad"; exit 1; }
done
echo "the card's clock and its five inputs have their flip-flops in the pads"
mkdir -p "$D"
cp "$O/$N.bit" "$D/"
python3 syn/a7/sd4w_readme.py "$(wc -c < "$O/$N.bit" | tr -d ' ')" "$(date '+%-d %B %Y')" "$(git rev-parse --short HEAD)" > "$D/README.txt"
( cd "$D" && shasum -a 256 $N.bit README.txt > SHA256.txt )
echo "written: $D"; cat "$D/SHA256.txt"
