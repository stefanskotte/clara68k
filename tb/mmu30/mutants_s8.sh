#!/bin/sh
# tb/mmu30/mutants_s8.sh: what session S8 changed in the core (docs/MMU_SPEC.md 12.7 and 10.12), broken on purpose,
# on the core with its MMU block.  From the repository root, after sh tb/mmu30/build.sh:
#
#   sh tb/mmu30/mutants_s8.sh [NAME ...]
#
# The fetch request (O-204): its value for the next clock is prepared from flip-flops for each answer the port can
# give, and a check in simulation stops every bench in the clock in which that value is not the 68020's equation's.
# Each of these mutants breaks one of the prepared values in a copy of rtl/cr68020.v; the bench of core and block
# (tb_p30) is run with tb/mmu30/rc.s, fr.s and gw.s, with no waits and with random waits of the memory, and one of
# the runs must not end with status 0 (the check stops it, or the program fails).  A mutant that passes all six
# runs is an error.
#   fq_next   without an answer the request looks at the other pair's slots
#   (fq_half, a record that ends with a long word's first word not asking for the same long word again, is
#    noticed by the restart sweep only: tb/restart/mutants030.sh)
#   fq_hold   a hit of the jump memory behind a recorded jump does not hold the fetch
#   fq_err    the request stays up behind an answer with a bus error
#   fq_spx    a guess that came true before the block's refusal is not asked for again
#   fq_pend   an answer that is to be dropped (a guess ended by a store) counts as taken
#   fq_rep    an answer the record replaces counts as a bus error when the port says so
# NOP (O-200): as a 68030 it waits for the data port.
#   nop_runs  ucode.py: NOP's word does not ask for the port (the 68020's word); run with rc.s, whose part 11 must fail
set -e
[ -f build/p30/rc/rc.bin ] || { echo "no build/p30/rc/rc.bin: sh tb/mmu30/build.sh first"; exit 2; }
ALL="fq_next fq_hold fq_err fq_spx fq_pend fq_rep nop_runs"
[ $# -gt 0 ] && ALL="$*"
bad=0
for m in $ALL; do
  D=build/mut_s8/$m
  rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl
  if [ $m = nop_runs ]; then
    mkdir -p $D/tools; cp -R tools/ucode $D/tools/ucode
    python3 - $D/tools/ucode/ucode.py <<'EOF2'
import sys
p = sys.argv[1]; s = open(p).read()
a = "if m030: w(lab, at=at, mar='A', last=1)"
assert s.count(a) == 1, 'text not found'
open(p, 'w').write(s.replace(a, "if m030: w(lab, at=at, last=1)"))
EOF2
    ( cd $D && python3 tools/ucode/ucode.py > uc.log 2>&1 ) || { echo "ERROR $m: the ROMs are not made"; bad=1; continue; }
    seen=""
    for w in 0 3; do
      r=$(cd $D && ../../p30/tb_p30 ../../p30/rc/rc.bin -o out -c 5000000 -w $w 2>&1 | tail -1)
      case "$r" in *"ended, status 00000000"*) ;; *) seen="$seen waits 0 to $w: $(echo "$r" | sed 's/;.*//; s/tb_p30: //');" ;; esac
    done
    if [ -z "$seen" ]; then echo "SURVIVES $m"; bad=1; else echo "noticed  $m:$seen"; fi
    continue
  fi
  python3 - $m $D <<'EOF'
import sys
m, d = sys.argv[1], sys.argv[2]
M = {
 'fq_next': ("(* keep *) wire fq_n = fq_c & fq_f0;", "(* keep *) wire fq_n = fq_c & fq_f1;"),
 'fq_half': ("wire       fq_kk = fq_c & (rhalf ? fq_f0 : fq_f1) & ~(hpre & jv);", "wire       fq_kk = fq_c & fq_f1 & ~(hpre & jv);"),
 'fq_hold': ("wire       fq_kk = fq_c & (rhalf ? fq_f0 : fq_f1) & ~(hpre & jv);", "wire       fq_kk = fq_c & (rhalf ? fq_f0 : fq_f1);"),
 'fq_err':  ("(rp_on ? fq_kk : (fq_c & fq_f0 & spx))", "(rp_on ? fq_kk : (fq_c & fq_f0))"),
 'fq_spx':  ("(rp_on ? fq_kk : (fq_c & fq_f0 & spx))", "(rp_on ? fq_kk : 1'b0)"),
 'fq_pend': ("wire       fq_p  = freq & farm & ~fdrop;", "wire       fq_p  = freq & farm;"),
 'fq_rep':  ("(rp_on ? fq_kk : (fq_c & fq_f0 & spx))", "(fq_c & fq_f0 & spx)"),
}
a, b = M[m]
p = d + '/rtl/cr68020.v'; s = open(p).read()
assert s.count(a) == 1, 'text not found: ' + a
open(p, 'w').write(s.replace(a, b))
EOF
  P30_DIR=$D P30_SRC="$D/rtl/mmu/cr68030.v $D/rtl/mmu/cr030_mmu.v $D/rtl/mmu/cr_mmu.v $D/rtl/cr68020.v" sh tb/mmu30/build.sh \
    || { echo "ERROR $m: does not build"; bad=1; continue; }
  seen=""
  for t in rc fr gw; do
    for w in 0 3; do
      r=$($D/tb_p30 build/p30/$t/$t.bin -o $D/out -c 5000000 -w $w 2>&1 | tail -1)
      case "$r" in *"ended, status 00000000"*) ;; *) seen="$seen $t, waits 0 to $w: $(echo "$r" | sed 's/;.*//; s/tb_p30: //' | cut -c1-90);" ;; esac
    done
  done
  if [ -z "$seen" ]; then echo "SURVIVES $m"; bad=1; else echo "noticed  $m:$seen"; fi
done
exit $bad
