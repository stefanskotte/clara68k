#!/usr/bin/env python3
"""The chip's groups R and X as a program for the core (docs/MMU_SPEC.md 13.3 and section 16, session S3).

The first MMU probe (tools/mmu/probe) asked a real MC68030 what its registers keep (group R) and what it does
with the words that are not a 68030's, and with the MMU instructions in user state (group X).  Its recorded
answers are tests/mmu/chip/run1/mmuprobe.txt, which is never edited.  This program writes the same cases again
as one assembly program for tb/tb_core -x (the core as a 68030 with the registers-only MMU stub), and compares
what the core logs with the chip's lines, field by field: the values read back, the number of exceptions, and
of the first exception the frame's format and vector word, its stacked PC and, for the frame of format $2, its
instruction address.

A third group, S, has cases the chip's two groups do not have: the forms that run without an exception in
supervisor state, with the stub's answers (its registers, PTEST's fixed answer), and the configuration
exception under trace.  Their expectations are written here from docs/MMU_SPEC.md and from rtl/cr_mmu_stub.v.

  rx_prog.py gen OUT.s                       write the program
  rx_prog.py check CORE.log [--chip FILE]    compare the core's log (tb_core -x output) with the chip's lines
  rx_prog.py mutants CORE.log                the must-fail check: every logged field changed in turn is noticed

Clean-room: the cases are the probe's own (this repository's tools/mmu/probe/main.c), the answers the chip's.
"""
import os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '../../tools/mmu'))
CHIP = os.path.join(HERE, '../../tests/mmu/chip/run1/mmuprobe.txt')

TC, TT0, TT1, SRP, CRP, PSR = 0x4000, 0x0800, 0x0C00, 0x4800, 0x4C00, 0x6000
NONE = 0xFFFFFFFF


