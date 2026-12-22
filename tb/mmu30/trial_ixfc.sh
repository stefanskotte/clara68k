#!/bin/sh
# tb/mmu30/trial_ixfc.sh: a measurement for question O-110, nothing of it is in the design.  From the repository
# root, after `make -C tb MMU=1 IDENT=1 prof` (the loads' ROMs with the identity mapping must exist).
#
# The specification's translation cache is indexed by nine bits of the page number alone, so one page used under
# two function codes (a program's code and its data, or supervisor and user) has one entry, and every change
# of the function code is a search of the tables.  This script builds the adapter's bench from a copy of rtl/
# in which the index's two top bits are flipped by function code bits 2 and 0 (what the timing trial's stand-in
# did, docs/TRIAL_68030.md section 8), and runs the five profiler loads under the identity mapping.
# In the copy PFLUSH with an address reaches only one of the page's entries: it is good for this measurement only.
set -e
D=build/trial_ixfc; S=build/adapter030id
rm -rf $D; mkdir -p $D; cp -R rtl $D/rtl; ln -s ../../tb $D/tb; ln -s ../../fw $D/fw
python3 - $D/rtl/mmu/cr_mmu.v <<'P'
import sys
p = sys.argv[1]; s = open(p).read()
a = "            default: tlb_ix = la[23:15];\n        endcase\n"
assert s.count(a) == 1
s = s.replace(a, a + "        tlb_ix = tlb_ix ^ {fc[2], fc[0], 7'd0};      // (the trial: the function code in the index)\n")
open(p, 'w').write(s)
P
AR="rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v rtl/cr68020.v rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_bus.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v tb/adapter/ecp5_sim.v tb/adapter/pll_sim.v"
VF='-O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING -Irtl --pins-inout-enables --public-flat-rw +define+CR68030 -GPWRUP_BIT=10 -GDBG_BAUD=8 -GDBG_SEC=400000 --top-module b64_top'
( cd $D && nice verilator --cc --exe --build -j 3 $VF -CFLAGS "-O2 -std=c++17 -DTB_MMU" $AR tb/adapter/tb_adapter.cpp --Mdir obj -o ../tb_adapter > build.log 2>&1 )
( cd $D && nice verilator --cc --exe --build -j 3 $VF -CFLAGS "-O2 -std=c++17 -DTB_MMU -DTB_FPU" +define+CR68020_FPU $AR rtl/cr_fpu.v tb/adapter/tb_adapter.cpp --Mdir obj_fpu -o ../tb_adapter_fpu > build_fpu.log 2>&1 )
R=$(pwd)
for l in bench_c cc copy os; do ( cd $D && ./tb_adapter $R/$S/prof_$l.bin prof=1 2>&1 | grep -E 'bench c from' | sed "s/^/$l: /" ); done
( cd $D && ./tb_adapter_fpu $R/$S/prof_fp.bin prof=1 2>&1 | grep -E 'bench c from' | sed "s/^/fp: /" )
( cd $D && ./tb_adapter $R/$S/rom.bin phase=0 > rom.out 2> rom.err; echo "test ROM under identity: status $?, $(cmp -s rom.out $R/tb/adapter/rom/rom.exp && echo text as expected || echo TEXT DIFFERS), $(grep -o '[0-9]* clocks; cycles' rom.err | sed 's/; cycles//')" )
