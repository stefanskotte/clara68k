#!/bin/bash
# Bench test 0g (rtl/a7/a7_0g_sdfast.v; session D2): the bitstream and its hand-over folder, from the repository
# root:
#   syn/a7/sdfast.sh [seeds...]        builds build/a7/a7_0g_sdfast (syn/a7/build.sh; seeds 1 to 4 if none given)
#                                      and writes build/handover/a7_0g_sdfast: the bitstream, README.txt, SHA256.txt
# The placement that is packed must meet 11.75 ns with 0.5 ns to spare, and the three card outputs and the
# card's data input must have their flip-flops in the pads (the same rule as in the design: b64_sdspi.v's pins
# are `syn_useioff` and its input an IDDRX1F, so the nanoseconds at the pins are those of the design).
# Nothing is sent and nothing enters the repository.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=a7_0g_sdfast; O=build/a7/$N; D=build/handover/$N
[ -n "$SKIP_BUILD" ] || syn/a7/build.sh $N "$@"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
python3 - "$O/report_$S.json" <<'EOF'
import json, sys
r = json.load(open(sys.argv[1]))
w = max(1000 / v['achieved'] for k, v in r['fmax'].items() if abs(1000 / v['constraint'] - 11.75) < 0.1)
print('the system clock: worst path %.2f ns of 11.75' % w)
if w > 11.25: sys.exit('less than 0.5 ns to spare')
EOF
for c in u_sdc.u_in u_sdc.sd_mosi_TRELLIS_FF_Q u_sdc.sd_cs_n_TRELLIS_FF_Q u_sdc.sd_clk_TRELLIS_FF_Q; do
  grep -q "IOLOGIC component u_t.$c connected to PIO" "$O/nextpnr_$S.log" || { echo "$c is not in its pad"; exit 1; }
done
echo "the card's three outputs and its input have their flip-flops in the pads"
mkdir -p "$D"
cp "$O/$N.bit" "$D/"
python3 syn/a7/sdfast_readme.py "$(wc -c < "$O/$N.bit" | tr -d ' ')" "$(date '+%-d %B %Y')" "$(git rev-parse --short HEAD)" > "$D/README.txt"
( cd "$D" && shasum -a 256 $N.bit README.txt > SHA256.txt )
echo "written: $D"; cat "$D/SHA256.txt"
