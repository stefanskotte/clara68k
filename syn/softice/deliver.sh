#!/bin/bash
# syn/softice/deliver.sh [FOLDER]: the session's hand-over folder for the coordinator (session SI1; default
# build/handover/softice_1).  NO SOFTICE BOARD EXISTS: the files in it have not run on hardware, and this
# script copies nothing to a drive and sends nothing.  For each of the four speeds: the file for a module (the
# configuration with lide.rom behind it at $180000), result.txt and seeds.txt.  Because lide.rom (GPL-2.0-only)
# is inside the files: its notice (as it stands in each file), the licence's text and the unopened source
# archive of Release-40.12, whose SHA-256 is checked.  SHA256SUMS.txt lists every file.  READY.txt is the
# session's own text and is written by hand beside them.
set -e -o pipefail
P=${1:-build/handover/softice_1}
SRC=${SRC:-$HOME/Devel/m68k-docs/ide/lide-src-40.12/lide.device-Release-40.12.tar.gz}
GPL2=${GPL2:-$HOME/Devel/cleanroom-68020-bitstreams/a7/a7_0c_flash/COPYING}
SSHA=5c66a7195d5061afa4657a9ebc234aebe258c38a5d84f2225b66b731451f8baf
[ "$(shasum -a 256 < "$SRC" | cut -d' ' -f1)" = $SSHA ] || { echo "the source archive is not Release-40.12's"; exit 1; }
mkdir -p "$P"
for n in softice_030_fpu_12x_fall softice_030_fpu_16x_rise softice_030_fpu_20x_rise softice_030_fpu_22x_rise; do
  O=build/softice/$n
  [ -f $O/result.txt ] && [ -f $O/$n.bit ] || { echo "$n is not built and packed"; exit 1; }
  grep -q "sha256 $(shasum -a 256 < $O/$n.bit | cut -d' ' -f1)  $n.bit" $O/result.txt || { echo "$n: result.txt is not this file's"; exit 1; }
  python3 -I tools/softice/mkimage.py --check $O/$n.bit > /dev/null
  mkdir -p "$P/$n"
  cp $O/$n.bit $O/result.txt $O/seeds.txt "$P/$n/"
done
python3 -I -c 'import sys; b = open(sys.argv[1], "rb").read()[0x188008:]; open(sys.argv[2], "wb").write(b)' build/softice/softice_030_fpu_12x_fall/softice_030_fpu_12x_fall.bit "$P/LIDE_NOTICE.txt"
cp "$GPL2" "$P/COPYING"
cp "$SRC" "$P/lide.device-Release-40.12.tar.gz"
( cd "$P" && find . -type f ! -name SHA256SUMS.txt ! -name READY.txt | sort | while read f; do shasum -a 256 "$f"; done > SHA256SUMS.txt )
echo "$P: $(find "$P" -type f | wc -l | tr -d ' ') files"
