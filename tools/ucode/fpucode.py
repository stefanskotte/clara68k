#!/usr/bin/env python3
"""Microcode of the FPU (rtl/cr_fpu.v): writes fpu_ucode.hex, fpu_fields.vh and fpu_rf.hex.

Session A10, part 2, from docs/FPU_ARCH.md sections 3 and 10.  usage: fpucode.py [output directory, default rtl/gen]

A micro-word acts in one clock.  The memory that holds them is read into its own register and then into the
word register, so the address given in clock k names the word that acts in clock k + 2: **a jump in clock k has one
delay slot**, the word of clock k + 1, which always acts.
"""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'fpu'))

WIDTH, DEPTH = 72, 1024
FIELDS = [                     # name, bits
    ('NEXT', 10), ('JC', 5),    # jump target and condition (J_*)
    ('END', 1),                 # the core may go on (the rest of the program still runs)
    ('LDB', 1), ('LDA', 1),     # operand registers from the register file (B: or from the format input)
    ('WBB', 1), ('WBA', 1),     # ... or from the normalised result N
    ('IABS', 1),                # integer operand: sign and magnitude
    ('CMP', 1),                 # compare magnitudes
    ('SH1', 1), ('SIN', 3), ('CNT', 3), ('SH2', 1),
    ('EN', 3),                  # what eN becomes
    ('ADD', 1), ('XSEL', 3), ('YEN', 1), ('ER', 3),
    ('LZ', 1), ('MGO', 1), ('MDIG', 2),
    ('RND1', 1), ('RND2', 1), ('NORUP', 1), ('UNFL', 1),
    ('WR', 1), ('SPEC', 1), ('CC', 1), ('OUT', 1), ('CTL', 1),
    ('RADR', 1), ('RAC', 9),    # register file address from the word (constants, temporaries)
    ('T24', 1),                 # FSGLMUL, FSGLDIV: both operands cut to 24 bits
    ('DVLD', 1), ('DVGO', 1),   # divider: start with N; one step more
    ('SUBF', 1),                # subtract, whatever the signs say
    ('IPC', 1),                 # rounding to an integer is over
    ('IEXP', 1), ('ICAP', 1),   # integer operand: the source's exponent; the rounded result, to be stored
    # Some bits mean one thing more where they would be useless.  SUBF: in RND1 and RND2, round to 64 bits; in WR, the rounded
    # result goes to a temporary and the instruction has not ended.  NORUP with SUBF, in RND2 and WR: N goes there as it is, with B's sign.
    # RADR with WR: the address written; with IPC: B comes from the register file from now on.  CTL: what the class says.
]
CODES = dict(
    J=['NONE', 'ALWAYS', 'SLOW', 'SLOWB', 'TINY', 'SPECIAL', 'SPECB', 'PRECX', 'DVW', 'MODA', 'RUP', 'XUN', 'XSL', 'XB', 'XNN', 'MACRO',
       'MEV'],                  # (MEV jumps nowhere: the next macro word is asked for)
    SIN=['B', 'SMALL', 'R', 'N', 'A', 'SP'],    # what is shifted (SMALL: the operand with the smaller magnitude; SP: the NaN that stays)
    CNT=['DIFF', 'LZ', 'TINY', 'TOP', 'ZERO', 'ODD'],   # by how much: exponent difference, leading zeros, below the range, 0 or 1 by R's top bit
    EN=['HOLD', 'B', 'NORM', 'MIN', 'A', 'SCL', 'SP'],     # (SP: that of a NaN)
    XS=['A', 'B', 'Q', 'ACC', 'BIG'],
    ER=['A', 'B', 'N', 'X', 'BIG'],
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

def asis(**f):
    """N on its way into the register file, unchanged; WR or SPEC is the next word"""
    w(RND2=1, NORUP=1, SUBF=1, **f)

def fixup(x):
    """Operand x (A or B) normalised; a zero gets the smallest exponent there is."""
    w(ADD=1, XSEL=VAL['XS_' + x], ER=VAL['ER_' + x])
    w(LZ=1)
    w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_LZ'], EN=VAL['EN_NORM'])
    w(SH2=1)
    w(**{'WB' + x: 1})

def finish():
    """N and eN hold the result before rounding, loaded one clock ago or more.  One copy for all: the word before the last
    one jumps there if it has no other jump, which costs no clock."""
    n = len(prog)
    if 'finish' in labels and prog[-2][0] is prog[-1][0] is None and not {n, n - 1} & set(labels.values()):
        prog[-2] = ('ALWAYS', 'finish', prog[-2][2])
        return
    if 'finish' not in labels: L('finish')
    w('TINY', 'tiny', RND1=1, END=1)
    w(RND2=1)
    w('ALWAYS', 'idle', WR=1)
    w()

def normalise(top=False):
    if not top: w(LZ=1)
    w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_TOP' if top else 'CNT_LZ'], EN=VAL['EN_NORM'])
    w(SH2=1)

def move(x, en, *jump, **f):
    """operand x to N as it is"""
    w(*jump, SH1=1, SIN=VAL['SIN_' + x], CNT=VAL['CNT_ZERO'], EN=VAL['EN_' + en], **f)

# The operations.  Each body starts in the clock after the operands were loaded, and starts there again when the slow way
# has normalised them.  `slow` in the first word asks whether that is needed.
TWO = ('add', 'mul', 'smul', 'cmp', 'div', 'mod', 'scale')          # operations with two operands
def body(o):
    slow = ('SLOW' if o in TWO else 'SLOWB', o + '_slow')
    if o == 'mono':                                                 # FMOVE, FABS, FNEG
        move('B', 'B', *slow); w(SH2=1); finish()
    elif o == 'add':
        w(*slow, CMP=1)
        w(SH1=1, SIN=VAL['SIN_SMALL'], CNT=VAL['CNT_DIFF'])
        w(SH2=1)
        w(ADD=1, XSEL=VAL['XS_BIG'], YEN=1, ER=VAL['ER_BIG'])
        normalise(); finish()
    elif o in ('mul', 'smul'):                                      # FSGLMUL: 24 bits of each, two rows
        if o == 'mul': w(*slow, MGO=1, MDIG=0); w(MGO=1, MDIG=1)
        else: w(*slow, T24=1)
        for d in (2, 3): w(MGO=1, MDIG=d)
        for _ in range(3): w()
        w(ADD=1, XSEL=VAL['XS_ACC'], ER=VAL['ER_X'])
        normalise(top=True); finish()
    elif o == 'cmp':
        w(*slow, CMP=1); w(); w('ALWAYS', 'idle', CC=1, END=1); w()
    elif o == 'tst':
        w(); w('ALWAYS', 'idle', SPEC=1, END=1); w()                # (nothing is written: the operand need not move)
    elif o == 'div':                                                # FDIV, FSGLDIV
        move('A', 'HOLD', *slow, CMP=1, T24=1); w(SH2=1)
        divider()
        w(ADD=1, XSEL=VAL['XS_ACC'], ER=VAL['ER_X'])
        normalise(top=True); finish()
    elif o == 'sqrt':                                               # the argument between 1/4 and 1, with an even exponent
        w(*slow, SH1=1, SIN=VAL['SIN_B'], CNT=VAL['CNT_ODD']); w(SH2=1)
        divider()
        w(ADD=1, XSEL=VAL['XS_ACC'], ER=VAL['ER_X'])
        normalise(top=True); finish()
    elif o == 'mod':                                                # FMOD, FREM
        move('A', 'A', *slow, CMP=1); w(SH2=1)
        divider('MODA', 'mod_a')
        w(ADD=1, XSEL=VAL['XS_ACC'], ER=VAL['ER_X'], DVGO=1)        # (the step for FREM: is it more than half?)
        w(LZ=1)
        w('RUP', 'mod_up', SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_LZ'], EN=VAL['EN_NORM'])
        w(SH2=1)
        finish()
        L('mod_up')                                                 # the next multiple is nearer: divisor less remainder
        w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_ZERO']); w(SH2=1)
        w(ADD=1, XSEL=VAL['XS_B'], YEN=1, SUBF=1, ER=VAL['ER_B'])
        normalise(); finish()
        L('mod_a'); finish()                                        # the destination is its own remainder: it is in N
    elif o == 'scale':                                              # FSCALE: the source cut to an integer, added to the exponent
        move('B', 'B', *slow); w(SH2=1)
        w(SH1=1, SIN=VAL['SIN_N'], CNT=VAL['CNT_TINY'], IPC=1); w(SH2=1)
        w()
        move('A', 'SCL'); w(SH2=1); finish()
    elif o == 'int':                                                # FINT, FINTRZ
        move('B', 'B', *slow); w(SH2=1)
        w('TINY', 'int_sh'); w()
        w(IPC=1); w(RND2=1, NORUP=1); w(IABS=1, ICAP=1); finish()   # it is one already
        L('int_sh')
        to_integer()
        w(ADD=1, XSEL=VAL['XS_Q'], ER=VAL['ER_N'], IPC=1, IABS=1, ICAP=1)         # (the integer itself: a macro program looks at it)
        normalise(); finish()
    elif o == 'gexp':                                               # FGETEXP: the exponent as an integer
        w(*slow, RADR=1, RAC=ONE); w()
        w(LDA=1); w(CMP=1); w(IABS=1, IEXP=1); w(LDB=1)
        w(ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_B'])
        normalise(); finish()
    elif o == 'gman':                                               # FGETMAN: the mantissa with the exponent of 1
        w(*slow, RADR=1, RAC=ONE); w()
        w(LDA=1); move('B', 'A'); w(SH2=1); finish()
    elif o == 'tran':                                               # a transcendental function: the argument to TX, the macro program goes on
        move('B', 'B', *slow); L('tran_go'); w(SH2=1); asis()
        w('MACRO', 'idle', WR=1, SUBF=1, NORUP=1, RADR=1, RAC=TX); w()
    else: assert 0, o

def divider(*jump):
    """what is to be divided is in N; the result is there for the word after this"""
    w(DVLD=1) if not jump else w(*jump, DVLD=1)
    for i in (0, 1):                                                # (a loop of one word: it jumps to itself, and so does its slot)
        L('dv%d' % len(prog)); w('DVW', 'dv%d' % (len(prog) if i else len(prog) + 1))

def to_integer():
    w(SH1=1, SIN=VAL['SIN_N'], CNT=VAL['CNT_TINY'], EN=VAL['EN_MIN'])
    w(SH2=1)
    w(RND1=1)
    w(RND2=1)

# The register file above FP7: 1.0; the exceptional operand; what FP0 to FP7 hold after a reset; a temporary; 2^-$6000 and 2^$6000
# as exponents to be added (each with the bias that a product takes off again)
ONE, XOP, XNAN, XTMP, XDOWN, XUP, XI63 = range(16, 23)         # (XI63: the exponent of an integer of 64 bits)
import fpmacro
TX, TA = fpmacro.SYM['TX'], fpmacro.SYM['TA']                                             # the argument of a transcendental function; the constants and tables of those are there
# FMOVECR's constants stand in a page of 128 words, at their offsets (F-24, as the owner's 68882 has them: fpu_model.py).  Where the
# manual names none the chip's ROM holds a pattern, which is loaded as it is by FMOVEM's program (rtl/cr_fpu.v, `ncrp`): its word here
# is the pattern, with the last bit set where the chip sets NAN in the condition codes.  Offsets $40 to $7F take line F in the core.
CONST = 128
def number(v):
    """v = mantissa x 2^exponent as a word of the register file: 72 bits, the last one 1 if something is cut off"""
    m, e = v; n = m.bit_length() - 72
    m = m << -n if n <= 0 else m >> n | (m & (1 << n) - 1 != 0)
    return (e + n + 71 + 16383) << 72 | m
def fmovecr_constants():
    import fpu_model
    return dict(fpu_model.CONSTANTS), {k: (v >> 64) << 72 | (v & (1 << 64) - 1) << 8 | (cc & 1) for k, (v, cc) in fpu_model.PATTERNS.items() if v}
CONSTANTS, PATTERNS = fmovecr_constants()

L('idle'); w('ALWAYS', 'idle'); w('ALWAYS', 'idle')

# **Where a command starts** is made of its own bits (ent_c in rtl/cr_fpu.v), two words for each:
#   TABLE + 2 x operation code           from a register, or a memory operand that is not an integer
#   TABLE + 128 + 2 x operation code     an integer operand
#   OTHER + 2 x index                    the other classes (the list at the end)
# The first word also jumps to the rest; the second one is its delay slot.
TABLE, OTHER, MTAB = 768, 736, 704                 # (MTAB + 2 x number: the routines that a macro word asks for by number)
table = {}
CODE = dict(tran=tuple(fpmacro.entry), mono=(0x00, 0x18, 0x1A, 0x1B), int=(0x01, 0x03), sqrt=(0x04, 0x05), gexp=(0x1E,), gman=(0x1F,), div=(0x20, 0x24), mod=(0x21, 0x25),
            add=(0x22, *range(0x28, 0x30)), mul=(0x23,), scale=(0x26,), smul=(0x27,), cmp=(0x38, 0x39, 0x3C, 0x3D), tst=(0x3A, 0x3B, 0x3E, 0x3F))     # (the redundant codes: F-4)
def enter(at, first, second, to):
    """two words at a fixed address: the first one jumps to `to`"""
    assert first[0] is None and at not in table and at + 1 not in table, at
    table[at], table[at + 1] = ('ALWAYS', to, first[2]), second

OPS = ('mono', 'add', 'mul', 'cmp', 'tst', 'div', 'smul', 'mod', 'scale', 'sqrt', 'int', 'gexp', 'gman', 'tran')
for o in OPS:
    n = len(prog); L('b_' + o); body(o)
    if o not in TWO: labels['b1_' + o] = n + 1
    for c in CODE[o]: enter(TABLE + 2 * c, (None, None, dict(LDB=1)), (None, None, dict(LDA=1)) if o in TWO else prog[n], ('b_' if o in TWO else 'b1_') + o)
# An integer: sign and magnitude first, then normalised as it is loaded.  The common ones go straight on.
for o in OPS:
    L('i_' + o)
    for c in CODE[o]: enter(TABLE + 128 + 2 * c, (None, None, dict(IABS=1)), (None, None, dict(LDB=1)), 'i_' + o)
    w(LDA=1, ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_B'])
    w(LZ=1)
    w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_LZ'], EN=VAL['EN_NORM'])
    if o == 'mono': w(SH2=1); finish()
    else: w('ALWAYS', 'b_' + o, SH2=1); w(WBB=1)

# Operands that are not normalised, infinities, NaNs, and zeros where they are special.
for o in OPS:
    if o == 'tst': continue
    L(o + '_slow')
    if o == 'tran': w('SPECB', 'tran_go'); move('B', 'B')           # (infinities and NaNs are the macro program's business)
    else: w('SPECIAL' if o in TWO else 'SPECB', 'special'); w()
    if o in TWO: fixup('A')
    if o == 'mod': w('SPECB', 'mod_inf'); w()                       # (an infinite source)
    fixup('B')
    w('ALWAYS', 'b_' + o); w()

L('mod_inf'); move('A', 'A'); w(SH2=1); finish()

def special(): w(SH1=1, SIN=VAL['SIN_SP'], CNT=VAL['CNT_ZERO'], EN=VAL['EN_SP'])          # (a NaN; for the others it does not matter)
L('special'); special(); w(SH2=1, END=1); asis(); w('ALWAYS', 'idle', SPEC=1); w()

# The result is below the range of its precision: shift it right until its exponent is the smallest one and round there.
# It stays as it is then, unnormalised, also if the precision is single or double (F-15, as the chip: $3F81 or $3C01
# with the denormalised mantissa, a zero too).
L('tiny')
w('XUN', 'tiny_x', RND1=1, SUBF=1); w(RND2=1, SUBF=1)            # (for the exceptional operand)
L('tiny2')
w(SH1=1, SIN=VAL['SIN_N'], CNT=VAL['CNT_TINY'], EN=VAL['EN_MIN'])
w(SH2=1)
w(RND1=1, UNFL=1)
w(RND2=1)
w(ADD=1, XSEL=VAL['XS_Q'], ER=VAL['ER_N'])
w(LZ=1)                                                             # (is it zero?)
w(WR=1); w('ALWAYS', 'idle', END=1); w()

# FMOVE to an EA in the formats S and D: rounded as a result is, but a number below the range stays as it is.
L('outs'); w(LDB=1)
L('b_outs')
move('B', 'B', 'SLOWB', 'outs_slow'); w(SH2=1)
w('TINY', 'tiny', RND1=1); w(RND2=1)
L('outs_w'); w(WR=1); w('ALWAYS', 'idle', END=1); w()
L('outs_slow')
w('SPECB', 'outs_sp'); w()
fixup('B')
w('ALWAYS', 'b_outs'); w()
L('outs_sp'); special(); w(SH2=1); asis(); w(SPEC=1); w('ALWAYS', 'idle', END=1); w()

# ... in the formats B, W and L
L('outi'); w(LDB=1)
L('b_outi')
move('B', 'B', 'SLOWB', 'outi_slow'); w(SH2=1)
w('TINY', 'outi_sh'); w()
w('ALWAYS', 'outi_r'); w()
L('outi_sh')
w(SH1=1, SIN=VAL['SIN_N'], CNT=VAL['CNT_TINY'], EN=VAL['EN_MIN']); w(SH2=1)
L('outi_r')
w(RND1=1); w(RND2=1)
w('ALWAYS', 'outs_w', IABS=1, ICAP=1); w()
L('outi_slow')
w('SPECB', 'outs_w'); w()
fixup('B')
w('ALWAYS', 'b_outi'); w()

# FMOVE.X and FMOVE of a control register, outwards: the operand is ready two clocks later
# (a number that is not normalised, or a zero with an exponent, which only FMOVEM can have put there, is set right first)
L('outx'); w(LDB=1); w('XNN', 'outx_s', OUT=1, END=1); w(); w('ALWAYS', 'idle'); w()
L('outx_s'); w(ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_B']); w(LZ=1)
w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_LZ'], EN=VAL['EN_NORM']); w(SH2=1)
w('TINY', 'outx_t', WBB=1); w()
L('outx_e'); w('ALWAYS', 'idle', OUT=1, END=1); w()
L('outx_t'); w(SH1=1, SIN=VAL['SIN_N'], CNT=VAL['CNT_TINY'], EN=VAL['EN_MIN']); w(SH2=1)
w('ALWAYS', 'outx_e', WBB=1); w()
L('ctl'); w('ALWAYS', 'idle', CTL=1, END=1); w()

# FMOVEM: every pattern unchanged, no status
L('mmin'); w(LDB=1); move('B', 'B'); w(SH2=1, END=1); asis(); w('ALWAYS', 'idle', WR=1, SUBF=1, NORUP=1); w()
L('mmout'); w(LDB=1); w('ALWAYS', 'idle', END=1); w()

# FSAVE, FRESTORE, reset
def xop(n=False, raw=False, **f):
    """the exceptional operand: B, or what is in N"""
    if not n: move('B', 'B'); w(SH2=1); f['IPC'] = int(not raw)    # (IPC: an infinity's and a zero's other bits become 0; raw: FRESTORE, every bit as
                                                                   #  the frame has it: a wrapped number can have the exponent $7FFF, 19 December 2026)
    asis(); w('ALWAYS', 'idle', WR=1, SUBF=1, NORUP=1, RADR=1, RAC=XOP, END=1, **f); w()
L('xsave'); w(RADR=1, RAC=XOP, IPC=1); w(); w('ALWAYS', 'idle', LDB=1, END=1); w()
L('xload'); w(LDB=1); L('stop'); w('ALWAYS', 'idle', END=1); w()
L('xcom'); xop(raw=True, CTL=1)
L('xnull'); w(RADR=1, RAC=XNAN, IPC=1); w(); w(LDB=1)
move('B', 'B'); w(SH2=1); asis()
for i in range(7): w(WR=1, SUBF=1, NORUP=1, RADR=1, RAC=i)
w('ALWAYS', 'idle', WR=1, SUBF=1, NORUP=1, RADR=1, RAC=7, CTL=1, END=1); w()

# The exceptional operand, after an instruction that ended with an enabled exception (FPU_SPEC.md F-31).
L('x_src')                                                          # SNAN, OPERR, DZ: the source, normalised as far as the format can
w('XSL', 'x_src2', IPC=1); w()
L('x_src1'); xop()
L('x_tsrc'); w(RADR=1, RAC=TX, IPC=1); w(); w(LDB=1)                # (of a transcendental function: it is in TX, normalised)
move('B', 'B'); w(SH2=1); w(); w('TINY', 'x_src3'); w(); w('ALWAYS', 'x_src1'); w()
L('x_src2'); w('XB', 'x_src1'); w()
w(ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_B']); w(LZ=1)
w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_LZ'], EN=VAL['EN_NORM']); w(SH2=1)
w('TINY', 'x_src3'); w()
L('x_n'); xop(n=True)
L('x_src3'); w('ALWAYS', 'x_n', SH1=1, SIN=VAL['SIN_N'], CNT=VAL['CNT_TINY'], EN=VAL['EN_MIN']); w(SH2=1)
# Packed decimal (FPU_SPEC.md F-19 to F-21).  The macro programs PIN and POUT of fpmacro.py do the work; these bring them the
# operand and leave with the result.  In: TX = the last 16 digits, as a binary integer; TA = the first digit and the exponent's, or
# the k-factor.  I_M and B are what goes out.
L('pin'); w(LDB=1, IABS=1); w(RADR=1, RAC=XI63); w('XB', 'pin_x'); w(LDA=1)
w(ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_A']); normalise()
w('ALWAYS', 'pk_i', RND2=1, NORUP=1, SUBF=1, IEXP=1); w(WR=1, SUBF=1, NORUP=1, RADR=1, RAC=TX, LDB=1)
L('outp'); w(LDB=1); w(ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_B']); w('XB', 'outx_e', LZ=1)
w(SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_LZ'], EN=VAL['EN_NORM']); w(SH2=1, IABS=1)
asis(IEXP=1); w(WR=1, SUBF=1, NORUP=1, RADR=1, RAC=TX, LDB=1)
L('pk_i'); w(ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_B']); normalise()
asis(); w('MACRO', 'idle', WR=1, SUBF=1, NORUP=1, RADR=1, RAC=TA); w()
L('pin_x'); move('B', 'B'); w(SH2=1); asis(); w('MACRO', 'idle', WR=1, SUBF=1, NORUP=1, RADR=1, RAC=TX); w()         # (infinity or NaN)
L('put'); w(LDB=1); w(); move('B', 'B'); w(SH2=1); w('TINY', 'put_sh'); w()                                          # the digits as an integer, to B
L('put_e'); w(WBB=1, CC=1); w('ALWAYS', 'idle', END=1); w()
L('put_sh'); w('ALWAYS', 'put_e', SH1=1, SIN=VAL['SIN_N'], CNT=VAL['CNT_TINY'], EN=VAL['EN_MIN']); w(SH2=1)
def biased():
    """the temporary in B times the power of two in A"""
    w(); w(); w(ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_X'])
    w('ALWAYS', 'x_n', SH1=1, SIN=VAL['SIN_R'], CNT=VAL['CNT_TOP'], EN=VAL['EN_NORM']); w(SH2=1)
L('x_ov')                                                           # OVFL: N is still there
w(RND1=1, SUBF=1); w(RND2=1, SUBF=1, RADR=1, RAC=XDOWN); w(WR=1, SUBF=1, RADR=1, RAC=XTMP)
w('ALWAYS', 'x_un1', LDA=1); w(RADR=1, RAC=XTMP, IPC=1)
L('x_un')                                                           # UNFL: `tiny_x` kept it
w(RADR=1, RAC=XUP); w(RADR=1, RAC=XTMP, IPC=1); w(LDA=1); w(LDB=1); biased()
L('x_un1'); w(); w(LDB=1); biased()
L('x_sov'); w(RND1=1); w(RND2=1); w('ALWAYS', 'idle', WR=1, SUBF=1, RADR=1, RAC=XOP, END=1); w()      # the same in a store
L('x_sun'); w(RADR=1, RAC=XTMP, IPC=1); w(); w(LDB=1); xop()
L('x_sx'); w(ADD=1, XSEL=VAL['XS_B'], ER=VAL['ER_B']); normalise(); xop(n=True)                # a denormalised number stored in the format X
L('tiny_x'); w('ALWAYS', 'tiny2', WR=1, SUBF=1, RADR=1, RAC=XTMP); w()

# Polynomials in fixed point (the speed round; tools/ucode/fpmacro.py says what the numbers mean).  A is S, the sum so far, B is u, and
# each macro word brings one coefficient: S = S u + c.  The product's four rows start in the three words after MEV and in the next word's
# first one, which also takes the coefficient into A, because S is in the multiplier's own registers by then; the coefficient goes through
# the shifter into N, the sum through it back into A.  u is read again in every step, which clears the accumulator.  11 clocks a step.
def mrow(): [w(MGO=1, MDIG=d) for d in (0, 1, 2)]
L('hmul'); w(LDA=1); w('MEV', 'idle', LDB=1); mrow()                 # the highest coefficient, as it is; then u
def hstep():
    w(LDA=1, MGO=1, MDIG=3); move('A', 'HOLD'); w(SH2=1); w()
    w(ADD=1, XSEL=VAL['XS_ACC'], YEN=1, ER=VAL['ER_A'])
L('hrn'); hstep(); w('MEV', 'idle', LDB=1, WBA=1, WBB=1); mrow()                    # (WBA and WBB: A from the adder's sum)
L('hrnl'); hstep(); normalise(); w(RND2=1); w('ALWAYS', 'idle', WR=1); w()       # the last one: the sum is a temporary like any other
MROUTINES = (None, 'hmul', 'hrn', 'hrnl')

# the other classes: the first two words of each program stand in the table, the rest where it is
def cut(index, name, base=OTHER):
    n = labels[name]; labels[name + '_2'] = n + 2
    a, b = prog[n], prog[n + 1]
    if a[0] is None: enter(base + 2 * index, a, b, name + '_2')
    else: table[base + 2 * index], table[base + 2 * index + 1] = a, b      # (a program of one word: it goes to `idle` itself)
for i, n in enumerate(('xsave', 'xnull', 'xcom', 'ctl', 'xload', 'pin', 'put', 'mmin', 'outs', 'outi', 'outx', 'outp', 'ctl', 'ctl', 'mmin', 'mmout')):
    if n: cut(i, n)
for i, n in enumerate(MROUTINES):
    if n: cut(i, n, MTAB)
assert len(prog) <= MTAB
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
    for a, p in table.items(): words[a] = encode(p)
    with open(os.path.join(d, 'fpu_ucode.hex'), 'w') as f: f.write(''.join('%018x\n' % v for v in words))
    with open(os.path.join(d, 'fpu_rf.hex'), 'w') as f:
        nan = 0x7fff << 72 | ((1 << 64) - 1) << 8                  # FP0 to FP7 after reset (F-8)
        const = {ONE: 16383 << 72 | 1 << 71, XI63: 16383 + 63 << 72, XNAN: nan, XDOWN: 0x1A000 + 0x3FFF << 72, XUP: 0x6000 + 0x3FFF << 72}
        const.update({CONST + k: number(v) for k, v in CONSTANTS.items()})
        const.update({CONST + k: v for k, v in PATTERNS.items()})
        assert not set(const) & set(fpmacro.RF) and not set(fpmacro.RF) & set(range(CONST, CONST + 128)), 'two numbers at one address'
        const.update({k: fpmacro.word(v) for k, v in fpmacro.RF.items()})
        f.write(''.join('%023x\n' % (nan if i < 8 else const.get(i, 0)) for i in range(1024)))
    with open(os.path.join(d, 'fpu_fields.vh'), 'w') as f:
        f.write('// written by tools/ucode/fpucode.py: do not edit\n')
        for n, (o, width) in OFF.items(): f.write('localparam U_%s = %d;\n' % (n, o))
        for n, v in VAL.items(): f.write('localparam %s = %d;\n' % (n, v))
        for n, a in labels.items(): f.write("localparam [9:0] A_%s = 10'd%d;\n" % (n.upper(), a))
        # where an instruction ends, by the word's address: a word is known by that a clock before it acts (the ROM's own output comes late)
        # bit 0: the word has END (and does not go on by J_XNN); 1: it goes on if the result is below the range (J_TINY);
        # 2: a word that writes FPSR may still follow it (it is not such a word itself)
        f.write('function [2:0] uend(input [9:0] a);\n    case (a)\n')
        fld = lambda v, n: v >> OFF[n][0] & (1 << OFF[n][1]) - 1
        for a_, v in enumerate(words):
            if fld(v, 'END') and fld(v, 'JC') != VAL['J_XNN']:
                f.write("        10'd%d: uend = 3'b%d%d1;\n" % (a_, not (fld(v, 'CC') or fld(v, 'SPEC') or fld(v, 'WR')), fld(v, 'JC') == VAL['J_TINY']))
        f.write("        default: uend = 3'b100;\n    endcase\nendfunction\n")
    with open(os.path.join(d, 'fpu_macro.hex'), 'w') as f: f.write(''.join('%09x\n' % v for v in fpmacro.words()))
    print('fpu microcode: %d words, %d below %d and the entries; %d macro words' % (len(prog) + len(table), len(prog), OTHER, len(fpmacro.prog)))
main()
