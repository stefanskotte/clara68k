#!/usr/bin/env python3
"""Microcode generator for the clean-room 68020 core (session S3 skeleton).

Original work for this project, written from docs/SPEC.md and docs/ARCH.md.
It is the single definition of the micro-word layout.  It writes, into
rtl/gen/:

  ufields.vh    bit positions and code values, included by rtl/cr68020.v
  predecode.vh  the early decode (EA kind and size per opcode row)
  erom.hex      entry ROM: 1024 rows (opcode bits 15-6) of 90 bits
  from.hex      flow ROM: 1024 words of 72 bits
  prom.hex      row class ROM (see write_set)
  erom_fpu.hex, from_fpu.hex, prom_fpu.hex   the same three for a core with the FPU (docs/FPU_ARCH.md
                section 10); the two .vh files are common to both

Only a starter set of instructions has microcode in S3; every other row
enters the illegal-instruction sequence.  S4 fills the tables in.
"""
import os, sys, tempfile

# ------------------------------------------------------------------ layout
FIELDS = [  # name, lsb, width
    ('ra', 0, 4), ('rb', 4, 4), ('wa', 8, 4), ('we', 12, 1),
    ('asel', 13, 2), ('bsel', 15, 3), ('src', 18, 4), ('k', 22, 6),
    ('binv', 28, 1), ('cin', 29, 2), ('fn', 31, 3),
    ('sz', 34, 2), ('fl', 36, 4),
    ('bus', 40, 2), ('mar', 42, 2), ('dsel', 44, 2),
    ('cons', 46, 2), ('sp', 48, 5),
    ('last', 53, 1), ('next', 54, 10), ('disp', 64, 3), ('cond', 67, 5),
    # entry-only bits (entry ROM is 90 bits wide)
    ('vclass', 72, 5), ('aan', 77, 1), ('adn', 78, 1), ('amem', 79, 1),
    ('aimm', 80, 1), ('priv', 81, 1), ('am', 82, 1), ('m6', 83, 6),
    ('ear', 89, 1), ('pfx', 90, 2),
]
FPOS = {n: (l, w) for n, l, w in FIELDS}
UW, EW = 72, 92

CODES = {
    'ra': dict(RX_D=0, RX_A=1, RY_EA=2, RY_D=3, RY_A=4, EW_R=5, EW_D12=6, EW_D0=7,
               IRD_R=8, SP=9, MOVEM=10, KREG=11, T0=12, T1=13, ZERO=14, T2=15),
    'asel': dict(RFA=0, SPC=1, MAR=2, DIN=3),
    'bsel': dict(RFB=0, RFB_S16=1, IMM=2, XBUS=3, DIN=4, XS=5, RFB_S8=6, ZERO=7),
    'imm': dict(Q16S=0, Q32=1, IR8S=2, Q8S=3, QUICK=4, SIZE=5, K=6, ONEHOT=7, BRD=8, Q16Z=9, ZERO=10,
                CC=11, C80=12, C2000=13, UNDO0=14, UNDO1=15),
    'xbus': dict(PLO=0, PHI=1, SHRES=2, DQ=3, DREM=4, SR=5, IPC=6, VECA=7, FMTVEC=8,
                 BCD=9, CTL=10, SSW=11, MMASK=12, CCR=13, IACK=14, MISC=15),
    'cin': dict(ZERO=0, ONE=1, X=2, NX=3),
    'fn': dict(SUM=0, AND=4, OR=5, XOR=6, PASSB=7),
    'sz': dict(B=0, W=1, L=2, ISZ=3),
    'fl': dict(NONE=0, LOGIC=1, ADD=2, SUB=3, CMP=4, ADDX=5, SUBX=6, BITZ=7, LOGICD=8,
               SHIFT=9, MUL=10, CCRW=11, BCD=12, DIVOV=13, ROX=14, ZS=15),
    'bus': dict(NONE=0, READ=1, WRITE=2, RMWRD=3),
    'mar': dict(HOLD=0, ALU=1, A=2),
    'dsel': dict(RES=0, RFB=1, DIN=2, RPC=3),
    'cons': dict(C0=0, C1=1, C2=2, BRD=3),
    'sp': dict(NONE=0, REDIR=1, REDIR_CC=2, EWLD=3, XSLD=4, MULU=5, MULS=6, SHIFT=7,
               DIVHI=8, DIVGO=9, MMLD=10, MMNEXT=11, SRW=12, SETS=13, VECK=14, VECTRAP=15,
               FCPROG=16, FCCPU=17, STOP=18, RESET=19, SETI=20, CTLW=21, BF=22, FCALT=23,
               ROX=24, ROLK=25, LSLK=26, LSRK=27, XSEW=28, CLRM=29, EWRST=30, FCDATA=31),
    # EWB: base suppress and base displacement size of the latched full-format extension word (8 ways);
    # EWI: its index suppress and index/indirect selection (16 ways)
    # OPX: opcode bits 10-8 (8 ways); in the DIVx.L row: bits 11-10 of the extension word, times 2 (4 pairs)
    'disp': dict(NONE=0, EAS=1, EA4=2, EWB=3, EWI=4, OPX=5, XB=6, IR50=7),
    'cond': dict(NEVER=0, CC=1, Z=2, N=3, C=4, V=5, MMEMPTY=6, EAREG=7, RFAB=8, EW8=9,
                 ROX=10, RRW=11, FB12=12, EAIMM=13, EACPLX=14, FMID=15,
                 HC=16, BF5=17, MC3=18, EAMEM=19,
                 GT=20, CRBAD=21, EW11=22, MC9UP=23, RF02=24, RF2=25, RF1=26, M=27, RSTBUSY=28, EW10=29, EW15=30, DCSAME=31),
    'eak': dict(NONE=0, RD=1, AD=2, RMW=3, WR=4),
    'vclass': dict(ANY=0, ALL=1, DATA=2, MEM=3, CTL=4, ALT=5, DALT=6, MALT=7, CALT=8,
                   CTLPOST=9, CALTPRE=10, DN=11, DATANI=12, REG=13, ALLNI=14, CTLDN=15,
                   DALTI=16, MOVEMRM=17, CTLREG=18, MALTI=19, CALTDN=20),
    'pfx': dict(NONE=0, IMMT=1, MMLD=2),
}
CODES['rb'] = CODES['ra']; CODES['wa'] = CODES['ra']
# mode classes: 0 Dn 1 An 2 (An) 3 (An)+ 4 -(An) 5 d16 6 idx 7 absW 8 absL 9 d16PC 10 idxPC 11 imm 12 none
VMASK = dict(ANY=0x1FFF, ALL=0x0FFF, DATA=0x0FFD, MEM=0x0FFC, CTL=0x07E4, ALT=0x01FF,
             DALT=0x01FD, MALT=0x01FC, CALT=0x01E4, CTLPOST=0x07EC, CALTPRE=0x01F4,
             DN=0x0001, DATANI=0x07FD, REG=0x0003, ALLNI=0x07FF, CTLDN=0x07E5,
             DALTI=0x09FD, MOVEMRM=0x01F5, CTLREG=0x07E7, MALTI=0x09FC, CALTDN=0x01E5)
KREG = dict(USP=28, ISP=16, MSP=17, VBR=18, CAAR=19, T0=20, T1=21, T2=22, T3=23, ZERO=31)
KREG_CREG = 32      # k value: the control register named by the latched extension word (MOVEC)
KREG_BFO, KREG_BFW = 34, 35   # k values: the offset / width register of a bit field, or the zero register when
                              # the extension word holds the number itself (as a MISC source the same k gives that number)
KREG_T4 = 24        # (S7, 68030) a register file entry of its own: RTE keeps the traced instruction's address of a frame here
KREG_UNDO = 36      # k values 36, 37: the registers of the undo log (bus fault processing)
KREG_DU = 33        # k value: the data register in bits 8-6 of the latched extension word (CAS, CAS2: Du)
NOTRACE = 32        # added to the k of a VECK: the instruction did not execute, so no trace exception follows

# The privileged operation words (docs/spec/exceptions.md 3.7).  An addressing
# mode the instruction does not allow makes the word illegal first.
PRIV_WORDS = sorted(set([0x007C, 0x027C, 0x0A7C, 0x4E70, 0x4E72, 0x4E73, 0x4E7A, 0x4E7B]
                        + list(range(0x40C0, 0x4100)) + list(range(0x46C0, 0x4700))
                        + list(range(0x0E00, 0x0EC0)) + list(range(0x4E60, 0x4E70))))
# cpSAVE and cpRESTORE with an addressing mode they allow are privileged too (the check comes
# before any coprocessor communication, so user state takes vector 8; supervisor state takes
# the line F trap like every other line F word): cpSAVE takes the control alterable modes and
# -(An), cpRESTORE the control modes and (An)+
def _cp_priv():
    r = []
    for cp in range(8):
        for ea in range(64):
            m, n = ea >> 3, ea & 7
            if m in (2, 4, 5, 6) or (m == 7 and n < 2): r.append(0xF100 | cp << 9 | ea)
            if m in (2, 3, 5, 6) or (m == 7 and n < 4): r.append(0xF140 | cp << 9 | ea)
    return r
PRIV_WORDS = sorted(set(PRIV_WORDS + _cp_priv()))

# fixed flow addresses
FPX_ENTRY = 1008                                 # FPU: where the address routine returns to (UA_FPX, a block of 8)
FPA_ENTRY = 1015                                 # FPU: FMOD or FREM abandoned for an interrupt (UA_FPA)
FPD_ENTRY = 1022                                 # FPU: FMOVE to Dn with an exception enabled (UA_FPD)
FPW_ENTRY = 1023                                 # FPU: the last word of an FP instruction (UA_FPW in cr68020.v)
MMX_ENTRY = 992                                  # 68030: where the address routine returns to in an MMU instruction (UA_MMX, a block of 8)
# 68030: every word of line F with coprocessor number 0 and type 000 is privileged, whatever its mode and its
# command word (docs/MMU_SPEC.md section 3)
PRIV_WORDS_030 = sorted(set(PRIV_WORDS + list(range(0xF000, 0xF040))))
RESET_ENTRY, EXC_ENTRY, INT_ENTRY, TRACE_ENTRY, BERR_ENTRY = 2, 4, 6, 8, 10
EAR_BASE, IR50_BASE = 16, 64                     # EAR: 48 words (no read, read, update only)
# the full-format trees' first tables (8 words each), entered straight from a first word
FTN_BASE, FTR_BASE, FREE_BASE = 128, 136, 144


def enc(fields, width):
    if fields.get('bsel') == 'ZERO':        # a zero operand is an immediate
        fields = dict(fields, bsel='IMM', src='ZERO')
    v = 0
    for n, val in fields.items():
        if n in ('next', 'label', 'at'):
            continue
        l, w = FPOS[n]
        if isinstance(val, str):
            tab = n
            if n == 'src':
                b = fields.get('bsel')
                tab = 'xbus' if b in ('XBUS', CODES['bsel']['XBUS']) else 'imm'
            val = CODES[tab][val]
        if isinstance(val, bool):
            val = int(val)
        assert 0 <= val < (1 << w), (n, val)
        v |= val << l
    return v


class Tab:
    def __init__(self, name):
        self.name = name


class Flow:
    """Flow ROM contents.  A word's 'next' is a label, or (false, true) for a
    two-way choice made by 'cond' (the two targets share a pair: addresses
    that differ only in bit 0)."""

    def __init__(self):
        self.words = {}     # label -> fields
        self.addr = {}      # label -> address
        self.entry_pairs = []   # (false, true) pairs used by entry rows
        self.tables = {}        # name -> labels; a table of n words (4, 8 or 16) sits at a multiple of n
        self.tabbase = {}
        self.tabfix = {}        # tables at a fixed address

    def tab(self, *labels, at=None):
        """A table for a multiway dispatch (EA4: Dn, An, memory, indexed memory)."""
        assert len(labels) in (4, 8, 16)      # 8: the EWB dispatch; 16: EAS and EWI
        name = 'tab:' + ','.join(labels)
        self.tables[name] = labels
        if at is not None:
            self.tabfix[name] = at
        return Tab(name)

    def w(self, label, at=None, **f):
        assert label not in self.words, label
        self.words[label] = f
        if at is not None:
            self.addr[label] = at
        return label

    def place(self, taken=()):
        used = set(self.addr.values())
        assert len(used) == len(self.addr)
        used |= set(taken)

        def copy(lab, at):
            if lab in self.addr:                     # already placed elsewhere: copy it
                n = 1
                while '%s~%d' % (lab, n) in self.words:
                    n += 1
                self.words['%s~%d' % (lab, n)] = self.words[lab]
                lab = '%s~%d' % (lab, n)
            self.addr[lab] = at
            used.add(at)

        for name, labels in sorted(self.tables.items(), key=lambda t: t[0] not in self.tabfix):
            n = len(labels)
            base = self.tabfix.get(name, FREE_BASE)
            assert base % n == 0
            while any(base + i in used for i in range(n)):
                assert name not in self.tabfix, name
                base += n
            for i, lab in enumerate(labels):
                copy(lab, base + i)
            self.tabbase[name] = base
        # Pairs first.  A pair sits at an even address and the one after it.
        # A word that is wanted in a second pair is copied.
        self.pairbase = {}
        todo = list(self.entry_pairs) + [f['next'] for f in self.words.values()
                                         if isinstance(f.get('next'), tuple)]
        for nx in todo:
            if nx in self.pairbase:
                continue
            a, b = nx
            if a in self.addr and b in self.addr and self.addr[a] & 1 == 0 \
                    and self.addr[b] == self.addr[a] + 1:
                self.pairbase[nx] = self.addr[a]
                continue
            base = FREE_BASE
            while base in used or base + 1 in used:
                base += 2
            for lab, at in ((a, base), (b, base + 1)):
                if lab in self.addr:                 # already placed elsewhere: copy it
                    n = 1
                    while '%s~%d' % (lab, n) in self.words:
                        n += 1
                    self.words['%s~%d' % (lab, n)] = self.words[lab]
                    lab = '%s~%d' % (lab, n)
                self.addr[lab] = at
            used |= {base, base + 1}
            self.pairbase[nx] = base
        free = FREE_BASE
        for lab in self.words:
            if lab not in self.addr:
                while free in used:
                    free += 1
                self.addr[lab] = free
                used.add(free)
        assert max(used) < 1024

    def place_beside(self, low):
        """Place this flow in the bank above `low`: the address routine and the first words of the exceptions stay
        where they are there, as copies; their successors are `low`'s once an exception is being processed."""
        rev = {a: l for l, a in low.addr.items()}
        self.raw, own = {}, set(self.addr.values())
        # the words an exception begins with; a word that follows a VECK has already been fetched from this bank
        for a in (INT_ENTRY, TRACE_ENTRY, BERR_ENTRY, RESET_ENTRY): self.raw[a] = low.word(rev[a])
        for l in ('exc0', 'exc2'): self.words[l] = dict(low.words[l], next=low.target(low.words[l]['next']))
        self.addr['exc0'] = EXC_ENTRY
        # (the address routine: everything that can be reached from its entries before it returns)
        todo = [a for a in list(range(EAR_BASE, EAR_BASE + 48)) + list(range(FTN_BASE, FREE_BASE)) if a not in own]
        while todo:
            a = todo.pop()
            if a in self.raw or a in own: continue
            f = low.words[rev[a]]
            self.raw[a] = low.word(rev[a])
            t = low.target(f.get('next'))
            if f.get('disp') == 'XB' or f.get('last') or f.get('sp') == 'VECK': continue
            n = {'EWB': 8, 'EWI': 16}.get(f.get('disp'), 2 if isinstance(f.get('next'), tuple) else 1)
            todo += range(t, t + n)
        assert not own & set(self.raw)
        for l, f in self.words.items():                         # ('other', label): a word of the other bank
            if isinstance(f.get('next'), tuple) and f['next'][0] == 'other': f['next'] = low.addr[f['next'][1]]
        self.place(self.raw)

    def target(self, nx):
        if nx is None:
            return 0
        if isinstance(nx, Tab):
            return self.tabbase[nx.name]
        if isinstance(nx, tuple):
            return self.pairbase[nx]
        if isinstance(nx, int):
            return nx
        return self.addr[nx]

    def word(self, lab):
        f = self.words[lab]
        return enc({k: x for k, x in f.items() if k != 'next'}, UW) | self.target(f.get('next')) << FPOS['next'][0]

    def image(self):
        rom = [enc(dict(last=1), UW)] * 1024       # unused words: idle
        for a, v in getattr(self, 'raw', {}).items():
            rom[a] = v
        for lab, f in self.words.items():
            rom[self.addr[lab]] = self.word(lab)
        return rom + (self.upper.image() if hasattr(self, 'upper') else [])


