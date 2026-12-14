#!/usr/bin/env python3
"""Microcode generator for the clean-room 68020 core (session S3 skeleton).

Original work for this project, written from docs/SPEC.md and docs/ARCH.md.
It is the single definition of the micro-word layout.  It writes, into
rtl/gen/:

  ufields.vh    bit positions and code values, included by rtl/cr68020.v
  predecode.vh  the early decode (EA kind and size per opcode row)
  erom.hex      entry ROM: 1024 rows (opcode bits 15-6) of 90 bits
  from.hex      flow ROM: 1024 words of 72 bits

Only a starter set of instructions has microcode in S3; every other row
enters the illegal-instruction sequence.  S4 fills the tables in.
"""
import os, sys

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
    ('vclass', 72, 4), ('aan', 76, 1), ('adn', 77, 1), ('amem', 78, 1),
    ('aimm', 79, 1), ('priv', 80, 1), ('am', 81, 1), ('m6', 82, 6),
]
FPOS = {n: (l, w) for n, l, w in FIELDS}
UW, EW = 72, 90

CODES = {
    'ra': dict(RX_D=0, RX_A=1, RY_EA=2, RY_D=3, RY_A=4, EW_R=5, EW_D12=6, EW_D0=7,
               IRD_R=8, SP=9, MOVEM=10, KREG=11, T0=12, T1=13, ZERO=14, T2=15),
    'asel': dict(RFA=0, SPC=1, MAR=2, DIN=3),
    'bsel': dict(RFB=0, RFB_S16=1, IMM=2, XBUS=3, DIN=4, XS=5, RFB_S8=6, ZERO=7),
    'imm': dict(Q16S=0, Q32=1, IR8S=2, Q8S=3, QUICK=4, SIZE=5, K=6, ONEHOT=7, BRD=8, Q16Z=9, ZERO=10),
    'xbus': dict(PLO=0, PHI=1, SHRES=2, DQ=3, DREM=4, SR=5, IPC=6, VECA=7, FMTVEC=8,
                 BCD=9, CTL=10, RPC=11, MMASK=12),
    'cin': dict(ZERO=0, ONE=1, X=2, NX=3),
    'fn': dict(SUM=0, AND=4, OR=5, XOR=6, PASSB=7),
    'sz': dict(B=0, W=1, L=2, ISZ=3),
    'fl': dict(NONE=0, LOGIC=1, ADD=2, SUB=3, CMP=4, ADDX=5, SUBX=6, BITZ=7, LOGICD=8,
               SHIFT=9, MUL=10, CCRW=11),
    'bus': dict(NONE=0, READ=1, WRITE=2, RMWRD=3),
    'mar': dict(HOLD=0, ALU=1, A=2),
    'dsel': dict(RES=0, RFB=1, DIN=2, RPC=3),
    'cons': dict(C0=0, C1=1, C2=2, BRD=3),
    'sp': dict(NONE=0, REDIR=1, REDIR_CC=2, EWLD=3, XSLD=4, MULU=5, MULS=6, SHIFT=7,
               DIVHI=8, DIVGO=9, MMLD=10, MMNEXT=11, SRW=12, SETS=13, VECK=14, VECTRAP=15,
               FCPROG=16, FCCPU=17, STOP=18, RESET=19, SETI=20, CTLW=21, HALT=22, BCDADJ=23),
    'disp': dict(NONE=0, EAS=1, EAD=2, IR53=3, IR20=4, EWF=5, XB=6, IR50=7),
    'cond': dict(NEVER=0, CC=1, Z=2, N=3, C=4, V=5, MMEMPTY=6, EAREG=7, ISZL=8, EW8=9,
                 ROX=10, S=11, EAKRD=12, EAIMM=13, EACPLX=14, DIVBUSY=15),
    'eak': dict(NONE=0, RD=1, AD=2, RMW=3, WR=4),
    'vclass': dict(ANY=0, ALL=1, DATA=2, MEM=3, CTL=4, ALT=5, DALT=6, MALT=7, CALT=8,
                   CTLPOST=9, CALTPRE=10, DN=11, DATANI=12, REG=13, ALLNI=14, CTLDN=15),
}
CODES['rb'] = CODES['ra']; CODES['wa'] = CODES['ra']
# mode classes: 0 Dn 1 An 2 (An) 3 (An)+ 4 -(An) 5 d16 6 idx 7 absW 8 absL 9 d16PC 10 idxPC 11 imm 12 none
VMASK = dict(ANY=0x1FFF, ALL=0x0FFF, DATA=0x0FFD, MEM=0x0FFC, CTL=0x07E4, ALT=0x01FF,
             DALT=0x01FD, MALT=0x01FC, CALT=0x01E4, CTLPOST=0x07EC, CALTPRE=0x01F4,
             DN=0x0001, DATANI=0x07FD, REG=0x0003, ALLNI=0x07FF, CTLDN=0x07E5)
