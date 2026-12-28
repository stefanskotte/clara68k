#!/bin/sh
# The bus timing constants of the 12x builds are set in one place: the defaults of PHASE_OFS and DTACK_LAT in
# rtl/adapter/b64_top.v (1 and 3 since 26 December 2026; docs/ADAPTER_SPEC.md 4.4).  This check fails when a
# build script or a bench sets one of them without being on the list below (a variant made on purpose), when
# one is handed to a build script from outside (PAR=, TOPPAR=), and when the defaults are not the pair that is
# expected.  From the repository root:
#   sh syn/busdef.sh            the check (syn/cpu.sh runs it in front of every build of the whole design)
#   sh syn/busdef.sh selftest   the check must object in three cases (must-fail)
#   BUSDEF_OK=1 ...             a build with another pair on purpose (a measurement, a file that looks for the
#                               window's edge): the check says so in capitals and lets it pass
# (First written on branch a7-kick-default, 24 December 2026, for the pair 2 and 2.)
WANT_OFS=1; WANT_LAT=3
# files that may set the constants, each for a reason:
#   syn/a7/build.sh, syn/a7/window.sh   the board's step 3 variants and the window files, by name (commit 2247d61's pairs)
#   tb/Makefile                         the regression's neighbours of the default and its must-fail builds
#   tb/boot/Makefile                    the slot check's must-fail build (3 and 3)
#   syn/carol/mustfail.sh               the hand-over's must-fail synthesis (1 and 2 under a file's name, which must be refused)
#   tb/fast/same12.sh                   the proof that the 12x grid is what it was, with the old pair and the new one
#   syn/fast/build.sh                   the test speeds' files (16x, 20x, 22x): the settings of specification 3.2, by name
ALLOW="syn/a7/build.sh syn/a7/window.sh tb/Makefile tb/boot/Makefile syn/busdef.sh syn/carol/mustfail.sh tb/fast/same12.sh tb/fast/fast.mk tb/fast/run.sh syn/fast/build.sh syn/fast/memtest.sh"
R=${ROOT:-.}
bad=0
ofs=$(sed -n "s/^ *parameter \[3:0\] *PHASE_OFS = (MUL == 12) ? 4'd\([0-9]*\) :.*/\1/p" $R/rtl/adapter/b64_top.v)
# (F1: above 14x DTACK_LAT follows the speed; the 12x value is the last of the line)
lat=$(sed -n "s/^ *parameter \[3:0\] *DTACK_LAT = .* : 4'd\([0-9]*\),.*/\1/p" $R/rtl/adapter/b64_top.v)
[ "$ofs" = $WANT_OFS ] || { echo "busdef: PHASE_OFS's 12x default in b64_top.v is '$ofs', not $WANT_OFS"; bad=1; }
[ "$lat" = $WANT_LAT ] || { echo "busdef: DTACK_LAT's default in b64_top.v is '$lat', not $WANT_LAT"; bad=1; }
for f in $(cd $R && find syn tb -type f \( -name '*.sh' -o -name '*.mk' -o -name Makefile -o -name '*.ys' \)) $BUSDEF_EXTRA; do
  # (comment lines don't count)
  grep -v '^ *#' $R/$f | grep -qE "(chparam[^;]*|-G)(PHASE_OFS|DTACK_LAT)" || continue
  case " $ALLOW " in *" $f "*) ;; *) echo "busdef: $f sets PHASE_OFS or DTACK_LAT and is not on the list in syn/busdef.sh"; bad=1 ;; esac
done
# a build script may also be handed a constant from outside: say so
for v in "$PAR" "$TOPPAR"; do
  case "$v" in *PHASE_OFS*|*DTACK_LAT*)
    if [ -n "$BUSDEF_OK" ]; then echo "busdef: THIS BUILD HAS ANOTHER BUS TIMING PAIR THAN THE DEFAULT, ON PURPOSE: $v"
    else echo "busdef: a bus constant is set from outside: $v (BUSDEF_OK=1 if that is meant)"; bad=1; fi ;;
  esac
done
if [ "$1" = selftest ]; then
  [ $bad = 0 ] || { echo "busdef selftest: the check itself does not pass"; exit 1; }
  mkdir -p $R/build; T=build/busdef_selftest.sh        # (a file outside syn and tb, given to the scan by name)
  echo "PAR=\"chparam -set DTACK_LAT 4'd3 b64_top;\"" > $R/$T
  if BUSDEF_EXTRA=$T ROOT=$R sh $0 > /dev/null; then echo "busdef selftest: FAIL (a script that sets DTACK_LAT was not noticed)"; exit 1; fi
  if PAR="chparam -set PHASE_OFS 4'd3 b64_top;" ROOT=$R sh $0 > /dev/null; then echo "busdef selftest: FAIL (PAR was not noticed)"; exit 1; fi
  if TOPPAR="PHASE_OFS 2 DTACK_LAT 2" ROOT=$R sh $0 > /dev/null; then echo "busdef selftest: FAIL (TOPPAR was not noticed)"; exit 1; fi
  echo "busdef selftest: pass (the three must-fail cases are noticed)"; exit 0
fi
[ $bad = 0 ] && echo "busdef: pass (12x default PHASE_OFS $ofs, DTACK_LAT $lat; no build script or bench sets them unlisted)"
exit $bad