def build(fpu=False, m030=False):
    F = Flow()
    w = F.w
    SZ = ['B', 'W', 'L']
    mk = {}                      # memo of flow continuations

    def cont(key, **f):
        if key not in mk:
            mk[key] = w(key, **f)
        return mk[key]

    def chain(prefix, *words):
        """Words that follow each other; the last keeps its own next/last."""
        labs = ['%s%d' % (prefix, i) for i in range(len(words))]
        for i, f in enumerate(words):
            if i + 1 < len(words) and 'next' not in f and not f.get('last'):
                f = dict(f, next=labs[i + 1])
            cont(labs[i], **f)
        return labs[0]

    # operand recipes
    NEG_B = dict(binv=1, cin='ONE', fn='SUM')                 # A - B
    DECR = lambda reg: dict(ra=reg, bsel='IMM', src='SIZE', binv=1, cin='ONE', fn='SUM', mar='ALU',
                            wa=reg, we=1)                     # -(reg): MAR and reg := reg - size
    INCR = lambda reg: dict(ra=reg, mar='A', bsel='IMM', src='SIZE', fn='SUM', wa=reg, we=1)   # (reg)+
    NEGT = lambda t: dict(wa=t, we=1, ra='ZERO', rb=t, bsel='RFB', sz='L', **NEG_B)            # t := -t

    # ---- reset: SSP from vector 0, PC from vector 1
    w('rst0', at=RESET_ENTRY, ra='ZERO', mar='A', sz='L', bus='READ', next='rst1')
    w('rst1', bsel='DIN', fn='PASSB', wa='KREG', k=KREG['ISP'], we=1, sz='L', next='rst1b')
    # reset clears VBR (SPEC D-12; it is a register file entry, so the flow writes it)
    w('rst1b', ra='ZERO', bsel='ZERO', fn='SUM', wa='KREG', k=KREG['VBR'], we=1, sz='L', next='rst2')
    w('rst2', ra='ZERO', bsel='IMM', src='K', k=4, fn='SUM', mar='ALU', sz='L', bus='READ', next='rst3')
    w('rst3', bsel='DIN', fn='PASSB', sz='L', sp='REDIR', last=1)

    # ---- exception processing (docs/spec/exceptions.md 2 and 5).  Three
    # chains, one per kind of frame; the vector number is in 'vec' already.
    #   exc0  format $0, stacked PC = the instruction (illegal, privilege, line A and F, format error)
    #   excn  format $0, stacked PC = the next instruction (TRAP #n)
    #   exc2  format $2, stacked PC = the next instruction, then the instruction's address
    # T0 holds the SR as it was; T1 is the value being pushed.
    PUSHW = lambda t: dict(ra='SP', bsel='IMM', src='K', k=2, binv=1, cin='ONE', mar='ALU', wa='SP', we=1,
                           rb=t, dsel='RFB', bus='WRITE', sz='W')
    PUSHL = lambda t: dict(ra='SP', bsel='IMM', src='K', k=4, binv=1, cin='ONE', mar='ALU', wa='SP', we=1,
                           rb=t, dsel='RFB', bus='WRITE', sz='L')
    T1X = lambda src, k=0: dict(bsel='XBUS', src=src, k=k, fn='PASSB', wa='T1', we=1, sz='L')
    T1SPC = dict(asel='SPC', bsel='ZERO', fn='SUM', wa='T1', we=1, sz='L')
    SAVE = dict(bsel='XBUS', src='SR', fn='PASSB', wa='T0', we=1, sz='L')
    w('exc0', at=EXC_ENTRY, sp='SETS', next='e0a', **SAVE)
    w('e0a', next='e0b', **T1X('FMTVEC'))
    w('e0b', next='e0c', **PUSHW('T1'))
    w('e0c', next='e_pl', **T1X('IPC'))
    w('excn', sp='SETS', next='en_a', **SAVE)
    w('en_a', next='en_b', **T1X('FMTVEC'))
    w('en_b', next='en_c', **PUSHW('T1'))
    w('en_c', next='e_pl', **T1SPC)
    w('exc2', sp='SETS', next='e2a', **SAVE)
    w('e2a', next='e2b', **T1X('IPC'))
    w('e2b', next='e2c', **PUSHL('T1'))
    w('e2c', next='e2d', **T1X('FMTVEC', 2))
    w('e2d', next='en_c', **PUSHW('T1'))
    w('e_pl', next='e_sr', **PUSHL('T1'))
    w('e_sr', next='e_vr', **PUSHW('T0'))
    w('e_vr', ra='KREG', k=KREG['VBR'], bsel='XBUS', src='VECA', fn='SUM', mar='ALU', bus='READ',
      sz='L', next='e_go')
    w('e_go', bsel='DIN', fn='PASSB', sz='L', sp='REDIR', last=1)
    # ---- bus error and address error (docs/ARCH.md section 15).  The hardware has set the vector
    # and what the special status word shows.  The address registers the abandoned instruction
    # changed are put back; then the frame, $A or $B, of which only the defined fields are written:
    # version word (+$36, long frame), data output buffer (+$18), fault address (+$10), special
    # status word (+$0A), then format word, PC and SR as in a format $0 frame.
    UNDO = lambda i: dict(ra='KREG', wa='KREG', k=KREG_UNDO + i, we=1, bsel='IMM', src='UNDO%d' % i, fn='SUM', sz='L')
    PUSHK = lambda k, sz, **f: dict(ra='SP', bsel='IMM', src='K', k=k, binv=1, cin='ONE', mar='ALU', wa='SP', we=1,
                                    bus='WRITE', sz=sz, **f)
    w('bf0', at=BERR_ENTRY, next='bf1', **UNDO(0))
    w('bf1', next='bf2', **UNDO(1))
    w('bf2', asel='MAR', bsel='ZERO', fn='SUM', wa='T2', we=1, sz='L', next='bf3')
    w('bf3', bsel='XBUS', src='SSW', fn='PASSB', wa='T1', we=1, sz='L', next='bf4')
    w('bf4', bsel='XBUS', src='SR', fn='PASSB', wa='KREG', k=KREG['T3'], we=1, sz='L', sp='SETS', next='bf5')
    w('bf5', bsel='XBUS', src='FMTVEC', k=12 if m030 else 1, fn='PASSB', wa='T0', we=1, sz='L', cond='FMID', next=('bf_a', 'bf_b'))
    # (the data output buffer is written first: it is still in the port's register)
    w('bf_b', ra='SP', bsel='IMM', src='K', k=38, binv=1, cin='ONE', fn='SUM', wa='SP', we=1, sz='L', next='bf_b1')
    w('bf_b1', next='bf_b2', **PUSHK(30, 'L', dsel='RPC'))
    if m030:    # (S7: a long word at +$34: the record's counts and bits, and the version word)
        w('bf_b2', ra='SP', bsel='IMM', src='K', k=28, fn='SUM', mar='ALU', rb='T0', dsel='RFB', bus='WRITE', sz='L', next='bf_s0')
    else:
        w('bf_b2', ra='SP', bsel='IMM', src='K', k=30, fn='SUM', mar='ALU', rb='T0', dsel='RFB', bus='WRITE', sz='W', next='bf_c')
    w('bf_a', next='bf_c', **PUSHK(8, 'L', dsel='RPC'))
    if m030:
        # (S6, docs/MMU_SPEC.md section 9.2) the 68030's frames: the long one also gets the address of the second
        # word behind the last one taken (+$24), the data input buffer (+$2C) and six long words of the stream
        # record (+$3C to +$53); both get the two words the queue holds (+$0C, +$0E).  The writes with RPC as
        # their data are counted by the hardware (`fq`): the data output buffer, the record, the two words.
        WRK = lambda k, **f: dict(ra='SP', bsel='IMM', src='K', k=k, fn='SUM', mar='ALU', bus='WRITE', sz='L', **f)
        w('bf_s0', asel='SPC', bsel='IMM', src='K', k=2, fn='SUM', wa='T0', we=1, sz='L', next='bf_s1')
        w('bf_s1', next='bf_s2', **WRK(12, rb='T0', dsel='RFB'))
        # (a fetch fault, cond RRW here: the fault address is that of the first word that is missing, as on the chip)
        w('bf_s2', cond='RRW', next=('bfx_o0', 'bfx_f'), **WRK(20, dsel='DIN'))
        w('bfx_f', asel='SPC', bsel='XBUS', src='FMTVEC', k=13, fn='SUM', wa='T2', we=1, sz='L', next='bfx_o0')
        # (S7, docs/MMU_SPEC.md sections 9.2 and 10.4) the record's other address (+$28): the instruction's own, which
        # is the traced instruction's when the fault was taken in its trace exception; after an RTE that had set the
        # trace pending again that address is in the register file (cond RFAB here: `t4v`).  Then the long words the
        # hardware gives in the order of `fq`: four values (+$1C, +$20, +$30, +$38), the six long words of the stream,
        # two values (+$54, +$58); the last word loops (cond MMEMPTY here: `fq` is 12).
        MARK = lambda k, **f: dict(asel='MAR', bsel='IMM', src='K', k=k, fn='SUM', mar='ALU', sz='L', **f)
        w('bfx_o0', bsel='XBUS', src='IPC', fn='PASSB', wa='T0', we=1, sz='L', cond='RFAB', next=('bfx_o1', 'bfx_o0t'))
        w('bfx_o0t', rb='KREG', k=KREG_T4, bsel='RFB', fn='PASSB', wa='T0', we=1, sz='L', next='bfx_o1')
        w('bfx_o1', next='bfx_a', **WRK(16, rb='T0', dsel='RFB'))
        w('bfx_a', next='bfx_b', **WRK(4, dsel='RPC'))
        w('bfx_b', next='bfx_c', **MARK(4, bus='WRITE', dsel='RPC'))
        w('bfx_c', next='bfx_d', **WRK(24, dsel='RPC'))
        w('bfx_d', next='bfx_l', **WRK(32, dsel='RPC'))
        w('bfx_l', cond='MMEMPTY', next=('bfx_l', 'bf_c'), **MARK(4, bus='WRITE', dsel='RPC'))
        w('bf_c', next='bf_i', **PUSHK(8, 'L', rb='T2', dsel='RFB'))
        w('bf_i', next='bf_d', **PUSHK(4, 'L', dsel='RPC'))
        # (S7: the special status word as the lower half of a long word at +$08; its upper half is the list of
        # registers a MOVEM or FMOVEM from memory has still to move.  Cond HC in bf_g: the trace is pending, and the
        # frame's PC is the next instruction's, from the stream pointer.)
        w('bf_d', next='bf_f', **PUSHK(4, 'L', rb='T1', dsel='RFB'))
    else:
        w('bf_c', next='bf_d', **PUSHK(8, 'L', rb='T2', dsel='RFB'))
        w('bf_d', next='bf_e', **PUSHK(6, 'W', rb='T1', dsel='RFB'))
        w('bf_e', ra='SP', bsel='IMM', src='K', k=2, binv=1, cin='ONE', fn='SUM', wa='SP', we=1, sz='L', next='bf_f')
    w('bf_f', next='bf_g', **T1X('FMTVEC', 10))
    if m030:
        w('bf_g', rb='KREG', k=KREG['T3'], bsel='RFB', fn='PASSB', wa='T0', we=1, sz='L', cond='HC', next=('e0b', 'en_b'))
    else:
        w('bf_g', rb='KREG', k=KREG['T3'], bsel='RFB', fn='PASSB', wa='T0', we=1, sz='L', next='e0b')
    # trace: vector 9, format $2
    if m030:    # (S7: the trace exception that RTE of a frame with the trace pending brings: the instruction's address is the frame's)
        w('trc0', at=TRACE_ENTRY, sp='VECK', k=9 + NOTRACE, cond='RFAB', next=('exc2', 'exc2t'))
        w('exc2t', sp='SETS', next='e2t', **SAVE)
        w('e2t', rb='KREG', k=KREG_T4, bsel='RFB', fn='PASSB', wa='T1', we=1, sz='L', next='e2b')
    else:
        w('trc0', at=TRACE_ENTRY, sp='VECK', k=9 + NOTRACE, next='exc2')
    # interrupt: acknowledge cycle (CPU space, the level in the address), then
    # the frame; taken in master mode it is followed by a throwaway frame on
    # the interrupt stack, whose SR image has S set
    w('int0', at=INT_ENTRY, next='int1', **SAVE)
    w('int1', bsel='XBUS', src='IACK', fn='PASSB', mar='ALU', bus='READ', sz='B', sp='FCCPU', next='int2')
    w('int2', bsel='DIN', fn='PASSB', sz='B', sp='SETI', next='int3')
    w('int3', next='int4', **T1X('FMTVEC'))
    w('int4', next='int5', **PUSHW('T1'))
    w('int5', next='int6', **T1SPC)
    w('int6', next='int7', **PUSHL('T1'))
    w('int7', cond='M', next=('e_vr', 'thr0'), **PUSHW('T0'))
    w('thr0', ra='T0', bsel='IMM', src='C2000', fn='OR', wa='T0', we=1, sz='L', sp='CLRM', next='thr1')
    w('thr1', next='thr2', **T1X('FMTVEC', 1))
    w('thr2', next='thr3', **PUSHW('T1'))
    w('thr3', next='thr4', **T1SPC)
    w('thr4', next='thr5', **PUSHL('T1'))
    w('thr5', next='e_vr', **PUSHW('T0'))

    # ---- shared words
    w('push_rpc', ra='SP', bsel='IMM', src='K', k=4, binv=1, cin='ONE', mar='ALU', wa='SP', we=1,
      sz='L', dsel='RPC', bus='WRITE', last=1)
    w('unimpl', sp='VECK', k=4 + NOTRACE, next='exc0')
    w('done', last=1)
    w('divz', sp='VECK', k=5, fl='DIVOV', next='exc2')           # C is cleared; N, Z and V are undefined
    # after a write to the whole SR: fetch again, in the address space of the new S bit
    w('refill', asel='SPC', bsel='ZERO', fn='SUM', sz='L', sp='REDIR', last=1)
    w('divov', fl='DIVOV', last=1)
    w('to_pc', bsel='DIN', fn='PASSB', sz='L', sp='REDIR', last=1)

    # ---- the effective-address routine.  It is entered after the first word
    # of rows marked 'ear' (and, in S4c, for the full extension word format);
    # it leaves the address in MAR, starts the read when the instruction reads
    # its operand, and returns to the flow address saved in xbase.
    # Three variants: 'n' forms the address only (and leaves (An)+ and -(An)
    # to the MOVEM flows), 'r' also starts the read, 'w' updates An for (An)+
    # and -(An) and starts nothing (MOVES).
    #
    # The full extension word format (docs/spec/addressing.md A2.9) is a tree
    # of words behind the routine's entries for the indexed modes.  On entry
    # MAR holds the base (An, or the address of the extension word for a PC
    # mode), the extension word is latched and the scaled index is in XS:
    #   1. eight ways on base suppress and the base displacement size (EWB):
    #      MAR := (base or 0) + bd;
    #   2. sixteen ways on index suppress and the index/indirect field (EWI):
    #      no indirection: MAR := MAR (+ XS), the final word;
    #      pre-indexed:    read the pointer at MAR + XS, then MAR := pointer + od, final;
    #      post-indexed:   read the pointer at MAR, MAR := pointer + od, then MAR := MAR + XS, final;
    #      index suppressed: read the pointer at MAR, then MAR := pointer + od, final.
    # 'fin' is what the final word does besides forming the address: start
    # the read and return, only return, or (MOVE's destination) write T0.
    # Reserved encodings are decoded leniently (SPEC D-6): base displacement
    # size 00 as none, I/IS 100 as no indirection, index suppress with 1xx as 0xx.
    def fulltree(v, fin, ptr={}, at=None):
        OD = [dict(bsel='ZERO'), dict(bsel='IMM', src='Q16S', cons='C1'), dict(bsel='IMM', src='Q32', cons='C2')]
        fx = w('ef%s_x' % v, asel='MAR', bsel='XS', fn='SUM', mar='ALU', sz='ISZ', **fin)
        fz = w('ef%s_n' % v, asel='MAR', bsel='ZERO', fn='SUM', mar='ALU', sz='ISZ', **fin)
        odf = [w('ef%s_of%d' % (v, i), asel='DIN', fn='SUM', mar='ALU', sz='ISZ', **OD[i], **fin) for i in range(3)]
        odx = [w('ef%s_ox%d' % (v, i), asel='DIN', fn='SUM', mar='ALU', sz='L', next=fx, **OD[i]) for i in range(3)]
        PTR = dict(asel='MAR', fn='SUM', mar='ALU', bus='READ', sz='L', **ptr)
        pre = [w('ef%s_pr%d' % (v, i), bsel='XS', next=odf[i], **PTR) for i in range(3)]
        post = [w('ef%s_po%d' % (v, i), bsel='ZERO', next=odx[i], **PTR) for i in range(3)]
        ind = [w('ef%s_in%d' % (v, i), bsel='ZERO', next=odf[i], **PTR) for i in range(3)]
        t16 = F.tab(fx, *pre, fx, *post, fz, *ind, fz, *ind)
        BD = [OD[0], OD[0], OD[1], OD[2]]
        f1 = [w('ef%s_b%d' % (v, i), mar='ALU', sz='L', disp='EWI', next=t16,
                **(dict(fn='PASSB') if i & 4 else dict(asel='MAR', fn='SUM')), **BD[i & 3]) for i in range(8)]
        return F.tab(*f1, at=at)
    FT = {'n': fulltree('n', dict(disp='XB'), at=FTN_BASE),
          'r': fulltree('r', dict(bus='READ', disp='XB'), at=FTR_BASE)}
    FT['w'] = FT['n']
    # MOVE to a full-format destination: the data is in T0; the pointer is read from data space
    FT['d'] = fulltree('d', dict(rb='T0', dsel='RFB', bus='WRITE', fl='LOGICD', last=1), dict(sp='FCDATA'))

    for rdv, sfx in ((0, 'n'), (1, 'r'), (2, 'w')):
        b = dict(bus='READ') if rdv == 1 else {}
        base = EAR_BASE + 16 * rdv
        w('earx2' + sfx, asel='MAR', bsel='XS', fn='SUM', mar='ALU', sz='ISZ', disp='XB', **b)
        for mc in range(16):
            lab, at = 'ear%s%d' % (sfx, mc), base + mc
            if mc == 2:
                w(lab, at=at, ra='RY_A', mar='A', sz='ISZ', disp='XB', **b)
            elif mc == 3 and rdv:
                w(lab, at=at, sz='ISZ', disp='XB', **INCR('RY_A'), **b)
            elif mc == 3:                # MOVEM (An)+: the flow updates An at the end
                w(lab, at=at, ra='RY_A', mar='A', sz='ISZ', disp='XB')
            elif mc == 4 and rdv:
                w(lab, at=at, sz='ISZ', disp='XB', **DECR('RY_A'), **b)
            elif mc == 4:                # MOVEM registers to -(An) has a flow of its own
                w(lab, at=at, ra='RY_A', bsel='ZERO', fn='SUM', wa='T0', we=1, sz='L', cond='MMEMPTY',
                  next=('mmp0', 'done'))
            elif mc == 5:
                w(lab, at=at, ra='RY_A', bsel='IMM', src='Q16S', fn='SUM', mar='ALU', cons='C1', sz='ISZ',
                  disp='XB', **b)
            elif mc in (6, 10):          # MAR := base + d8 (brief format) or base (full format)
                w(lab, at=at, ra='RY_A', asel='SPC' if mc == 10 else 'RFA', bsel='IMM', src='Q8S',
                  fn='SUM', mar='ALU', cons='C1', sp='EWLD', sz='ISZ', cond='EW8',
                  next=('earx1' + sfx, 'earf' + sfx))
            elif mc == 7:
                w(lab, at=at, bsel='IMM', src='Q16S', fn='PASSB', mar='ALU', cons='C1', sz='ISZ', disp='XB', **b)
            elif mc == 8:
                w(lab, at=at, bsel='IMM', src='Q32', fn='PASSB', mar='ALU', cons='C2', sz='ISZ', disp='XB', **b)
            elif mc == 9:
                w(lab, at=at, asel='SPC', bsel='IMM', src='Q16S', fn='SUM', mar='ALU', cons='C1', sz='ISZ',
                  disp='XB', **b)
            else:
                w(lab, at=at, sp='VECK', k=4 + NOTRACE, next='exc0')
        w('earx1' + sfx, rb='EW_R', sp='XSEW', sz='ISZ', next='earx2' + sfx)
        w('earf' + sfx, rb='EW_R', sp='XSEW', sz='ISZ', disp='EWB', next=FT[sfx])

    # ---- MOVEM
    if m030:
        # (S7, docs/MMU_SPEC.md section 10.5) As a 68030 the list from memory is marked for the record (BF with
        # k = 40), every read is at the address of the one before plus the size, and An is taken from there at the
        # end.  Run again behind RTE with the list armed (cond MMEMPTY in mmr0 is then true, cond RRW in mmr_x too)
        # the address is the one RTE left in T2, and the mask is the frame's.
        w('mmr0', asel='MAR', bsel='ZERO', fn='SUM', wa='T0', we=1, sz='L', sp='BF', k=40, cond='MMEMPTY', next=('mmr1', 'mmr_x'))
        w('mmr_x', cond='RRW', next=('done', 'mmr_l'))
        w('mmr_l', ra='T2', mar='A', sz='L', next='mmr1')
        w('mmr1', asel='MAR', bsel='IMM', src='SIZE', fn='SUM', wa='T0', we=1, sz='ISZ', bus='READ', next='mmr2')
        w('mmr2', wa='MOVEM', we=1, bsel='DIN', fn='PASSB', sz='L', sp='MMNEXT', cond='MMEMPTY', next=('mmr3', 'mmr4'))
        w('mmr3', asel='MAR', bsel='IMM', src='SIZE', fn='SUM', mar='ALU', sz='ISZ', bus='READ', next='mmr2')
        w('mmr4', cond='MC3', next=('done', 'mmr5'))
        w('mmr5', wa='RY_A', we=1, asel='MAR', bsel='IMM', src='SIZE', fn='SUM', sz='ISZ', last=1)
    else:
        w('mmr0', asel='MAR', bsel='ZERO', fn='SUM', wa='T0', we=1, sz='L', cond='MMEMPTY', next=('mmr1', 'done'))
        w('mmr1', asel='MAR', bsel='IMM', src='SIZE', fn='SUM', wa='T0', we=1, sz='ISZ', bus='READ', next='mmr2')
        w('mmr2', wa='MOVEM', we=1, bsel='DIN', fn='PASSB', sz='L', sp='MMNEXT', cond='MMEMPTY', next=('mmr3', 'mmr4'))
        w('mmr3', ra='T0', mar='A', bsel='IMM', src='SIZE', fn='SUM', wa='T0', we=1, sz='ISZ', bus='READ', next='mmr2')
        w('mmr4', cond='MC3', next=('done', 'mmr5'))
        w('mmr5', wa='RY_A', we=1, ra='T0', bsel='ZERO', fn='SUM', sz='L', last=1)
    w('mmw0', asel='MAR', bsel='ZERO', fn='SUM', wa='T0', we=1, sz='L', cond='MMEMPTY', next=('mmw1', 'done'))
    w('mmw1', ra='T0', mar='A', rb='MOVEM', dsel='RFB', bus='WRITE', bsel='IMM', src='SIZE', fn='SUM',
      wa='T0', we=1, sz='ISZ', sp='MMNEXT', cond='MMEMPTY', next=('mmw1', 'done'))
    # -(An): An is first lowered by one operand, so that An in the list stores that value
    w('mmp0', ra='RY_A', bsel='IMM', src='SIZE', binv=1, cin='ONE', fn='SUM', wa='RY_A', we=1, sz='ISZ', next='mmp1')
    w('mmp1', ra='T0', bsel='IMM', src='SIZE', binv=1, cin='ONE', fn='SUM', mar='ALU', wa='T0', we=1,
      rb='MOVEM', dsel='RFB', bus='WRITE', sz='ISZ', sp='MMNEXT', cond='MMEMPTY', next=('mmp1', 'mmp2'))
    w('mmp2', wa='RY_A', we=1, ra='T0', bsel='ZERO', fn='SUM', sz='L', last=1)

    # ---- LINK, UNLK, returns
    # LINK: SP -= 4 and push An (as it was: LINK A7 stores the A7 from before the instruction, as
    # the 68020 does per WinUAE's cputest); An := SP; SP += displacement
    LINK1 = dict(ra='SP', bsel='ZERO', fn='SUM', wa='RY_A', we=1, sz='L')
    w('link1w', next='linkw', **LINK1)
    w('link1l', next='linkl', **LINK1)
    w('linkw', ra='SP', bsel='IMM', src='Q16S', fn='SUM', wa='SP', we=1, cons='C1', sz='L', last=1)
    w('linkl', ra='SP', bsel='IMM', src='Q32', fn='SUM', wa='SP', we=1, cons='C2', sz='L', last=1)
    LINK0 = dict(ra='SP', bsel='IMM', src='K', k=4, binv=1, cin='ONE', fn='SUM', wa='SP', we=1, sz='L',
                 mar='ALU', rb='RY_A', dsel='RFB', bus='WRITE')
    w('unlk1', wa='RY_A', we=1, bsel='DIN', fn='PASSB', sz='L', last=1)
    w('rtd1', ra='SP', bsel='IMM', src='Q16S', fn='SUM', wa='SP', we=1, cons='C1', sz='L', next='to_pc')
    w('rtr1', ra='SP', mar='A', bsel='DIN', fn='PASSB', fl='CCRW', sz='L', bus='READ', next='rtr2')
    w('rtr2', ra='SP', bsel='IMM', src='K', k=4, fn='SUM', wa='SP', we=1, sz='L', next='to_pc')

    # ---- $4E40-$4E7F, dispatched on opcode bits 5-0
    RTE0 = dict(ra='SP', mar='A', bus='READ', sz='W')
    for i in range(64):
        at, lab = IR50_BASE + i, 'm4e_%02x' % i
        if 0x10 <= i <= 0x17:                                   # LINK.W
            w(lab, at=at, next='link1w', **LINK0)
        elif 0x18 <= i <= 0x1F:                                 # UNLK: SP := An + 4, An := (An); so UNLK A7 ends
                                                                # with A7 = the long read (SPEC D-16, as the oracle)
            w(lab, at=at, ra='RY_A', mar='A', bsel='IMM', src='K', k=4, fn='SUM', wa='SP', we=1, sz='L',
              bus='READ', next='unlk1')
        elif i == 0x31:                                         # NOP
            # (S8, O-200) As a 68030 it waits for the data port: a write that is still on its way ends, and its bus
            # error is taken, before NOP does (the MC68030's NOP waits for pending bus cycles; the chip's F08).  The
            # word asks for the port by loading its address register, which nothing reads behind an instruction.
            if m030: w(lab, at=at, mar='A', last=1)
            else:    w(lab, at=at, last=1)
        elif i == 0x34:                                         # RTD
            w(lab, at=at, ra='SP', mar='A', bsel='IMM', src='K', k=4, fn='SUM', wa='SP', we=1, sz='L',
              bus='READ', next='rtd1')
        elif i == 0x35:                                         # RTS (the row's first word did the read)
            w(lab, at=at, bsel='DIN', fn='PASSB', sz='L', sp='REDIR', last=1)
        elif i == 0x37:                                         # RTR
            w(lab, at=at, ra='SP', mar='A', bsel='IMM', src='K', k=2, fn='SUM', wa='SP', we=1, sz='W',
              bus='READ', next='rtr1')
        elif i < 0x10:                                          # TRAP #n
            w(lab, at=at, sp='VECTRAP', next='excn')
        elif 0x20 <= i <= 0x27:                                 # MOVE An,USP
            w(lab, at=at, rb='RY_A', bsel='RFB', fn='PASSB', wa='KREG', k=KREG['USP'], we=1, sz='L', last=1)
        elif 0x28 <= i <= 0x2F:                                 # MOVE USP,An
            w(lab, at=at, rb='KREG', k=KREG['USP'], bsel='RFB', fn='PASSB', wa='RY_A', we=1, sz='L', last=1)
        elif i == 0x30:                                         # RESET: wait until the pulse is over
            w(lab, at=at, sp='RESET', next='rst_w')
        elif i == 0x32:                                         # STOP: SR := immediate, then stop
            w(lab, at=at, bsel='IMM', src='Q16S', fn='PASSB', cons='C1', sz='W', sp='SRW', next='stop1')
        elif i == 0x33:                                         # RTE
            w(lab, at=at, next='rte1', **RTE0)
        elif i == 0x36:                                         # TRAPV
            w(lab, at=at, sp='VECK', k=7, cond='V', next=('done', 'exc2'))
        elif i == 0x3A:                                         # MOVEC Rc,Rn
            w(lab, at=at, sp='EWLD', cons='C1', cond='CRBAD', next=('mc_r1', 'unimpl'))
        elif i == 0x3B:                                         # MOVEC Rn,Rc
            w(lab, at=at, sp='EWLD', cons='C1', cond='CRBAD', next=('mc_w1', 'unimpl'))
        else:
            w(lab, at=at, sp='VECK', k=4 + NOTRACE, next='exc0')
    w('rst_w', cond='RSTBUSY', next=('done', 'rst_w'))
    w('stop1', sp='STOP', next='done')       # (not the last word: the stop takes effect before the boundary)
    # MOVEC.  The extension word is latched; its register field and its
    # control register code select the registers (KREG_CREG), and SFC, DFC and
    # CACR, which are flip-flops, go through the CTL source and the CTLW action.
    w('mc_r1', wa='T0', we=1, bsel='XBUS', src='CTL', fn='PASSB', sz='L', cond='EW11', next=('mc_r2f', 'mc_r2r'))
    w('mc_r2f', wa='EW_R', we=1, rb='T0', bsel='RFB', fn='PASSB', sz='L', last=1)
    w('mc_r2r', wa='EW_R', we=1, rb='KREG', k=KREG_CREG, bsel='RFB', fn='PASSB', sz='L', last=1)
    w('mc_w1', rb='EW_R', bsel='RFB', fn='PASSB', wa='KREG', k=KREG_CREG, we=1, sz='L', sp='CTLW', last=1)
    # RTE (docs/spec/exceptions.md 6).  T0 := SR image; the format word decides.
    # The stack pointer is moved before the SR is loaded, and a word that
    # loads the SR is never followed directly by one that uses A7.
    w('rte0', next='rte1', **RTE0)
    w('rte1', wa='T0', we=1, bsel='DIN', fn='PASSB', sz='L', next='rte2')
    w('rte2', ra='SP', bsel='IMM', src='K', k=6, fn='SUM', mar='ALU', bus='READ', sz='W', next='rte3')
    w('rte3', bsel='DIN', fn='PASSB', sz='W', cond='RF02', next=('rte_x', 'rte_02'))
    w('rte_02', ra='SP', bsel='IMM', src='K', k=2, fn='SUM', mar='ALU', bus='READ', sz='L',
      cond='RF2', next=('rte_f0', 'rte_f2'))
    w('rte_f0', ra='SP', bsel='IMM', src='K', k=8, fn='SUM', wa='SP', we=1, sz='L', next='rte_sr')
    w('rte_f2', ra='SP', bsel='IMM', src='K', k=12, fn='SUM', wa='SP', we=1, sz='L', next='rte_sr')
    w('rte_sr', rb='T0', bsel='RFB', fn='PASSB', sz='W', sp='SRW', next='to_pc')
    w('rte_x', cond='RF1', next=('rte_y', 'rte_t'))
    # formats $A and $B (docs/ARCH.md section 15): T2 := the frame's address; the special status
    # word; long frame: the version word, then SP over the 60 bytes more.  From the first read
    # with BF a bus error halts.  Fault address to T1, PC to T3, the data output buffer stays in DIN;
    # SP over the 32 bytes, the SR, the frame's write again if the handler left it to be rerun.
    RDK = lambda r, k, sz, **f: dict(ra=r, bsel='IMM', src='K', k=k, fn='SUM', mar='ALU', bus='READ', sz=sz, **f)
    w('rte_y', ra='SP', bsel='ZERO', fn='SUM', wa='T2', we=1, sz='L', cond='RFAB', next=('rte_9' if fpu else 'rte_bad', 'rab0'))
    if fpu:                                             # format $9: 20 bytes; on at the stacked PC (F-29).  (ROX in RTE: is it $9?)
        w('rte_9', cond='ROX', next=('rte_bad', 'rte_9a'))
        w('rte_9a', ra='SP', bsel='IMM', src='K', k=2, fn='SUM', mar='ALU', bus='READ', sz='L', next='rte_9b')
        w('rte_9b', ra='SP', bsel='IMM', src='K', k=20, fn='SUM', wa='SP', we=1, sz='L', next='rte_sr9')
        w('rte_sr9', rb='T0', bsel='RFB', fn='PASSB', sz='W', sp='SRW', k=1, next='to_pc')       # (k: T1 of the new SR gives the trace exception, F-34)
    if m030:    # (S7: with the list of registers in the upper half)
        w('rab0', cond='FB12', next=('rab_a', 'rab_b'), **RDK('SP', 8, 'L'))
    else:
        w('rab0', cond='FB12', next=('rab_a', 'rab_b'), **RDK('SP', 10, 'W'))
    w('rab_a', bsel='DIN', fn='PASSB', sz='W', sp='BF', k=1, next='rab_c')
    w('rab_b', bsel='DIN', fn='PASSB', sz='W', sp='BF', k=1, next='rab_b2')
    w('rab_b2', next='rab_b3', **(RDK('SP', 52, 'L') if m030 else RDK('SP', 54, 'W')))      # (S7: with the record's counts and bits)
    if m030:                                            # (S6: the version is 2; its low bits say what the record holds)
        w('rab_b3', bsel='DIN', fn='PASSB', sz='W', sp='BF', k=8, cond='RF1', next=('rte_bad', 'rab_b5'))
    else:
        w('rab_b3', bsel='DIN', fn='PASSB', sz='W', cond='RF1', next=('rte_bad', 'rab_b5'))
    w('rab_b5', next='rab_b6', **RDK('T2', 44, 'L'))                 # the data input buffer
    w('rab_b6', bsel='DIN', fn='PASSB', sz='L', sp='BF', k=2, next='rab_b4')
    w('rab_b4', ra='SP', bsel='IMM', src='K', k=60, fn='SUM', wa='SP', we=1, sz='L', next='rab_v0' if m030 else 'rab_c')
    if m030:
        # (S6, docs/MMU_SPEC.md section 10.3) the record's six long words go back into the ring (BF with k = 16); the PC
        # (k = 24) and then the two words behind the record (k = 32); after a read-modify-write cycle that the handler
        # has marked as done (cond FMID here: `rmd`) the instruction is over: on at the frame's address of the second
        # word less 2.  From the first of these reads a bus error halts: the ring is no longer the stream's.
        # (S7) ... and the values with them, in the order the fault flow wrote them (`fq`; cond MMEMPTY: it is 12);
        # then the record's other address into the register file.  (The codes of the instruction's start are put
        # back by the hardware when the SR is loaded.)  After the last read from the frame T2 becomes the address a
        # register list goes on at.
        TAKE = dict(bsel='DIN', fn='PASSB', sz='L', sp='BF', k=16)
        MARK = lambda k, **f: dict(asel='MAR', bsel='IMM', src='K', k=k, fn='SUM', mar='ALU', sz='L', **f)
        w('rab_v0', next='rab_v1', **RDK('T2', 28, 'L', sp='BF'))
        w('rab_v1', next='rab_v2', **TAKE)
        w('rab_v2', next='rab_v3', **MARK(4, bus='READ'))
        w('rab_v3', next='rab_v4', **TAKE)
        w('rab_v4', next='rab_v5', **RDK('T2', 48, 'L'))
        w('rab_v5', next='rab_e0', **TAKE)
        w('rab_e0', next='rab_e1', **RDK('T2', 56, 'L'))
        w('rab_e1', cond='MMEMPTY', next=('rab_e2', 'rab_o0'), **TAKE)
        w('rab_e2', next='rab_e1', **MARK(4, bus='READ'))
        w('rab_o0', next='rab_o1', **RDK('T2', 40, 'L'))
        w('rab_o1', bsel='DIN', fn='PASSB', wa='KREG', k=KREG_T4, we=1, sz='L', next='rab_c')
        w('rab_i0', next='rab_i1', **RDK('T2', 12, 'L'))
        w('rab_i1', bsel='DIN', fn='PASSB', sz='L', sp='BF', k=32, cond='FMID', next=('rab_c4', 'rab_i2'))
        w('rab_i2', next='rab_i3', **RDK('T2', 36, 'L'))
        w('rab_i3', bsel='DIN', fn='PASSB', wa='T1', we=1, sz='L', next='rab_i4')
        w('rab_i4', ra='T1', bsel='IMM', src='K', k=2, binv=1, cin='ONE', fn='SUM', wa='T1', we=1, sz='L', next='rab_i5')
        w('rab_i5', rb='T1', bsel='RFB', fn='PASSB', wa='KREG', k=KREG['T3'], we=1, sz='L', next='rab_c4')
    w('rab_c', next='rab_c1', **RDK('T2', 16, 'L', sp='BF'))
    w('rab_c1', bsel='DIN', fn='PASSB', wa='T1', we=1, sz='L', sp='BF', k=4, next='rab_c2')
    w('rab_c2', next='rab_c3a' if m030 else 'rab_c3', **RDK('T2', 2, 'L'))
    if m030:
        w('rab_c3a', bsel='DIN', fn='PASSB', wa='KREG', k=KREG['T3'], we=1, sz='L', next='rab_c3')
        w('rab_c3', bsel='DIN', fn='PASSB', sz='L', sp='BF', k=24, next='rab_i0')
    else:
        w('rab_c3', bsel='DIN', fn='PASSB', wa='KREG', k=KREG['T3'], we=1, sz='L', next='rab_c4')
    w('rab_c4', next='rab_cl' if m030 else 'rab_c5', **RDK('T2', 24, 'L'))
    if m030:
        w('rab_cl', ra='T1', bsel='XBUS', src='FMTVEC', k=14, binv=1, cin='ONE', fn='SUM', wa='T2', we=1, sz='L', next='rab_c5')
    w('rab_c5', ra='SP', bsel='IMM', src='K', k=32, fn='SUM', wa='SP', we=1, sz='L', next='rab_c6')
    w('rab_c6', rb='T0', bsel='RFB', fn='PASSB', sz='W', sp='SRW', next='rab_c7')
    w('rab_c7', bsel='DIN', fn='PASSB', sz='L', cond='RRW', next=('rab_c9', 'rab_c8'))
    w('rab_c8', ra='T1', mar='A', dsel='DIN', bus='WRITE', sz='L', sp='BF', next='rab_c9')
    w('rab_c9', rb='KREG', k=KREG['T3'], bsel='RFB', fn='PASSB', sz='L', sp='REDIR', last=1)
    w('rte_t', ra='SP', bsel='IMM', src='K', k=8, fn='SUM', wa='SP', we=1, sz='L', next='rte_t2')   # throwaway frame
    w('rte_t2', rb='T0', bsel='RFB', fn='PASSB', sz='W', sp='SRW', next='rte_t3')
    w('rte_t3', next='rte0')
    w('rte_bad', sp='VECK', k=14 + NOTRACE, next='exc0')                  # format error: the frame stays where it is
    # MOVES: the address is in MAR (EA routine, variant 'w'); bit 11 of the
    # extension word is the direction, SFC or DFC the address space
    # (an indexed address replaced the extension word: EWRST brings it back)
    w('moves0', sp='EWRST', cond='EW11', next=('mvs_r1', 'mvs_w'))
    w('mvs_w', rb='EW_R', dsel='RFB', bus='WRITE', sz='ISZ', sp='FCALT', last=1)
    w('mvs_r1', bus='READ', sz='ISZ', sp='FCALT', next='mvs_r2')
    w('mvs_r2', wa='EW_R', we=1, bsel='DIN', fn='PASSB', sz='ISZ', last=1)
    # CHK: the first word compared Dn with the bound.  N := sign of Dn, and
    # trap when it is set; else above the bound: trap with N clear.
    w('chk1', rb='RX_D', bsel='RFB', fn='PASSB', fl='LOGIC', sz='ISZ', cond='GT', next=('chk2', 'chk_gt'))
    w('chk_gt', sp='VECK', k=6, cond='N', next=('chk_gc', 'exc2'))    # negative comes first: N stays set
    w('chk_gc', bsel='ZERO', fn='PASSB', fl='LOGIC', sz='ISZ', next='exc2')
    w('chk2', sp='VECK', k=6, cond='N', next=('done', 'exc2'))
    # TRAPcc: skip the operand word or long word, trap if the condition holds
    TCC = dict(sp='VECK', k=7, cond='CC', next=('done', 'exc2'))
    w('sccx', cond='MC9UP', next=('sccm', 'tcc0'))
    w('tcc0', cond='EAIMM', next=('tcc_wl', 'tcc_n'))
    w('tcc_wl', cond='EACPLX', next=('tcc_w', 'tcc_l'))
    w('tcc_w', cons='C1', **TCC)
    w('tcc_l', cons='C2', **TCC)
    w('tcc_n', **TCC)

    # ---- bit operations: the mask 1 << n is in 'onehot' (loaded by the word before)
    BITFN = [dict(fn='AND'), dict(fn='XOR'), dict(fn='AND', binv=1), dict(fn='OR')]
    for k in range(4):
        wr = dict(wa='RY_D', we=1) if k else {}
        w('bit_reg%d' % k, ra='RY_D', bsel='IMM', src='ONEHOT', fl='BITZ', sz='L', last=1, **BITFN[k], **wr)
        wm = dict(dsel='RES', bus='WRITE') if k else {}
        w('bit_mem%d' % k, asel='DIN', bsel='IMM', src='ONEHOT', fl='BITZ', sz='B', last=1, **BITFN[k], **wm)
        w('bs_ld%d' % k, rb='T0', bsel='RFB', sz='L', next='bit_mem%d' % k)       # static: n is in T0
        if k:
            w('bd_ld%d' % k, rb='RX_D', bsel='RFB', sz='L', next='bit_mem%d' % k)
    w('bit_imm', ra='T0', bsel='IMM', src='ONEHOT', fn='AND', fl='BITZ', sz='L', last=1)  # BTST Dn,#imm
    w('bd_ld0', rb='RX_D', bsel='RFB', sz='L', cond='EAIMM', next=('bit_mem0', 'bit_imm'))

    # ---- MOVEP: bytes at d16(An), every second address, most significant first
    MP0 = dict(ra='RY_A', bsel='IMM', src='Q16S', fn='SUM', mar='ALU', cons='C1', sz='B')
    MPA = dict(asel='MAR', bsel='IMM', src='K', k=2, fn='SUM', mar='ALU')                  # MAR += 2
    ROL = lambda reg, n: dict(ra=reg, sp='ROLK', k=n, sz='L')
    PUT = dict(wa='T0', we=1, bsel='XBUS', src='SHRES', fn='PASSB', dsel='RES', bus='WRITE', sz='B')
    GETB = dict(wa='RX_D', we=1, bsel='DIN', fn='PASSB', sz='B')
    RDB = dict(bus='READ', sz='B')
    NEWD = dict(wa='RX_D', we=1, bsel='XBUS', src='SHRES', fn='PASSB', sz='L')
    chain('mpwl', MP0, ROL('RX_D', 8), PUT, MPA, ROL('T0', 8), PUT, MPA,
          ROL('T0', 8), PUT, MPA, ROL('T0', 8), dict(PUT, last=1))
    chain('mpww', MP0, dict(ROL('RX_D', 24), next='mpwl8'))
    chain('mprl', dict(MP0, **RDB), GETB, dict(MPA, **RDB), ROL('RX_D', 8), NEWD,
          GETB, dict(MPA, **RDB), ROL('RX_D', 8), NEWD, GETB, dict(MPA, **RDB), ROL('RX_D', 8), NEWD,
          dict(GETB, last=1))
    chain('mprw', dict(MP0, **RDB), dict(wa='T0', we=1, bsel='DIN', fn='PASSB', sz='L'), dict(MPA, **RDB),
          ROL('T0', 8), dict(NEWD, sz='W'), dict(GETB, last=1))
    MOVEP = ['mprw0', 'mprl0', 'mpww0', 'mpwl0']

    # ---- DIVU.W / DIVS.W.  The divisor is in T0 (sign-extended) with N and Z set from it.
    chain('du',
          dict(ra='T0', sp='LSLK', k=16, sz='L', cond='Z', next=('du1', 'divz')),
          dict(wa='T1', we=1, bsel='XBUS', src='SHRES', fn='PASSB', sz='L'),        # divisor << 16
          dict(ra='RX_D', rb='T1', bsel='RFB', sz='L', **NEG_B),                    # carry: quotient needs 17 bits
          dict(ra='T1', sp='LSRK', k=16, sz='L', cond='HC', next=('du4', 'divov')),
          dict(bsel='ZERO', fn='AND', sp='DIVHI', sz='L'),
          dict(ra='RX_D', bsel='XBUS', src='SHRES', sp='DIVGO', sz='L'),
          dict(wa='T0', we=1, bsel='XBUS', src='DREM', fn='PASSB', sz='L'),
          dict(ra='T0', sp='LSLK', k=16, sz='L'),
          dict(wa='RX_D', we=1, bsel='XBUS', src='SHRES', fn='PASSB', sz='L'),
          dict(wa='RX_D', we=1, bsel='XBUS', src='DQ', fn='PASSB', sz='W', fl='LOGIC', last=1))
    chain('ds',
          dict(wa='KREG', k=KREG['T3'], we=1, ra='T0', rb='RX_D', bsel='RFB', fn='XOR', sz='L',
               cond='Z', next=('ds1', 'divz')),                                     # T3: sign of the quotient
          dict(wa='T1', we=1, rb='RX_D', bsel='RFB', fn='PASSB', sz='L', fl='LOGIC',
               cond='N', next=('ds3', 'ds2')),                                      # T1: dividend
          dict(NEGT('T0'), next='ds3'),
          dict(bsel='ZERO', fn='AND', sp='DIVHI', sz='L', cond='N', next=('ds5', 'ds4')),
          dict(NEGT('T1'), next='ds5'),
          dict(ra='T1', rb='T0', bsel='RFB', sp='DIVGO', sz='L'),
          dict(rb='KREG', k=KREG['T3'], bsel='RFB', fn='PASSB', sz='L', fl='LOGIC'),
          dict(wa='T2', we=1, bsel='XBUS', src='DQ', fn='PASSB', sz='L', cond='N', next=('ds9', 'ds8')),
          dict(NEGT('T2'), next='ds9'),
          dict(ra='T2', rb='T2', bsel='RFB_S16', sz='L', fl='CMP', **NEG_B),        # Z: fits in 16 bits
          dict(wa='T1', we=1, bsel='XBUS', src='DREM', fn='PASSB', sz='L', cond='Z', next=('divov', 'ds11')),
          dict(rb='RX_D', bsel='RFB', fn='PASSB', sz='L', fl='LOGIC'),              # sign of the remainder
          dict(cond='N', next=('ds14', 'ds13')),
          dict(NEGT('T1'), next='ds14'),
          dict(ra='T1', sp='LSLK', k=16, sz='L'),
          dict(wa='RX_D', we=1, bsel='XBUS', src='SHRES', fn='PASSB', sz='L'),
          dict(wa='RX_D', we=1, rb='T2', bsel='RFB', fn='PASSB', sz='W', fl='LOGIC', last=1))

    # ---- PACK, UNPK.  The special source MISC gives, by k, a rearrangement of the last result:
    # 0 the packed byte (bits 11-8 and 3-0), 1 the unpacked word (bits 7-4 and 3-0, each in the
    # low half of a byte), 2 its low byte.  Memory forms: bytes by -(Ay), the first one read or
    # written is the less significant (docs/SPEC.md D-26).
    MISC = lambda k: dict(bsel='XBUS', src='MISC', k=k, fn='PASSB', sz='L')
    ADJ = dict(bsel='IMM', src='Q16S', cons='C1', fn='SUM')
    TOT0 = dict(wa='T0', we=1)
    RDB_Y = dict(sz='B', bus='READ', **DECR('RY_A'))
    WRB_X = dict(sz='B', bus='WRITE', rb='T0', dsel='RFB', **DECR('RX_A'))
    RDIN = dict(bsel='DIN', fn='PASSB', sz='L')                  # the last result := the byte read
    # the two bytes of the unpacked side move the register by one each, A7 too (a word in all;
    # the packed side's single byte follows the usual rule for a byte at A7): as the 68020 does,
    # per WinUAE's cputest
    RDB_Y1 = dict(RDB_Y, src='K', k=1)
    WRB_X1 = dict(WRB_X, src='K', k=1)
    chain('pk_r', dict(ra='RY_D', sz='W', **ADJ), dict(wa='RX_D', we=1, last=1, **dict(MISC(0), sz='B')))
    chain('uk_r', dict(rb='RY_D', bsel='RFB', fn='PASSB', sz='L'), dict(MISC(1), **TOT0),
          dict(wa='RX_D', we=1, ra='T0', sz='W', last=1, **ADJ))
    chain('pk_m', RDB_Y1, RDIN, dict(MISC(2), **TOT0), RDB_Y1, dict(asel='DIN', sp='LSLK', k=8, sz='L'),
          dict(ra='T0', bsel='XBUS', src='SHRES', fn='OR', sz='L', **TOT0), dict(ra='T0', sz='W', **ADJ),
          dict(MISC(0), **TOT0), dict(WRB_X, last=1))
    chain('uk_m', RDB_Y, RDIN, dict(MISC(1), **TOT0), dict(ra='T0', sz='L', **ADJ, **TOT0), WRB_X1,
          dict(ra='T0', sp='LSRK', k=8, sz='L'), dict(bsel='XBUS', src='SHRES', fn='PASSB', sz='L', **TOT0),
          dict(WRB_X1, last=1))

    # ---- EXG
    T0X = lambda reg: dict(wa='T0', we=1, rb=reg, bsel='RFB', fn='PASSB', sz='L')
    MOVR = lambda d, s_: dict(wa=d, we=1, rb=s_, bsel='RFB', fn='PASSB', sz='L')
    chain('xdd', MOVR('RX_D', 'RY_D'), dict(MOVR('RY_D', 'T0'), last=1))
    chain('xaa', T0X('RX_A'), MOVR('RX_A', 'RY_A'), dict(MOVR('RY_A', 'T0'), last=1))
    chain('xda', T0X('RX_D'), MOVR('RX_D', 'RY_A'), dict(MOVR('RY_A', 'T0'), last=1))

    # ---- DBcc.  Its first word is built into the core (cr68020.v, use_dbf): target := the address of the
    # displacement word + the displacement, and the redirect there unless the condition holds or the counter's
    # low word is zero; if the condition holds, that word is the last one.  The count follows here: while the
    # target is being fetched, or, with a counter of zero, before the instruction behind this one.
    w('db0', ra='RY_D', wa='RY_D', we=1, bsel='IMM', src='K', k=1, binv=1, cin='ONE', fn='SUM', sz='W', last=1)
    w('sccm', bsel='IMM', src='CC', fn='PASSB', dsel='RES', bus='WRITE', sz='B', last=1)

    # ---- immediate to CCR
    for nm, fn in (('or', 'OR'), ('and', 'AND'), ('eor', 'XOR')):
        chain('ccr_' + nm, dict(wa='T0', we=1, bsel='IMM', src='Q16S', fn='PASSB', cons='C1', sz='W'),
              dict(ra='T0', bsel='XBUS', src='SR', fn=fn, fl='CCRW', sz='W', last=1))

    # ---- immediate to SR (privileged)
    for nm, fn in (('or', 'OR'), ('and', 'AND'), ('eor', 'XOR')):
        chain('sr_' + nm, dict(wa='T0', we=1, bsel='IMM', src='Q16S', fn='PASSB', cons='C1', sz='W'),
              dict(ra='T0', bsel='XBUS', src='SR', fn=fn, sz='W', sp='SRW', next='refill'))

    # ---- MULS.L / MULU.L.  The extension word is latched: Dl in bits 14-12, signed in bit 11 (the core
    # takes the signedness of a MULS word from there in this row), 64-bit result in bit 10, Dh in bits 2-0.
    ML = dict(ra='EW_D12', sp='MULS', sz='L', cond='EW10', next=('ml32', 'ml64'))
    w('ml_r', rb='RY_D', bsel='RFB', **ML)
    w('ml_m', bsel='DIN', **ML)
    w('ml_i', bsel='IMM', src='Q32', cons='C2', **ML)
    w('ml_x', sp='EWRST', next='ml_m')          # an indexed address replaced the extension word
    w('ml32', wa='EW_D12', we=1, bsel='XBUS', src='PLO', fn='PASSB', sz='L', fl='MUL', last=1)
    # 64 bits: the low half (Z of the low half), then the high half (N; Z of both)
    # (the low half is written first: with Dh = Dl the register ends up with the high half, as on
    # the 68020 per WinUAE's cputest; the manual leaves that case undefined)
    w('ml64', wa='EW_D12', we=1, bsel='XBUS', src='PLO', fn='PASSB', sz='L', fl='LOGIC', next='ml64b')
    w('ml64b', wa='EW_D0', we=1, bsel='XBUS', src='PHI', fn='PASSB', sz='L', fl='ZS', last=1)

    # ---- DIVU.L / DIVS.L.  Extension word: Dq in bits 14-12, signed in bit 11, 64-bit dividend (Dr:Dq)
    # in bit 10, Dr in bits 2-0.  The divisor goes to T0 with N and Z set from it; then eight ways on
    # the form and on Z.  The divider is unsigned, 64 by 32 bits; the quotient must fit in 32 bits,
    # which "high half < divisor" guarantees.  Dr is written before Dq, so Dq wins when they are the same.
    DV = dict(wa='T0', we=1, fn='PASSB', sz='L', fl='LOGIC', next='dv0')
    w('dv_r', rb='RY_D', bsel='RFB', **DV)
    w('dv_m', bsel='DIN', **DV)
    w('dv_i', bsel='IMM', src='Q32', cons='C2', **DV)
    w('dv_x', sp='EWRST', next='dv_m')
    T3 = KREG['T3']
    TST = lambda reg, **kw: dict(rb=reg, bsel='RFB', fn='PASSB', sz='L', fl='LOGIC', **kw)
    SETX = lambda reg, src: dict(wa=reg, we=1, bsel='XBUS', src=src, fn='PASSB', sz='L')
    w('dv0', disp='OPX', cond='Z', next=F.tab('dvu32', 'divz', 'dvu64', 'divz', 'dvs32', 'divz', 'dvs64', 'divz'))
    # unsigned
    w('dvu32', bsel='ZERO', fn='AND', sp='DIVHI', sz='L', next='dvu_go')
    w('dvu64', ra='EW_D0', rb='T0', bsel='RFB', sz='L', next='dvu64b', **NEG_B)          # carry: Dr >= divisor
    w('dvu64b', ra='EW_D0', bsel='ZERO', fn='SUM', sp='DIVHI', sz='L', cond='HC', next=('dvu_go', 'divov'))
    w('dvu_go', ra='EW_D12', rb='T0', bsel='RFB', sp='DIVGO', sz='L', next='dvu_r')
    w('dvu_r', next='dvu_q', **SETX('EW_D0', 'DREM'))
    w('dvu_q', fl='LOGIC', last=1, **SETX('EW_D12', 'DQ'))
    # signed: T2:T1 := |dividend|, T3 := sign of the quotient, T0 := |divisor|
    w('dvs32', wa='T1', we=1, next='dvs32b', **TST('EW_D12'))
    w('dvs32b', wa='KREG', k=T3, we=1, ra='T0', rb='T1', bsel='RFB', fn='XOR', sz='L', cond='N', next=('dvs32d', 'dvs32c'))
    w('dvs32c', next='dvs32d', **NEGT('T1'))
    w('dvs32d', wa='T2', we=1, bsel='ZERO', fn='PASSB', sz='L', next='dsd0')
    w('dvs64', next='dvs64b', **MOVR('T1', 'EW_D12'))
    w('dvs64b', wa='T2', we=1, next='dvs64c', **TST('EW_D0'))
    w('dvs64c', wa='KREG', k=T3, we=1, ra='T0', rb='T2', bsel='RFB', fn='XOR', sz='L', cond='N', next=('dsd0', 'dvs64d'))
    w('dvs64d', next='dvs64e', **NEGT('T1'))                                             # carry: the low half is 0
    w('dvs64e', wa='T2', we=1, ra='ZERO', rb='T2', bsel='RFB', binv=1, fn='SUM', sz='L', cond='HC', next=('dsd0', 'dvs64f'))
    w('dvs64f', wa='T2', we=1, ra='T2', bsel='IMM', src='K', k=1, fn='SUM', sz='L', next='dsd0')
    w('dsd0', next='dsd1', **TST('T0'))
    w('dsd1', ra='T2', bsel='ZERO', fn='SUM', sp='DIVHI', sz='L', cond='N', next=('dsd3', 'dsd2'))
    w('dsd2', next='dsd3', **NEGT('T0'))
    w('dsd3', ra='T2', rb='T0', bsel='RFB', sz='L', next='dsd4', **NEG_B)                # carry: quotient needs 33 bits
    w('dsd4', k=T3, cond='HC', next=('dsd5', 'divov'), **TST('KREG'))                    # N: sign of the quotient
    w('dsd5', ra='T1', rb='T0', bsel='RFB', sp='DIVGO', sz='L', next='dsd6')
    w('dsd6', cond='N', next=('dsp0', 'dsn0'), **SETX('T1', 'DQ'))
    # a quotient that is not negative must be below 2^31; a negative one not below -2^31
    w('dsp0', next='dsp1', **TST('T1'))
    w('dsp1', cond='N', next=('dsr0', 'divov'), **SETX('T2', 'DREM'))
    w('dsn0', next='dsn1', **NEGT('T1'))
    w('dsn1', next='dsn2', **TST('T1'))
    w('dsn2', cond='GT', next=('dsr0', 'divov'), **SETX('T2', 'DREM'))
    # the remainder takes the sign of the dividend, which is still in its register
    w('dsr0', cond='EW10', next=('dsr32', 'dsr64'))
    w('dsr32', next='dsr1', **TST('EW_D12'))
    w('dsr64', next='dsr1', **TST('EW_D0'))
    w('dsr1', cond='N', next=('dsw0', 'dsr2'))
    w('dsr2', next='dsw0', **NEGT('T2'))
    w('dsw0', next='dsw1', **MOVR('EW_D0', 'T2'))
    w('dsw1', fl='LOGIC', last=1, **MOVR('EW_D12', 'T1'))

    # ---- CHK2, CMP2.  The address of the bounds is in MAR; the extension word names the register
    # (bits 15-12) and, in bit 11, CHK2.  Everything is compared as 32 bits: the bounds arrive sign-
    # extended, a data register is sign-extended from the operand size, an address register is taken
    # whole.  With d = Rn - lower and s = upper - lower (modulo 2^32) the register is out of bounds
    # when d > s (unsigned): this serves bounds read as signed and as unsigned numbers alike.
    # Z: Rn equals a bound.  N and V are undefined.
    SUBT = lambda a, b: dict(wa=a, we=1, ra=a, rb=b, bsel='RFB', sz='L', **NEG_B)
    w('k2_a', next='k2_5', **MOVR('T2', 'EW_R'))
    w('k2_5', fl='CMP', next='k2_6', **SUBT('T2', 'T0'))                                 # Z: Rn = lower bound
    w('k2_6', cond='Z', next=('k2_7', 'k2_eq'), **SUBT('T1', 'T0'))
    w('k2_7', ra='T1', rb='T2', bsel='RFB', sz='L', fl='CMP', next='k2_8', **NEG_B)       # C: d > s; Z: d = s
    w('k2_eq', bsel='ZERO', fn='PASSB', sz='L', fl='LOGIC', next='k2_8')
    w('k2_8', cond='C', next=('done', 'k2_9'))
    w('k2_9', sp='VECK', k=6, cond='EW11', next=('done', 'exc2'))
    for i, sz in enumerate(SZ):
        chain('k2%s_' % sz, dict(bus='READ', sz=sz), dict(wa='T0', we=1, bsel='DIN', fn='PASSB', sz='L'),
              dict(asel='MAR', bsel='IMM', src='K', k=1 << i, fn='SUM', mar='ALU', bus='READ', sz=sz),
              dict(wa='T1', we=1, bsel='DIN', fn='PASSB', sz='L', cond='EW15', next=('k2%s_4' % sz, 'k2_a')),
              dict(wa='T2', we=1, rb='EW_R', bsel=['RFB_S8', 'RFB_S16', 'RFB'][i], fn='PASSB', sz='L', next='k2_5'))
        w('k2%s_x' % sz, sp='EWRST', next='k2%s_0' % sz)

    # ---- CAS, CAS2 (one flow for the three sizes: the size is the row's).  Extension word: Du in
    # bits 8-6, Dc in bits 2-0.  The operand is read with the read-modify-write output raised; it
    # falls after the write, or at the end of the instruction when the compare fails and nothing is
    # written.  "Dc := operand" is done before the outcome is known: it changes nothing when they are equal.
    DU = dict(rb='KREG', k=KREG_DU, dsel='RFB', bus='WRITE', sz='ISZ')
    CMPDC = dict(rb='EW_D0', bsel='RFB', sz='ISZ', fl='CMP', **NEG_B)
    DCDIN = dict(wa='EW_D0', we=1, bsel='DIN', fn='PASSB', sz='ISZ')
    w('cas_m', cond='EAIMM', next=('cas_0', 'c2_0'))            # the "immediate" mode is CAS2
    w('cas_x', sp='EWRST', next='cas_0')
    chain('cas_', dict(bus='RMWRD', sz='ISZ'), dict(asel='DIN', **CMPDC),
          dict(DCDIN, cond='Z', next=('done', 'cas_3')), dict(DU, last=1))
    # CAS2: both operands are read, (Rn1) first.  The first extension word is in ew until the second
    # is latched over it; EWRST brings the first back.  When both compares hold, (Rn1) := Du1 and
    # then (Rn2) := Du2.  When one fails, Dc1 := operand 1 and then Dc2 := operand 2 (so operand 2
    # when they are the same register: the first one is then not written at all).
    # (S6, the 68030 only) The second extension word is taken before the first read: a fault of that read then
    # finds the whole instruction taken from the stream, so a handler that marks the cycle as done (DF cleared;
    # docs/MMU_SPEC.md 10.3) continues behind the instruction and not at its last word.  Rn1's address and Dc1's
    # value wait in T1 and T2.  Two more micro-words and clocks than the 68020's flow.
    chain('c2_', *([MOVR('T1', 'EW_R'),
                    dict(wa='T2', we=1, rb='EW_D0', bsel='RFB', fn='PASSB', sz='L', sp='EWLD', cons='C1'),
                    dict(ra='T1', mar='A', bus='RMWRD', sz='ISZ'),
                    dict(wa='T0', we=1, bsel='DIN', fn='PASSB', sz='L'),
                    dict(CMPDC, ra='T0', rb='T2'),
                    dict(ra='EW_R', mar='A', bus='RMWRD', sz='ISZ', cond='Z', next=('c2_f1', 'c2_6')),
                    dict(asel='DIN', **CMPDC),
                    dict(DCDIN, cond='Z', next=('done', 'c2_8'))] if m030 else
                   [dict(ra='EW_R', mar='A', bus='RMWRD', sz='ISZ'),
                    dict(wa='T0', we=1, bsel='DIN', fn='PASSB', sz='L'),
                    dict(ra='T0', sp='EWLD', cons='C1', **CMPDC),
                    dict(ra='EW_R', mar='A', bus='RMWRD', sz='ISZ', cond='Z', next=('c2_f1', 'c2_4')),
                    dict(asel='DIN', **CMPDC),
                    dict(DCDIN, cond='Z', next=('done', 'c2_6'))]),
          MOVR('T1', 'EW_R'),
          dict(wa='T2', we=1, rb='KREG', k=KREG_DU, bsel='RFB', fn='PASSB', sz='L', sp='EWRST'),
          dict(ra='EW_R', mar='A', **DU),
          dict(ra='T1', mar='A', rb='T2', dsel='RFB', bus='WRITE', sz='ISZ', last=1))
    w('c2_f1', cond='DCSAME', next=('c2_f2', 'done'), **DCDIN)
    w('c2_f2', sp='EWRST', next='c2_f3')
    w('c2_f3', wa='EW_D0', we=1, rb='T0', bsel='RFB', fn='PASSB', sz='ISZ', last=1)

    # ---- bit fields (BFTST BFEXTU BFCHG BFEXTS BFCLR BFFFO BFSET BFINS).  docs/ARCH.md section 14.
    # The offset goes to T0 and its low five bits to the core's offset latch, the width to the width
    # latch.  The field is brought to the top of a long word ("L"): a data register is rotated left by
    # the offset; from memory the bytes that hold the field are read in one access (1, 2, 3 or 4
    # bytes; the core works the size out) and shifted left, and a fifth byte, when the field needs
    # one, is read on its own and joined.  T1 := L AND mask (the field's bits, the rest 0) gives the
    # flags.  The instructions that change the field form the bits that change (in T1, same place)
    # and exclusive-or them back: rotated right into the register, or shifted right onto the bytes read.
    # Shift words in these rows take type (k bits 1-0: 0 arithmetic, 1 logical, 3 rotate), direction
    # (bit 2: left) and count (bits 5-3: 0 offset, 1 32 - width, 2 memory alignment, 3 three,
    # 5 eight minus the bit offset in the byte) from k.
    VSH = lambda sel, typ, left=0, sz='L', **kw: dict(sp='SHIFT', k=(sel << 3) | (left << 2) | typ, sz=sz, **kw)
    BFMASK, BFFFO = 6, 7
    SHR = dict(bsel='XBUS', src='SHRES', sz='L')
    WB = ('bf_wbm', 'bf_wbr')
    w('bf_mx', sp='EWRST', next='bf_h1')
    w('bf_h1', wa='T0', we=1, ra='KREG', k=KREG_BFO, bsel='XBUS', src='MISC', fn='SUM', sz='L', next='bf_h2')
    w('bf_h2', ra='KREG', k=KREG_BFW, bsel='XBUS', src='MISC', fn='SUM', sz='L', cond='EAREG', next=('bf_m3', 'bf_r3'))
    TAIL = F.tab('done', 'bf_xu', 'bf_chg', 'bf_xs', 'bf_clr', 'bf_ffo', 'bf_set', 'bf_ins')
    FLAGS = dict(wa='T1', we=1, bsel='XBUS', src='MISC', k=BFMASK, fn='AND', sz='L', fl='LOGIC', disp='OPX', next=TAIL)
    # a data register
    w('bf_r3', next='bf_r4', **VSH(0, 3, 1, ra='RY_D'))
    w('bf_r4', asel='SPC', **FLAGS)                     # (A operand: the shift result, see the core)
    # memory: MAR := address + (offset >> 3), arithmetic
    w('bf_m3', next='bf_m4', **VSH(3, 0, ra='T0'))
    w('bf_m4', asel='MAR', fn='SUM', mar='ALU', bus='READ', next='bf_m5', **dict(SHR, sz='ISZ'))
    w('bf_m5', asel='DIN', bsel='ZERO', fn='SUM', wa='T2', we=1, cond='BF5', next=('bf_m6', 'bf_f0'), **VSH(2, 1, 1))
    w('bf_m6', asel='SPC', **FLAGS)
    # five bytes: T2 holds the first four; the fifth supplies the field's last bits
    chain('bf_f', dict(wa='T1', we=1, fn='PASSB', **SHR),
          dict(asel='MAR', bsel='IMM', src='K', k=4, fn='SUM', mar='ALU', bus='READ', sz='B'),
          VSH(5, 1, 0, sz='B', asel='DIN'),
          dict(wa='T1', we=1, ra='T1', fn='OR', **SHR),
          dict(ra='T1', **FLAGS))
    # the tails
    w('bf_xu', next='bf_x2', **VSH(1, 1, ra='T1'))
    w('bf_xs', next='bf_x2', **VSH(1, 0, ra='T1'))
    w('bf_x2', wa='EW_D12', we=1, fn='PASSB', last=1, **SHR)
    # (the whole offset is added, for a data register too: as the 68020 does, per WinUAE's cputest)
    w('bf_ffo', rb='T1', bsel='RFB', fn='PASSB', sz='L', next='bf_ffm')
    w('bf_ffm', wa='EW_D12', we=1, ra='T0', bsel='XBUS', src='MISC', k=BFFFO, fn='SUM', sz='L', last=1)
    w('bf_chg', wa='T1', we=1, bsel='XBUS', src='MISC', k=BFMASK, fn='PASSB', sz='L', cond='EAREG', next=WB)
    w('bf_set', wa='T1', we=1, ra='T1', bsel='XBUS', src='MISC', k=BFMASK, fn='XOR', sz='L', cond='EAREG', next=WB)
    w('bf_clr', cond='EAREG', next=WB)
    w('bf_ins', next='bf_ins2', **VSH(1, 1, 1, ra='EW_D12'))
    w('bf_ins2', fn='PASSB', fl='LOGIC', next='bf_ins3', **SHR)                  # flags of the value inserted
    w('bf_ins3', wa='T1', we=1, ra='T1', fn='XOR', cond='EAREG', next=WB, **SHR)
    w('bf_wbr', next='bf_wbr2', **VSH(0, 3, 0, ra='T1'))
    w('bf_wbr2', wa='RY_D', we=1, ra='RY_D', fn='XOR', last=1, **SHR)
    w('bf_wbm', cond='BF5', next=('bf_wbm2', 'bf_w0'), **VSH(2, 1, 0, ra='T1'))
    w('bf_wbm2', asel='DIN', fn='XOR', dsel='RES', bus='WRITE', last=1, **dict(SHR, sz='ISZ'))
    chain('bf_w', dict(wa='T2', we=1, ra='T2', fn='XOR', **SHR),
          VSH(5, 1, 1, ra='T1'),
          dict(SHR, asel='DIN', fn='XOR', dsel='RES', bus='WRITE', sz='B'),
          dict(asel='MAR', bsel='IMM', src='K', k=4, binv=1, cin='ONE', fn='SUM', mar='ALU',
               rb='T2', dsel='RFB', bus='WRITE', sz='L', last=1))

    def eas(dn, mem, idx, imm):
        """A table by mode class for rows that latch an extension word first."""
        return F.tab(dn, 'unimpl', mem, mem, mem, mem, idx, mem, mem, mem, idx, imm, *(['unimpl'] * 4))
    if fpu or m030:
        G = Flow()
    if fpu:
        fp_rows = fp_flows(G, SAVE, T1X, T1SPC, PUSHW, PUSHL, m030)
    if m030:
        mm_flows(G)
    # the rows whose flow stands in the second bank
    upper = lambda r: bool((fpu and r >> 3 == 0xF200 >> 9) or (m030 and r == 0xF000 >> 6))

    E = [None] * 1024           # entry rows
    P = [('NONE', 0)] * 1024    # predecode: (eak, isz)
    ILL = dict(sp='VECK', k=4 + NOTRACE, next='exc0', vclass='ANY')

    alu = {  # line -> operation
        0xD: dict(fn='SUM', fl='ADD'), 0x9: dict(fn='SUM', binv=1, cin='ONE', fl='SUB'),
        0xC: dict(fn='AND', fl='LOGIC'), 0x8: dict(fn='OR', fl='LOGIC'),
        0xB: dict(fn='SUM', binv=1, cin='ONE', fl='CMP'),
    }
    EORF = dict(fn='XOR', fl='LOGIC')

    for r in range(1024):
        op = r << 6
        line, b8, ss = op >> 12, (op >> 8) & 1, (op >> 6) & 3
        rxm = (op >> 9) & 7          # opcode bits 11-9
        om = (op >> 6) & 7           # opcode bits 8-6
        e = None
        if line == 0xA:
            e = dict(sp='VECK', k=10 + NOTRACE, next='exc0', vclass='ANY')
        elif fpu and r >> 3 == 0xF200 >> 9:                         # FPU: coprocessor 1
            P[r], e = fp_rows[om]
        elif m030 and r == 0xF000 >> 6:                             # 68030: the MMU instructions (mm_flows)
            # The command word is latched and the core checks it (cr68020.v, mm_ok): it leaves for the line F trap,
            # or for the flow of a form without an address, before the word behind this one acts.  Every other form
            # has a control alterable mode: the address routine runs and returns into the block at MMX_ENTRY.
            # (EAS and a 'next' only so that the first word is one the early decode already has.)
            P[r] = ('AD', 2)
            e = dict(sp='EWLD', cons='C1', sz='L', vclass='ANY', ear=1, disp='EAS', next='mm_done')
        elif line == 0xF:
            e = dict(sp='VECK', k=11 + NOTRACE, next='exc0', vclass='ANY')
        elif line == 0 and b8:                                      # BTST/BCHG/BCLR/BSET Dn,<ea>; MOVEP
            k = ss
            P[r] = ('RMW' if k else 'RD', 0)
            e = dict(wa='T0', we=1, rb='RX_D', bsel='RFB', fn='PASSB', sz='B', aan=1,
                     vclass='ALT' if k else 'ALL', disp='EA4',
                     next=F.tab('bit_reg%d' % k, MOVEP[k], 'bd_ld%d' % k, 'bd_ld%d' % k))
        elif line == 0 and rxm == 4:                                # the same with a static bit number
            k = ss
            P[r] = ('RMW' if k else 'RD', 0)
            e = dict(wa='T0', we=1, bsel='IMM', src='Q16S', fn='PASSB', cons='C1', sz='B', ear=1,
                     vclass='DALT' if k else 'DATANI', cond='EAREG',
                     next=('bs_ld%d' % k, 'bit_reg%d' % k))
        elif line == 0 and ss != 3 and rxm in (0, 1, 2, 3, 5, 6):   # ORI ANDI SUBI ADDI EORI CMPI
            a = {0: alu[8], 1: alu[0xC], 2: alu[9], 3: alu[0xD], 5: EORF, 6: alu[0xB]}[rxm]
            sz = SZ[ss]
            s, c = ('Q32', 'C2') if ss == 2 else ('Q16S', 'C1')
            cmp_ = rxm == 6
            P[r] = ('RD' if cmp_ else 'RMW', ss)
            mem = cont('imm%d_%s' % (rxm, sz), asel='DIN', rb='T0', bsel='RFB', sz=sz, last=1, **a,
                       **({} if cmp_ else dict(dsel='RES', bus='WRITE')))
            ccr = 'unimpl'
            if ss < 2 and rxm in (0, 1, 5):                         # to CCR, to SR
                ccr = ('sr_' if ss else 'ccr_') + {0: 'or', 1: 'and', 5: 'eor'}[rxm] + '0'
            e = dict(ra='RY_D', bsel='IMM', src=s, cons=c, sz=sz, last=1, aimm=1, ear=1, pfx='IMMT',
                     vclass='DATANI' if cmp_ else 'DALTI' if (ss < 2 and rxm in (0, 1, 5)) else 'DALT',
                     cond='EAIMM', next=(mem, ccr), **a, **({} if cmp_ else dict(wa='RY_D', we=1)))
        elif line == 0 and ss == 3 and rxm < 3:                     # CHK2, CMP2
            P[r] = ('AD', rxm)
            e = dict(sp='EWLD', cons='C1', sz=SZ[rxm], vclass='CTL', ear=1, disp='EA4',
                     next=F.tab('unimpl', 'unimpl', 'k2%s_0' % SZ[rxm], 'k2%s_x' % SZ[rxm]))
        elif line == 0 and ss == 3 and rxm >= 5:                    # CAS, CAS2
            P[r] = ('WR', rxm - 5)
            e = dict(sp='EWLD', cons='C1', sz=SZ[rxm - 5], vclass='MALTI' if rxm > 5 else 'MALT', ear=1,
                     disp='EA4', next=F.tab('unimpl', 'unimpl', 'cas_m', 'cas_x'))
        elif line == 0 and rxm == 7 and ss != 3:                    # MOVES (privileged)
            P[r] = ('WR', ss)
            e = dict(sp='EWLD', cons='C1', sz=SZ[ss], vclass='MALT', ear=1, next='moves0')
        elif line == 7 and not b8:                                  # MOVEQ
            e = dict(wa='RX_D', we=1, bsel='IMM', src='IR8S', fn='PASSB', sz='L', fl='LOGIC',
                     last=1, vclass='ANY')
        elif line in (1, 2, 3):                                     # MOVE, MOVEA
            sz = {1: 'B', 3: 'W', 2: 'L'}[line]
            vc = 'DATA' if sz == 'B' else 'ALL'
            P[r] = ('RD', CODES['sz'][sz])
            t = 'mv%s' % sz
            s, c = ('Q32', 'C2') if sz == 'L' else ('Q16S', 'C1')
            A = None
            if om == 0:
                e = dict(ra='RX_D', rb='RY_EA', bsel='RFB', fn='PASSB', wa='RX_D', we=1, sz=sz,
                         fl='LOGIC', last=1, vclass=vc,
                         next=cont(t + '_dn', ra='RX_D', bsel='DIN', fn='PASSB', wa='RX_D', we=1,
                                   sz=sz, fl='LOGIC', last=1))
            elif om == 1 and sz != 'B':
                bs = 'RFB_S16' if sz == 'W' else 'RFB'
                e = dict(rb='RY_EA', bsel=bs, fn='PASSB', wa='RX_A', we=1, sz=sz, last=1,
                         vclass='ALL',
                         next=cont('mva', bsel='DIN', fn='PASSB', wa='RX_A', we=1, sz='L', last=1))
            elif om == 2:
                e = dict(ra='RX_A', mar='A', rb='RY_EA', bsel='RFB', fn='PASSB', dsel='RES',
                         bus='WRITE', sz=sz, fl='LOGIC', last=1, vclass=vc,
                         next=cont(t + '_ind', ra='RX_A', mar='A', dsel='DIN', bus='WRITE', sz=sz,
                                   fl='LOGICD', last=1))
            elif om == 3:
                A, nm = INCR('RX_A'), 'pi'
            elif om == 4:
                A, nm = DECR('RX_A'), 'pd'
            elif om == 5:
                A, nm = dict(ra='RX_A', bsel='IMM', src='Q16S', fn='SUM', mar='ALU', cons='C1'), 'd16'
            elif om == 7 and rxm == 0:
                A, nm = dict(bsel='IMM', src='Q16S', fn='PASSB', mar='ALU', cons='C1'), 'absw'
            elif om == 7 and rxm == 1:
                A, nm = dict(bsel='IMM', src='Q32', fn='PASSB', mar='ALU', cons='C2'), 'absl'
            elif om == 6:                                           # d8(An,Xn), brief format
                X1 = dict(ra='RX_A', bsel='IMM', src='Q8S', fn='SUM', mar='ALU', cons='C1', sp='EWLD', sz=sz)
                X2 = dict(rb='EW_R', sp='XSEW', sz=sz, cond='EW8')        # brief or full format
                X3 = dict(asel='MAR', bsel='XS', fn='SUM', mar='ALU', bus='WRITE', sz=sz, fl='LOGICD', last=1)
                x3r = cont(t + '_x3r', rb='RY_EA', dsel='RFB', **X3)
                x3m = cont(t + '_x3m', dsel='DIN', **X3)
                x3t = cont(t + '_x3t', rb='T0', dsel='RFB', **X3)
                # full format: the data goes to T0 first, then the tree
                xfr = cont('mv_xfr', wa='T0', we=1, rb='RY_EA', bsel='RFB', fn='PASSB', sz='L', disp='EWB', next=FT['d'])
                xfm = cont('mv_xfm', wa='T0', we=1, bsel='DIN', fn='PASSB', sz='L', disp='EWB', next=FT['d'])
                xft = cont('mv_xft', disp='EWB', next=FT['d'])
                imm = cont(t + '_xi', wa='T0', we=1, bsel='IMM', src=s, cons=c, fn='PASSB', sz=sz,
                           next=cont(t + '_x1t', next=cont(t + '_x2t', next=(x3t, xft), **X2), **X1))
                x2r = cont(t + '_x2r', next=(x3r, xfr), **X2)
                x1m = cont(t + '_x1m', next=cont(t + '_x2m', next=(x3m, xfm), **X2), **X1)
                # by the source's mode class: a register (the first word ran), memory, immediate
                e = dict(vclass=vc, aimm=1, disp='EAS',
                         next=F.tab(x2r, x2r, *([x1m] * 9), imm, *(['unimpl'] * 4)), **X1)
            if A is not None:
                W = dict(bus='WRITE', sz=sz, fl='LOGICD', last=1)
                imm = cont('%s_%s_i' % (t, nm), wa='T0', we=1, bsel='IMM', src=s, cons=c, fn='PASSB', sz=sz,
                           next=cont('%s_%s_t' % (t, nm), rb='T0', dsel='RFB', **A, **W))
                e = dict(rb='RY_EA', dsel='RFB', vclass=vc, aimm=1, cond='EAIMM',
                         next=(cont('%s_%s' % (t, nm), dsel='DIN', **A, **W), imm), **A, **W)
        elif line in alu and om in (0, 1, 2):                       # op <ea>,Dn
            a = alu[line]; sz = SZ[om]
            wr = dict(wa='RX_D', we=1) if line != 0xB else {}
            vc = 'DATA' if (line in (0xC, 0x8) or sz == 'B') else 'ALL'
            P[r] = ('RD', om)
            e = dict(ra='RX_D', rb='RY_EA', bsel='RFB', sz=sz, last=1, vclass=vc, **a, **wr,
                     next=cont('alu%x_%s' % (line, sz), ra='RX_D', bsel='DIN', sz=sz, last=1,
                               **a, **wr))
        elif line in (0xD, 0x9, 0xB) and om in (3, 7):              # ADDA, SUBA, CMPA
            a = dict(alu[line]); isz = 1 if om == 3 else 2
            a['fl'] = 'CMP' if line == 0xB else 'NONE'
            wr = dict(wa='RX_A', we=1) if line != 0xB else {}
            P[r] = ('RD', isz)
            e = dict(ra='RX_A', rb='RY_EA', bsel='RFB_S16' if om == 3 else 'RFB', sz='L', last=1,
                     vclass='ALL', **a, **wr,
                     next=cont('alua%x' % line, ra='RX_A', bsel='DIN', sz='L', last=1, **a, **wr))
        elif line in (0xC, 0x8) and om in (3, 7):                   # MULU, MULS, DIVU, DIVS (word)
            P[r] = ('RD', 1)
            if line == 0xC:
                m = dict(ra='RX_D', sp='MULS' if om == 7 else 'MULU', sz='W')
                m2 = cont('mul2', wa='RX_D', we=1, bsel='XBUS', src='PLO', fn='PASSB', sz='L', fl='LOGIC', last=1)
                e = dict(rb='RY_EA', bsel='RFB', vclass='DATA', cond='EAMEM',
                         next=(m2, cont('mulm%d' % om, bsel='DIN', next=m2, **m)), **m)
            else:
                d = dict(wa='T0', we=1, fn='PASSB', sz='W', fl='LOGIC')
                go = 'ds0' if om == 7 else 'du0'
                e = dict(rb='RY_EA', bsel='RFB_S16', vclass='DATA', cond='EAMEM',
                         next=(go, cont('divm%d' % om, bsel='DIN', next=go, **d)), **d)
        elif line in (0xD, 0x9, 0xC, 0x8, 0xB) and om in (4, 5, 6): # op Dn,<mem>; register forms are others
            sz = SZ[om - 4]
            a = EORF if line == 0xB else alu[line]
            P[r] = ('RMW', om - 4)
            mem = cont('alum%x_%s' % (line, sz), asel='DIN', rb='RX_D', bsel='RFB', sz=sz,
                       dsel='RES', bus='WRITE', last=1, **a)
            RD1 = lambda reg, s_: dict(sz=s_, bus='READ', **DECR(reg))
            TDIN = dict(wa='T0', we=1, bsel='DIN', fn='PASSB', sz='L')
            if line in (0xD, 0x9):                                  # ADDX, SUBX
                x = dict(fn='SUM', cin='X', fl='ADDX') if line == 0xD else dict(fn='SUM', binv=1, cin='NX', fl='SUBX')
                xm = chain('x%x%s_' % (line, sz), RD1('RY_A', sz), TDIN, RD1('RX_A', sz),
                           dict(asel='DIN', rb='T0', bsel='RFB', sz=sz, dsel='RES', bus='WRITE', last=1, **x))
                e = dict(ra='RX_D', rb='RY_D', bsel='RFB', wa='RX_D', we=1, sz=sz, last=1, aan=1,
                         vclass='ALT', cond='EAREG', next=(mem, xm), **x)
            elif line == 0xB:                                       # EOR Dn,<ea>; CMPM
                RI = lambda reg: dict(sz=sz, bus='READ', **INCR(reg))
                # (the read of (Ay)+ is the built-in first word: cr68020.v, use_cmpm.  The word that keeps its
                # data starts the read at (Ax); the step of Ax follows while that read is on its way)
                cm = chain('cmpm%s_' % sz,
                           dict(ra='RX_A', mar='A', bus='READ', wa='T0', we=1, bsel='DIN', fn='PASSB', sz=sz),
                           dict(ra='RX_A', bsel='IMM', src='SIZE', fn='SUM', wa='RX_A', we=1, sz=sz),
                           dict(asel='DIN', rb='T0', bsel='RFB', sz=sz, last=1, **alu[0xB]))
                e = dict(ra='RY_D', rb='RX_D', bsel='RFB', wa='RY_D', we=1, sz=sz, last=1, aan=1,
                         vclass='ALT', cond='EAREG', next=(mem, cm), **a)
            elif om == 4:                                           # ABCD, SBCD
                x = dict(fn='SUM', cin='X') if line == 0xC else dict(fn='SUM', binv=1, cin='NX')
                BCDW = dict(bsel='XBUS', src='BCD', fn='PASSB', sz='B', fl='BCD', last=1)
                r2 = cont('bcd_r2', wa='RX_D', we=1, **BCDW)
                bm = chain('bcd%x_' % line, RD1('RY_A', 'B'), TDIN, RD1('RX_A', 'B'),
                           dict(asel='DIN', rb='T0', bsel='RFB', sz='B', **x),
                           dict(dsel='RES', bus='WRITE', **BCDW))
                e = dict(ra='RX_D', rb='RY_D', bsel='RFB', sz='B', aan=1, vclass='ALT', disp='EA4',
                         next=F.tab(r2, bm, mem, mem), **x)
            elif line == 0xC and om == 5:                           # EXG Dx,Dy / Ax,Ay
                e = dict(aan=1, vclass='ALT', disp='EA4', next=F.tab('xdd0', 'xaa0', mem, mem), **T0X('RX_D'))
            elif line == 0xC:                                       # EXG Dx,Ay
                e = dict(sz='L', aan=1, adn=1, vclass='ALT', disp='EA4', next=F.tab('unimpl', 'xda0', mem, mem))
            else:                                                   # PACK, UNPK
                nm = 'pk' if om == 5 else 'uk'
                e = dict(sz=sz, aan=1, adn=1, vclass='ALT', disp='EA4', next=F.tab(nm + '_r0', nm + '_m0', mem, mem))
        elif line == 5 and ss != 3:                                 # ADDQ, SUBQ
            a = alu[0x9] if b8 else alu[0xD]; sz = SZ[ss]
            P[r] = ('RMW', ss)
            e = dict(ra='RY_EA', bsel='IMM', src='QUICK', wa='RY_EA', we=1, sz=sz, last=1,
                     vclass='ALT' if ss else 'DALT', aan=1, cond='EAREG', **a,     # no byte size to An
                     next=(cont('q%d_%s' % (b8, sz), asel='DIN', bsel='IMM', src='QUICK', sz=sz,
                                dsel='RES', bus='WRITE', last=1, **a),
                           cont('q%d_an' % b8, ra='RY_A', bsel='IMM', src='QUICK', wa='RY_A', we=1,
                                sz='L', last=1, **dict(a, fl='NONE'))))
        elif line == 5:                                             # Scc, DBcc, TRAPcc
            # TRAPcc is the row's "modes" 111/010, 011 and 100: the early decode
            # drops the first word for them and builds no effective address
            P[r] = ('WR', 0)
            # (port B: DBcc's built-in first word tests the counter there; Scc does not use it)
            e = dict(wa='RY_D', we=1, rb='RY_D', bsel='IMM', src='CC', fn='PASSB', sz='B', last=1, aan=1,
                     vclass='ALL', cond='EAREG', next=('sccx', 'db0'))
        elif line == 6:                                             # Bcc, BRA, BSR
            if ((op >> 8) & 15) == 1:
                e = dict(asel='SPC', bsel='IMM', src='BRD', fn='SUM', sp='REDIR', cons='BRD',
                         next='push_rpc', vclass='ANY')
            else:
                e = dict(asel='SPC', bsel='IMM', src='BRD', fn='SUM', sp='REDIR_CC', cons='BRD',
                         last=1, vclass='ANY')
        elif line == 4:
            hi = op >> 8
            if b8 and om == 7:                                      # LEA
                P[r] = ('AD', 2)
                leax = cont('lea_x', asel='MAR', bsel='ZERO', fn='SUM', wa='RX_A', we=1,
                            sz='L', last=1)
                e = dict(wa='RX_A', we=1, sz='L', last=1, vclass='CTL', next=leax)
                if r == 0x49C0 >> 6:        # LEA <ea>,A4 shares its row with EXTB.L Dn
                    e = dict(e, vclass='CTLDN', adn=1, cond='EAREG',
                             next=(leax, cont('extb', ra='RY_D', rb='RY_D', bsel='RFB_S8',
                                              fn='PASSB', wa='RY_D', we=1, sz='L', fl='LOGIC',
                                              last=1)))
            elif hi in (0x40, 0x44, 0x46) and ss != 3:              # NEGX, NEG, NOT
                a = {0x40: dict(fn='SUM', binv=1, cin='NX', fl='SUBX'), 0x44: alu[9],
                     0x46: dict(fn='PASSB', binv=1, fl='LOGIC')}[hi]
                sz = SZ[ss]
                P[r] = ('RMW', ss)
                e = dict(ra='ZERO', rb='RY_EA', bsel='RFB', wa='RY_EA', we=1, sz=sz, last=1, vclass='DALT', **a,
                         next=cont('un%x_%s' % (hi, sz), ra='ZERO', bsel='DIN', sz=sz, dsel='RES', bus='WRITE',
                                   last=1, **a))
            elif b8 and om in (4, 6):                               # CHK.L, CHK.W
                sz = 'L' if om == 4 else 'W'
                P[r] = ('RD', CODES['sz'][sz])
                c = dict(ra='RX_D', sz=sz, fl='CMP', **NEG_B)
                e = dict(rb='RY_EA', bsel='RFB', vclass='DATA', cond='EAMEM',
                         next=('chk1', cont('chkm' + sz, bsel='DIN', next='chk1', **c)), **c)
            elif r == 0x40C0 >> 6:                                  # MOVE SR,<ea> (privileged)
                P[r] = ('WR', 1)
                c = dict(bsel='XBUS', src='SR', fn='PASSB', sz='W', last=1)
                e = dict(wa='RY_EA', we=1, vclass='DALT', next=cont('frsr', dsel='RES', bus='WRITE', **c), **c)
            elif r == 0x46C0 >> 6:                                  # MOVE <ea>,SR (privileged)
                P[r] = ('RD', 1)
                c = dict(fn='PASSB', sz='W', sp='SRW')
                e = dict(rb='RY_EA', bsel='RFB', vclass='DATA', cond='EAMEM',
                         next=('refill', cont('tosr', bsel='DIN', next='refill', **c)), **c)
            elif r == 0x42C0 >> 6:                                  # MOVE CCR,<ea>
                P[r] = ('WR', 1)
                c = dict(bsel='XBUS', src='CCR', fn='PASSB', sz='W', last=1)
                e = dict(wa='RY_EA', we=1, vclass='DALT', next=cont('frccr', dsel='RES', bus='WRITE', **c), **c)
            elif r == 0x44C0 >> 6:                                  # MOVE <ea>,CCR
                P[r] = ('RD', 1)
                c = dict(fn='PASSB', fl='CCRW', sz='W', last=1)
                e = dict(rb='RY_EA', bsel='RFB', vclass='DATA', next=cont('toccr', bsel='DIN', **c), **c)
            elif r == 0x4800 >> 6:                                  # NBCD; LINK.L
                P[r] = ('RMW', 0)
                x = dict(ra='ZERO', fn='SUM', binv=1, cin='NX', sz='B')
                BCDW = dict(bsel='XBUS', src='BCD', fn='PASSB', sz='B', fl='BCD', last=1)
                nm = chain('nbcdm', dict(bsel='DIN', **x), dict(dsel='RES', bus='WRITE', **BCDW))
                e = dict(rb='RY_EA', bsel='RFB', aan=1, vclass='ALT', disp='EA4',
                         next=F.tab(cont('nbcd_r', wa='RY_D', we=1, **BCDW),
                                    cont('linkl0', next='link1l', **LINK0), nm, nm), **x)
            elif r == 0x4840 >> 6:                                  # SWAP, BKPT, PEA
                P[r] = ('AD', 2)
                pp = cont('pea_push', ra='SP', bsel='IMM', src='K', k=4, binv=1, cin='ONE',
                          mar='ALU', wa='SP', we=1, sz='L', rb='T0', dsel='RFB', bus='WRITE', last=1)
                px = cont('pea_x', asel='MAR', bsel='ZERO', fn='SUM', wa='T0', we=1, sz='L', next=pp)
                sw = chain('swap', ROL('RY_D', 16),
                           dict(wa='RY_D', we=1, bsel='XBUS', src='SHRES', fn='PASSB', sz='L', fl='LOGIC', last=1))
                e = dict(wa='T0', we=1, sz='L', vclass='CTLREG', adn=1, aan=1, disp='EA4',
                         next=F.tab(sw, 'unimpl', pp, px))
            elif r in (0x4880 >> 6, 0x48C0 >> 6):                   # EXT.W, EXT.L; MOVEM registers to memory
                lng = r == 0x48C0 >> 6
                P[r] = ('AD', 2 if lng else 1)
                e = dict(ra='RY_D', rb='RY_D', bsel='RFB_S16' if lng else 'RFB_S8', fn='PASSB', wa='RY_D', we=1,
                         sz='L' if lng else 'W', fl='LOGIC', last=1, vclass='MOVEMRM', ear=1, pfx='MMLD',
                         next='mmw0')
            elif r == 0x4C00 >> 6:                                  # MULU.L, MULS.L
                P[r] = ('RD', 2)
                # (with the FPU: ANY, so that the FP rows can share the first word.  The only mode more is An,
                # and the table sends it to the illegal instruction trap.)
                e = dict(sp='EWLD', cons='C1', sz='L', vclass='ANY' if fpu or m030 else 'DATA', ear=1, disp='EAS',
                         next=eas('ml_r', 'ml_m', 'ml_x', 'ml_i'))
            elif r == 0x4C40 >> 6:                                  # DIVU.L, DIVS.L
                P[r] = ('RD', 2)
                e = dict(sp='EWLD', cons='C1', sz='L', vclass='ANY' if fpu or m030 else 'DATA', ear=1, disp='EAS',
                         next=eas('dv_r', 'dv_m', 'dv_x', 'dv_i'))
            elif r in (0x4C80 >> 6, 0x4CC0 >> 6):                   # MOVEM memory to registers
                lng = r == 0x4CC0 >> 6
                P[r] = ('AD', 2 if lng else 1)
                e = dict(sp='MMLD', cons='C1', sz='L' if lng else 'W', vclass='CTLPOST', ear=1, next='mmr0')
            elif r == 0x4AC0 >> 6:                                  # TAS
                P[r] = ('RMW', 0)
                c = dict(fn='PASSB', sz='B', fl='LOGIC')
                O = dict(bsel='IMM', src='C80', fn='OR', sz='B', last=1)
                e = dict(rb='RY_EA', bsel='RFB', vclass='DALT', cond='EAMEM',
                         next=(cont('tas_r', ra='RY_D', wa='RY_D', we=1, **O),
                               cont('tas_m', bsel='DIN',
                                    next=cont('tas_m2', asel='DIN', dsel='RES', bus='WRITE', **O), **c)), **c)
            elif r == 0x4E80 >> 6:                                  # JSR
                P[r] = ('AD', 2)
                e = dict(sp='REDIR', sz='L', vclass='CTL', cond='EACPLX',
                         next=('push_rpc', cont('jsr_x', asel='MAR', bsel='ZERO', fn='SUM',
                                                sp='REDIR', sz='L', next='push_rpc')))
            elif r == 0x4EC0 >> 6:                                  # JMP
                P[r] = ('AD', 2)
                e = dict(sp='REDIR', sz='L', last=1, vclass='CTL',
                         next=cont('jmp_x', asel='MAR', bsel='ZERO', fn='SUM', sp='REDIR', sz='L',
                                   last=1))
            elif r == 0x4E40 >> 6:                                  # RTS first; the rest by table
                P[r] = ('NONE', 2)
                e = dict(ra='SP', mar='A', bsel='IMM', src='SIZE', fn='SUM', wa='SP', we=1,
                         sz='L', bus='READ', disp='IR50', next=IR50_BASE, vclass='ANY', am=1,
                         m6=0x35)
            elif hi == 0x4A and ss != 3:                            # TST
                P[r] = ('RD', ss)
                e = dict(rb='RY_EA', bsel='RFB', fn='PASSB', sz=SZ[ss], fl='LOGIC', last=1,
                         vclass='ALL' if ss else 'DATA',
                         next=cont('tst_%s' % SZ[ss], bsel='DIN', fn='PASSB', sz=SZ[ss], fl='LOGIC',
                                   last=1))
            elif hi == 0x42 and ss != 3:                            # CLR
                P[r] = ('WR', ss)
                e = dict(ra='RY_EA', wa='RY_EA', we=1, bsel='ZERO', fn='PASSB', sz=SZ[ss],
                         fl='LOGIC', last=1, vclass='DALT',
                         next=cont('clr_%s' % SZ[ss], bsel='ZERO', fn='PASSB', dsel='RES',
                                   bus='WRITE', sz=SZ[ss], fl='LOGIC', last=1))
        elif line == 0xE and ss != 3:                               # register shifts and rotates
            e = dict(ra='RY_D', rb='RX_D', sp='SHIFT', sz=SZ[ss], vclass='ANY', cond='ROX',
                     next=(cont('sh2', bsel='XBUS', src='SHRES', fn='PASSB', wa='RY_D',
                                we=1, sz='ISZ', fl='SHIFT', last=1),
                           chain('rox', dict(ra='RY_D', rb='RX_D', bsel='RFB', sp='ROX', sz='ISZ'),
                                 dict(bsel='XBUS', src='DQ', fn='PASSB', wa='RY_D', we=1, sz='ISZ',
                                      fl='ROX', last=1))))
        elif line == 0xE and rxm < 4:                               # memory shifts and rotates, by one
            P[r] = ('RMW', 1)
            if rxm == 2:
                nx = chain('roxm', dict(asel='DIN', sp='ROX', sz='W'),
                           dict(bsel='XBUS', src='DQ', fn='PASSB', dsel='RES', bus='WRITE', sz='W', fl='ROX', last=1))
            else:
                nx = chain('shm', dict(asel='DIN', sp='SHIFT', sz='W'),
                           dict(bsel='XBUS', src='SHRES', fn='PASSB', dsel='RES', bus='WRITE', sz='W',
                                fl='SHIFT', last=1))
            e = dict(sz='W', vclass='MALT', next=nx)
        elif line == 0xE:                                           # bit fields
            P[r] = ('AD', 0)
            e = dict(sp='EWLD', cons='C1', sz='L', ear=1, disp='EA4',
                     vclass='CTLDN' if (op >> 8) & 7 in (0, 1, 3, 5) else 'CALTDN',
                     next=F.tab('bf_h1', 'unimpl', 'bf_h1', 'bf_mx'))
        if e is None:
            P[r] = ('NONE', 0)      # no operand is fetched for an illegal word
        E[r] = e if e is not None else ILL

    for r, e in enumerate(E):
        if upper(r): continue
        if isinstance(e.get('next'), tuple) and e['next'] not in F.entry_pairs:
            F.entry_pairs.append(e['next'])
    # The core inverts the B operand on its way into the operand register (S-polish), so a word that
    # asks for the inversion must not also hand that operand to the multiplier, the shifter or the
    # divider, which take the register as it is.
    RAWB = ('MULU', 'MULS', 'SHIFT', 'DIVHI', 'DIVGO', 'ROX', 'ROLK', 'LSLK', 'LSRK')
    for lab, f in list(F.words.items()) + [('row %03x' % r, e) for r, e in enumerate(E)]:
        assert not (f.get('binv') and f.get('sp') in RAWB), lab
    F.place()
    if fpu or m030:
        G.place_beside(F)
    erom = []
    for r in range(1024):
        f = dict(E[r])
        nx = f.pop('next', None)
        v = enc(f, EW) | ((G if upper(r) else F).target(nx) << FPOS['next'][0])
        erom.append(v)
    if fpu or m030: F.upper = G
    return F, erom, P