def cases():
    """A list of dicts: id, kind, and what the kind needs."""
    c = []
    def rw32(i, reg, v): c.append(dict(id=i, kind='rw32', reg=reg, v=v))
    def rw64(i, reg, v0, v1): c.append(dict(id=i, kind='rw64', reg=reg, v=(v0, v1)))
    rw32('R01', TC, 0x7fffffff); rw32('R02', TC, 0x7c000000); rw32('R03', TC, 0x03000000); rw32('R04', TC, 0x00c07760)
    rw32('R05', TC, 0x00707770); rw32('R06', TC, 0x00c07750); rw32('R07', TC, 0)
    rw32('R10', TT0, 0xffff7fff); rw32('R11', TT0, 0x00007888); rw32('R12', TT1, 0xffff7fff); rw32('R13', TT1, 0x12340543)
    rw64('R20', CRP, 0xffffffff, 0xffffffff); rw64('R21', CRP, 0x8000fffe, 0x12345670); rw64('R22', CRP, 0x7fff0001, 0)
    rw64('R23', CRP, 0x12340000, 0x00001230); rw64('R24', SRP, 0xffffffff, 0xffffffff); rw64('R25', SRP, 0, 0)
    c.append(dict(id='R30', kind='psr'))
    # (on the chip these ran with translation on behind valid tables; the stub translates nothing, so they run as they are)
    for i, v in (('R40', 0x80c07760), ('R41', 0x80c07750), ('R42', 0x80c07770), ('R43', 0x80707774), ('R44', 0x80008888),
                 ('R45', 0x80ff0000), ('R46', 0x80ff1000), ('R47', 0x80ff2000), ('R48', 0x80c07060), ('R49', 0x83c07760),
                 ('R4A', 0x00707774)):
        rw32(i, TC, v)
        c[-1]['tcoff'] = True
    c.append(dict(id='R50', kind='cacr'))
    c.append(dict(id='R51', kind='caar'))
    x = [(2, 0xf080, 0, 0), (3, 0xf048, 0, 0), (2, 0xf050, 0, 0), (2, 0xf07c, 0, 0), (1, 0xf110, 0, 0), (1, 0xf150, 0, 0),
         (2, 0xf010, 0x2800, 0), (2, 0xf010, 0x2c01, 0), (2, 0xf010, 0xa000, 0), (2, 0xf000, 0x3400, 0), (2, 0xf010, 0x4400, 0),
         (2, 0xf010, 0x5200, 0), (2, 0xf010, 0x5600, 0), (2, 0xf010, 0x5a00, 0), (2, 0xf010, 0x5e00, 0), (2, 0xf010, 0x6600, 0),
         (2, 0xf010, 0x7200, 0), (2, 0xf010, 0x7600, 0), (2, 0xf010, 0x0000, 0), (2, 0xf010, 0xe000, 0), (2, 0xf010, 0x8315, 0),
         (2, 0xf010, 0x20f5, 0), (2, 0xf000, 0x2800, 0), (2, 0xf010, 0x3c15, 0), (2, 0xf000, 0x4200, 0), (2, 0xf008, 0x4200, 0),
         (2, 0xf018, 0x4200, 0), (2, 0xf021, 0x4200, 0), (3, 0xf03a, 0x0d00, 0), (4, 0xf03c, 0x0d00, 0), (2, 0xf010, 0x6300, 0),
         (2, 0xf010, 0x0f00, 0), (1, 0xf508, 0, 0), (1, 0xf518, 0, 0), (1, 0xf568, 0, 0), (1, 0xf4d8, 0, 0), (2, 0xf620, 0x9000, 0),
         (2, 0x06d0, 0, 0), (1, 0x06c0, 0, 0)]
    n = 0
    for nw, w0, w1, w2 in x:
        for user in (0, 1):
            c.append(dict(id='X%02d' % n, kind='x', user=user, words=[w0, w1, w2, 0][:nw])); n += 1
    for i, w1 in enumerate((0x4200, 0x0d00, 0x6200, 0x2400, 0x2211, 0x8211)):
        c.append(dict(id='X%02d' % n, kind='x', user=1, words=[0xf000 if i == 3 else 0xf010, w1])); n += 1
    # ---- group S: this bench's own.  `ops` are instruction words run in supervisor state with A0 = the input
    # buffer, A1 = the output buffer, A2 = $11112222, D1 = 6, SFC = 1, DFC = 5; `exp` is the whole expected log record.
    def own(i, what, ops, out, nexc=0, fv=NONE, pc=NONE, at=NONE, inp=(0, 0), t1=False):
        c.append(dict(id=i, kind='own', what=what, ops=ops, inp=inp, t1=t1,
                      exp=dict(nexc=nexc, fv=fv, pc=pc, at=at, out=out)))
    U = 0x55555555
    own('S01', 'PFLUSHA', [0xf000, 0x2400], (U, U, U, U))
    own('S02', 'PFLUSH #5,#7', [0xf000, 0x30f5], (U, U, U, U))
    own('S03', 'PFLUSH #1,#7,(A0)', [0xf010, 0x38f1], (U, U, U, U))
    own('S04', 'PFLUSH D1,#7', [0xf000, 0x30e9], (U, U, U, U))
    own('S05', 'PFLUSH SFC,#7 and PFLUSH DFC,#7,(A0)', [0xf000, 0x30e0, 0xf010, 0x38e1], (U, U, U, U))
    own('S06', 'PLOADR #1,(A0) and PLOADW #1,(A0)', [0xf010, 0x2211, 0xf010, 0x2011], (U, U, U, U))
    # PTEST with the stub: MMUSR = $0400 at every level; with an address register: that register = 0
    own('S07', 'PTESTR #1,(A0),#0; PMOVE MMUSR,(A1)', [0xf010, 0x8211, 0xf011, 0x6200], (0x04005555, U, U, U))
    own('S08', 'PMOVE (A0),MMUSR (0); PTESTW #5,(A0),#7,A2; PMOVE MMUSR,(A1); MOVE.L A2,4(A1)',
        [0xf010, 0x6000, 0xf010, 0x9d55, 0xf011, 0x6200, 0x234a, 0x0004], (0x04005555, 0, U, U))
    # the addressing modes: (d16,A0), (d8,A0,D1.L) with D1 = 6, absolute long, and the full format with a base displacement
    own('S10', 'PMOVE (4,A0),TT0; PMOVE TT0,(8,A1)', [0xf028, 0x0800, 0x0004, 0xf029, 0x0a00, 0x0008], (U, U, 0x12340543, U),
        inp=(0, 0x12347dcb))
    own('S11', 'PMOVE (-2,A0,D1.L),TT1; PMOVE TT1,(6,A1,D1.L)', [0xf030, 0x0c00, 0x18fe, 0xf031, 0x0e00, 0x1806],
        (U, U, U, 0x00ff8107), inp=(0, 0x00ff8107))
    own('S12', 'PMOVE inbuf.L,SRP; PMOVE SRP,outbuf+8.L', [0xf039, 0x4800, ('L', 'inbuf'), 0xf039, 0x4a00, ('L', 'outbuf+8')],
        (U, U, 0x80000002, 0xcafe0000), inp=(0x80000002, 0xcafe0000))
    own('S13', 'PMOVE (bd.W,A0,D1.L*2),CRP (full format); PMOVE CRP,(A1)', [0xf030, 0x4c00, 0x1b20, 0xfff4, 0xf011, 0x4e00],
        (0x7fff0003, 0x00012340, U, U), inp=(0x7fff0003, 0x00012340))
    # FD: the same registers, nothing else to see with the stub
    own('S14', 'PMOVEFD (A0),TC; PMOVE TC,(A1)', [0xf010, 0x4100, 0xf011, 0x4200], (0x00c07760, U, U, U), inp=(0x00c07760, 0))
    # the configuration exception under T1: its frame of format $2 (the PC is the next instruction's), and the trace
    # exception behind it: two exceptions (MMU_SPEC 4.2; the 68020's rule for an instruction that traps under trace)
    own('S20', 'PMOVE (A0),CRP with DT = 0, traced', [0xf010, 0x4c00], (U, U, U, U), nexc=2, fv=0x20e0, pc=4, at=0,
        inp=(0x12340000, 0), t1=True)
    return c


