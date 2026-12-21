#!/bin/sh
# Runs lide.rom in the owner's WinUAE port on that emulator's own RIPPLE board and its own disk emulation, as a
# black box: a 16 MB disk image with a partition table and one bootable partition whose start-up script writes a
# file.  Shows that the driver mounts the partition and writes through it.  It is NOT a run on this project's
# model (tb/ide does that for the driver's disk routines).  Nothing of Commodore's is on the image; Kickstart
# and lide.rom are taken by path.
# usage: uae.sh [frames]      (from tools/ide; everything goes to build/ide/uae/)
UAE=${UAE:-$HOME/Devel/winuae-alice/build-cosim/winuae}
KICK=${KICK:-$HOME/Documents/FS-UAE/Kickstarts/amiga-os-310-a1200.rom}
ROM=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
d=$(cd ../.. && pwd)/build/ide/uae/run$$
mkdir -p "$d" && cd "$d" || exit 1
printf 'echo "written through lide.device" >DH0:proof.txt\necho "second line" >>DH0:proof.txt\n' > ss.txt
rdbtool rdb.hdf create size=16Mi + init + add size=100% name=DH0 bootable=true dostype=DOS1 > /dev/null || exit 1
# xdftool 0.4.0 cannot write into a partition of such an image: the file system is made as an image of its own
# (32,736 blocks) and put behind the 32 blocks of the partition table
xdftool part.hdf create size=16760832 + format Base64 ffs + makedir s + write ss.txt s/startup-sequence > /dev/null || exit 1
( head -c 16384 rdb.hdf; cat part.hdf ) > disk.hdf
cp disk.hdf before.hdf
cat > cfg.uae <<END
use_gui=no
chipset=aga
chipset_compatible=A1200
ntsc=false
cpu_model=68020
cpu_24bit_addressing=true
cpu_compatible=true
cpu_cycle_exact=false
cycle_exact=false
chipmem_size=4
fastmem_size=0
nr_floppies=1
floppy0type=0
floppy_speed=100
sound_output=none
rndseed=1
kickstart_rom_file=$KICK
ripple_rom_file=$ROM
hardfile2=rw,DH0:$d/disk.hdf,32,1,2,512,0,,ide0_ripple,0
END
ALICE_COSIM_FRAMES=${1:-1500} ALICE_COSIM_SHOT="$d/shot.png" "$UAE" -f "$d/cfg.uae" > emu.log 2>&1
grep -E "^Card 3|IDE[0-9]+ (HD|drive|unknown|set|init|recal)" emu.log
echo "blocks of the image that changed: $(cmp -l before.hdf disk.hdf | awk '{ b[int(($1-1)/512)] = 1 } END { n = 0; for (k in b) n++; print n }')"
tail -c 16760832 disk.hdf > after.hdf
if xdftool after.hdf type proof.txt; then echo "uae.sh: PASS, the file the start-up script wrote is on the image"; else echo "uae.sh: FAIL, no proof.txt"; exit 1; fi