# ------------------------------------------------------------------ the 68030's MMU instructions (docs/MMU_SPEC.md 4)
def mm_flows(G):
    """The flows of PMOVE, PFLUSH, PLOAD and PTEST ($F000 to $F03F), in the second bank of the flow ROM.  The core
    reads that bank while such an instruction runs and no exception is being processed.

    The core has checked the command word in the first word's ALU clock.  A word that is not one of the four
    instructions in a valid form never comes here (line F trap).  PFLUSHA and PFLUSH without an address come to
    MMX_ENTRY + 6 at once.  For every other form the address routine has left the address in MAR and returns into
    the block at MMX_ENTRY, to the entry the core has worked out from the command word:
      0 PMOVE to TC, TT0 or TT1    1 PMOVE to CRP or SRP    2 PMOVE to MMUSR
      3 PMOVE from TC, TT0, TT1    4 PMOVE from CRP or SRP  5 PMOVE from MMUSR
      6 PFLUSH, PLOAD, PTEST
    In these rows some codes mean something else:
      special functions  DIVHI   to a register: hand the MMU the long word that is this word's result (the second one
                                 makes the first the upper half); from CRP or SRP: the next source is the lower half
                         FCDATA  start the operation of the command word: the PMOVE to a register, or the command
                         FCPROG  the function code is this word's result (the form with a data register)
                         VECK    with k = 0: vector 56, the MMU configuration exception
      special source     DQ      the register PMOVE stores; in PTEST: the address of the last descriptor
      conditions         RSTBUSY the MMU has not finished;  C  it refuses the value (configuration exception)
                         ROX     the command is not PTEST"""
    w = G.w
    MAR4 = dict(asel='MAR', bsel='IMM', src='K', k=4, fn='SUM', mar='ALU')
    DQ = dict(bsel='XBUS', src='DQ', fn='PASSB')
    w('mm_done', last=1)
    # After a PMOVE to a register, PFLUSH and PLOAD the words already fetched are fetched again (MMU_SPEC 4.1): they
    # were translated as things stood before.
    w('mm_refill', asel='SPC', bsel='ZERO', fn='SUM', sz='L', sp='REDIR', last=1)
    # PMOVE to a register: one long word, two, or a word
    w('mm_r32', at=MMX_ENTRY + 0, bus='READ', sz='L', next='mm_g')
    w('mm_r64', at=MMX_ENTRY + 1, bus='READ', sz='L', next='mm_h1')
    w('mm_h1', bsel='DIN', fn='PASSB', sz='L', sp='DIVHI', next='mm_h2')
    w('mm_h2', bus='READ', sz='L', next='mm_g', **MAR4)
    w('mm_r16', at=MMX_ENTRY + 2, bus='READ', sz='W', next='mm_g')
    w('mm_g', bsel='DIN', fn='PASSB', sz='L', sp='DIVHI', next='mm_go')
    w('mm_go', sp='FCDATA', next='mm_wt')
    w('mm_wt', cond='RSTBUSY', next=('mm_ck', 'mm_wt'))
    # (the configuration exception is taken when the instruction is over: frame $2 with the next instruction's address)
    w('mm_ck', sp='VECK', k=0, cond='C', next=('mm_refill', 'exc2'))
    # PMOVE from a register
    w('mm_w32', at=MMX_ENTRY + 3, dsel='RES', bus='WRITE', sz='L', last=1, **DQ)
    w('mm_w64', at=MMX_ENTRY + 4, dsel='RES', bus='WRITE', sz='L', sp='DIVHI', next='mm_x1', **DQ)
    w('mm_x1', sz='L', next='mm_w32', **MAR4)
    w('mm_w16', at=MMX_ENTRY + 5, dsel='RES', bus='WRITE', sz='W', last=1, **DQ)
    # PFLUSH, PLOAD, PTEST.  The command word is in `ew` again, with PTEST's address register in bits 15 to 12.
    w('mm_c0', at=MMX_ENTRY + 6, sp='EWRST', next='mm_c1')
    w('mm_c1', rb='EW_D0', bsel='RFB', fn='PASSB', sz='L', sp='FCPROG', next='mm_c2')
    w('mm_c2', sp='FCDATA', next='mm_cw')
    w('mm_cw', cond='RSTBUSY', next=('mm_c3', 'mm_cw'))
    w('mm_c3', cond='ROX', next=('mm_c4', 'mm_refill'))
    w('mm_c4', cond='EW8', next=('mm_done', 'mm_c5'))
    w('mm_c5', wa='EW_R', we=1, sz='L', last=1, **DQ)
    w('mm_x7', at=MMX_ENTRY + 7, last=1)                                       # (no command word leads here)