KREG = dict(USP=28, ISP=16, MSP=17, VBR=18, CAAR=19, T0=20, T1=21, T2=22, T3=23, ZERO=31)

# fixed flow addresses
RESET_ENTRY, EXC_ENTRY, INT_ENTRY = 2, 4, 6
EAR_BASE, IR50_BASE, FREE_BASE = 16, 64, 128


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


class Flow:
    """Flow ROM contents.  A word's 'next' is a label, or (false, true) for a
    two-way choice made by 'cond' (the two targets share a pair: addresses
    that differ only in bit 0)."""

    def __init__(self):
        self.words = {}     # label -> fields
        self.addr = {}      # label -> address
        self.entry_pairs = []   # (false, true) pairs used by entry rows

    def w(self, label, at=None, **f):
        assert label not in self.words, label
        self.words[label] = f
        if at is not None:
            self.addr[label] = at
        return label

    def place(self):
        used = set(self.addr.values())
        assert len(used) == len(self.addr)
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

    def target(self, nx):
        if nx is None:
            return 0
        if isinstance(nx, tuple):
            return self.pairbase[nx]
        if isinstance(nx, int):
            return nx
        return self.addr[nx]

    def image(self):
        rom = [enc(dict(last=1), UW)] * 1024       # unused words: idle
        for lab, f in self.words.items():
            g = dict(f)
            g['next'] = None
            v = enc({k: x for k, x in g.items() if k != 'next'}, UW)
            v |= self.target(f.get('next')) << FPOS['next'][0]
            rom[self.addr[lab]] = v
        return rom


