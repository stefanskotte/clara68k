#!/bin/sh
# tb/mmu30/mutants_s6.sh: what session S6 added and the restart sweep cannot see, broken on purpose.
# From the repository root, after sh tb/mmu30/build.sh:
#
#   sh tb/mmu30/mutants_s6.sh [NAME ...]
#
# Each mutant is a copy of rtl/ with one line changed, built as the bench of core and block (tb_p30) and run with
# tb/mmu30/fr.s, with no waits and with random waits of the memory.  One of the two runs must not end with
# status 0.  A mutant that passes both is an error.
# (The register on the command to the block, O-183, has no must-fail build: it changes no behaviour and no time.)
#   (sub_plain, S6's "RTE gives the access the address in the frame, not the operand's own", is gone: since S7 a
#   completed read is found by its place in the record, not by its address, so that line changes nothing in the
#   68030 build.  Its successors are val_first, na_all, dib_lost and lst_part of tb/mmu30/mutants_s7.sh.)
#   pdata_lost    cr68020.v: the data input buffer does not take the bytes already read (C-2)
#   pdata_zero    cr_mmu.v:  the block does not give the bytes already read
#   fa_stage_c    cr68020.v: a fetch fault's address is always that of stage C's word
#   ver_bytes     cr68020.v: the version word does not carry the count of bytes done
#   rm_never      cr68020.v: a read-modify-write cycle marked as done is run again (C-4)
#   c2_late       ucode.py:  CAS2 takes its second extension word after its first read, as the 68020's flow does
#                 (the ROMs are made again in build/mut_s6/c2_late and the bench is run from there)
set -e
[ -f build/p30/fr/fr.bin ] || { echo "no build/p30/fr/fr.bin: sh tb/mmu30/build.sh first"; exit 2; }
ALL="pdata_lost pdata_zero fa_stage_c ver_bytes rm_never c2_late"
[ $# -gt 0 ] && ALL="$*"
bad=0
for m in $ALL; do
  D=build/mut_s6/$m
  rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl
  if [ $m = c2_late ]; then
    mkdir -p $D/tools; cp -R tools/ucode $D/tools/ucode
    python3 - $D/tools/ucode/ucode.py <<'EOF2'
import sys
p = sys.argv[1]; s = open(p).read()
a = "dict(DCDIN, cond='Z', next=('done', 'c2_8'))] if m030 else"
assert s.count(a) == 1, 'text not found'
open(p, 'w').write(s.replace(a, a.replace('if m030 else', 'if False else')))
EOF2
    ( cd $D && python3 tools/ucode/ucode.py > uc.log 2>&1 ) || { echo "ERROR $m: the ROMs are not made"; bad=1; continue; }
    seen=""
    for w in 0 3; do
      r=$(cd $D && ../../p30/tb_p30 ../../p30/fr/fr.bin -o out -c 5000000 -w $w 2>&1 | tail -1)
      case "$r" in *"ended, status 00000000"*) ;; *) seen="$seen waits 0 to $w: $(echo "$r" | sed 's/;.*//; s/tb_p30: //');" ;; esac
    done
    if [ -z "$seen" ]; then echo "SURVIVES $m"; bad=1; else echo "noticed  $m:$seen"; fi
    continue
  fi
  python3 - $m $D <<'EOF'
import sys
m, d = sys.argv[1], sys.argv[2]
C = 'rtl/cr68020.v'
M = {
 'sub_plain':  (C, "`define SUBA ((pdl != 2'd0) ? {din[31:8] - 24'd1, 6'h3F, 2'd0 - pdl} : din)", "`define SUBA din"),
 'pdata_lost': (C, "if (dacc & dfault & ~d_we & (d_part != 2'd0)) din <= {d_pdata, 8'd0};", "if (1'b0) din <= {d_pdata, 8'd0};"),
 'pdata_zero': ('rtl/mmu/cr_mmu.v', "assign cd_pdata = p1s;", "assign cd_pdata = 24'd0;"),
 'fa_stage_c': (C, "(kk[3:0] == 4'd13) ? {10'd0, ~rc_q, 1'b0}", "(kk[3:0] == 4'd13) ? {10'd0, 1'b0, 1'b0}"),
 'ver_bytes':  (C, "ipc[1], f_data ? dpd : 2'd0, nwf}", "ipc[1], 2'd0, nwf}"),
 'rm_never':   (C, "rm0 <= din[7] & din[6] & ~din[8]", "rm0 <= 1'b0 & din[7] & din[6] & ~din[8]"),
}
f, a, b = M[m]
p = d + '/' + f; s = open(p).read()
assert s.count(a) == 1, 'text not found: ' + a
open(p, 'w').write(s.replace(a, b))
EOF
  P30_DIR=$D P30_SRC="$D/rtl/mmu/cr68030.v $D/rtl/mmu/cr030_mmu.v $D/rtl/mmu/cr_mmu.v $D/rtl/cr68020.v" sh tb/mmu30/build.sh \
    || { echo "ERROR $m: does not build"; bad=1; continue; }
  seen=""
  for w in 0 3; do
    r=$($D/tb_p30 build/p30/fr/fr.bin -o $D/out -c 5000000 -w $w 2>&1 | tail -1)
    case "$r" in *"ended, status 00000000"*) ;; *) seen="$seen waits 0 to $w: $(echo "$r" | sed 's/;.*//; s/tb_p30: //');" ;; esac
  done
  if [ -z "$seen" ]; then echo "SURVIVES $m"; bad=1; else echo "noticed  $m:$seen"; fi
done
exit $bad
