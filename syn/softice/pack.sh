#!/bin/bash
# syn/softice/pack.sh NAME DIR MUL LIDE: the last step of syn/softice/build.sh (session SI1): from the placement
# that pick.py chose to the one file a SoftIce module takes.  NO SOFTICE BOARD EXISTS: nothing made here has
# been loaded into hardware.
#   - the paths that are not the system clock's own logic, and the registers at the memory's pins (paths.py);
#   - the bitstream (ecppack; not compressed, see docs/SOFTICE.md 4.3), unpacked again: the pins in the router's
#     own file and in the bitstream (pincheck.py), which must also refuse a pin file with two balls exchanged;
#     the unpacked text packed again must give the same bytes;
#   - the file: the bitstream with lide.rom behind it at $180000 (tools/softice/mkimage.py), checked.
# A name that ends in _m16 (the first form) gets a bitstream for its figures and no file for a module.
set -e -o pipefail
N=$1; O=$2; MUL=$3; LIDE=$4
S=$(tail -1 "$O/seeds.txt" | sed -n 's/^used: seed \([0-9]*\),.*/\1/p')
[ -n "$S" ] || { echo "$N: no placement can be used (seeds.txt)"; exit 1; }
M16=; [[ $N == *_m16 ]] && M16=m16
python3 syn/softice/paths.py "$O/report_$S.json" "$MUL" $M16 > "$O/paths.txt" || { cat "$O/paths.txt"; exit 1; }
python3 syn/softice/paths.py selftest "$O/report_$S.json" "$MUL" $M16 > "$O/paths_self.txt" || { cat "$O/paths_self.txt"; exit 1; }
ecppack --input "$O/s$S.config" --bit "$O/$N.cfg.bit"
ecpunpack --input "$O/$N.cfg.bit" --textcfg "$O/unpacked.config"
python3 syn/softice/pincheck.py "$N" "$O/s$S.config" "$O/pins.lpf" "$O/nextpnr_$S.log" > "$O/pins_router.txt" || { cat "$O/pins_router.txt"; exit 1; }
python3 syn/softice/pincheck.py "$N" "$O/unpacked.config" "$O/pins.lpf" | tee "$O/pins.txt"
grep -q '^pins ok' "$O/pins.txt"
# the check itself: two balls of the pin file exchanged (a light and a flash line) must be refused
sed -e 's/\(LOCATE COMP "led_r" SITE "\)[A-Z0-9]*"/\1@1"/' -e 's/\(LOCATE COMP "fl_cs_n" SITE "\)[A-Z0-9]*"/\1@2"/' "$O/pins.lpf" > "$O/pins_swapped.lpf"
B1=$(sed -n 's/^LOCATE COMP "led_r" SITE "\([A-Z0-9]*\)".*/\1/p' "$O/pins.lpf"); B2=$(sed -n 's/^LOCATE COMP "fl_cs_n" SITE "\([A-Z0-9]*\)".*/\1/p' "$O/pins.lpf")
sed -i '' -e "s/@1\"/$B2\"/" -e "s/@2\"/$B1\"/" "$O/pins_swapped.lpf"
if python3 syn/softice/pincheck.py "$N" "$O/s$S.config" "$O/pins_swapped.lpf" "$O/nextpnr_$S.log" > "$O/pins_swapped.txt"; then echo "$N: the pin check took a pin file with two balls exchanged"; exit 1; fi
rm -f "$O/pins_swapped.lpf"
ecppack --input "$O/unpacked.config" --bit "$O/again.bit"
cmp "$O/$N.cfg.bit" "$O/again.bit" || { echo "$N: the unpacked bitstream packed again is another file"; exit 1; }
rm -f "$O/again.bit"
if [ -z "$M16" ]; then
  python3 -I tools/softice/mkimage.py --bit "$O/$N.cfg.bit" --rom "$LIDE" -o "$O/$N.bit"
  python3 -I tools/softice/mkimage.py --check "$O/$N.bit" | tee "$O/image.txt"
  head -c "$(wc -c < "$O/$N.cfg.bit" | tr -d ' ')" "$O/$N.bit" | cmp - "$O/$N.cfg.bit"     # the file begins with the configuration, unchanged
fi
{ echo "name $N"; echo "NO SOFTICE BOARD EXISTS: this file has not run on hardware"
  echo "commit $(head -1 "$O/commit.txt")$([ "$(wc -l < "$O/commit.txt")" -gt 1 ] && echo ' (with changes not committed)')"
  cat "$O/pinfile.txt"; grep "^used:" "$O/seeds.txt"; grep "^seed $S:" "$O/seeds.txt"
  grep -E "^(MUST|paths:)" "$O/paths.txt"; grep "followed by name" "$O/pins_router.txt"; tail -1 "$O/pins.txt"
  [ -n "$M16" ] || { cat "$O/image.txt"; echo "sha256 $(shasum -a 256 < "$O/$N.bit" | cut -d' ' -f1)  $N.bit"; }
} > "$O/result.txt"
cat "$O/result.txt"