# ------------------------------------------------------------------ the FPU's instructions (docs/FPU_ARCH.md 10.3)
def fp_flows(G, SAVE, T1X, T1SPC, PUSHW, PUSHL, m030=False):
    """The flows of line F with coprocessor number 1, in a bank of the flow ROM of their own.  The core reads that
    bank while such an instruction runs and no exception is being processed.  The address routine, the first
    words of every exception and a few others stand there too, at the same addresses, as copies (place_beside).

    In these rows some codes mean something else:
      special functions  DIVHI   hand a word to the FPU, or take the next one from it
                         MMNEXT  the list's next register: send the FPU the command that moves it
                         FCDATA  send the FPU command number k (SV_*)
                         FCPROG  the register list is this word's result
                         VECK    with k = 0: the vector the FPU says
      special sources    DQ      the FPU's output;  MMASK  the operation word
      conditions         C       the FPU's condition;  RSTBUSY  the operand, or the state frame, has more words
                         DCSAME  the FPU is the source; with an immediate: it is one word long
                         MC3     (An)+; in FSAVE and FMOVEM to memory: -(An)
                         ROX     FMOVE out: an enabled exception has happened; FSAVE: the FPU is in its reset state
                         RF02    the state frame just read is a null one;  RF1  it is an idle one
    Returns what the eight rows need: (EA kind, size) and first word."""
    w = G.w
    MAR = lambda n, **f: dict(asel='MAR', bsel='IMM', src='K', k=abs(n), fn='SUM', mar='ALU', **(dict(binv=1, cin='ONE') if n < 0 else {}), **f)
    ANMAR = lambda n, **f: dict(wa='RY_A', we=1, **dict(MAR(n, **f), mar='HOLD'))
    WAITMAR = dict(asel='MAR', bsel='ZERO', fn='SUM', mar='ALU', sz='L')      # nothing; but it waits until the last access is over
    DQ = dict(bsel='XBUS', src='DQ', fn='PASSB')
    SV_SAVE, SV_NULL, SV_COMMIT, SV_CLEAR, SV_LOAD = range(5)                 # (rtl/cr_fpu.v, class 001)
    w('done', last=1)
    w('unimpl', sp='VECK', k=11 + NOTRACE, next='exc0')
    w('fp_w', at=FPW_ENTRY, sz='L', last=1, **DQ)                             # wait for the FPU

    # An interrupt waits and FMOD or FREM would take long yet: back to the instruction's own address, with the address registers as
    # they were (the undo log, as after a bus fault), once the FPU has come to rest.
    w('fp_a0', at=FPA_ENTRY, next='fp_a1', ra='KREG', wa='KREG', k=KREG_UNDO, we=1, bsel='IMM', src='UNDO0', fn='SUM', sz='L')
    w('fp_a1', next='fp_a2', ra='KREG', wa='KREG', k=KREG_UNDO + 1, we=1, bsel='IMM', src='UNDO1', fn='SUM', sz='L')
    w('fp_a2', next='fp_a3', sz='L', **DQ)
    w('fp_a3', bsel='XBUS', src='IPC', fn='PASSB', sz='L', sp='REDIR', last=1)

    # ---- the general type.  The core has checked the command word and sent it to the FPU, or has left for the
    # trap, for fp_w (register to register) or for fp_x, before the word after the first one acts.
    w('fp_d', rb='RY_D', bsel='RFB', fn='PASSB', sz='L', sp='DIVHI', cond='DCSAME', next=('fp_w', 'fp_do'))
    w('fp_do', wa='RY_D', we=1, sz='ISZ', last=1, **DQ)
    w('fp_a', rb='RY_A', bsel='RFB', fn='PASSB', sz='L', sp='DIVHI', cond='DCSAME', next=('fp_w', 'fp_ao'))
    w('fp_ao', wa='RY_A', we=1, sz='L', last=1, **DQ)
    # Memory.  The address routine has started the first read (the core keeps it back if the FPU is the source, and for
    # FMOVEM) and returns to one of these, chosen by the core from the command word (xbase).
    # From memory: the next read starts while a word is handed over.
    w('fp_rn', at=FPX_ENTRY + 1, bus='READ', sz='ISZ', sp='DIVHI', cond='RSTBUSY', next=('fp_rl', 'fp_rn'), **MAR(4))
    w('fp_rl', at=FPX_ENTRY, asel='MAR', bsel='ZERO', fn='SUM', sz='L', sp='DIVHI', next='fp_w')
    # to memory
    w('fp_o', at=FPX_ENTRY + 2, dsel='RES', bus='WRITE', sz='ISZ', sp='DIVHI', cond='RSTBUSY', next=('done', 'fp_on'), **DQ)
    w('fp_on', sz='L', next='fp_o', **MAR(4))
    # immediate: one word, or one to three long words
    w('fp_i', cond='DCSAME', next=('fp_il', 'fp_iw'))
    w('fp_iw', bsel='IMM', src='Q16S', cons='C1', fn='PASSB', sz='L', sp='DIVHI', next='fp_w')
    w('fp_il', bsel='IMM', src='Q32', cons='C2', fn='PASSB', sz='L', sp='DIVHI', cond='RSTBUSY', next=('fp_w', 'fp_il'))

    # ---- FMOVE out with an exception enabled: the same, but it looks for one at the end, when the store is over
    w('fp_xo0', at=FPX_ENTRY + 3, asel='MAR', bsel='ZERO', fn='SUM', wa='T2', we=1, sz='L', next='fp_xo')
    w('fp_xo', dsel='RES', bus='WRITE', sz='ISZ', sp='DIVHI', cond='RSTBUSY', next=('fp_xe', 'fp_xn'), **DQ)
    w('fp_xn', sz='L', next='fp_xo', **MAR(4))
    w('fp_x', at=FPD_ENTRY, bsel='ZERO', fn='PASSB', wa='T2', we=1, sz='L', next='fp_xd')          # to Dn: no address
    w('fp_xd', wa='RY_D', we=1, sz='ISZ', next='fp_xe', **DQ)
    w('fp_xe', cond='ROX', next=('done', 'x9_0'), **WAITMAR)
    # frame $9 (FX 6.2), from its end: operand's address; 0 and the operation word; the instruction's address; format; PC; SR
    w('x9_0', next='x9_1', **dict(SAVE, sp='SETS'))
    w('x9_1', next='x9_2', **PUSHL('T2'))
    w('x9_2', next='x9_3', **T1X('MMASK'))
    w('x9_3', next='x9_4', **PUSHL('T1'))
    w('x9_4', next='x9_5', **T1X('IPC'))
    w('x9_5', next='x9_6', **PUSHL('T1'))
    # (F-34: no trace exception behind this one; the stacked SR has T1, and RTE from this frame brings the trace)
    w('x9_6', sp='VECK', k=NOTRACE, next='x9_7')                              # (from here on the other bank; vector: the FPU's)
    w('x9_7', next=('other', 'e2d'), **T1X('FMTVEC', 9))

    # FMOVE.P with its k-factor in Dn: the FPU gets that first (EWRST: the register's number, as for FMOVEM below)
    w('fp_k', at=FPX_ENTRY + 5, sp='EWRST', next='fp_k1')
    w('fp_k1', rb='EW_D12', bsel='RFB', fn='PASSB', sz='L', sp='FCPROG', next='fp_xo0')

    # ---- FMOVEM of FP0 to FP7.  An changes at the end, so that the instruction can start again after a bus error.
    # A dynamic list comes from Dn: its number was put into bits 14-12 of the extension word that EWRST brings back.
    w('fm_i', at=FPX_ENTRY + 4, sp='EWRST', cond='EW11', next=('fm_i1', 'fm_id'))
    w('fm_id', rb='EW_D12', bsel='RFB', fn='PASSB', sz='L', sp='FCPROG', next='fm_i1')
    if m030:    # (S7: the list is marked for the record; run again with the list armed, the address is the one RTE left in T2)
        w('fm_i1', sp='BF', k=40, cond='MMEMPTY', next=('fm_i2', 'fm_ix'))
        w('fm_ix', cond='RRW', next=('fp_w', 'fm_il'))
        w('fm_il', ra='T2', mar='A', sz='L', next='fm_i2')
    else:
        w('fm_i1', cond='MMEMPTY', next=('fm_i2', 'fp_w'))
    w('fm_i2', bus='READ', sp='MMNEXT', next='fm_i3', **WAITMAR)
    w('fm_i3', bus='READ', sz='L', sp='DIVHI', cond='RSTBUSY', next=('fm_i4', 'fm_i3'), **MAR(4))
    w('fm_i4', asel='MAR', bsel='ZERO', fn='SUM', sz='L', sp='DIVHI', cond='MMEMPTY', next=('fm_i5', 'fm_i6'))
    w('fm_i5', bus='READ', sz='L', sp='MMNEXT', next='fm_i3', **MAR(4))
    w('fm_i6', cond='MC3', next=('fp_w', 'fm_i7'))
    w('fm_i7', next='fp_w', sz='L', **ANMAR(4))
    w('fm_o', at=FPX_ENTRY + 6, sp='EWRST', cond='EW11', next=('fm_o1', 'fm_od'))
    w('fm_od', rb='EW_D12', bsel='RFB', fn='PASSB', sz='L', sp='FCPROG', next='fm_o1')
    w('fm_o1', cond='MMEMPTY', next=('fm_o2', 'done'))
    w('fm_o2', cond='MC3', next=('fm_o3', 'fm_op'))
    w('fm_o3', sp='MMNEXT', next='fm_o4')
    w('fm_op', sz='L', sp='MMNEXT', next='fm_o4', **MAR(-12))                 # -(An)
    w('fm_o4', dsel='RES', bus='WRITE', sz='L', sp='DIVHI', cond='RSTBUSY', next=('fm_o6', 'fm_o5'), **DQ)
    w('fm_o5', sz='L', next='fm_o4', **MAR(4))
    w('fm_o6', cond='MMEMPTY', next=('fm_o7', 'fm_o8'))
    w('fm_o7', cond='MC3', next=('fm_o9', 'fm_oq'))
    w('fm_o9', sz='L', sp='MMNEXT', next='fm_o4', **MAR(4))
    w('fm_oq', sz='L', sp='MMNEXT', next='fm_o4', **MAR(-20))
    w('fm_o8', cond='MC3', next=('fm_oz', 'fm_oy'), **WAITMAR)                # (the last write is over before An changes)
    w('fm_oz', last=1)
    w('fm_oy', sz='L', last=1, **ANMAR(-8))

    # ---- FScc, FDBcc, FTRAPcc; FBcc.  The core has the condition ready for the word after the first one.
    SET = lambda v: dict(bsel='IMM', src='K', k=0, fn='PASSB', sz='B', last=1, **(dict(binv=1) if v else {}))
    w('fs_d', cond='C', next=('fs_d0', 'fs_d1'))
    w('fs_m', cond='C', next=('fs_m0', 'fs_m1'))
    for v in (0, 1):
        w('fs_d%d' % v, wa='RY_D', we=1, **SET(v))
        w('fs_m%d' % v, dsel='RES', bus='WRITE', **SET(v))
    w('fdb0', wa='T0', we=1, ra='RY_D', bsel='IMM', src='K', k=1, binv=1, cin='ONE', fn='SUM', sz='W', cond='C', next=('fdb1', 'fdb_s'))
    w('fdb_s', cons='C1', last=1)
    w('fdb1', wa='RY_D', we=1, rb='T0', bsel='RFB', fn='PASSB', sz='W', cond='HC', next=('fdb_x', 'fdb_b'))
    w('fdb_x', asel='SPC', bsel='IMM', src='Q16S', fn='SUM', sz='L', sp='REDIR_CC', cons='C1', last=1)
    w('fdb_b', asel='SPC', bsel='IMM', src='Q16S', fn='SUM', sz='L', sp='REDIR', cons='C1', last=1)
    for x, c in (('w', dict(cons='C1')), ('l', dict(cons='C2')), ('n', {})):
        w('ftr_' + x, sp='VECK', k=7, cond='C', next=('done', 'exc2'), **c)
    w('fb_w', asel='SPC', bsel='IMM', src='Q16S', fn='SUM', sz='L', sp='REDIR_CC', cons='C1', last=1)
    w('fb_l', asel='SPC', bsel='IMM', src='Q32', fn='SUM', sz='L', sp='REDIR_CC', cons='C2', last=1)

    # ---- FSAVE.  T2 := the frame's address; the format word first, then from the top down.  The pending exception is
    # cleared after the last write, and only then An changes.
    w('sv_0', cond='ROX', next=('sv_i', 'sv_n'))
    w('sv_i', sp='FCDATA', k=SV_SAVE, cond='MC3', next=('sv_b', 'sv_ip'))
    w('sv_n', sp='FCDATA', k=SV_SAVE, cond='MC3', next=('sv_b', 'sv_np'))
    for x, n in (('i', 60), ('n', 4)):
        w('sv_%sp' % x, ra='RY_A', bsel='IMM', src='K', k=n, binv=1, cin='ONE', fn='SUM', mar='ALU', wa='T2', we=1, sz='L', next='sv_f')
    w('sv_b', asel='MAR', bsel='ZERO', fn='SUM', wa='T2', we=1, sz='L', next='sv_f')
    w('sv_f', dsel='RES', bus='WRITE', sz='L', sp='DIVHI', cond='ROX', next=('sv_a', 'sv_e'), **DQ)
    w('sv_a', sz='L', next='sv_w', **MAR(56))
    w('sv_w', dsel='RES', bus='WRITE', sz='L', sp='DIVHI', cond='RSTBUSY', next=('sv_e', 'sv_d'), **DQ)
    w('sv_d', sz='L', next='sv_w', **MAR(-4))
    w('sv_e', cond='MC3', next=('sv_c', 'sv_p'), **WAITMAR)
    w('sv_p', ra='T2', bsel='ZERO', fn='SUM', wa='RY_A', we=1, sz='L', next='sv_c')
    w('sv_c', sp='FCDATA', k=SV_CLEAR, next='fp_w')
    # the address routine's entry for -(An), address only: the base is An, and nothing has changed
    w('ear_pre', at=EAR_BASE + 4, ra='RY_A', mar='A', sz='ISZ', disp='XB')

    # ---- FRESTORE.  Of an idle frame only the words that mean something are read: the exceptional operand, the flags, the
    # command word.  The FPU's state changes after the last of them.
    w('rs_0', bus='READ', next='rs_1', **WAITMAR)
    w('rs_1', bsel='DIN', fn='PASSB', sz='L', next='rs_2')
    w('rs_2', cond='RF02', next=('rs_3', 'rs_n'))
    w('rs_3', cond='RF1', next=('rs_bad', 'rs_i0'))
    w('rs_bad', sp='FCDATA', k=SV_CLEAR, next='rs_bd1')
    w('rs_bd1', sp='VECK', k=14 + NOTRACE, next='exc0')
    w('rs_n', sp='FCDATA', k=SV_NULL, cond='MC3', next=('fp_w', 'rs_np'))
    w('rs_np', sz='L', next='fp_w', **ANMAR(4))
    w('rs_i0', sp='FCDATA', k=SV_LOAD, next='rs_i1')
    w('rs_i1', bus='READ', sz='L', next='rs_i2', **MAR(40))
    w('rs_i2', bus='READ', sz='L', sp='DIVHI', next='rs_i3', **MAR(4))
    w('rs_i3', bus='READ', sz='L', sp='DIVHI', next='rs_i4', **MAR(4))
    w('rs_i4', bus='READ', sz='L', sp='DIVHI', next='rs_i5', **MAR(8))
    w('rs_i5', bus='READ', sz='L', sp='DIVHI', next='rs_i6', **MAR(-52))
    w('rs_i6', asel='MAR', bsel='ZERO', fn='SUM', sz='L', sp='DIVHI', cond='MC3', next=('rs_i8', 'rs_i7'))
    w('rs_i7', sz='L', next='rs_i8', **ANMAR(56))
    w('rs_i8', sp='FCDATA', k=SV_COMMIT, next='fp_w')

    def tab(dn, an, mem, m9, m10, m11):
        return G.tab(dn, an, *[mem] * 7, m9, m10, m11, *['unimpl'] * 4)
    LF = (('NONE', 0), dict(sp='VECK', k=11 + NOTRACE, next='exc0', vclass='ANY'))
    EXT = dict(sp='EWLD', cons='C1', ear=1, disp='EAS')
    return [
        # (the routine forms the address, steps An and reads)
        (('RD', 2), dict(sz='L', vclass='ANY', next=tab('fp_d', 'fp_a', 'unimpl', 'unimpl', 'unimpl', 'fp_i'), **EXT)),
        # modes 7.2 to 7.4: FTRAPcc.  (A row cannot be told from a TRAPcc's by more than the mode: see wfact in the core.)
        (('WR', 0), dict(sz='B', vclass='ANY', next=tab('fs_d', 'fdb0', 'fs_m', 'ftr_w', 'ftr_l', 'ftr_n'), **EXT)),
        (('NONE', 0), dict(sz='L', vclass='ANY', next='fb_w')),
        (('NONE', 0), dict(sz='L', vclass='ANY', next='fb_l')),
        (('AD', 2), dict(sz='L', vclass='ANY', ear=1, next='sv_0')),
        (('AD', 2), dict(sz='L', vclass='ANY', ear=1, next='rs_0')),
        LF, LF]


