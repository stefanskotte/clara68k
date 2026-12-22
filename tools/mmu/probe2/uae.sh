#!/bin/sh
# Runs the probe's floppy in the owner's WinUAE port, as a black box, and takes the result files off the disk image.
# usage: uae.sh name kickstart-file [frames [key=value ...]]     (from tools/mmu/probe2; results in build/mmuprobe2/uae/name/)
# ARGS="off" in the environment runs "mmuprobe2 off" in place of the two runs (the files are then mmuprobe2-off.*).
# The emulator's MMU is not the reference: these runs only show that the probe reaches END whatever happens.
UAE=${UAE:-$HOME/Devel/winuae-alice/build-cosim/winuae}
B=$(cd ../../.. && pwd)/build/mmuprobe2
name=$1; rom=$2; frames=${3:-40000}
if [ $# -ge 3 ]; then shift 3; else shift $#; fi
d=$B/uae/$name
rm -rf "$d"; mkdir -p "$d"; cp "${ADF:-$B/mmuprobe2.adf}" "$d/test.adf"
cat > "$d/cfg.uae" <<END
use_gui=no
chipset=aga
chipset_compatible=A1200
ntsc=false
cpu_model=68030
cpu_24bit_addressing=false
fpu_model=68882
mmu_model=68030
cpu_compatible=true
cpu_cycle_exact=false
cycle_exact=false
chipmem_size=4
fastmem_size=0
z3mem_size=16
nr_floppies=1
floppy0type=0
floppy0=$d/test.adf
floppy_speed=100
sound_output=none
rndseed=1
kickstart_rom_file=$rom
END
for kv in "$@"; do k=${kv%%=*}; grep -v "^$k=" "$d/cfg.uae" > "$d/cfg.tmp"; echo "$kv" >> "$d/cfg.tmp"; mv "$d/cfg.tmp" "$d/cfg.uae"; done
( cd "$d" && ALICE_COSIM_FRAMES=$frames ALICE_COSIM_SHOT="$d/shot.png" nice "$UAE" -f "$d/cfg.uae" > emu.log 2>&1 )
f=${FILE:-mmuprobe2}
for r in run1 run2; do for e in txt bak; do xdftool "$d/test.adf" read $r/$f.$e "$d/$r.$e" 2>/dev/null; done; done
for r in run1 run2; do
  if [ -f "$d/$r.txt" ]; then printf '%s %s: %s lines, last: %s | %s | bak %s\n' "$name" $r "$(wc -l < "$d/$r.txt" | tr -d ' ')" "$(tail -1 "$d/$r.txt")" "$(grep SUMMARY "$d/$r.txt")" "$(cmp -s "$d/$r.txt" "$d/$r.bak" && echo same || echo DIFFERS-OR-MISSING)"
  else echo "$name $r: no file"; fi
done
