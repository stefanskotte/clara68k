#!/bin/sh
# Runs the probe against nine broken models of the 68882; it must notice each, and survive the two that trap.  usage: testbroken.sh python build-dir
for k in sign near constant cc clear pred frame0 trap nofpu
do
  if "$1" sim.py "$2/fpuprobe" "$2/libsim.dylib" "$2/sim_$k.txt" --break $k >/dev/null
  then echo "broken model $k: $(grep SUMMARY "$2/sim_$k.txt")"
  else echo "broken model $k was NOT noticed"; exit 1
  fi
done