def gen(path):
    o = []
    A = o.append
    A('''| generated by tb/mmu_rx/rx_prog.py -- do not edit
        .equ    LOGA,   0x08020000
        .text
        .globl  run
run:    movem.l %d2-%d7/%a2-%a6,-(%sp)
        move.l  %sp,savesp
        lea     LOGA,%a6
        move.w  #0x2700,%sr
        lea     vtab,%a0
        move.w  #255,%d0
        lea     h_any,%a1
1:      move.l  %a1,(%a0)+
        dbra    %d0,1b
        lea     vtab,%a0
        movec   %a0,%vbr
        lea     ustack,%a0
        move.l  %a0,%usp
        moveq   #1,%d0
        movec   %d0,%sfc
        moveq   #5,%d0
        movec   %d0,%dfc
''')
    cs = cases()
    for n, c in enumerate(cs):
        k = c['kind']
        A('| ---- %s' % c['id'])
        A('        move.l  #res_%d,resume' % n)
        A('        clr.l   nexc')
        A('        moveq   #-1,%d0')
        A('        move.l  %d0,fv')
        A('        move.l  %d0,epc')
        A('        move.l  %d0,eat')
        A('        lea     outbuf,%a1')
        for i in range(4): A('        move.l  #0x55555555,%d(%%a1)' % (4 * i))
        A('        lea     inbuf,%a0')
        if k in ('rw32', 'rw64'):
            v = c['v'] if k == 'rw64' else (c['v'], 0)
            A('        move.l  #0x%08x,(%%a0)' % v[0]); A('        move.l  #0x%08x,4(%%a0)' % v[1])
            A('slot_%d: .word 0xf010,0x%04x' % (n, c['reg']))
            A('        .word 0xf011,0x%04x' % (c['reg'] | 0x200))
            if c.get('tcoff'):                       # leave TC as the next case expects to find it: E clear
                A('        clr.l   (%a0)'); A('        .word 0xf010,0x4000')
        elif k == 'psr':
            A('        move.l  #0xffff0000,(%a0)'); A('        clr.l   4(%a0)')
            A('slot_%d: .word 0xf010,0x6000' % n)
            A('        .word 0xf011,0x6200')
            A('        addq.l  #4,%a0'); A('        addq.l  #4,%a1')
            A('        .word 0xf010,0x6000'); A('        .word 0xf011,0x6200')
        elif k == 'cacr':
            A('slot_%d: moveq   #-1,%%d0' % n)
            A('        movec   %d0,%cacr'); A('        movec   %cacr,%d0'); A('        move.l  %d0,(%a1)')
            A('        move.l  #0x0808,%d0')
            A('        movec   %d0,%cacr'); A('        movec   %cacr,%d0'); A('        move.l  %d0,4(%a1)')
        elif k == 'caar':
            A('slot_%d: movec   %%caar,%%d0' % n); A('        move.l  %d0,(%a1)')
            A('        moveq   #-1,%d0'); A('        movec   %d0,%caar'); A('        movec   %caar,%d0'); A('        move.l  %d0,4(%a1)')
            A('        move.l  (%a1),%d0'); A('        movec   %d0,%caar')
        elif k == 'x':
            A('        lea     zbuf,%a0'); A('        lea     8(%a0),%a1'); A('        moveq   #0,%d0')
            if c['user']:
                A('        clr.w   -(%sp)'); A('        pea     slot_%d' % n); A('        clr.w   -(%sp)'); A('        rte')
            A('slot_%d: .word %s' % (n, ','.join('0x%04x' % w for w in c['words'])))
            if c['user']: A('        trap    #15')
        else:
            A('        move.l  #0x%08x,(%%a0)' % c['inp'][0]); A('        move.l  #0x%08x,4(%%a0)' % c['inp'][1])
            A('        movea.l #0x11112222,%a2'); A('        moveq   #6,%d1')
            if c['t1']:
                A('        clr.w   -(%sp)'); A('        pea     slot_%d' % n); A('        move.w  #0xa700,-(%sp)'); A('        rte')
            A('slot_%d:' % n)
            for w in c['ops']:
                A('        .long   %s' % w[1] if isinstance(w, tuple) else '        .word   0x%04x' % w)
            if c['t1']: A('        move.w  #0x2700,%sr')
        A('res_%d: move.l  #0xCA5E0000+%d,(%%a6)+' % (n, n))
        A('        move.l  nexc,(%a6)+')
        A('        move.l  fv,(%a6)+')
        for v in ('epc', 'eat'):
            A('        move.l  %s,%%d0' % v); A('        sub.l   #slot_%d,%%d0' % n); A('        move.l  %d0,(%a6)+')
        A('        lea     outbuf,%a1')
        for i in range(4): A('        move.l  (%a1)+,(%a6)+')
    A('''
        move.l  %a6,%d0
        sub.l   #LOGA,%d0
        move.l  savesp,%sp
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| every exception: count it; of the first one that is not a trace exception keep the format and vector word, the
| stacked PC and the long word behind them (the instruction address of a frame of format $2).  A frame of format
| $2 returns (the instruction is over); any other goes on behind the case, in supervisor state.
| (An instruction that takes its own exception under T1: the trace exception is processed at once behind it, so
| its handler runs first and returns into the other one, as on the 68020.)
h_any:  addq.l  #1,nexc
        move.w  6(%sp),%d7
        andi.w  #0x0fff,%d7
        cmpi.w  #0x0024,%d7
        beq.s   1f
        tst.l   fv
        bpl.s   1f
        clr.w   fv
        move.w  6(%sp),fv+2
        move.l  2(%sp),epc
        move.l  8(%sp),eat
1:      move.w  6(%sp),%d7
        andi.w  #0xf000,%d7
        cmpi.w  #0x2000,%d7
        bne.s   2f
        andi.w  #0x3fff,(%sp)
        rte
2:      move.l  savesp,%sp
        movea.l resume,%a5
        jmp     (%a5)

        .data
        .balign 4
savesp: .long   0
resume: .long   0
nexc:   .long   0
fv:     .long   0
epc:    .long   0
eat:    .long   0
inbuf:  .long   0,0,0,0
outbuf: .long   0,0,0,0
zbuf:   .fill   32,1,0
        .bss
        .balign 4
vtab:   .space  1024
        .space  512
ustack: .space  4
''')
    with open(path, 'w') as f:
        f.write('\n'.join(o))


