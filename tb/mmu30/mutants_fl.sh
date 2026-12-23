#!/bin/sh
# tb/mmu30/mutants_fl.sh: must-fail runs of tb/mmu30/fl.s (the translation cache's places and the function code,
# O-180), from the repository root after tb/mmu30/build.sh.  Each is the bench of core and block built from a copy
# of rtl/ with one line changed; fl.s must then end with a row's number and not with 0.
#   glue_mask_stuck   cr030_mmu.v: PFLUSH's mask does not reach the block (it sees 7: one function code)
#   core_mask_bits    cr68020.v: the mask is taken from the wrong bits of the command word
#   blk_ix_no_fc      cr_mmu.v: an entry's place does not take in the function code (the form before O-180)
#   blk_fle_one_place cr_mmu.v: PFLUSH with an address looks at one of the page's four places only
#   blk_fle_any_fc    cr_mmu.v: PFLUSH with an address removes the page's entries whatever the mask says
set -e
ALL="glue_mask_stuck core_mask_bits blk_ix_no_fc blk_fle_one_place blk_fle_any_fc"
[ $# -gt 0 ] && ALL="$*"
[ -f build/p30/fl/fl.bin ] || { echo "no build/p30/fl/fl.bin: sh tb/mmu30/build.sh first"; exit 2; }
bad=0
for m in $ALL; do
  D=build/mut_fl/$m
  rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl
  python3 - $m $D <<'EOF'
import sys
m, d = sys.argv[1], sys.argv[2]
M = {
 'glue_mask_stuck':   ('rtl/mmu/cr030_mmu.v', "k_mask_r <= mmu_mask;", "k_mask_r <= 3'd7;"),
 'core_mask_bits':    ('rtl/cr68020.v', "assign      mmu_mask = pm_ek[7:5];", "assign      mmu_mask = pm_ek[6:4];"),
 'blk_ix_no_fc':      ('rtl/mmu/cr_mmu.v', "        tlb_ix = tlb_ix ^ {fc[2], fc[0], 7'd0};\n", ""),
 'blk_fle_one_place': ('rtl/mmu/cr_mmu.v', "if (kop == OP_FLE && fx != 2'd3) begin", "if (1'b0) begin"),
 'blk_fle_any_fc':    ('rtl/mmu/cr_mmu.v', "wire        w_fsel  = w_pgeq && gM;", "wire        w_fsel  = w_pgeq;"),
}
f, a, b = M[m]
p = d + '/' + f; s = open(p).read()
assert s.count(a) == 1, 'text not found: ' + a
open(p, 'w').write(s.replace(a, b))
EOF
  P30_DIR=$D P30_SRC="$D/rtl/mmu/cr68030.v $D/rtl/mmu/cr030_mmu.v $D/rtl/mmu/cr_mmu.v $D/rtl/cr68020.v" sh tb/mmu30/build.sh \
    || { echo "ERROR $m: does not build"; bad=1; continue; }
  r=$($D/tb_p30 build/p30/fl/fl.bin -o $D/out -c 1000000 2>&1 | tail -1)
  case "$r" in
    *"ended, status 00000000"*) echo "SURVIVES $m"; bad=1 ;;
    *"ended, status"*) echo "noticed  $m: fl.s stops at row $(echo "$r" | sed 's/.*status 0*\([0-9a-f]*\);.*/\1/') (hexadecimal)" ;;
    *) echo "noticed  $m: $(echo "$r" | cut -c1-80)" ;;
  esac
done
exit $bad