CUBES = {}


def cubes(rows, bits):
    """Merge a list of values into patterns with don't-care bits (prime implicants)."""
    key = (tuple(rows), bits)               # (the slow part, and the same for the set with the FPU)
    if key not in CUBES:
        CUBES[key] = cubes_(rows, bits)
    return CUBES[key]


def cubes_(rows, bits):
    cur = {format(r, '0%db' % bits) for r in rows}
    primes = set()
    while cur:
        nxt, merged = set(), set()
        lst = sorted(cur)
        for i, a in enumerate(lst):
            for b in lst[i + 1:]:
                d = [k for k in range(bits) if a[k] != b[k]]
                if len(d) == 1 and '?' not in (a[d[0]], b[d[0]]):
                    nxt.add(a[:d[0]] + '?' + a[d[0] + 1:])
                    merged |= {a, b}
        primes |= cur - merged
        cur = nxt
    # drop patterns that are covered by the others together (greedy)
    def cover(c):
        free = [k for k in range(bits) if c[k] == '?']
        out = set()
        for m in range(1 << len(free)):
            t = list(c)
            for n, k in enumerate(free):
                t[k] = '01'[(m >> n) & 1]
            out.add(''.join(t))
        return out
    # Ties are broken by the pattern text, so that the output does not depend on Python's set order
    # (it used to, and rtl/gen/predecode.vh changed from one run of this script to the next).
    need, keep = {format(r, '0%db' % bits) for r in rows}, []
    for c in sorted(primes, key=lambda c: (-c.count('?'), c)):
        cv = cover(c)
        if cv & need:
            keep.append(c)
            need -= cv
    return sorted(keep)