def read_log(path):
    """The core's log: one record of nine long words for each case."""
    v = []
    d0 = None
    for l in open(path):
        m = re.match(r'([0-9a-f]{3,4}): ([0-9a-f]{8})$', l.strip())
        if m: v.append(int(m.group(2), 16))
        m = re.match(r'd0=([0-9a-f]{8})', l)
        if m: d0 = int(m.group(1), 16)
    cs = cases()
    if d0 != 36 * len(cs) or len(v) != 9 * len(cs):
        raise SystemExit('FAIL: the log has %d long words (d0=%s), %d cases want %d' % (len(v), d0, len(cs), 9 * len(cs)))
    recs = []
    for n, c in enumerate(cs):
        r = v[9 * n:9 * n + 9]
        if r[0] != 0xCA5E0000 + n:
            raise SystemExit('FAIL: record %d begins with %08x' % (n, r[0]))
        recs.append(dict(nexc=r[1], fv=r[2], pc=r[3], at=r[4], out=tuple(r[5:9])))
    return cs, recs


def off(s):
    """'slot+$04' -> 4"""
    m = re.match(r'slot\+\$([0-9A-F]+)$', s or '')
    return int(m.group(1), 16) if m else None


def judge(c, got, chip):
    """Differences between the core's record and what the chip recorded for the case (a list of texts)."""
    import test_chip
    d = []
    if c['kind'] == 'own':
        e = c['exp']
        for k in ('nexc', 'fv', 'pc', 'at', 'out'):
            if k in ('pc', 'at') and e['fv'] == NONE:
                continue                    # (no exception: nothing was stacked)
            if got[k] != e[k]:
                d.append('%s: core %s, expected %s' % (k, fmt(got[k]), fmt(e[k])))
        return d
    if c['id'] not in chip:
        return ['the chip has no line for this case']
    w = test_chip.parse(chip[c['id']])
    k = c['kind']
    # the exceptions: how many, and the first one's frame
    wn = w.get('nexc', 0)
    if got['nexc'] != wn:
        d.append('exceptions: core %d, chip %d' % (got['nexc'], wn))
    if w['exc']:
        f = w['exc'][0]
        if got['fv'] != f['fv']: d.append('frame: core %04X, chip %04X' % (got['fv'] & 0xFFFF, f['fv']))
        if got['pc'] != off(f['pc']): d.append('stacked PC: core slot+$%X, chip %s' % (got['pc'], f['pc']))
        if f['at'] is not None and got['at'] != off(f['at']): d.append('instruction address: core slot+$%X, chip %s' % (got['at'], f['at']))
    elif got['fv'] != NONE:
        d.append('frame: core %04X, chip none' % (got['fv'] & 0xFFFF))
    # the values
    if k == 'rw32':
        if '%08X' % got['out'][0] != w['read']: d.append('read: core %08X, chip %s' % (got['out'][0], w['read']))
    elif k == 'rw64':
        g = '%08X_%08X' % got['out'][:2]
        if g != w['read']: d.append('read: core %s, chip %s' % (g, w['read']))
    elif k == 'psr':
        g = [got['out'][0] >> 16, got['out'][1] >> 16]
        if g != w['vals']: d.append('read: core %04X and %04X, chip %04X and %04X' % (g[0], g[1], w['vals'][0], w['vals'][1]))
    elif k == 'cacr':
        g = ['%08X' % got['out'][0], '%08X' % got['out'][1]]
        if g != w['read2']: d.append('read: core %s and %s, chip %s and %s' % (g[0], g[1], w['read2'][0], w['read2'][1]))
    elif k == 'caar':
        # (what the register held before is the machine as it was found: not compared)
        if '%08X' % got['out'][1] != w['read']: d.append('read: core %08X, chip %s' % (got['out'][1], w['read']))
    return d


