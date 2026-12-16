#!/bin/sh
# Runs the probe against five broken models of the 68882; it must notice each.  usage: testbroken.sh python build-dir
for k in sign near constant cc clear
do
  if "$1" sim.py "$2/fpuprobe" "$2/libsim.dylib" "$2/sim_$k.txt" --break $k >/dev/null
  then echo "broken model $k: $(grep SUMMARY "$2/sim_$k.txt")"
  else echo "broken model $k was NOT noticed"; exit 1
  fi
done