def write(outdir):
    # into a directory of its own first: another make may be reading the old files, and the last of
    # them takes many seconds to work out.  Each file then changes in one step.
    os.makedirs(outdir, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=outdir, prefix='.new') as tmp:
        write_files(tmp)
        for n in sorted(os.listdir(tmp)):
            os.replace(os.path.join(tmp, n), os.path.join(outdir, n))


def write_files(outdir):
    # with the FPU first: the ufields.vh it writes is then replaced by the plain core's, and must be the same
    vh = []
    for m030, fpu in ((True, True), (True, False), (False, True), (False, False)):
        write_set(outdir, fpu, m030)
        vh.append(open(os.path.join(outdir, 'ufields.vh')).read())
    assert len(set(vh)) == 1, 'the FPU and the 68030 must not change the codes'


def write_set(outdir, fpu, m030=False):
    # (the 68030's files: erom_030.hex, from_030.hex, prom_030.hex, predecode_030.vh, and the four with _030_fpu)
    F, erom, P = build(fpu, m030)
    S0 = ('_030' if m030 else '') + ('_fpu' if fpu else '')
    S = S0 + '.hex'
    with open(os.path.join(outdir, 'erom' + S), 'w') as f:
        f.write(''.join('%018x\n' % (v & ((1 << UW) - 1)) for v in erom))
    with open(os.path.join(outdir, 'from' + S), 'w') as f:
        f.write(''.join('%018x\n' % v for v in F.image()))
    with open(os.path.join(outdir, 'ufields.vh'), 'w') as f:
        f.write('// generated by tools/ucode/ucode.py -- do not edit\n')
        for n, l, wd in FIELDS:
            f.write('localparam F_%s = %d; localparam W_%s = %d;\n' % (n.upper(), l, n.upper(), wd))
        for tab in ('ra', 'asel', 'bsel', 'imm', 'xbus', 'cin', 'fn', 'sz', 'fl', 'bus', 'mar',
                    'dsel', 'cons', 'sp', 'disp', 'cond', 'eak', 'vclass', 'pfx'):
            for name, v in CODES[tab].items():
                f.write('localparam %s_%s = %d;\n' % (tab.upper(), name, v))
        for name, v in KREG.items():
            f.write('localparam KREG_%s = %d;\n' % (name, v))
        f.write('localparam UA_RESET = %d; localparam UA_EXC = %d; localparam UA_INT = %d; localparam UA_TRACE = %d; localparam UA_BERR = %d;\n'
                % (RESET_ENTRY, EXC_ENTRY, INT_ENTRY, TRACE_ENTRY, BERR_ENTRY))
        f.write('localparam UA_EAR = %d; localparam UA_FTN = %d; localparam UA_FTR = %d;\n'
                % (EAR_BASE, FTN_BASE, FTR_BASE))
    with open(os.path.join(outdir, 'predecode%s.vh' % S0), 'w') as f:
        f.write('// generated by tools/ucode/ucode.py -- do not edit\n')
        f.write('// early decode: the fields of the rows\' first micro-words and their validity classes (the\n')
        f.write('// row class ROM, prom.hex, says which one a row has), the privileged operation words\n')
        f.write('// and the validity masks\n')

        # the immediate source of a first word (its B operand is prepared at dispatch)
        bl, sl, zl = FPOS['bsel'][0], FPOS['src'][0], FPOS['sz'][0]

        def w1src(r):
            b, sr = (erom[r] >> bl) & 7, (erom[r] >> sl) & 15
            if b != CODES['bsel']['IMM']:
                # a first word cannot wait for the multiplier or the divider, and XS is not loaded yet
                assert b != CODES['bsel']['XS'], 'row %03x' % r
                assert b != CODES['bsel']['XBUS'] or sr > CODES['xbus']['DREM'], 'row %03x' % r
                # (the special source of a first word comes from here too, not from the entry ROM)
                return sr if b == CODES['bsel']['XBUS'] else 0
            assert sr != CODES['imm']['ONEHOT'], 'row %03x' % r
            if sr == CODES['imm']['SIZE']:
                assert (erom[r] >> zl) & 3 == P[r][1], 'row %03x: SIZE needs the row size' % r
            return sr
        dl = FPOS['disp'][0]

        def w1disp(r):
            d = (erom[r] >> dl) & 7
            # a first word's dispatch term is formed at dispatch: no extension word, no return address
            assert d not in (CODES['disp']['EWB'], CODES['disp']['EWI'], CODES['disp']['XB']), 'row %03x' % r
            return d

        # (session A5b) codes the core's register-file address choices and controls leave out
        def ucf(w, n):
            lo, wd = FPOS[n]
            return (w >> lo) & ((1 << wd) - 1)
        RC, SC = CODES['ra'], CODES['sp']
        for w in F.image():
            assert RC['IRD_R'] not in (ucf(w, 'ra'), ucf(w, 'rb'), ucf(w, 'wa')), 'IRD_R in a flow word'
        for w in erom:
            assert RC['KREG'] not in (ucf(w, 'ra'), ucf(w, 'rb'), ucf(w, 'wa')), 'KREG in a first word'
            assert ucf(w, 'sp') != SC['XSEW'], 'XSEW in a first word'
            assert ucf(w, 'bsel') != CODES['bsel']['XBUS'] or ucf(w, 'src') in (CODES['xbus']['SR'], CODES['xbus']['CCR']), 'special source of a first word'
            assert ucf(w, 'bsel') != CODES['bsel']['IMM'] or ucf(w, 'src') not in (CODES['imm']['K'], CODES['imm']['UNDO0'], CODES['imm']['UNDO1']), 'k or undo in a first word'
        for w in list(F.image()) + list(erom):
            assert ucf(w, 'ra') not in (RC['MOVEM'], RC['IRD_R']), 'port A code'
            assert ucf(w, 'rb') not in (RC['SP'], RC['ZERO'], RC['IRD_R']), 'port B code'
            assert ucf(w, 'wa') not in (RC['IRD_R'], RC['ZERO']), 'write port code'
            assert ucf(w, 'sp') != SC['SRW'] or ucf(w, 'fl') == 0, 'SRW with flags of its own'
            assert ucf(w, 'cond') != CODES['cond']['MMEMPTY'] or ucf(w, 'sp') in (0, SC['MMNEXT'], SC['DIVHI']) or (m030 and ucf(w, 'sp') == SC['BF']), 'MMEMPTY with another mask step'    # (S7: BF is no mask step)

        # The row class ROM (session A2b), rtl/gen/prom.hex: 18 bits per opcode row that the core
        # reads when a word enters the prefetch queue, so that the early decode of the word in IRD
        # starts from them and not from table logic:
        #   [4:0] EA kind and size, [5] the EA follows other extension words (routine),
        #   [6] with a memory mode a built-in word or operand takes the row's place: the EA's first
        #   step ([5] clear), or a built-in first word (PFX; [5] set: the MOVEM mask if the kind is AD,
        #   an immediate to T0 if not), [7] with [6]: an immediate operand does too (kind RD); without:
        #   the opcode's 8-bit displacement says what follows (BRD),
        #   [8] [9] [10] the alternative flow for An, Dn, immediate, [11] ... for the mode fields that
        #   the word's own fact (wfact [11] in the core) names: all but 110101, or TRAPcc in an Scc row,
        #   [17:12] which of the first words the row has (there are few different ones)
        # and pre_tup in predecode.vh, the fields of each of those first words that the decode
        # passes on:
        #   [3:0] ra, [7:4] rb, [11:8] wa, [15:12] immediate or special source, [17:16] stream words
        #   taken, [21:18] B operand select (the core's BM_ codes), [22] ... as the opcode's 8-bit
        #   displacement says (BRD: also what it takes and waits for; pre_brd gives this bit alone), [25:23] dispatch code, [26] it needs the stream head, [27] and
        #   the word after it, [29] it loads MAR or starts
        #   an access, [30] it starts the multiplier, [31] its B operand is the condition (Scc),
        #   [36:32] the row's validity class (which addressing modes it allows)
        # There are exactly 64 different ones today, which is what six bits can number.  If the
        # microcode grows another, the assertion below fails: the validity class then has to go
        # back to a table of its own (or the ROM has to become wider than one block RAM's 18 bits).
        def fld(r, name):
            lo, wd = FPOS[name]
            return (erom[r] >> lo) & ((1 << wd) - 1)
        I = CODES['imm']
        BS = CODES['bsel']
        BMC = {BS['RFB']: 0, BS['RFB_S16']: 1, BS['RFB_S8']: 2, BS['DIN']: 3, BS['XBUS']: 6}
        BMI = {I['Q16S']: 8, I['Q32']: 9, I['Q8S']: 10, I['Q16Z']: 11,
               I['SIZE']: 14}

        def tuple_of(r):
            cons, bsel, src = fld(r, 'cons'), fld(r, 'bsel'), w1src(r)
            bimm = int(bsel == BS['IMM'])
            assert bsel in BMC or bimm, 'row %03x: B select of a first word' % r
            bm = BMC[bsel] if not bimm else BMI.get(src, 4)
            brd = int(bimm and src == I['BRD'])
            n0 = int(cons in (1, 2) or (bimm and src in (I['Q16S'], I['Q8S'], I['Q16Z'], I['Q32'])))
            n1 = int(cons == 2 or (bimm and src == I['Q32']))
            # (a branch takes the displacement it uses: the core resolves both with one bit, pre_brd)
            assert (cons == 3) == bool(brd), 'row %03x: BRD source and BRD consumption go together' % r
            bus = int(fld(r, 'bus') != 0 or fld(r, 'mar') != 0)
            mul = int(fld(r, 'sp') in (CODES['sp']['MULU'], CODES['sp']['MULS'], CODES['sp']['SHIFT']))
            scc = int(bimm and src == I['CC'])
            return (fld(r, 'ra') | fld(r, 'rb') << 4 | fld(r, 'wa') << 8 | src << 12 | (0 if brd else cons) << 16 | bm << 18
                    | brd << 22 | w1disp(r) << 23 | n0 << 26 | n1 << 27 | bus << 29 | mul << 30
                    | scc << 31 | fld(r, 'vclass') << 32)
        tups = {}
        with open(os.path.join(outdir, 'prom' + S), 'w') as pf:
            for r in range(1024):
                pre = (CODES['eak'][P[r][0]] << 2 | P[r][1]) if P[r] != ('NONE', 0) else 0
                assert not fld(r, 'amem'), 'row %03x: the "alternative for memory" bit is not in the class ROM' % r
                assert not fld(r, 'am') or fld(r, 'm6') == 0o65, 'row %03x: m6 must be 110101' % r
                tv = tuple_of(r)
                t = tups.setdefault(tv, len(tups))
                # (session A9) [7:6]: the steering of the early decode, as far as the row decides it
                kind, ear, pfx, brd = pre >> 2, fld(r, 'ear'), fld(r, 'pfx'), (tv >> 22) & 1
                K = CODES['eak']
                scc = (r >> 6) == 5 and (r & 3) == 3
                assert not pfx or (ear and (kind == K['AD']) == (pfx == CODES['pfx']['MMLD'])), 'row %03x: PFX and EA kind' % r
                assert not brd or (kind == K['NONE'] and not ear), 'row %03x: BRD and EA kind' % r
                assert not scc or (not ear and kind not in (K['NONE'], K['AD'], K['RD']) and not fld(r, 'am')), 'row %03x: Scc' % r
                # (DBcc's built-in first word takes its operand, a word, from the code the core works out for these rows)
                assert not scc or (pre & 3) != 2, 'row %03x: Scc and size' % r
                st_a = int((kind != K['NONE'] and not ear) or pfx != 0)
                st_b = int((kind == K['RD'] and not ear) or brd)
                v = (pre | ear << 5 | st_a << 6 | st_b << 7 | fld(r, 'aan') << 8 | fld(r, 'adn') << 9
                     | fld(r, 'aimm') << 10 | (fld(r, 'am') | int(scc)) << 11 | t << 12)
                pf.write('%05x\n' % v)
        assert len(tups) <= 64, 'more than 64 different first words: %d' % len(tups)
        f.write('// the fields of a row\'s first word that the early decode passes on, by the number the row class ROM gives\n')
        # (written as one equation per bit: a case table here is turned into a block RAM by yosys,
        # and a block RAM output is too late in the clock for this decode)
        f.write('function [36:0] pre_tup(input [5:0] t);\n  begin\n')
        for bit in range(37):
            on = [t for v, t in tups.items() if (v >> bit) & 1]
            terms = [' & '.join(('' if ch == '1' else '~') + 't[%d]' % (5 - i) for i, ch in enumerate(c) if ch != '?') or "1'b1"
                     for c in cubes(on, 6)]
            f.write('    pre_tup[%d] = %s;\n' % (bit, ' | '.join('(%s)' % x for x in terms) if terms else "1'b0"))
        f.write('  end\nendfunction\n')
        brds = [t for v, t in tups.items() if (v >> 22) & 1]
        f.write('function pre_brd(input [5:0] t);\n  pre_brd = %s;\nendfunction\n' % ' | '.join(
            '(%s)' % ' & '.join(('' if ch == '1' else '~') + 't[%d]' % (5 - i) for i, ch in enumerate(c) if ch != '?') for c in cubes(brds, 6)))
        f.write('// the privileged operation words\n')
        f.write('function pre_privx(input [15:0] w);\n  (* parallel_case *) casez (w)\n')
        f.write('    %s: pre_privx = 1\'b1;\n' % ', '.join("16'b" + c for c in cubes(PRIV_WORDS_030 if m030 else PRIV_WORDS, 16)))
        f.write('    default: pre_privx = 1\'b0;\n  endcase\nendfunction\n')
        # (equations again, not a case table: yosys makes a ROM of a table, finds the register in front
        # of its address (pvc) and moves that register behind the table, so the table's logic lands at
        # the end of the early decode's path.  That was the worst path of most seeds in session A7.)
        f.write('// which addressing modes a validity class allows\n')
        f.write('function vmask(input [4:0] vc, input [3:0] mc);\n  reg [12:0] m;\n  begin\n')
        for bit in range(13):
            on = [v for name, v in CODES['vclass'].items() if (VMASK[name] >> bit) & 1]
            f.write('    m[%d] = %s;\n' % (bit, ' | '.join(
                '(%s)' % (' & '.join(('' if ch == '1' else '~') + 'vc[%d]' % (4 - i) for i, ch in enumerate(c) if ch != '?') or "1'b1")
                for c in cubes(on, 5)) or "1'b0"))
        f.write('    vmask = (mc <= 4\'d12) ? m[mc] : 1\'b0;\n  end\nendfunction\n')
    n_e = sum(1 for r in range(1024) if erom[r] != erom[0x3FF] and (r >> 6) not in (0xA,))
    print(('68030: ' if m030 else '') + ('with the FPU: ' if fpu else '') + 'flow words used: %d, highest address %d; entry rows with microcode: %d of 1024'
          % (len(F.words), max(F.addr.values()), n_e))
    if fpu or m030: print('    bank of line F: %d words of its own, %d copies' % (len(F.upper.words), len(F.upper.raw)))


if __name__ == '__main__':
    write(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), '../../rtl/gen'))