def fmt(v):
    return ' '.join('%08X' % x for x in v) if isinstance(v, tuple) else ('%X' % v)


def check(logpath, chippath, quiet=False):
    import test_chip
    chip = test_chip.lines(chippath)
    cs, recs = read_log(logpath)
    bad = []
    for c, r in zip(cs, recs):
        d = judge(c, r, chip)
        if d:
            bad.append((c['id'], d))
    if not quiet:
        for i, d in bad:
            print('DIFF %s: %s' % (i, '; '.join(d)))
        n = {g: sum(1 for c in cs if c['id'][0] == g) for g in 'RXS'}
        print('%s: %d cases (R %d, X %d against the chip\'s lines; S %d against the specification and the stub), %d differ'
              % ('FAIL' if bad else 'PASS', len(cs), n['R'], n['X'], n['S'], len(bad)))
    return cs, recs, bad


def mutants(logpath, chippath):
    """Every field the comparison reads, changed in turn in the core's log, must be reported for its case."""
    import test_chip
    chip = test_chip.lines(chippath)
    cs, recs = read_log(logpath)
    n = miss = 0
    for c, r in zip(cs, recs):
        if judge(c, r, chip):
            raise SystemExit('FAIL: the log differs already (%s); run check first' % c['id'])
        muts = [('nexc', r['nexc'] ^ 1), ('fv', r['fv'] ^ 0x4)]
        if r['fv'] != NONE:
            muts.append(('pc', r['pc'] ^ 2))
            if r['fv'] >> 12 == 2: muts.append(('at', r['at'] ^ 2))
        used = {'rw32': 1, 'rw64': 2, 'psr': 2, 'cacr': 2, 'caar': 0, 'x': 0, 'own': 4}[c['kind']]
        for i in range(used):
            muts.append(('out%d' % i, None))
        if c['kind'] == 'caar': muts.append(('out1', None))
        for name, v in muts:
            m = dict(r)
            if name.startswith('out'):
                i = int(name[3:]); o = list(r['out']); o[i] ^= 0x00010000; m['out'] = tuple(o)
            else:
                m[name] = v
            n += 1
            if not judge(c, m, chip):
                miss += 1
                print('NOT NOTICED: %s with %s changed' % (c['id'], name))
    print('%s: %d changed logs, %d not noticed' % ('FAIL' if miss else 'PASS', n, miss))
    return miss


if __name__ == '__main__':
    a = sys.argv[1:]
    chippath = CHIP
    if '--chip' in a:
        i = a.index('--chip'); chippath = a[i + 1]; del a[i:i + 2]
    if a[:1] == ['gen']:
        gen(a[1])
    elif a[:1] == ['check']:
        sys.exit(1 if check(a[1], chippath)[2] else 0)
    elif a[:1] == ['mutants']:
        sys.exit(1 if mutants(a[1], chippath) else 0)
    else:
        sys.exit(__doc__)
