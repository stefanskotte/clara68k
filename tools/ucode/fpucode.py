#!/usr/bin/env python3
"""Microcode of the FPU (rtl/cr_fpu.v): writes fpu_ucode.hex, fpu_fields.vh and fpu_rf.hex.

Session A10, part 2, from docs/FPU_ARCH.md sections 3 and 10.  usage: fpucode.py [output directory, default rtl/gen]

A micro-word acts in one clock.  The memory that holds them is read into its own register and then into the
word register, so the address given in clock k names the word that acts in clock k + 2: **a jump in clock k has one
delay slot**, the word of clock k + 1, which always acts.
"""
import os, sys

WIDTH, DEPTH = 72, 1024
FIELDS = [                     # name, bits
    ('NEXT', 10), ('JC', 4),    # jump target and condition (J_*)
    ('END', 1),                 # the core may go on (the rest of the program still runs)
    ('LDB', 1), ('LDA', 1),     # operand registers from the register file (B: or from the format input)
    ('WBB', 1), ('WBA', 1),     # ... or from the normalised result N
    ('IABS', 1),                # integer operand: sign and magnitude
    ('CMP', 1),                 # compare magnitudes
    ('SH1', 1), ('SIN', 2), ('CNT', 3), ('SH2', 1),
    ('EN', 2),                  # what eN becomes
    ('ADD', 1), ('XSEL', 3), ('YEN', 1), ('ER', 3),
    ('LZ', 1), ('MGO', 1), ('MDIG', 2),
    ('RND1', 1), ('RND2', 1), ('NORUP', 1), ('UNFL', 1),
    ('WR', 1), ('SPEC', 1), ('CC', 1), ('OUT', 1), ('CTL', 1),
    ('RADR', 1), ('RAC', 9),    # register file address from the word (constants, temporaries)
]
CODES = dict(
    J=['NONE', 'ALWAYS', 'SLOW', 'SLOWB', 'TINY', 'SPECIAL', 'SPECB', 'PRECX', 'INTF'],
    SIN=['B', 'SMALL', 'R', 'N'],          # what is shifted (SMALL: the operand with the smaller magnitude)
    CNT=['DIFF', 'LZ', 'TINY', 'TOP', 'ZERO'],   # by how much: exponent difference, leading zeros, below the range, 0 or 1 by R's top bit
    EN=['HOLD', 'B', 'NORM', 'MIN'],
    XS=['A', 'B', 'Q', 'ACC', 'BIG'],
    ER=['A', 'B', 'N', 'MUL', 'BIG'],
)
OFF = {}
_o = 0
for n, w in FIELDS: OFF[n] = (_o, w); _o += w
assert _o <= WIDTH, _o
VAL = {k + '_' + n: i for k, l in CODES.items() for i, n in enumerate(l)}

prog, labels, entries = [], {}, {}
def L(n): assert n not in labels, n; labels[n] = len(prog)
def w(jump=None, to=None, **f): prog.append((jump, to, f))
def j(c): return VAL['J_' + c]

def fixup(x):
    """Operand x (A or B) normalised; a zero gets the smallest exponent there is."""
    w(ADD=1, XSEL=VAL['XS_' + x], ER=VAL['ER_' + x])
    w(LZ=1)
    w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_LZ'], EN=VAL['EN_NORM'])
    w(SH2=1)
    w(**{'WB' + x: 1})

def finish(p):
    """N and eN hold the result before rounding, loaded one clock ago or more."""
    w('TINY', 'tiny', RND1=1, END=1)
    w(RND2=1)
    w('ALWAYS', 'idle', WR=1)
    w()

def normalise(top=False):
    if not top: w(LZ=1)
    w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_TOP' if top else 'CNT_LZ'], EN=VAL['EN_NORM'])
    w(SH2=1)

def mono(fast):
    """FMOVE, FABS, FNEG: B is loaded."""
    if fast:
        w('SLOWB', 'mono_slow', SH1=1, SIN=VAL['SIN_B'], CNT=VAL['CNT_ZERO'], EN=VAL['EN_B'])
        w(SH2=1)
    else:
        w(SH1=1, SIN=VAL['SIN_B'], CNT=VAL['CNT_ZERO'], EN=VAL['EN_B'])
        w(SH2=1)
    finish('mono')

def add(fast):
    if fast: w('SLOW', 'add_slow', CMP=1)
    else: w(CMP=1)
    w(SH1=1, SIN=VAL['SIN_SMALL'], CNT=VAL['CNT_DIFF'])
    w(SH2=1)
    w(ADD=1, XSEL=VAL['XS_BIG'], YEN=1, ER=VAL['ER_BIG'])
    normalise()
    finish('add')

