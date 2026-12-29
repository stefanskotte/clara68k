#!/bin/bash
# syn/all/deliver.sh: the hand-over folder of the one design with everything (session B1, 28 December 2026):
# the 68030 with its MMU, the FPU and the IDE board, revision 11 of the debug line (b=B3), at four fixed speeds.
# From the repository root:
#   syn/all/deliver.sh DEST SPEED...     DEST: a folder under build/handover (carol68k_4); SPEED: 12, 16, 20, 22
# The files are built before, by the scripts that build them at each speed:
#   12x   syn/carol/build.sh carol68k_030_fpu_rise        (inside the design rule: 11.75 ns met, 0.5 ns to spare)
#   16x   syn/fast/build.sh  carol68k_030_fpu_16x_rise    (the test speeds: OUTSIDE the design rule by the owner's
#   20x   syn/fast/build.sh  carol68k_030_fpu_20x_rise     decision of 27 December 2026; the placement with the
#   22x   syn/fast/build.sh  carol68k_030_fpu_22x_rise     lowest ratio of worst path to period is the file)
# Every file is CHECKED AGAIN before a byte is copied, by the `prove` of its own hand-over script
# (syn/carol/deliver.sh, syn/fast/deliver.sh): the name against the synthesis' log, the placement, the pins in the
# bitstream, the bitstream packed again from the router's file, the flash image (this bitstream at 0, lide.rom of
# Release-40.12 at $100000).  The folder is one complete package (CLAUDE.md): for each speed a folder NNx with
# the bitstream, the flash image (NAME_flash.bit; the same bytes as NAME_flash.bin), id.txt, result.txt and
# seeds.txt (every placement), for the test speeds paths.txt; and once: lide.rom's notice, its licence's text and
# its unopened source archive, the floppy images of the FPU check and of the disk speed program, README.txt
# (syn/all/readme.py) and SHA256SUMS.txt.  The script can be called again with more speeds: it adds their
# folders and writes README.txt and SHA256SUMS.txt anew.  It removes nothing and sends nothing; the coordinator
# copies the folder to where it is handed over from.
#   LIDE=, SRC=, GPL2=, DISKS=   as syn/carol/deliver.sh.  THE SOURCE ARCHIVE IS COPIED AS A FILE AND ITS SHA-256
#   IS CHECKED; it is never extracted, listed or read.  Nothing of it or of any bitstream enters the repository.
#   DSPEED=   where the disk speed program and its floppy image are (default build/dspeed: make -C tools/ide/dspeed adf)
#   README=   the script that writes README.txt (default syn/all/readme.py, set 4's; syn/all/readme5.py is set 5's:
#             the 12x file with the disk's second form, session D2)
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
D=$1; shift || { echo "usage: syn/all/deliver.sh DEST SPEED..."; exit 1; }
SPEEDS=$*
[ -n "$SPEEDS" ] || { echo "usage: syn/all/deliver.sh DEST SPEED..."; exit 1; }
case $D in build/handover/*) ;; *) echo "$D is not under build/handover"; exit 1 ;; esac
LIDE=${LIDE:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
SRC=${SRC:-$HOME/Devel/m68k-docs/ide/lide-src-40.12/lide.device-Release-40.12.tar.gz}
GPL2=${GPL2:-$HOME/Devel/cleanroom-68020-bitstreams/a7/a7_0c_flash/COPYING}
DISKS=${DISKS:-$HOME/Devel/cleanroom-68020-bitstreams}
DSPEED=${DSPEED:-build/dspeed}
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
[ "$(sha "$SRC")" = 5c66a7195d5061afa4657a9ebc234aebe258c38a5d84f2225b66b731451f8baf ] || { echo "$SRC is not the source archive of Release-40.12"; exit 1; }
[ "$(sha "$LIDE")" = e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37 ] || { echo "$LIDE is not lide.rom of Release-40.12"; exit 1; }
head -3 "$GPL2" | grep -q "Version 2, June 1991" || { echo "$GPL2 is not the GPL, version 2"; exit 1; }
[ "$(sha "$DISKS/a10_1_main/fpucheck/fpucheck.adf")" = 4fc8675c9ef98c5a7e0723ce50d51d2b33ce49e38784237e9461db96737b04ee ] || { echo "fpucheck.adf is not the file this script knows"; exit 1; }
[ "$(sha "$DISKS/a10_1_main/fpucheck/fpucheck")" = 5fa873d54fe7c8f61972633ccd43b1ced346369a71cca4ea7f34dab5d9e90d14 ] || { echo "fpucheck is not the file this script knows"; exit 1; }
[ -f "$DSPEED/dspeed" ] && [ -f "$DSPEED/dspeed.adf" ] || { echo "no $DSPEED/dspeed and dspeed.adf (make -C tools/ide/dspeed adf)"; exit 1; }
name() { case $1 in 12) echo carol68k_030_fpu_rise ;; 16|20|22) echo carol68k_030_fpu_${1}x_rise ;; *) echo "$1 is not a speed of this design" >&2; return 1 ;; esac; }
root() { case $1 in 12) echo "${CAROL_OUT:-build/carol}" ;; *) echo "${FAST_OUT:-build/fast}" ;; esac; }
# everything is proved first, then copied
for S in $SPEEDS; do
  N=$(name "$S")
  if [ "$S" = 12 ]; then syn/carol/deliver.sh prove "$N"; else syn/fast/deliver.sh prove "$N"; fi || { echo "NOTHING WAS WRITTEN"; exit 1; }
  grep -q " b=${IDB:-B3} " "$(root "$S")/$N/id.txt" || { echo "$N is not the revision asked for (b=${IDB:-B3}; IDB=C3 is revision 12, the card with four lines)"; exit 1; }
done
mkdir -p "$D/fpucheck" "$D/dspeed"
for S in $SPEEDS; do
  N=$(name "$S"); O=$(root "$S")/$N; P=$D/${S}x; mkdir -p "$P"
  cp "$O/$N.bit" "$P/"
  cp "$O/${N}_flash.bin" "$P/${N}_flash.bit"; cp "$O/${N}_flash.bin" "$P/${N}_flash.bin"
  cp "$O/id.txt" "$O/result.txt" "$O/seeds.txt" "$P/"
  [ "$S" = 12 ] || cp "$O/paths.txt" "$P/"
done
cp "$DISKS/a10_1_main/fpucheck/fpucheck.adf" "$DISKS/a10_1_main/fpucheck/fpucheck" "$D/fpucheck/"
cp "$DSPEED/dspeed" "$DSPEED/dspeed.adf" "$D/dspeed/"
cp "$GPL2" "$D/COPYING"; cp "$SRC" "$D/lide.device-Release-40.12.tar.gz"
F=$(ls "$D"/*x/*_flash.bin | head -1)
python3 -I -c 'import sys; b = open(sys.argv[1], "rb").read()[0x108000:]; open(sys.argv[2], "wb").write(b[:b.index(b"\xff")])' "$F" "$D/LIDE_NOTICE.txt"
HAVE=$(for S in 12 16 20 22; do if [ -f "$D/${S}x/result.txt" ]; then printf '%s ' "$S"; fi; done)
python3 "${README:-syn/all/readme.py}" "$D" "$(git rev-parse --short HEAD)" "$(date '+%-d %B %Y')" $HAVE > "$D/README.txt"
( cd "$D" && find . -type f ! -name SHA256SUMS.txt ! -name 'READY_*.txt' | sed 's|^\./||' | LC_ALL=C sort | while read -r f; do printf '%s  %s\n' "$(shasum -a 256 < "$f" | cut -d' ' -f1)" "$f"; done > SHA256SUMS.txt )
echo "written: $D, speeds $HAVE($(wc -l < "$D/SHA256SUMS.txt" | tr -d ' ') files, $(du -sh "$D" | cut -f1))"
