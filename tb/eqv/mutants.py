#!/usr/bin/env python3
"""tb/eqv/mutants.py [name ...]: deliberate faults in the new text that the side-by-side run must find (session T2).

Each fault is one changed line in a copy of a source file under build/eqv/mut/NAME/.  The bench named with it is
built from the copy, with revision 10's modules beside it (tb/eqv/gen.py), and a short list is run: the fault is
found when a run stops with a message of the side-by-side compare or of a check of docs/MMU_SPEC.md 12.8.  A fault
that no run finds is an error of this test.  From the repository root; VJ: compilers at once (default 2).
"""
import os, subprocess, sys, shutil
VJ = os.environ.get('VJ', '2')
EV = '+define+TB_EQV -Ibuild/eqv'
VEC = 'tests/mmu/vec/chip.vec tests/mmu/vec/directed.vec tests/mmu/vec/random.vec'
# (No fault is planted in the idle state's load of the address register: the line that decides to bring the fetch
# loads it too, so the load in every idle clock adds no value that was not there; it only frees the enable.)
M = [  # name, file, old text, new text, bench, what the fault is
 ('mmu_search_addr', 'rtl/mmu/cr_mmu.v', "I_WALKING: if (IS_X) x_iaddr <= phys[31:2];", "I_WALKING: ;", 'mmu',
  "the address register does not take the search's address"),
 ('mmu_mask_late', 'rtl/mmu/cr_mmu.v', "pgm_r <= pgm_of(tcv[22:20]);", "pgm_r <= pgm_of(ps3);", 'mmu',
  "the page mask's flip-flops take the page size of before the write of TC"),
 ('mmu_tt_user', 'rtl/mmu/cr_mmu.v', "t[15] && ((3'd2 ^ t[6:4]) & ~t[2:0]) == 3'd0 && (t[8] || t[9])};", "t[15] && ((3'd2 ^ t[6:4]) & ~t[2:0]) == 3'd0 && t[9]};", 'mmu',
  "a transparent register for reads only does not count for a user's fetch"),
 ('core_s_restore', 'rtl/cr68020.v', " sr_u <= ~sr_sh[4]; end", " end", 'core',
  "the fetch port's supervisor copy is not restored with SR after an abandoned exception"),
 ('core_s_write', 'rtl/cr68020.v', "sr_s <= r0[13]; sr_u <= ~r0[13];", "sr_s <= r0[13];", 'core',
  "the fetch port's supervisor copy is not written with SR"),
 ('ic_hit_swapped', 'rtl/adapter/b64_icache.v', "wire [3:0]  im_hit = xs ? im_hx : im_hc;", "wire [3:0]  im_hit = xs ? im_hc : im_hx;", 'top',
  "the recent lines' compares of the two address registers are exchanged"),
 ('ic_next_core_only', 'rtl/adapter/b64_icache.v', "(xs ? in_la == la_x : in_la == la_c)", "(in_la == la_c)", 'top',
  "the next line is always compared with the core's register"),
 ('ic_line_core_only', 'rtl/adapter/b64_icache.v', "(xs ? la_x == i_aq[31:4] : la_c == i_aq[31:4])", "(la_c == i_aq[31:4])", 'top',
  "the line of the fetch in work is always compared with the core's register"),
 # (not in the list: "the long word inside the line is always the core's", lo_c for lo_x in aq_lw.  Six runs of the
 # translation ROM with waits, bus requests and interrupts show no difference: the two registers' bits 5 to 2 are
 # the page offset of the same request whenever one stands.  The split of those four bits is kept all the same,
 # because that is not proven for every clock; docs/LOG.md, O-503)
 ('ide_count_plain', 'rtl/adapter/b64_ide.v', "n_q   <= l_step ? n_aft : n_now_c;", "n_q   <= n_now_c;", 'ide',
  "the registered count of the next block does not look ahead over the block that ends"),
 ('ide_count_blk', 'rtl/adapter/b64_ide.v', "wire [16:0] l_aft = left - {14'd0, nblk};", "wire [16:0] l_aft = left - {14'd0, blk};", 'ide',
  "the count after the block is made with the block size and not with the block's own size"),
]
def sh(cmd, log):
    with open(log, 'a') as f: return subprocess.run(cmd, shell=True, stdout=f, stderr=subprocess.STDOUT).returncode