def build():
    F = Flow()
    w = F.w

    # ---- reset: SSP from vector 0, PC from vector 1
    w('rst0', at=RESET_ENTRY, ra='ZERO', mar='A', sz='L', bus='READ', next='rst1')
    w('rst1', bsel='DIN', fn='PASSB', wa='KREG', k=KREG['ISP'], we=1, sz='L', next='rst2')
    w('rst2', ra='ZERO', bsel='IMM', src='K', k=4, fn='SUM', mar='ALU', sz='L', bus='READ', next='rst3')
    w('rst3', bsel='DIN', fn='PASSB', sz='L', sp='REDIR', last=1)

    # ---- exception, frame format $0, stacked PC = the instruction's address
    w('exc0', at=EXC_ENTRY, bsel='XBUS', src='SR', fn='PASSB', wa='T0', we=1, sz='L', sp='SETS', next='exc1')
    w('exc1', bsel='XBUS', src='FMTVEC', fn='PASSB', wa='T1', we=1, sz='L', next='exc2')
    w('exc2', ra='SP', bsel='IMM', src='K', k=2, binv=1, cin='ONE', mar='ALU', wa='SP', we=1,
      rb='T1', dsel='RFB', bus='WRITE', sz='W', next='exc3')
    w('exc3', bsel='XBUS', src='IPC', fn='PASSB', wa='T1', we=1, sz='L', next='exc4')
    w('exc4', ra='SP', bsel='IMM', src='K', k=4, binv=1, cin='ONE', mar='ALU', wa='SP', we=1,
      rb='T1', dsel='RFB', bus='WRITE', sz='L', next='exc5')
    w('exc5', ra='SP', bsel='IMM', src='K', k=2, binv=1, cin='ONE', mar='ALU', wa='SP', we=1,
      rb='T0', dsel='RFB', bus='WRITE', sz='W', next='exc6')
    w('exc6', ra='KREG', k=KREG['VBR'], bsel='XBUS', src='VECA', fn='SUM', mar='ALU', bus='READ',
      sz='L', next='exc7')
    w('exc7', bsel='DIN', fn='PASSB', sz='L', sp='REDIR', last=1)
    # interrupts are S4; the entry exists so the sequencer has a target
    w('int0', at=INT_ENTRY, sp='VECK', k=24, next='exc0')

    # ---- full-format EA routines are S4: the table traps
    for mc in range(16):
        w('ear%d' % mc, at=EAR_BASE + mc, sp='VECK', k=4, next='exc0')

    # ---- $4E40-$4E7F, dispatched on opcode bits 5-0
    for i in range(64):
        if i == 0x35:
            w('rts2', at=IR50_BASE + i, bsel='DIN', fn='PASSB', sz='L', sp='REDIR', last=1)
        elif i == 0x31:
            w('nop', at=IR50_BASE + i, last=1)
        else:
            w('m4e_%02x' % i, at=IR50_BASE + i, sp='VECK', k=4, next='exc0')

    # ---- shared continuations
    w('push_rpc', ra='SP', bsel='IMM', src='K', k=4, binv=1, cin='ONE', mar='ALU', wa='SP', we=1,
      sz='L', dsel='RPC', bus='WRITE', last=1)
    w('unimpl', sp='VECK', k=4, next='exc0')

    E = [None] * 1024           # entry rows
    P = [('NONE', 0)] * 1024    # predecode: (eak, isz)
    ILL = dict(sp='VECK', k=4, next='exc0', vclass='ANY')

    def row_bits(r):
        return r << 6

    alu = {  # line -> (fn, binv, cin, fl, writes)
        0xD: dict(fn='SUM', fl='ADD'), 0x9: dict(fn='SUM', binv=1, cin='ONE', fl='SUB'),
        0xC: dict(fn='AND', fl='LOGIC'), 0x8: dict(fn='OR', fl='LOGIC'),
        0xB: dict(fn='SUM', binv=1, cin='ONE', fl='CMP'),
    }
    SZ = ['B', 'W', 'L']
    mk = {}                      # memo of flow continuations

    def cont(key, **f):
        if key not in mk:
            mk[key] = w(key, **f)
        return mk[key]

    for r in range(1024):
        op = row_bits(r)
        line, b8, ss = op >> 12, (op >> 8) & 1, (op >> 6) & 3
        rxm = (op >> 9) & 7          # opcode bits 11-9
        om = (op >> 6) & 7           # opcode bits 8-6
        e = None
        if line == 0xA:
            e = dict(sp='VECK', k=10, next='exc0', vclass='ANY')
        elif line == 0xF:
            e = dict(sp='VECK', k=11, next='exc0', vclass='ANY')
        elif line == 7 and not b8:                                  # MOVEQ
            e = dict(wa='RX_D', we=1, bsel='IMM', src='IR8S', fn='PASSB', sz='L', fl='LOGIC',
                     last=1, vclass='ANY')
        elif line in (1, 2, 3):                                     # MOVE, MOVEA
            sz = {1: 'B', 3: 'W', 2: 'L'}[line]
            P[r] = ('RD', CODES['sz'][sz])
            t = 'mv%s' % sz
            if om == 0:
                e = dict(ra='RX_D', rb='RY_EA', bsel='RFB', fn='PASSB', wa='RX_D', we=1, sz=sz,
                         fl='LOGIC', last=1, vclass='ALL',
                         next=cont(t + '_dn', ra='RX_D', bsel='DIN', fn='PASSB', wa='RX_D', we=1,
                                   sz=sz, fl='LOGIC', last=1))
            elif om == 1 and sz != 'B':
                bs = 'RFB_S16' if sz == 'W' else 'RFB'
                e = dict(rb='RY_EA', bsel=bs, fn='PASSB', wa='RX_A', we=1, sz=sz, last=1,
                         vclass='ALL',
                         next=cont('mva', bsel='DIN', fn='PASSB', wa='RX_A', we=1, sz='L', last=1))
            elif om == 2:
                e = dict(ra='RX_A', mar='A', rb='RY_EA', bsel='RFB', fn='PASSB', dsel='RES',
                         bus='WRITE', sz=sz, fl='LOGIC', last=1, vclass='ALL',
                         next=cont(t + '_ind', ra='RX_A', mar='A', dsel='DIN', bus='WRITE', sz=sz,
                                   fl='LOGICD', last=1))
            elif om == 3:
                e = dict(ra='RX_A', mar='A', bsel='IMM', src='SIZE', fn='SUM', wa='RX_A', we=1,
                         rb='RY_EA', dsel='RFB', bus='WRITE', sz=sz, fl='LOGICD', last=1,
                         vclass='ALL', aimm=1, cond='EAIMM',
                         next=(cont(t + '_pi', ra='RX_A', mar='A', bsel='IMM', src='SIZE', fn='SUM',
                                    wa='RX_A', we=1, dsel='DIN', bus='WRITE', sz=sz, fl='LOGICD',
                                    last=1), cont(t + '_pi_i', sp='VECK', k=4, next='exc0')))
            elif om == 4:
                e = dict(ra='RX_A', bsel='IMM', src='SIZE', binv=1, cin='ONE', fn='SUM', mar='ALU',
                         wa='RX_A', we=1, rb='RY_EA', dsel='RFB', bus='WRITE', sz=sz, fl='LOGICD',
                         last=1, vclass='ALL', aimm=1, cond='EAIMM',
                         next=(cont(t + '_pd', ra='RX_A', bsel='IMM', src='SIZE', binv=1, cin='ONE',
                                    fn='SUM', mar='ALU', wa='RX_A', we=1, dsel='DIN', bus='WRITE',
                                    sz=sz, fl='LOGICD', last=1),
                               cont(t + '_pd_i', sp='VECK', k=4, next='exc0')))
            elif om == 5:
                e = dict(ra='RX_A', bsel='IMM', src='Q16S', fn='SUM', mar='ALU', cons='C1',
                         rb='RY_EA', dsel='RFB', bus='WRITE', sz=sz, fl='LOGICD', last=1,
                         vclass='ALL', aimm=1, cond='EAIMM',
                         next=(cont(t + '_d16', ra='RX_A', bsel='IMM', src='Q16S', fn='SUM',
                                    mar='ALU', cons='C1', dsel='DIN', bus='WRITE', sz=sz,
                                    fl='LOGICD', last=1),
                               cont(t + '_d16_i', sp='VECK', k=4, next='exc0')))
            elif om == 7 and rxm in (0, 1):
                s, c = ('Q32', 'C2') if rxm else ('Q16S', 'C1')
                e = dict(bsel='IMM', src=s, fn='PASSB', mar='ALU', cons=c, rb='RY_EA', dsel='RFB',
                         bus='WRITE', sz=sz, fl='LOGICD', last=1, vclass='ALL', aimm=1,
                         cond='EAIMM',
                         next=(cont(t + '_abs%d' % rxm, bsel='IMM', src=s, fn='PASSB', mar='ALU',
                                    cons=c, dsel='DIN', bus='WRITE', sz=sz, fl='LOGICD', last=1),
                               cont(t + '_abs%d_i' % rxm, sp='VECK', k=4, next='exc0')))
        elif line in alu and om in (0, 1, 2):                       # op <ea>,Dn
            a = alu[line]; sz = SZ[om]
            wr = dict(wa='RX_D', we=1) if line != 0xB else {}
            vc = 'ALL' if line in (0xD, 0x9, 0xB) else 'DATA'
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
        elif line in (0xD, 0x9, 0xC, 0x8) and om in (4, 5, 6):      # op Dn,<mem>
            a = alu[line]; sz = SZ[om - 4]
            P[r] = ('RMW', om - 4)
            e = dict(sp='VECK', k=4, vclass='ALT', aan=1, adn=1,     # register forms are S4
                     next=cont('alum%x_%s' % (line, sz), asel='DIN', rb='RX_D', bsel='RFB', sz=sz,
                               dsel='RES', bus='WRITE', last=1, **a))
        elif line == 5 and ss != 3:                                 # ADDQ, SUBQ
            a = alu[0x9] if b8 else alu[0xD]; sz = SZ[ss]
            P[r] = ('RMW', ss)
            e = dict(ra='RY_EA', bsel='IMM', src='QUICK', wa='RY_EA', we=1, sz=sz, last=1,
                     vclass='ALT', aan=1, cond='EAREG', **a,
                     next=(cont('q%d_%s' % (b8, sz), asel='DIN', bsel='IMM', src='QUICK', sz=sz,
                                dsel='RES', bus='WRITE', last=1, **a),
                           cont('q%d_an' % b8, ra='RY_A', bsel='IMM', src='QUICK', wa='RY_A', we=1,
                                sz='L', last=1, **dict(a, fl='NONE'))))
        elif line == 6:                                             # Bcc, BRA, BSR
            if ((op >> 8) & 15) == 1:
                e = dict(asel='SPC', bsel='IMM', src='BRD', fn='SUM', sp='REDIR', cons='BRD',
                         next='push_rpc', vclass='ANY')
            else:
                e = dict(asel='SPC', bsel='IMM', src='BRD', fn='SUM', sp='REDIR_CC', cons='BRD',
                         last=1, vclass='ANY')
        elif line == 4:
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
            elif r == 0x4E80 >> 6:                                  # JSR
                P[r] = ('AD', 2)
                e = dict(sp='REDIR', sz='L', vclass='CTL', cond='EACPLX',
                         next=('push_rpc', cont('jsr_x', asel='MAR', bsel='ZERO', fn='SUM',
                                                sp='REDIR', sz='L', next='push_rpc')))
                F.addr.setdefault('push_rpc', None)
            elif r == 0x4EC0 >> 6:                                  # JMP
                P[r] = ('AD', 2)
                e = dict(sp='REDIR', sz='L', last=1, vclass='CTL',
                         next=cont('jmp_x', asel='MAR', bsel='ZERO', fn='SUM', sp='REDIR', sz='L',
                                   last=1))
            elif r == 0x4840 >> 6:                                  # PEA (SWAP is S4)
                P[r] = ('AD', 2)
                pp = cont('pea_push', ra='SP', bsel='IMM', src='K', k=4, binv=1, cin='ONE',
                          mar='ALU', wa='SP', we=1, sz='L', rb='T0', dsel='RFB', bus='WRITE', last=1)
                e = dict(wa='T0', we=1, sz='L', vclass='ALT', adn=1, cond='EACPLX',
                         next=(pp, cont('pea_x', asel='MAR', bsel='ZERO', fn='SUM', wa='T0', we=1,
                                        sz='L', next=pp)))
            elif r == 0x4E40 >> 6:                                  # RTS first; the rest by table
                P[r] = ('NONE', 2)
                e = dict(ra='SP', mar='A', bsel='IMM', src='SIZE', fn='SUM', wa='SP', we=1,
                         sz='L', bus='READ', disp='IR50', next=IR50_BASE, vclass='ANY', am=1,
                         m6=0x35)
            elif (op >> 8) == 0x4A and ss != 3:                     # TST
                P[r] = ('RD', ss)
                e = dict(rb='RY_EA', bsel='RFB', fn='PASSB', sz=SZ[ss], fl='LOGIC', last=1,
                         vclass='ALL',
                         next=cont('tst_%s' % SZ[ss], bsel='DIN', fn='PASSB', sz=SZ[ss], fl='LOGIC',
                                   last=1))
            elif (op >> 8) == 0x42 and ss != 3:                     # CLR
                P[r] = ('WR', ss)
                e = dict(ra='RY_EA', wa='RY_EA', we=1, bsel='ZERO', fn='PASSB', sz=SZ[ss],
                         fl='LOGIC', last=1, vclass='DALT',
                         next=cont('clr_%s' % SZ[ss], bsel='ZERO', fn='PASSB', dsel='RES',
                                   bus='WRITE', sz=SZ[ss], fl='LOGIC', last=1))
            elif r in (0x4880 >> 6, 0x48C0 >> 6):      # EXT.W, EXT.L, EXTB.L (MOVEM is S4)
                bs = 'RFB_S16' if r == 0x48C0 >> 6 else 'RFB_S8'
                e = dict(ra='RY_D', rb='RY_D', bsel=bs, fn='PASSB', wa='RY_D', we=1,
                         sz='W' if r == 0x4880 >> 6 else 'L', fl='LOGIC', last=1, vclass='DN')
        elif line == 0xE and ss != 3:                               # register shifts (ROXx is S4)
            e = dict(ra='RY_D', rb='RX_D', sp='SHIFT', sz=SZ[ss], vclass='ANY', cond='ROX',
                     next=(cont('sh2', ra='RY_D', bsel='XBUS', src='SHRES', fn='PASSB', wa='RY_D',
                                we=1, sz='ISZ', fl='SHIFT', last=1),
                           cont('sh_rox', sp='VECK', k=4, next='exc0')))
        E[r] = e if e is not None else ILL

    # the two JSR continuations share push_rpc; fix the pair by hand
    if F.addr.get('push_rpc') is None:
        del F.addr['push_rpc']
    for e in E:
        if isinstance(e.get('next'), tuple) and e['next'] not in F.entry_pairs:
            F.entry_pairs.append(e['next'])
    F.place()
    erom = []
    for r in range(1024):
        f = dict(E[r])
        nx = f.pop('next', None)
        v = enc(f, EW) | (F.target(nx) << FPOS['next'][0])
        erom.append(v)
    return F, erom, P


