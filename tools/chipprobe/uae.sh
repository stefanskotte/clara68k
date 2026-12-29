#!/bin/sh
# The probe's floppy in the owner's WinUAE port, as a black box (session R1): does it boot, does `chipprobe` run,
# give the display back and write its file?  With a cycle-exact 68000 the figures are also what an A500 without
# an accelerator gives, by that emulator.  From tools/chipprobe, after make adf:
#   sh uae.sh name kickstart-file [frames] [cpu] [fastmem]
# The result: build/chipprobe/uae/name/chipprobe.txt (read back from the copy of the floppy) and last.png.
UAE=${UAE:-$HOME/Devel/winuae-alice/build-cosim/winuae}
R=$(cd ../.. && pwd)
name=$1; rom=$2; frames=${3:-1500}; cpu=${4:-68000}; fast=${5:-0}
d=$R/build/chipprobe/uae/$name
[ -x "$UAE" ] || { echo "uae.sh: SKIPPED, no emulator at $UAE"; exit 0; }
mkdir -p "$d/shots" || exit 1
cp "$R/build/chipprobe/chipprobe.adf" "$d/test.adf" || exit 1
cat > "$d/cfg.uae" <<END
use_gui=no
chipset=ocs
chipset_compatible=A500
ntsc=false
cpu_model=$cpu
cpu_compatible=true
cpu_cycle_exact=true
cycle_exact=true
chipmem_size=1
bogomem_size=0
fastmem_size=$fast
nr_floppies=1
floppy0type=0
floppy0=$d/test.adf
floppy_speed=100
sound_output=interrupts
rndseed=1
kickstart_rom_file=$rom
END
( cd "$d" && ALICE_COSIM_FRAMES=$frames ALICE_COSIM_SHOT="$d/last.png" ALICE_COSIM_SHOT_DIR="$d/shots" \
  ALICE_COSIM_SHOT_EVERY=${EVERY:-500} "$UAE" -f "$d/cfg.uae" > emu.log 2>&1 )
xdftool "$d/test.adf" read chipprobe.txt "$d/chipprobe.txt" 2>/dev/null && cat "$d/chipprobe.txt" || echo "uae.sh: no chipprobe.txt on the floppy"