def found(log):
    t = open(log, errors='replace').read()
    for k in ('side by side', 'is not the compare', "is not SR's", 'is not the address i_xs', 'page mask', 'transparent'):
        if k in t: return next(l for l in t.split('\n') if k in l).strip()[:150]
    return None
subprocess.run('python3 tb/eqv/gen.py > build/eqv_gen.txt', shell=True, check=True)
want = sys.argv[1:]; bad = 0
for name, path, old, new, bench, what in M:
    if want and name not in want: continue
    d = 'build/eqv/mut/' + name; shutil.rmtree(d, ignore_errors=True); os.makedirs(d + '/rtl/mmu'); os.makedirs(d + '/rtl/adapter')
    s = open(path).read()
    if s.count(old) != 1: print('FAIL  %s: its line is not in %s once' % (name, path)); bad = 1; continue
    f = d + '/' + path; open(f, 'w').write(s.replace(old, new)); log = d + '/log.txt'
    if bench == 'mmu':
        shutil.copy('rtl/mmu/cr_mmu.v', d + '/rtl/mmu/cr_mmu.v') if path != 'rtl/mmu/cr_mmu.v' else None
        r = sh('VOPT="-O2 %s" tb/mmu/build.sh %s/rtl/mmu %s' % (EV, d, d), log)
        cmds = ['%s/tb_mmu -w 0 %s' % (d, VEC), '%s/tb_mmu -w 2 -s 47 -p -x 300000' % d, '%s/tb_mmu -w 3 -s 48 -p -u -x 300000' % d]
    elif bench == 'core':
        src = ' '.join(f if p == path else p for p in ('rtl/mmu/cr68030.v', 'rtl/mmu/cr030_mmu.v', 'rtl/mmu/cr_mmu.v', 'rtl/cr68020.v'))
        os.makedirs(d + '/obj', exist_ok=True)
        r = sh('EQV=1 P30_DIR=%s P30_SRC="%s" sh tb/mmu30/build.sh' % (d, src), log)
        cmds = ['%s/tb_p30 build/p30/sx/sx.bin -o %s/out -c 100000 -w 0' % (d, d), '%s/tb_p30 build/p30/us/us.bin -o %s/out -c 200000000 -w 0 -s 7' % (d, d)] + \
               ['%s/tb_p30 build/p30/%s/%s.bin -o %s/out -c 20000000 -w %d' % (d, p, p, d, w) for p in ('fr', 'rc', 'gw', 'ir') for w in (0, 3)]
    elif bench == 'top':
        artl = subprocess.run("make -C tb MMU=1 -pn 2>/dev/null | sed -n 's/^ARTL := //p' | head -1", shell=True, capture_output=True, text=True).stdout.strip()
        assert path in artl, artl
        r = sh('nice make -C tb MMU=1 EQV=1 VJ=%s AD=eqv/mut/%s/a ARTL="%s" "$PWD/%s/a/tb_adapter" "$PWD/%s/a/xlat.bin"' % (VJ, name, artl.replace(path, f), d, d), log)
        cmds = ['%s/a/tb_adapter %s/a/xlat.bin phase=0' % (d, d), '%s/a/tb_adapter %s/a/xlat.bin phase=5 waits=3 seed=95' % (d, d)]
    else:
        rtlv = '%s rtl/adapter/b64_sdspi.v tb/ide/ide_unit.v tb/adapter/ecp5_sim.v' % f
        r = sh('nice make -C tb/ide EQV=1 VJ=%s E=eqv/mut/%s/i RTLV="%s" ../../build/ideeqv/mut/%s/i/rtl_test' % (VJ, name, rtlv, name), log)
        cmds = ['IDE_CARD=0 build/ideeqv/mut/%s/i/rtl_test' % name, 'IDE_CARD=1 IDE_SEED=5 build/ideeqv/mut/%s/i/rtl_test 77' % name]
    if r: print('FAIL  %s: its bench was not built (%s)' % (name, log)); bad = 1; continue
    open(log, 'a').write('==== runs\n'); hit = None
    for c in cmds:
        sh(c, log); hit = found(log)
        if hit: break
    if hit: print('pass  %s (%s): found: %s' % (name, what, hit))
    else: print('FAIL  %s (%s): no run found it (%s)' % (name, what, log)); bad = 1
sys.exit(bad)