def cubes(rows, bits):
    """Merge a list of values into patterns with don't-care bits (prime implicants)."""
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
    need, keep = {format(r, '0%db' % bits) for r in rows}, []
    for c in sorted(primes, key=lambda c: -c.count('?')):
        cv = cover(c)
        if cv & need:
            keep.append(c)
            need -= cv
    return sorted(keep)


def write(outdir):
    F, erom, P = build()
    os.makedirs(outdir, exist_ok=True)
    with open(os.path.join(outdir, 'erom.hex'), 'w') as f:
        f.write(''.join('%018x\n' % (v & ((1 << UW) - 1)) for v in erom))
    with open(os.path.join(outdir, 'from.hex'), 'w') as f:
        f.write(''.join('%018x\n' % v for v in F.image()))
    with open(os.path.join(outdir, 'ufields.vh'), 'w') as f:
        f.write('// generated by tools/ucode/ucode.py -- do not edit\n')
        for n, l, wd in FIELDS:
            f.write('localparam F_%s = %d; localparam W_%s = %d;\n' % (n.upper(), l, n.upper(), wd))
        for tab in ('ra', 'asel', 'bsel', 'imm', 'xbus', 'cin', 'fn', 'sz', 'fl', 'bus', 'mar',
                    'dsel', 'cons', 'sp', 'disp', 'cond', 'eak', 'vclass'):
            for name, v in CODES[tab].items():
                f.write('localparam %s_%s = %d;\n' % (tab.upper(), name, v))
        for name, v in KREG.items():
            f.write('localparam KREG_%s = %d;\n' % (name, v))
        f.write('localparam UA_RESET = %d; localparam UA_EXC = %d; localparam UA_INT = %d;\n'
                % (RESET_ENTRY, EXC_ENTRY, INT_ENTRY))
        f.write('localparam UA_EAR = %d;\n' % EAR_BASE)
    with open(os.path.join(outdir, 'predecode.vh'), 'w') as f:
        f.write('// generated by tools/ucode/ucode.py -- do not edit\n')
        f.write('// early decode of opcode bits 15-6: EA kind (3 bits) and size (2 bits)\n')
        f.write('// and the register-file address codes of the first micro-word.\n')
        f.write('// (casez with merged patterns, so that it is built from LUTs: a block RAM\n')
        f.write('// output would be too slow for this decode)\n')

        def fn(name, width, val, fmt):
            f.write('function [%d:0] %s(input [9:0] row);\n  (* parallel_case *) casez (row)\n' % (width - 1, name))
            groups = {}
            for r in range(1024):
                if val(r):
                    groups.setdefault(val(r), []).append(r)
            for v, rows in sorted(groups.items()):
                f.write('    %s: %s = %s;\n' % (', '.join("10'b" + c for c in cubes(rows, 10)), name, fmt(v)))
            f.write('    default: %s = %d\'d0;\n  endcase\nendfunction\n' % (name, width))

        fn('predecode', 5, lambda r: (CODES['eak'][P[r][0]], P[r][1]) if P[r] != ('NONE', 0) else 0,
           lambda v: "{3'd%d, 2'd%d}" % v)
        for fld in ('ra', 'rb', 'wa'):
            lo = FPOS[fld][0]
            fn('pre_' + fld, 4, lambda r: (erom[r] >> lo) & 15, lambda v: "4'd%d" % v)
        # the immediate source of a first word (its B operand is prepared at dispatch)
        bl, sl, zl = FPOS['bsel'][0], FPOS['src'][0], FPOS['sz'][0]

        def w1src(r):
            b, sr = (erom[r] >> bl) & 7, (erom[r] >> sl) & 15
            if b != CODES['bsel']['IMM']:
                assert b not in (CODES['bsel']['XBUS'], CODES['bsel']['XS']), 'row %03x' % r
                return 0
            assert sr not in (CODES['imm']['K'], CODES['imm']['ONEHOT']), 'row %03x' % r
            if sr == CODES['imm']['SIZE']:
                assert (erom[r] >> zl) & 3 == P[r][1], 'row %03x: SIZE needs the row size' % r
            return sr
        fn('pre_src', 4, w1src, lambda v: "4'd%d" % v)
        # what the first word waits for (the core registers these with the opcode)
        cl, ul, pl = FPOS['cons'][0], FPOS['bus'][0], FPOS['sp'][0]
        fn('pre_cons', 2, lambda r: (erom[r] >> cl) & 3, lambda v: "2'd%d" % v)
        fn('pre_bus', 1, lambda r: int((erom[r] >> ul) & 3 != 0), lambda v: "1'd%d" % v)
        fn('pre_mul', 1, lambda r: int(((erom[r] >> pl) & 31) in (CODES['sp']['MULU'], CODES['sp']['MULS'],
                                                                 CODES['sp']['SHIFT'])), lambda v: "1'd%d" % v)
        fn('pre_bimm', 1, lambda r: int((erom[r] >> bl) & 7 == CODES['bsel']['IMM']), lambda v: "1'd%d" % v)
        # the validity class and the other entry-only bits: they are not stored in the ROM
        for fld in ('vclass', 'aan', 'adn', 'amem', 'aimm', 'priv', 'am', 'm6'):
            lo, wd = FPOS[fld]
            fn('pre_' + fld, wd, lambda r: (erom[r] >> lo) & ((1 << wd) - 1), lambda v: "%d'd%d" % (wd, v))
        f.write('function vmask(input [3:0] vc, input [3:0] mc);\n  reg [12:0] m;\n  begin\n    case (vc)\n')
        for name, v in CODES['vclass'].items():
            f.write("      4'd%d: m = 13'h%04x;\n" % (v, VMASK[name]))
        f.write('    endcase\n    vmask = (mc <= 4\'d12) ? m[mc] : 1\'b0;\n  end\nendfunction\n')
    n_e = sum(1 for r in range(1024) if erom[r] != erom[0x3FF] and (r >> 6) not in (0xA,))
    print('flow words used: %d, highest address %d; entry rows with microcode: %d of 1024'
          % (len(F.words), max(F.addr.values()), n_e))


if __name__ == '__main__':
    write(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), '../../rtl/gen'))
