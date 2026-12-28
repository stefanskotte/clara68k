#!/bin/sh
# The probe's hand-over folder build/handover/chipprobe (session R1).  From tools/chipprobe, after make adf:
#   sh handover.sh RUN12.out RUN22.out     the bench's two runs (tb/boot, agnus=1) that the tables are made from
R=$(cd ../.. && pwd); H=$R/build/handover/chipprobe
mkdir -p "$H" || exit 1
cp "$R/build/chipprobe/chipprobe.adf" "$R/build/chipprobe/chipprobe" "$H/" || exit 1
cp HANDOVER.txt "$H/README.txt"
for s in 12 22; do
  f=$1; [ $s = 22 ] && f=$2
  if [ -f "$f" ]; then python3 report.py "$f" | sed -n '1,19p' > "$H/bench_${s}x.txt"; else echo "(not run yet)" > "$H/bench_${s}x.txt"; fi
done
( cd "$H" && shasum -a 256 chipprobe.adf chipprobe bench_12x.txt bench_22x.txt README.txt > SHA256SUMS.txt && cat SHA256SUMS.txt )