def mul(fast):
    if fast: w('SLOW', 'mul_slow', MGO=1, MDIG=0)
    else: w(MGO=1, MDIG=0)
    for d in (1, 2, 3): w(MGO=1, MDIG=d)
    for _ in range(3): w()
    w(ADD=1, XSEL=VAL['XS_ACC'], ER=VAL['ER_MUL'])
    normalise(top=fast)
    finish('mul')

L('idle'); w('ALWAYS', 'idle'); w('ALWAYS', 'idle')

OPS = ('mono', 'add', 'mul', 'cmp', 'tst')
# An integer: sign and magnitude first, then normalised as it is loaded.
for o in OPS:
    L('i_' + o)
    w(IABS=1); w(LDB=1)
    w(LDA=1, ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_B'])
    w(LZ=1)
    w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_LZ'], EN=VAL['EN_NORM'])
    w(SH2=1)
    if o == 'mono': finish('mono'); continue
    if o == 'tst': w(WBB=1); w(); w('ALWAYS', 'idle', SPEC=1, END=1); w(); continue
    w(WBB=1)
    if o == 'add': add(True)
    elif o == 'mul': mul(True)
    else: w('SLOW', 'cmp_slow', CMP=1); w(); w('ALWAYS', 'idle', CC=1, END=1); w()
for o in OPS:
    L('m_' + o); L('r_' + o)
    w(LDB=1)
    if o == 'mono': mono(True)
    elif o == 'tst':
        w(); w('ALWAYS', 'idle', SPEC=1, END=1); w()
    else:
        w(LDA=1)
        if o == 'add': add(True)
        elif o == 'mul': mul(True)
        else:                                       # FCMP
            w('SLOW', 'cmp_slow', CMP=1); w(); w('ALWAYS', 'idle', CC=1, END=1); w()

for o in ('mono', 'add', 'mul', 'cmp'):
    L(o + '_slow')
    w('SPECB' if o == 'mono' else 'SPECIAL', 'special'); w()
    if o != 'mono':
        fixup('A')
    fixup('B')
    w()
    if o == 'mono': mono(False)
    elif o == 'add': add(False)
    elif o == 'mul': mul(False)
    else: w(CMP=1); w(); w('ALWAYS', 'idle', CC=1, END=1); w()

L('special'); w('ALWAYS', 'idle', SPEC=1, END=1); w()

# The result is below the range of its precision: shift it right until its exponent is the smallest one, round there,
# and normalise again if the precision is single or double (the register holds extended numbers).
L('tiny')
w(SH1=1, SIN=VAL['SIN_N'], CNT=VAL['CNT_TINY'], EN=VAL['EN_MIN'])
w(SH2=1)
w(RND1=1, UNFL=1)
w(RND2=1)
w('PRECX', 'tinyx', ADD=1, XSEL=VAL['XS_Q'], ER=VAL['ER_N'])
w(LZ=1)
w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_LZ'], EN=VAL['EN_NORM'])
w(SH2=1)
w(RND2=1, NORUP=1, END=1)
w('ALWAYS', 'idle', WR=1); w()
L('tinyx'); w('ALWAYS', 'idle', WR=1, END=1); w()

# FMOVE.X and FMOVE of a control register, outwards: the operand is ready two clocks later
L('outx'); w(LDB=1); w('ALWAYS', 'idle', OUT=1, END=1); w()
L('ctl'); w('ALWAYS', 'idle', CTL=1, END=1); w()

assert len(prog) <= DEPTH
def encode(p):
    jc, to, f = p
    v = 0
    if jc: f = dict(f, NEXT=labels[to], JC=j(jc))
    for n, x in f.items():
        o, width = OFF[n]; assert 0 <= x < 1 << width, (n, x); v |= x << o
    return v

def main():
    d = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'rtl', 'gen')
    words = [encode(p) for p in prog] + [0] * (DEPTH - len(prog))
    with open(os.path.join(d, 'fpu_ucode.hex'), 'w') as f: f.write(''.join('%018x\n' % v for v in words))
    with open(os.path.join(d, 'fpu_rf.hex'), 'w') as f:
        nan = 0x7fff << 72 | ((1 << 64) - 1) << 8                  # FP0 to FP7 after reset (F-8)
        f.write(''.join('%027x\n' % (nan if i < 8 else 0) for i in range(512)))
    with open(os.path.join(d, 'fpu_fields.vh'), 'w') as f:
        f.write('// written by tools/ucode/fpucode.py: do not edit\n')
        for n, (o, width) in OFF.items(): f.write('localparam U_%s = %d;\n' % (n, o))
        for n, v in VAL.items(): f.write('localparam %s = %d;\n' % (n, v))
        for n, a in labels.items(): f.write("localparam [9:0] A_%s = 10'd%d;\n" % (n.upper(), a))
    print('fpu microcode: %d words' % len(prog))
main()
