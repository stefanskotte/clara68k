#!/bin/sh
# Runs AIBB 6.5 in the owner's WinUAE port, as a black box, with the `mouse` program playing the mouse.
# usage: uae.sh name kickstart-file frames 'steps for mouse' [key=value ...]   (from tools/aibb; steps: see mouse.c, steps.py)
# STARTUP='text' replaces the floppy's startup-sequence; AIBBARGS are AIBB's arguments; ADF=file runs that floppy as it is.
# Screenshots go to build/aibb/uae/name/shots/, files written to the floppy are read back into build/aibb/uae/name/.
# An emulator's speed is not a reference for anything: these runs show what AIBB offers and that its tests run.
UAE=${UAE:-$HOME/Devel/winuae-alice/build-cosim/winuae}
SRC=${AIBB:-$HOME/Devel/m68k-docs/aibb65/unpacked}
B=$(cd ../.. && pwd)/build/aibb
name=$1; rom=$2; frames=$3; steps=$4; shift 4
d=$B/uae/$name
rm -rf "$d"; mkdir -p "$d/shots"
if [ -n "$STARTUP" ]; then printf '%b' "$STARTUP" > "$d/startup-sequence"; else printf '%s\n' "$steps" > "$d/steps"; printf 'run >NIL: mouse @steps\nAIBB %s\n' "$AIBBARGS" > "$d/startup-sequence"; fi
xdftool "$d/test.adf" create + format AIBBTEST ffs + boot install + write "$SRC/AIBB" AIBB + write "$B/mouse" mouse \
  + makedir s + write "$d/startup-sequence" s/startup-sequence + makedir libs > /dev/null || exit 1
[ -f "$d/steps" ] && xdftool "$d/test.adf" write "$d/steps" steps
[ -n "$ADF" ] && cp "$ADF" "$d/test.adf"     # ADF=file: run that floppy as it is (the one made for the owner)
for f in $LIBS; do xdftool "$d/test.adf" write "$f" libs/$(basename "$f") || exit 1; done
cat > "$d/cfg.uae" <<END
use_gui=no
chipset=ecs
chipset_compatible=A500+
ntsc=false
cpu_model=68020
cpu_24bit_addressing=false
fpu_model=68882
cpu_compatible=false
cpu_cycle_exact=false
cycle_exact=false
chipmem_size=2
fastmem_size=8
nr_floppies=1
floppy0type=0
floppy0=$d/test.adf
floppy_speed=800
sound_output=interrupts
cpu_speed=max
rndseed=1
kickstart_rom_file=$rom
END
for kv in "$@"; do k=${kv%%=*}; grep -v "^$k=" "$d/cfg.uae" > "$d/cfg.tmp"; echo "$kv" >> "$d/cfg.tmp"; mv "$d/cfg.tmp" "$d/cfg.uae"; done
( cd "$d" && ALICE_COSIM_FRAMES=$frames ALICE_COSIM_SHOT="$d/last.png" ALICE_COSIM_SHOT_DIR="$d/shots" \
  ALICE_COSIM_SHOT_EVERY=${EVERY:-250} "$UAE" -f "$d/cfg.uae" > emu.log 2>&1 )
xdftool "$d/test.adf" list > "$d/disk-after.txt" 2>&1
ls "$d/shots" | wc -l
