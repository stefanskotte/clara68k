#!/bin/sh
# The micro-code's reads against the bus fault record (docs/MMU_SPEC.md section 10.4), and the proof that
# the check can fail.  Run from the repository's top directory: sh tools/ucode/reads_check.sh
#   1. the real check, on tools/ucode/ucode.py as it is: must pass;
#   2. the same with reads put in front of a flow word (in the script's memory only): must fail, and name
#      the flow; with one read less it must still pass, so the limit is where it is said to be;
#   3. a read that repeats without a bound: must fail;
#   4. one read more in the flow that stands at the limit (FRESTORE, with the FPU): must fail.
# Nothing is written but the tables in build/ureads.
set -u
cd "$(dirname "$0")/../.." || exit 2
PY=${PYTHON:-python3}
OUT=build/ureads
mkdir -p "$OUT"
bad=0

run() {     # name, wanted exit status, a text the output must hold, the options
    name=$1; want=$2; text=$3; shift 3
    "$PY" tools/ucode/reads.py "$@" > "$OUT/$name.log" 2>&1
    got=$?
    if [ "$got" -ne "$want" ]; then
        echo "reads_check: $name: exit status $got, wanted $want (see $OUT/$name.log)"; bad=1
    elif ! grep -q -- "$text" "$OUT/$name.log"; then
        echo "reads_check: $name: the output does not say \"$text\" (see $OUT/$name.log)"; bad=1
    else
        echo "reads_check: $name: as it should be (exit status $got)"
    fi
}

run check        0 '^PASS'                          --out "$OUT"
run fail_reads   1 'flow bit_reg1) has 7 reads'     --set 030 --set 030_fpu --inject mprl0:4
run pass_reads   0 '^PASS'                          --set 030 --set 030_fpu --inject mprl0:3
run fail_cycle   1 'a cycle of the micro-code'      --set 030 --set 030_fpu --inject mprl0:loop
run fail_limit   1 'flow rs_0^) has 7 reads'        --set 030_fpu --inject u:rs_i3:1

if [ "$bad" -ne 0 ]; then echo "reads_check: FAILED"; exit 1; fi
grep -h '^   most reads done' "$OUT/check.log"
echo "reads_check: passed"
