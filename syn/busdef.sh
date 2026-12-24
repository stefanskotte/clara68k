#!/bin/sh
# The bus timing constants of the 12x builds are set in one place: the defaults of PHASE_OFS and
# DTACK_LAT in rtl/adapter/b64_top.v.  This check fails when a build script or a bench sets one of
# them without being on the list below (a variant made on purpose), and when the defaults are not
# the pair that is expected.  From the repository root:
#   sh syn/busdef.sh            the check
#   sh syn/busdef.sh selftest   the check must object to a script that sets a constant (must-fail)
WANT_OFS=2; WANT_LAT=2
# files that may set the constants, each for a reason:
#   syn/a7/build.sh, syn/a7/window.sh   the board's step 3 variants, by name
#   tb/Makefile                         the regression's variants and its must-fail build
#   tb/boot/Makefile                    the slot check.s must-fail build (3 and 3)
ALLOW="syn/a7/build.sh syn/a7/window.sh tb/Makefile tb/boot/Makefile syn/busdef.sh"
R=${ROOT:-.}
bad=0
ofs=$(sed -n "s/.*parameter \[3:0\] *PHASE_OFS = (MUL == 12) ? 4'd\([0-9]*\) :.*/\1/p" $R/rtl/adapter/b64_top.v)
lat=$(sed -n "s/.*parameter \[3:0\] *DTACK_LAT = (MUL == 12) ? 4'd\([0-9]*\) :.*/\1/p" $R/rtl/adapter/b64_top.v)
[ "$ofs" = $WANT_OFS ] || { echo "busdef: PHASE_OFS's 12x default in b64_top.v is '$ofs', not $WANT_OFS"; bad=1; }
[ "$lat" = $WANT_LAT ] || { echo "busdef: DTACK_LAT's 12x default in b64_top.v is '$lat', not $WANT_LAT"; bad=1; }
for f in $(cd $R && find syn tb -type f \( -name '*.sh' -o -name '*.mk' -o -name Makefile -o -name '*.ys' \)); do
  # (comment lines don't count)
  grep -v '^ *#' $R/$f | grep -qE "(chparam[^;]*|-G)(PHASE_OFS|DTACK_LAT)" || continue
  case " $ALLOW " in *" $f "*) ;; *) echo "busdef: $f sets PHASE_OFS or DTACK_LAT and is not on the list in syn/busdef.sh"; bad=1 ;; esac
done
# a build script may also be handed the constant from outside (PAR=...): say so
[ -z "$PAR" ] || case "$PAR" in *PHASE_OFS*|*DTACK_LAT*) echo "busdef: PAR sets a bus constant: $PAR"; bad=1 ;; esac
if [ "$1" = selftest ]; then
  T=$R/syn/busdef_selftest_tmp.sh
  echo "PAR=\"chparam -set DTACK_LAT 4'd3 b64_top;\"" > $T
  if ROOT=$R sh $0 > /dev/null; then rm -f $T; echo "busdef selftest: FAIL (a script that sets DTACK_LAT was not noticed)"; exit 1; fi
  rm -f $T
  if PAR="chparam -set PHASE_OFS 4'd3 b64_top;" ROOT=$R sh $0 > /dev/null; then echo "busdef selftest: FAIL (PAR was not noticed)"; exit 1; fi
  echo "busdef selftest: pass (both must-fail cases are noticed)"; exit 0
fi
[ $bad = 0 ] && echo "busdef: pass (12x default PHASE_OFS $ofs, DTACK_LAT $lat; no build sets them elsewhere)"
exit $bad
