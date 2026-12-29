#!/bin/sh
# The floppy for the owner in the owner's WinUAE port, as a black box (session M1): does it boot, and does `maprom`
# start and read a file under a real Kickstart, on a plain 68000?  The emulator has no Clara68k board, so the
# program must say so; CHECK needs no board.  From tools/maprom:
#   sh uae.sh name kickstart-file [frames] [cpu]      (after make adf; cpu: 68000 (default), 68020, 68030)
# A copy of the floppy gets a file kick.rom made by mkrom.py (nothing of Commodore's) and a start-up script that
# runs `maprom`, `maprom CHECK df0:kick.rom` and `maprom LOAD df0:kick.rom`.  Screenshots: build/maprom/uae/name/.
UAE=${UAE:-$HOME/Devel/winuae-alice/build-cosim/winuae}
R=$(cd ../.. && pwd)
name=$1; rom=$2; frames=${3:-1500}; cpu=${4:-68000}
d=$R/build/maprom/uae/$name
[ -x "$UAE" ] || { echo "uae.sh: SKIPPED, no emulator at $UAE"; exit 0; }
mkdir -p "$d/shots" || exit 1
cp "$R/build/handover/maprom/maprom.adf" "$d/test.adf" || exit 1
python3 mkrom.py "$d/kick.rom" 524288 ver=45.6 || exit 1
printf 'failat 21\nmaprom\nmaprom CHECK df0:kick.rom\nmaprom LOAD df0:kick.rom\n' > "$d/ss"
xdftool "$d/test.adf" delete s/startup-sequence + write "$d/ss" s/startup-sequence + write "$d/kick.rom" kick.rom > /dev/null || exit 1
cat > "$d/cfg.uae" <<END
use_gui=no
chipset=ocs
chipset_compatible=A500
ntsc=false
cpu_model=$cpu
cpu_compatible=false
cpu_cycle_exact=false
cycle_exact=false
chipmem_size=2
bogomem_size=0
fastmem_size=0
nr_floppies=1
floppy0type=0
floppy0=$d/test.adf
floppy_speed=800
sound_output=interrupts
cpu_speed=max
rndseed=1
kickstart_rom_file=$rom
END
( cd "$d" && ALICE_COSIM_FRAMES=$frames ALICE_COSIM_SHOT="$d/last.png" ALICE_COSIM_SHOT_DIR="$d/shots" \
  ALICE_COSIM_SHOT_EVERY=${EVERY:-500} "$UAE" -f "$d/cfg.uae" > emu.log 2>&1 )
ls "$d"
