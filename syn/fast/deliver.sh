#!/bin/bash
# syn/fast/deliver.sh: the hand-over folder of the files of the test speeds 16x, 20x and 22x (session F1).
# From the repository root:
#   syn/fast/deliver.sh [DEST]     default build/handover/fast, inside the worktree: the coordinator copies it
#                                  to where it is handed over from; this script sends nothing
#   NAMES="..."   the files, memory tests (fast_sdram_*) and processor files (carol68k_*): default, every one
#                 that is built to its end under build/fast
# Every file is CHECKED AGAIN before a byte is copied: its name against the synthesis' log (syn/fast/idcheck.py),
# the pins and crossings of the placement that was packed (syn/fast/paths.py), the pins in the bitstream
# (pins.txt), the bitstream packed again from the router's file, the flash image (this bitstream at 0, lide.rom
# of Release-40.12 at $100000).  The folder is one complete package (CLAUDE.md): bitstreams, flash images,
# lide.rom's notice, its licence's text and its unopened source archive, the floppy image of the FPU check,
# README.txt with the commands for Windows and Mac, SHA256SUMS.txt.
#   LIDE=, SRC=, GPL2=, DISKS=   as syn/carol/deliver.sh.  The source archive IS COPIED AS A FILE AND ITS SHA-256
#   IS CHECKED; it is never extracted, listed or read.  Nothing of it or of any bitstream enters the repository.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
D=${1:-build/handover/fast}
ROOT=${FAST_OUT:-build/fast}
LIDE=${LIDE:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
SRC=${SRC:-$HOME/Devel/m68k-docs/ide/lide-src-40.12/lide.device-Release-40.12.tar.gz}
GPL2=${GPL2:-$HOME/Devel/cleanroom-68020-bitstreams/a7/a7_0c_flash/COPYING}
DISKS=${DISKS:-$HOME/Devel/cleanroom-68020-bitstreams}
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
[ "$(sha "$SRC")" = 5c66a7195d5061afa4657a9ebc234aebe258c38a5d84f2225b66b731451f8baf ] || { echo "$SRC is not the source archive of Release-40.12"; exit 1; }
[ "$(sha "$LIDE")" = e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37 ] || { echo "$LIDE is not lide.rom of Release-40.12"; exit 1; }
head -3 "$GPL2" | grep -q "Version 2, June 1991" || { echo "$GPL2 is not the GPL, version 2"; exit 1; }
[ "$(sha "$DISKS/a10_1_main/fpucheck/fpucheck.adf")" = 4fc8675c9ef98c5a7e0723ce50d51d2b33ce49e38784237e9461db96737b04ee ] || { echo "fpucheck.adf is not the file this script knows"; exit 1; }
[ "$(sha "$DISKS/a10_1_main/fpucheck/fpucheck")" = 5fa873d54fe7c8f61972633ccd43b1ced346369a71cca4ea7f34dab5d9e90d14 ] || { echo "fpucheck is not the file this script knows"; exit 1; }
if [ -z "$NAMES" ]; then
  for S in 16 20 22; do for f in "$ROOT"/fast_sdram_${S}x_*/result.txt "$ROOT"/carol68k_*_${S}x_*/result.txt; do [ -f "$f" ] && NAMES="$NAMES $(basename "$(dirname "$f")")"; done; done
fi
[ -n "$NAMES" ] || { echo "nothing is built under $ROOT"; exit 1; }

prove() {
  local N=$1 O=$ROOT/$1 S MUL MT=
  [[ $N =~ ^(fast_sdram|carol68k_(030|020)_fpu)_(16|20|22)x_(rise|fall|late)(_(e|l))?$ ]] || { echo "$N is not a file this script hands over"; return 1; }
  MUL=${BASH_REMATCH[3]}; [ "${BASH_REMATCH[1]}" = fast_sdram ] && MT=memtest
  [ -f "$O/result.txt" ] && [ -f "$O/$N.bit" ] || { echo "$N is not built to its end"; return 1; }
  python3 syn/fast/idcheck.py "$N" "$O/yosys.log" > "$O/id.again" || { cat "$O/id.again"; return 1; }
  [ "$(cat "$O/id.again")" = "$(head -1 "$O/id.txt")" ] || { echo "$N: id.txt does not belong to this name and log"; return 1; }
  grep -q '^pins ok' "$O/pins.txt" || { echo "$N: the pins were not checked"; return 1; }
  S=$(sed -n 's/^used: seed \([0-9]*\),.*/\1/p' "$O/result.txt")
  python3 syn/fast/paths.py "$O/report_$S.json" "$MUL" $MT > "$O/paths.again" || { echo "$N: the pins or crossings of seed $S's placement fail"; cat "$O/paths.again"; return 1; }
  ecppack --compress --input "$O/s$S.config" --bit "$O/again.bit" 2> /dev/null
  [ "$(sha "$O/again.bit")" = "$(sha "$O/$N.bit")" ] && [ "$(sha "$O/$N.bit")" = "$(sed -n 's/^bit //p' "$O/result.txt")" ] || { echo "$N.bit is not the bitstream of seed $S's placement"; return 1; }
  ( cd "$O" && for f in again.bit id.again paths.again; do [ -f "$f" ] && rm -f -- "./$f"; done; true )
  if [ -z "$MT" ]; then
    [ "$(sed -n 's/^netlist //p' "$O/id.txt")" = "$(sha "$O/net.json")" ] || { echo "$N: id.txt does not belong to this netlist"; return 1; }
    [ "$(sha "$O/${N}_flash.bin")" = "$(sed -n 's/^flash //p' "$O/result.txt")" ] && [ "$(head -c $(($(wc -c < "$O/$N.bit"))) "$O/${N}_flash.bin" | shasum -a 256 | cut -d' ' -f1)" = "$(sha "$O/$N.bit")" ] || { echo "${N}_flash.bin does not begin with $N.bit"; return 1; }
    python3 -I tools/ide/mkflash.py --check "$O/${N}_flash.bin" | grep -q "lide.rom at \$100000, Release-40.12" || { echo "${N}_flash.bin has no lide.rom of Release-40.12 at \$100000"; return 1; }
  fi
}
# (B1) deliver.sh prove NAME...: only the checks, for syn/all/deliver.sh
if [ "$1" = prove ]; then shift; for N in "$@"; do prove "$N" && echo "proved: $(head -1 "$ROOT/$N/id.txt" | sed 's/^id ok: //')" || exit 1; done; exit 0; fi
for N in $NAMES; do prove "$N" || { echo "NOTHING WAS WRITTEN"; exit 1; }; done

[ -d "$D" ] && { case $D in build/handover/*) rm -rf -- "$D" ;; *) echo "$D exists and is not under build/handover: remove it yourself"; exit 1 ;; esac; }
mkdir -p "$D/fpucheck"
TABLE=$D/files.tmp; : > "$TABLE"
flash=0
for N in $NAMES; do
  O=$ROOT/$N; mkdir -p "$D/$N"
  cp "$O/$N.bit" "$D/$N/"
  cp "$O/result.txt" "$D/$N/result.txt"; cp "$O/seeds.txt" "$D/$N/seeds.txt"; cp "$O/paths.txt" "$D/$N/paths.txt"
  if [ -f "$O/${N}_flash.bin" ]; then cp "$O/${N}_flash.bin" "$D/$N/${N}_flash.bit"; cp "$O/${N}_flash.bin" "$D/$N/${N}_flash.bin"; flash=1; fi
  printf '  %-28s %s\n      %s\n' "$N" "$(head -1 "$O/id.txt" | sed "s/^id ok: $N //")" "$(grep '^used:' "$O/result.txt" | sed 's/^used: //')" >> "$TABLE"
done
cp "$DISKS/a10_1_main/fpucheck/fpucheck.adf" "$DISKS/a10_1_main/fpucheck/fpucheck" "$D/fpucheck/"
# the way back: the 12x file that ran on the owner's board on 26 December 2026, as it is (by its SHA-256)
mkdir -p "$D/back_to_12x"
B12=$DISKS/carol68k_2
[ "$(sha "$B12/carol68k_030_fpu_rise.bit")" = f6e3b5ea269185b8d40aae7923c889458a9da53eaa0f382ad2829d3fecbf25ae ] && [ "$(sha "$B12/carol68k_030_fpu_rise_flash.bit")" = 57c2fd1752f8cfa4f685a18209a132db51ca48f200384e47050fab987fd9a5ab ] || { echo "$B12 does not hold the 12x file this script knows"; exit 1; }
cp "$B12/carol68k_030_fpu_rise.bit" "$B12/carol68k_030_fpu_rise_flash.bit" "$D/back_to_12x/"
flash=1
if [ $flash = 1 ]; then
  cp "$GPL2" "$D/COPYING"; cp "$SRC" "$D/lide.device-Release-40.12.tar.gz"
  F=$(ls "$D"/carol68k_*/*_flash.bin | head -1)
  python3 -I -c 'import sys; b = open(sys.argv[1], "rb").read()[0x108000:]; open(sys.argv[2], "wb").write(b[:b.index(b"\xff")])' "$F" "$D/LIDE_NOTICE.txt"
fi
python3 syn/fast/readme.py "$D" "$TABLE" "$(git rev-parse --short HEAD)" "$(date '+%-d %B %Y')" $NAMES > "$D/README.txt"
rm -f -- "$TABLE"
( cd "$D" && find . -type f ! -name SHA256SUMS.txt | sed 's|^\./||' | LC_ALL=C sort | while read -r f; do printf '%s  %s\n' "$(shasum -a 256 < "$f" | cut -d' ' -f1)" "$f"; done > SHA256SUMS.txt )
echo "written: $D ($(wc -l < "$D/SHA256SUMS.txt" | tr -d ' ') files, $(du -sh "$D" | cut -f1))"
