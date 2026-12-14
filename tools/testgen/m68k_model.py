"""A small executable model of the MC68020 integer instruction set.

Written for the clean-room 68020 project from the Motorola manuals
(MC68020 User's Manual, M68000 Family Programmer's Reference Manual) and
general knowledge of the documented architecture.  It owes nothing to
any emulator or HDL core: it exists to give a second, manual-derived
opinion to compare the Musashi oracle against, and to say which
condition-code bits the manual leaves undefined for a given result.

It runs exactly one instruction (or one interrupt acceptance) per call
to Cpu.step(), including any exception processing that instruction
causes.  It is slow and simple on purpose.

Not modelled: bus and address errors, the coprocessor interface, CALLM
and RTM (treated as illegal instructions, the project's stated choice),
and the bus-fault and coprocessor stack frames in RTE.
"""

M32 = 0xFFFFFFFF
BITS = (8, 16, 32)
MASK = (0xFF, 0xFFFF, 0xFFFFFFFF)
MSB = (0x80, 0x8000, 0x80000000)

# effective-address mode numbers: 0-6 are the mode field, 7.. are mode 7
# with register 0-4
M_DN, M_AN, M_IND, M_POST, M_PRE, M_D16, M_IDX, M_ABSW, M_ABSL, M_PCD, M_PCX, M_IMM = range(12)
ALL = frozenset(range(12))
DATA = ALL - {M_AN}
MEMORY = ALL - {M_DN, M_AN}
CTRL = frozenset({M_IND, M_D16, M_IDX, M_ABSW, M_ABSL, M_PCD, M_PCX})
ALT = frozenset(range(9))
DALT = ALT - {M_AN}
MALT = ALT - {M_DN, M_AN}
CALT = frozenset({M_IND, M_D16, M_IDX, M_ABSW, M_ABSL})
DATA_NOIMM = DATA - {M_IMM}


def sx(v, bits):
    """Sign-extend a bits-wide value to a Python int."""
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def mem_default(seed, addr):
    """Content of a memory byte nobody has set (see tests/FORMAT.md)."""
    x = (addr + seed * 0x9E3779B9) & M32
    x ^= x >> 16
    x = (x * 0x7FEB352D) & M32
    x ^= x >> 15
    x = (x * 0x846CA68B) & M32
    x ^= x >> 16
    return x & 0xFF


class Mem:
    def __init__(self, seed=0):
        self.seed = seed
        self.data = {}
        self.written = {}
        self.log = True

    def r8(self, a):
        a &= M32
        v = self.data.get(a)
        return mem_default(self.seed, a) if v is None else v

    def w8(self, a, v):
        a &= M32
        self.data[a] = v & 0xFF
        if self.log:
            self.written[a] = v & 0xFF

    def read(self, a, size):
        v = 0
        for i in range(1 << size):
            v = (v << 8) | self.r8(a + i)
        return v

    def write(self, a, size, v):
        n = 1 << size
        for i in range(n):
            self.w8(a + i, v >> (8 * (n - 1 - i)))


class Trap(Exception):
    """An exception taken by the instruction being executed.

    vector: vector number.  fmt: stack frame format (0 or 2).
    pc_next: True if the stacked PC is the next instruction, False if it
    is the address of the instruction itself.
    """
    def __init__(self, vector, fmt=0, pc_next=False, group2=None):
        Exception.__init__(self, "trap %d" % vector)
        self.vector, self.fmt, self.pc_next = vector, fmt, pc_next
        # group2: the exception is part of executing the instruction, so
        # what the instruction did before it stays done and a trace
        # exception can follow.  Otherwise it is taken instead of the
        # instruction (illegal, privilege, A-line, F-line).
        self.group2 = pc_next if group2 is None else group2


def illegal():
    return Trap(4)


def privilege():
    return Trap(8)


SR_MASK = 0xF71F


class Cpu:
    def __init__(self, mem):
        self.mem = mem
        self.d = [0] * 8
        self.a = [0] * 7
        self.usp = self.isp = self.msp = 0
        self.sr = 0x2700
        self.pc = 0
        self.vbr = self.sfc = self.dfc = self.cacr = self.caar = 0
        self.stopped = False
        self.resets = 0
        self.undef = 0          # CCR bits the manual leaves undefined
        self.exc = None         # last exception vector taken in step()
        self.notes = []
        self.undef_mem = []     # addresses of stacked CCR bytes holding undefined bits
        # Musashi deviations, switched on only by known.py to prove that a
        # difference is fully explained (see tests/README.md)
        self.quirks = frozenset()
        self.fired = set()

    def q(self, name):
        if name in self.quirks:
            self.fired.add(name)
            return True
        return False

    # ---------------------------------------------------------- registers
    def get_a(self, n):
        if n < 7:
            return self.a[n]
        if not self.sr & 0x2000:
            return self.usp
        return self.msp if self.sr & 0x1000 else self.isp

    def set_a(self, n, v):
        v &= M32
        if n < 7:
            self.a[n] = v
        elif not self.sr & 0x2000:
            self.usp = v
        elif self.sr & 0x1000:
            self.msp = v
        else:
            self.isp = v

    def get_r(self, n):
        return self.d[n] if n < 8 else self.get_a(n - 8)

    def set_r(self, n, v):
        if n < 8:
            self.d[n] = v & M32
        else:
            self.set_a(n - 8, v)

    def set_d(self, n, size, v):
        self.d[n] = (self.d[n] & ~MASK[size] & M32) | (v & MASK[size])

    def set_sr(self, v):
        self.sr = v & SR_MASK

    def set_ccr(self, v):
        self.sr = (self.sr & 0xFF00) | (v & 0x1F)

    @property
    def supervisor(self):
        return bool(self.sr & 0x2000)

    def flag(self, bit):
        return (self.sr >> bit) & 1

    X = property(lambda s: (s.sr >> 4) & 1)
    N = property(lambda s: (s.sr >> 3) & 1)
    Z = property(lambda s: (s.sr >> 2) & 1)
    V = property(lambda s: (s.sr >> 1) & 1)
    C = property(lambda s: s.sr & 1)

    def setf(self, x=None, n=None, z=None, v=None, c=None):
        for bit, val in ((4, x), (3, n), (2, z), (1, v), (0, c)):
            if val is not None:
                if val:
                    self.sr |= 1 << bit
                else:
                    self.sr &= ~(1 << bit)

    def nz(self, v, size):
        self.setf(n=v & MSB[size], z=(v & MASK[size]) == 0)

    def logic_flags(self, v, size):
        self.setf(n=v & MSB[size], z=(v & MASK[size]) == 0, v=0, c=0)

    # --------------------------------------------------------- arithmetic
    def add(self, dst, src, size, xin=0, setx=True, zsticky=False):
        m = MASK[size]
        dst &= m
        src &= m
        r = dst + src + xin
        c = r > m
        r &= m
        v = (~(dst ^ src) & (dst ^ r)) & MSB[size]
        z = (r == 0) and (self.Z if zsticky else 1)
        self.setf(n=r & MSB[size], z=z, v=v, c=c)
        if setx:
            self.setf(x=c)
        return r

    def sub(self, dst, src, size, xin=0, setx=True, zsticky=False):
        m = MASK[size]
        dst &= m
        src &= m
        r = dst - src - xin
        c = r < 0
        r &= m
        v = ((dst ^ src) & (dst ^ r)) & MSB[size]
        z = (r == 0) and (self.Z if zsticky else 1)
        self.setf(n=r & MSB[size], z=z, v=v, c=c)
        if setx:
            self.setf(x=c)
        return r

    def cond(self, cc):
        c, v, z, n = self.C, self.V, self.Z, self.N
        r = (1, 0, not c and not z, c or z, not c, c, not z, z,
             not v, v, not n, n, n == v, n != v, not z and n == v,
             z or n != v)[cc]
        return bool(r)

    # ------------------------------------------------------------- fetch
    def fetch16(self):
        v = self.mem.read(self.pc, 1)
        self.pc = (self.pc + 2) & M32
        return v

    def fetch32(self):
        v = self.mem.read(self.pc, 2)
        self.pc = (self.pc + 4) & M32
        return v

    def push(self, size, v):
        sp = (self.get_a(7) - (1 << size)) & M32
        self.set_a(7, sp)
        self.mem.write(sp, size, v)

    def pop(self, size):
        sp = self.get_a(7)
        v = self.mem.read(sp, size)
        self.set_a(7, sp + (1 << size))
        return v

    # ------------------------------------------------- effective address
    @staticmethod
    def mode_of(mode, reg):
        return mode if mode < 7 else 7 + reg

    def check_ea(self, mode, reg, allowed):
        if mode == 7 and reg > 4:
            raise illegal()
        if self.mode_of(mode, reg) not in allowed:
            raise illegal()

    def index_ea(self, base, ext, extaddr_base_is_pc):
        """Brief or full extension word; base already selected."""
        xr = (ext >> 12) & 15
        xv = self.get_r(xr)
        if not ext & 0x800:
            xv = sx(xv, 16) & M32
        xv = (xv << ((ext >> 9) & 3)) & M32
        if not ext & 0x100:
            return (base + sx(ext, 8) + xv) & M32
        # full format
        if ext & 0x80:
            base = 0
        if ext & 0x40:
            xv = 0
        bdsz = (ext >> 4) & 3
        bd = 0
        if bdsz == 2:
            bd = sx(self.fetch16(), 16)
        elif bdsz == 3:
            bd = self.fetch32()
        elif bdsz == 0:
            self.notes.append("reserved bd size")
        iis = ext & 7
        if ext & 8:
            self.notes.append("reserved ext bit 3")
        if iis == 0:
            return (base + bd + xv) & M32
        if iis == 4 or ((ext & 0x40) and iis > 4):
            self.notes.append("reserved I/IS")
        od = 0
        odsz = iis & 3
        if iis & 4 and not ext & 0x40:        # post-indexed
            ind = self.mem.read((base + bd) & M32, 2)
            post = xv
        else:                                 # pre-indexed (or no index)
            ind = self.mem.read((base + bd + xv) & M32, 2)
            post = 0
        if odsz == 2:
            od = sx(self.fetch16(), 16)
        elif odsz == 3:
            od = self.fetch32()
        return (ind + post + od) & M32

    def ea(self, mode, reg, size):
        """Resolve an operand.  Returns ('d', n), ('a', n), ('m', addr)
        or ('i', value).  Applies (An)+ / -(An) side effects."""
        if mode == 0:
            return ('d', reg)
        if mode == 1:
            return ('a', reg)
        if mode == 2:
            return ('m', self.get_a(reg))
        n = 1 << size
        if reg == 7 and n == 1:
            n = 2
        if mode == 3:
            a = self.get_a(reg)
            self.set_a(reg, a + n)
            return ('m', a)
        if mode == 4:
            a = (self.get_a(reg) - n) & M32
            self.set_a(reg, a)
            return ('m', a)
        if mode == 5:
            return ('m', (self.get_a(reg) + sx(self.fetch16(), 16)) & M32)
        if mode == 6:
            ext = self.fetch16()
            return ('m', self.index_ea(self.get_a(reg), ext, False))
        if reg == 0:
            return ('m', sx(self.fetch16(), 16) & M32)
        if reg == 1:
            return ('m', self.fetch32())
        if reg == 2:
            base = self.pc
            return ('m', (base + sx(self.fetch16(), 16)) & M32)
        if reg == 3:
            base = self.pc
            ext = self.fetch16()
            return ('m', self.index_ea(base, ext, True))
        if reg == 4:
            if size == 2:
                return ('i', self.fetch32())
            v = self.fetch16()
            return ('i', v & MASK[size])
        raise illegal()

    def rd(self, op, size):
        k, v = op
        if k == 'd':
            return self.d[v] & MASK[size]
        if k == 'a':
            return self.get_a(v) & MASK[size]
        if k == 'm':
            return self.mem.read(v, size)
        return v

    def wr(self, op, size, val):
        k, v = op
        if k == 'd':
            self.set_d(v, size, val)
        elif k == 'a':
            self.set_a(v, val)
        elif k == 'm':
            self.mem.write(v, size, val)
        else:
            raise illegal()

    # ---------------------------------------------------------- exceptions
    def exception(self, vector, fmt, stacked_pc, iaddr=None, irq=0):
        sr = self.sr
        self.sr = (self.sr | 0x2000) & 0x3FFF
        if irq:
            self.sr = (self.sr & 0xF8FF) | (irq << 8)
        if fmt == 2:
            self.push(2, iaddr)
        self.push(1, (fmt << 12) | (vector << 2))
        self.push(2, stacked_pc)
        self.push(1, sr)
        if self.undef:
            self.undef_mem.append((self.get_a(7) + 1) & M32)
        if irq and self.sr & 0x1000:
            self.sr &= ~0x1000
            self.push(1, (1 << 12) | (vector << 2))
            self.push(2, stacked_pc)
            self.push(1, sr | 0x2000)
        self.pc = self.mem.read((self.vbr + 4 * vector) & M32, 2)
        self.exc = vector

    def step(self, irq=0):
        self.undef = 0
        self.undef_mem = []
        self.exc = None
        self.stopped = False
        self.notes = []
        if irq and (irq == 7 or irq > ((self.sr >> 8) & 7)):
            self.exception(24 + irq, 0, self.pc, irq=irq)
            return
        self.ipc = self.pc
        t1, t0 = self.sr & 0x8000, self.sr & 0x4000
        self.flow = False
        self.flow_musashi = False
        self.t0_only = bool(t0 and not t1)
        try:
            self.execute()
            trace = t1 or (t0 and self.flow)
            if t0 and not trace and self.flow_musashi and self.q("t0-traces-more"):
                trace = True
        except Trap as t:
            if not t.group2:
                self.restore(self.snapshot0)    # nothing may have changed
            self.exception(t.vector, t.fmt,
                           self.pc if t.pc_next else self.ipc, self.ipc)
            # (a format error is not followed by a trace exception: WinUAE's cputest)
            trace = t.group2 and (t1 or t0) and t.vector != 14
            if trace and self.q("no-trace-after-trap"):
                trace = False
        if trace:
            self.stopped = False
            self.exception(9, 2, self.pc, self.ipc)

    def snapshot(self):
        return (list(self.d), list(self.a), self.usp, self.isp, self.msp,
                self.sr, dict(self.mem.data), dict(self.mem.written))

    def restore(self, s):
        self.d, self.a = list(s[0]), list(s[1])
        self.usp, self.isp, self.msp, self.sr = s[2:6]
        self.mem.data, self.mem.written = dict(s[6]), dict(s[7])

    # -------------------------------------------------------------- decode
    def execute(self):
        self.snapshot0 = self.snapshot()
        op = self.fetch16()
        self.op = op
        line = op >> 12
        (self.line0, self.line_move, self.line_move, self.line_move,
         self.line4, self.line5, self.line6, self.line7,
         self.line8, self.line9, self.lineA, self.lineB,
         self.lineC, self.lineD, self.lineE, self.lineF)[line](op)

    def lineA(self, op):
        raise Trap(10)

    def lineF(self, op):
        # cpSAVE and cpRESTORE with an addressing mode they allow are privileged
        # (UM 6.1.6, 7.5.2.3): the check comes before any coprocessor communication
        m, n, t = (op >> 3) & 7, op & 7, (op >> 6) & 7
        if not self.supervisor and (
                (t == 4 and (m in (2, 4, 5, 6) or (m == 7 and n < 2))) or
                (t == 5 and (m in (2, 3, 5, 6) or (m == 7 and n < 4)))):
            raise privilege()
        raise Trap(11)

    # ..................................................................
    def line0(self, op):
        mode, reg = (op >> 3) & 7, op & 7
        m = self.mode_of(mode, reg)
        sz = (op >> 6) & 3
        if op & 0x100:
            if mode == 1:
                return self.movep(op)
            return self.bitop(sz, ('d', (op >> 9) & 7), mode, reg, dynamic=True)
        kind = (op >> 9) & 7
        if kind == 4:
            return self.bitop(sz, None, mode, reg, dynamic=False)
        if sz == 3:
            if kind in (0, 1, 2):
                return self.chk2(kind, mode, reg)
            if kind == 3:
                raise illegal()          # CALLM / RTM: not implemented
            # CAS / CAS2
            size = kind - 5
            if m == M_IMM:
                if size == 0:
                    raise illegal()
                return self.cas2(size)
            return self.cas(size, mode, reg)
        if kind == 7:
            return self.moves(sz, mode, reg)
        # immediate group
        if m == M_IMM:
            if kind in (0, 1, 5) and sz < 2:
                if sz == 1 and not self.supervisor:
                    raise privilege()
                imm = self.fetch16()
                cur = self.sr if sz else self.sr & 0xFF
                r = cur | imm if kind == 0 else cur & imm if kind == 1 else cur ^ imm
                if sz:
                    self.set_sr(r)
                    self.flow = True
                else:
                    self.set_ccr(r)
                    # ORI, ANDI and EORI to CCR are traced under T0 like their to-SR
                    # forms (WinUAE's cputest; UM 6.1.7 "SR manipulations")
                    if not self.q("t0-misses-ccr-immediates"):
                        self.flow = True
                return
            raise illegal()
        self.check_ea(mode, reg, DATA_NOIMM if kind == 6 else DALT)
        imm = self.fetch32() if sz == 2 else self.fetch16() & MASK[sz]
        o = self.ea(mode, reg, sz)
        v = self.rd(o, sz)
        if kind == 0:
            r = v | imm
            self.logic_flags(r, sz)
        elif kind == 1:
            r = v & imm
            self.logic_flags(r, sz)
        elif kind == 5:
            r = v ^ imm
            self.logic_flags(r, sz)
        elif kind == 2:
            r = self.sub(v, imm, sz)
        elif kind == 3:
            r = self.add(v, imm, sz)
        else:
            self.sub(v, imm, sz, setx=False)
            return
        self.wr(o, sz, r)

    def bitop(self, kind, bitreg, mode, reg, dynamic):
        if kind == 0:
            allowed = DATA if dynamic else DATA_NOIMM
        else:
            allowed = DALT
        self.check_ea(mode, reg, allowed)
        if dynamic:
            n = self.d[bitreg[1]]
        else:
            n = self.fetch16() & 0xFF
        if mode == 0:
            size = 2
            n &= 31
        else:
            size = 0
            n &= 7
        o = self.ea(mode, reg, size)
        v = self.rd(o, size)
        self.setf(z=not (v >> n) & 1)
        if kind == 1:
            v ^= 1 << n
        elif kind == 2:
            v &= ~(1 << n)
        elif kind == 3:
            v |= 1 << n
        if kind:
            self.wr(o, size, v)

    def movep(self, op):
        dn, an = (op >> 9) & 7, op & 7
        long = op & 0x40
        addr = (self.get_a(an) + sx(self.fetch16(), 16)) & M32
        n = 4 if long else 2
        if op & 0x80:                      # register to memory
            v = self.d[dn]
            for i in range(n):
                self.mem.w8(addr + 2 * i, v >> (8 * (n - 1 - i)))
        else:
            v = 0
            for i in range(n):
                v = (v << 8) | self.mem.r8(addr + 2 * i)
            self.set_d(dn, 2 if long else 1, v)

    def chk2(self, size, mode, reg):
        self.check_ea(mode, reg, CTRL)
        ext = self.fetch16()
        o = self.ea(mode, reg, size)
        lo = self.mem.read(o[1], size)
        hi = self.mem.read(o[1] + (1 << size), size)
        lo0, hi0 = lo, hi
        rn = (ext >> 12) & 15
        if rn >= 8:
            # address register: bounds are sign-extended, compare 32 bits
            r = self.get_r(rn)
            lo = sx(lo, BITS[size]) & M32
            hi = sx(hi, BITS[size]) & M32
        else:
            r = self.d[rn] & MASK[size]
        z = r == lo or r == hi
        # The manual allows signed or unsigned bounds, as long as the
        # lower one is the smaller in that reading.  Treating the bounds
        # as an interval on the number circle serves both readings.
        bits = 32 if rn >= 8 else BITS[size]
        if lo > hi and sx(lo, bits) > sx(hi, bits):
            self.notes.append("CHK2/CMP2 lower bound above upper bound in both readings")
        if lo <= hi:
            c = r < lo or r > hi
        else:
            c = hi < r < lo
        if self.q("chk2-signed-only"):
            # Musashi: signed comparison only; an address register is
            # compared on its low part without sign extension
            sl, sh = sx(lo, bits), sx(hi, bits)
            cmpv = sx(r, bits)
            if rn >= 8 and size < 2:
                cmpv = self.get_r(rn) & MASK[size]
                sl, sh = sx(lo, 32), sx(hi, 32)
            if size == 0 and mode == 7 and reg in (2, 3):
                sl, sh = lo0, hi0       # byte bounds read PC-relative: not sign-extended
            z = cmpv == sl or cmpv == sh
            c = (cmpv < sl or cmpv > sh)
        self.setf(z=z, c=c)
        self.undef |= 0x0A               # N and V undefined
        if ext & 0x800 and c:
            raise Trap(6, 2, True)

    def cas(self, size, mode, reg):
        self.check_ea(mode, reg, MALT)
        ext = self.fetch16()
        self.flow_musashi = True
        dc, du = ext & 7, (ext >> 6) & 7
        o = self.ea(mode, reg, size)
        v = self.rd(o, size)
        self.sub(v, self.d[dc], size, setx=False)
        if self.Z:
            self.wr(o, size, self.d[du])
        else:
            self.set_d(dc, size, v)

    def cas2(self, size):
        e1, e2 = self.fetch16(), self.fetch16()
        self.flow_musashi = True
        a1 = self.get_r((e1 >> 12) & 15)
        a2 = self.get_r((e2 >> 12) & 15)
        dc1, du1, dc2, du2 = e1 & 7, (e1 >> 6) & 7, e2 & 7, (e2 >> 6) & 7
        v1 = self.mem.read(a1, size)
        v2 = self.mem.read(a2, size)
        self.sub(v1, self.d[dc1], size, setx=False)
        if self.Z:
            self.sub(v2, self.d[dc2], size, setx=False)
            if self.Z:
                self.mem.write(a1, size, self.d[du1])
                self.mem.write(a2, size, self.d[du2])
                return
        # (the Musashi deviation, when switched on, acts register by register in this order;
        # that matters when Dc1 and Dc2 are the same register)
        quirk = size == 1 and self.q("cas2-word-extends-dc")
        self.set_d(dc1, size, v1)
        if quirk and e1 & 0x8000:
            self.d[dc1] = sx(v1, 16) & M32
        self.set_d(dc2, size, v2)
        if quirk and e2 & 0x8000:
            self.d[dc2] = sx(v2, 16) & M32

    def moves(self, size, mode, reg):
        self.check_ea(mode, reg, MALT)
        if not self.supervisor:
            raise privilege()
        ext = self.fetch16()
        self.flow_musashi = True
        rn = (ext >> 12) & 15
        if ext & 0x800:                    # register to memory
            v = self.get_r(rn)
            o = self.ea(mode, reg, size)
            self.wr(o, size, v)
        else:
            o = self.ea(mode, reg, size)
            v = self.rd(o, size)
            if rn >= 8:
                self.set_r(rn, sx(v, BITS[size]))
            else:
                self.set_d(rn, size, v)

    # ..................................................................
    def line_move(self, op):
        size = {1: 0, 3: 1, 2: 2}[op >> 12]
        smode, sreg = (op >> 3) & 7, op & 7
        dmode, dreg = (op >> 6) & 7, (op >> 9) & 7
        self.check_ea(smode, sreg, ALL)
        if size == 0 and smode == 1:
            raise illegal()
        if dmode == 1:
            if size == 0:
                raise illegal()
        else:
            self.check_ea(dmode, dreg, DALT)
        v = self.rd(self.ea(smode, sreg, size), size)
        if dmode == 1:
            self.set_a(dreg, sx(v, BITS[size]))
            return
        o = self.ea(dmode, dreg, size)
        self.wr(o, size, v)
        self.logic_flags(v, size)

    # ..................................................................
    def line4(self, op):
        mode, reg = (op >> 3) & 7, op & 7
        m = self.mode_of(mode, reg)
        sz = (op >> 6) & 3
        if op & 0x100:
            sel = (op >> 6) & 7
            if sel == 7:
                if mode == 0:
                    if (op >> 9) & 7 == 4:              # EXTB.L
                        v = sx(self.d[reg], 8) & M32
                        self.d[reg] = v
                        self.logic_flags(v, 2)
                        return
                    raise illegal()
                self.check_ea(mode, reg, CTRL)          # LEA
                o = self.ea(mode, reg, 2)
                self.set_a((op >> 9) & 7, o[1])
                return
            if sel in (4, 6):                           # CHK
                size = 2 if sel == 4 else 1
                self.check_ea(mode, reg, DATA)
                bound = sx(self.rd(self.ea(mode, reg, size), size), BITS[size])
                v = sx(self.d[(op >> 9) & 7], BITS[size])
                self.undef |= 0x07                      # Z V C undefined
                if v < 0:
                    self.setf(n=1)
                    raise Trap(6, 2, True)
                if v > bound:
                    self.setf(n=0)
                    raise Trap(6, 2, True)
                self.undef |= 0x08                      # N undefined too
                return
            raise illegal()
        top = (op >> 9) & 7
        if top == 0:
            if sz == 3:                                 # MOVE SR,ea
                self.check_ea(mode, reg, DALT)
                if not self.supervisor:
                    raise privilege()
                self.wr(self.ea(mode, reg, 1), 1, self.sr)
                return
            self.check_ea(mode, reg, DALT)              # NEGX
            o = self.ea(mode, reg, sz)
            self.wr(o, sz, self.sub(0, self.rd(o, sz), sz, xin=self.X, zsticky=True))
            return
        if top == 1:
            self.check_ea(mode, reg, DALT)
            if sz == 3:                                 # MOVE CCR,ea
                self.wr(self.ea(mode, reg, 1), 1, self.sr & 0x1F)
                return
            o = self.ea(mode, reg, sz)                  # CLR
            self.wr(o, sz, 0)
            self.setf(n=0, z=1, v=0, c=0)
            return
        if top == 2:
            if sz == 3:                                 # MOVE ea,CCR
                self.check_ea(mode, reg, DATA)
                self.set_ccr(self.rd(self.ea(mode, reg, 1), 1))
                return
            self.check_ea(mode, reg, DALT)              # NEG
            o = self.ea(mode, reg, sz)
            self.wr(o, sz, self.sub(0, self.rd(o, sz), sz))
            return
        if top == 3:
            if sz == 3:                                 # MOVE ea,SR
                self.check_ea(mode, reg, DATA)
                if not self.supervisor:
                    raise privilege()
                self.set_sr(self.rd(self.ea(mode, reg, 1), 1))
                self.flow = True
                if mode == 0 and self.t0_only and self.q("t0-misses-move-dn-to-sr"):
                    self.flow = False
                return
            self.check_ea(mode, reg, DALT)              # NOT
            o = self.ea(mode, reg, sz)
            r = ~self.rd(o, sz) & MASK[sz]
            self.wr(o, sz, r)
            self.logic_flags(r, sz)
            return
        if top == 4:
            return self.line48(op, mode, reg, m, sz)
        if top == 5:
            if sz == 3:
                if op == 0x4AFC or m > M_ABSL:
                    raise illegal()                     # ILLEGAL, and friends
                self.check_ea(mode, reg, DALT)          # TAS
                o = self.ea(mode, reg, 0)
                v = self.rd(o, 0)
                self.logic_flags(v, 0)
                self.wr(o, 0, v | 0x80)
                return
            self.check_ea(mode, reg, ALL)               # TST
            if sz == 0 and mode == 1:
                raise illegal()
            self.logic_flags(self.rd(self.ea(mode, reg, sz), sz), sz)
            return
        if top == 6:
            return self.line4c(op, mode, reg, sz)
        return self.line4e(op, mode, reg, sz)

    def line48(self, op, mode, reg, m, sz):
        if sz == 0:
            if mode == 1:                               # LINK.L
                disp = self.fetch32()
                return self.link(reg, disp)
            self.check_ea(mode, reg, DALT)              # NBCD
            o = self.ea(mode, reg, 0)
            self.wr(o, 0, self.bcd_sub(0, self.rd(o, 0)))
            return
        if sz == 1:
            if mode == 0:                               # SWAP
                v = self.d[reg]
                v = ((v << 16) | (v >> 16)) & M32
                self.d[reg] = v
                self.logic_flags(v, 2)
                return
            if mode == 1:                               # BKPT: no hardware answers
                raise illegal()
            self.check_ea(mode, reg, CTRL)              # PEA
            o = self.ea(mode, reg, 2)
            self.push(2, o[1])
            return
        if mode == 0:                                   # EXT
            size = sz - 1
            v = sx(self.d[reg], BITS[size - 1]) & MASK[size]
            self.set_d(reg, size, v)
            self.logic_flags(v, size)
            return
        # MOVEM registers to memory
        size = sz - 1
        self.check_ea(mode, reg, CALT | {M_PRE})
        mask = self.fetch16()
        n = 1 << size
        if mode == 4:
            addr = self.get_a(reg)
            for i in range(16):
                if mask & (1 << i):
                    r = 15 - i
                    addr = (addr - n) & M32
                    v = self.get_r(r)
                    if r == 8 + reg and not self.q("movem-predec-base-initial"):
                        # 68020: the base register is stored already
                        # decremented by the operand size
                        v = (v - n) & M32
                    self.mem.write(addr, size, v)
            self.set_a(reg, addr)
            return
        addr = self.ea(mode, reg, size)[1]
        for i in range(16):
            if mask & (1 << i):
                self.mem.write(addr, size, self.get_r(i))
                addr += n

    def line4c(self, op, mode, reg, sz):
        if sz == 0:
            return self.mull(mode, reg)
        if sz == 1:
            return self.divl(mode, reg)
        size = sz - 1                                   # MOVEM memory to registers
        self.check_ea(mode, reg, CTRL | {M_POST})
        mask = self.fetch16()
        n = 1 << size
        if mode == 3:
            addr = self.get_a(reg)
        else:
            addr = self.ea(mode, reg, size)[1]
        for i in range(16):
            if mask & (1 << i):
                self.set_r(i, sx(self.mem.read(addr, size), BITS[size]))
                addr = (addr + n) & M32
        if mode == 3:
            self.set_a(reg, addr)

    def link(self, reg, disp):
        # LINK A7 stores A7 as it was before the instruction (WinUAE's cputest;
        # the manual does not say)
        v = self.get_a(reg)
        if reg == 7 and self.q("link-a7-pushes-decremented"):
            v = (v - 4) & M32
        self.push(2, v)
        self.set_a(reg, self.get_a(7))
        self.set_a(7, self.get_a(7) + disp)

    def line4e(self, op, mode, reg, sz):
        if sz == 2:                                     # JSR
            self.check_ea(mode, reg, CTRL)
            o = self.ea(mode, reg, 2)
            self.push(2, self.pc)
            self.pc = o[1]
            self.flow = True
            return
        if sz == 3:                                     # JMP
            self.check_ea(mode, reg, CTRL)
            self.pc = self.ea(mode, reg, 2)[1]
            self.flow = True
            return
        if sz == 0:
            raise illegal()
        sub = (op >> 3) & 7
        if sub in (0, 1):                               # TRAP #n
            raise Trap(32 + (op & 15), 0, True)
        if sub == 2:                                    # LINK.W
            return self.link(reg, sx(self.fetch16(), 16))
        if sub == 3:                                    # UNLK
            self.set_a(7, self.get_a(reg))
            v = self.pop(2)
            self.set_a(reg, v)
            return
        if sub == 4:                                    # MOVE An,USP
            if not self.supervisor:
                raise privilege()
            self.usp = self.get_a(reg)
            self.flow_musashi = True
            return
        if sub == 5:                                    # MOVE USP,An
            if not self.supervisor:
                raise privilege()
            self.set_a(reg, self.usp)
            return
        if sub == 6:
            return self.misc(op, reg)
        if reg in (2, 3):                               # MOVEC
            if not self.supervisor:
                raise privilege()
            ext = self.fetch16()
            self.flow_musashi = True
            return self.movec(reg == 3, (ext >> 12) & 15, ext & 0xFFF)
        raise illegal()

    def misc(self, op, reg):
        if reg == 0:                                    # RESET
            if not self.supervisor:
                raise privilege()
            self.resets += 1
        elif reg == 1:                                  # NOP
            # UM 6.1.7 does not list NOP as a change of flow, and the 68020 does not
            # trace it under T0 (WinUAE's cputest); PRM 3.3.5 describes the 68040
            if self.q("t0-traces-nop"):
                self.flow = True
        elif reg == 2:                                  # STOP
            if not self.supervisor:
                raise privilege()
            self.set_sr(self.fetch16())
            self.stopped = True
            self.flow = True
        elif reg == 3:
            self.rte()
        elif reg == 4:                                  # RTD
            disp = sx(self.fetch16(), 16)
            self.pc = self.pop(2)
            self.set_a(7, self.get_a(7) + disp)
            self.flow = True
        elif reg == 5:                                  # RTS
            self.pc = self.pop(2)
            self.flow = True
        elif reg == 6:                                  # TRAPV
            if self.V:
                raise Trap(7, 2, True)
        else:                                           # RTR
            self.set_ccr(self.pop(1))
            self.pc = self.pop(2)
            self.flow = True

    def rte(self):
        if not self.supervisor:
            raise privilege()
        while True:
            sp = self.get_a(7)
            sr = self.mem.read(sp, 1)
            pc = self.mem.read(sp + 2, 2)
            fmt = self.mem.read(sp + 6, 1) >> 12
            if fmt == 0:
                self.set_a(7, sp + 8)
            elif fmt == 1:
                self.set_a(7, sp + 8)
                self.set_sr(sr)
                continue
            elif fmt == 2:
                self.set_a(7, sp + 12)
            else:
                if fmt in (9, 10, 11):
                    self.notes.append("RTE frame format not modelled")
                # Format error: a format $0 frame whose PC is the address
                # of this RTE (UM table 6-5), built below the bad frame,
                # which stays as it is.  Throwaway frames already used
                # stay used.
                raise Trap(14, 0, self.q("format-error-stacks-next-pc"), group2=True)
            self.set_sr(sr)
            self.pc = pc
            self.flow = True
            return

    def movec(self, to_ctrl, rn, code):
        names = {0x000: 'sfc', 0x001: 'dfc', 0x002: 'cacr', 0x800: 'usp',
                 0x801: 'vbr', 0x802: 'caar', 0x803: 'msp', 0x804: 'isp'}
        if code not in names:
            raise illegal()
        name = names[code]
        if to_ctrl:
            v = self.get_r(rn)
            if name in ('sfc', 'dfc'):
                v &= 7
            elif name == 'cacr':
                # only E and F are stored; C and CE act and read as 0
                v &= 0xF if self.q("cacr-keeps-clear-bits") else 3
            setattr(self, name, v & M32)
        else:
            self.set_r(rn, getattr(self, name))

    # ..................................................................
    def mull(self, mode, reg):
        self.check_ea(mode, reg, DATA)
        ext = self.fetch16()
        dl, dh = (ext >> 12) & 7, ext & 7
        signed, quad = ext & 0x800, ext & 0x400
        src = self.rd(self.ea(mode, reg, 2), 2)
        dst = self.d[dl]
        if signed:
            p = sx(src, 32) * sx(dst, 32)
        else:
            p = src * dst
        if quad:
            if dh == dl:
                self.notes.append("MULL 64-bit with Dh = Dl: undefined")
            self.d[dl] = p & M32
            self.d[dh] = (p >> 32) & M32        # Dh = Dl: the high half stays (WinUAE's cputest)
            self.setf(n=p & (1 << 63), z=(p & (2 ** 64 - 1)) == 0, v=0, c=0)
        else:
            self.d[dl] = p & M32
            if signed:
                ov = p != sx(p, 32)
            else:
                ov = p > M32
            self.setf(n=p & 0x80000000, z=(p & M32) == 0, v=ov, c=0)

    def divl(self, mode, reg):
        self.check_ea(mode, reg, DATA)
        ext = self.fetch16()
        dq, dr = (ext >> 12) & 7, ext & 7
        signed, quad = ext & 0x800, ext & 0x400
        src = self.rd(self.ea(mode, reg, 2), 2)
        if quad:
            if dq == dr:
                self.notes.append("DIVL 64-bit with Dr = Dq: undefined")
            dividend = (self.d[dr] << 32) | self.d[dq]
            bits = 64
        else:
            dividend = self.d[dq]
            bits = 32
        if src == 0:
            if not self.q("div-zero-keeps-c"):
                self.setf(c=0)
            self.undef |= 0x0E
            raise Trap(5, 2, True)
        if signed:
            a, b = sx(dividend, bits), sx(src, 32)
            q = abs(a) // abs(b)
            if (a < 0) != (b < 0):
                q = -q
            r = a - q * b
            ov = not -0x80000000 <= q <= 0x7FFFFFFF
            if ov and not quad and dividend == 0x80000000 and src == M32 \
                    and self.q("divs-min-by-minus-one"):
                self.setf(n=1, z=0, v=0, c=0)
                self.d[dr] = 0
                self.d[dq] = 0x80000000
                return
        else:
            q, r = divmod(dividend, src)
            ov = q > M32
        if ov:
            self.setf(v=1, c=None if self.q('div-overflow-keeps-c') else 0)
            self.undef |= 0x0C
            return
        self.setf(n=q & 0x80000000, z=(q & M32) == 0, v=0, c=0)
        self.d[dr] = r & M32
        self.d[dq] = q & M32

    def divw(self, op, signed):
        mode, reg = (op >> 3) & 7, op & 7
        self.check_ea(mode, reg, DATA)
        dn = (op >> 9) & 7
        src = self.rd(self.ea(mode, reg, 1), 1)
        dividend = self.d[dn]
        if src == 0:
            if not self.q("div-zero-keeps-c"):
                self.setf(c=0)
            self.undef |= 0x0E
            raise Trap(5, 2, True)
        if signed:
            a, b = sx(dividend, 32), sx(src, 16)
            q = abs(a) // abs(b)
            if (a < 0) != (b < 0):
                q = -q
            r = a - q * b
            ov = not -0x8000 <= q <= 0x7FFF
            if ov and dividend == 0x80000000 and src == 0xFFFF \
                    and self.q("divs-min-by-minus-one"):
                self.setf(n=0, z=1, v=0, c=0)
                self.d[dn] = 0
                return
        else:
            q, r = divmod(dividend, src)
            ov = q > 0xFFFF
        if ov:
            self.setf(v=1, c=None if self.q('div-overflow-keeps-c') else 0)
            self.undef |= 0x0C
            return
        self.setf(n=q & 0x8000, z=(q & 0xFFFF) == 0, v=0, c=0)
        self.d[dn] = ((r & 0xFFFF) << 16) | (q & 0xFFFF)

    def mulw(self, op, signed):
        mode, reg = (op >> 3) & 7, op & 7
        self.check_ea(mode, reg, DATA)
        dn = (op >> 9) & 7
        src = self.rd(self.ea(mode, reg, 1), 1)
        dst = self.d[dn] & 0xFFFF
        p = sx(src, 16) * sx(dst, 16) if signed else src * dst
        p &= M32
        self.d[dn] = p
        self.logic_flags(p, 2)

    # ................................................................ BCD
    def bcd_add(self, dst, src):
        lo = (dst & 15) + (src & 15) + self.X
        carry_lo = lo > 9
        if carry_lo:
            lo -= 10
        hi = (dst >> 4) + (src >> 4) + carry_lo
        c = hi > 9
        if c:
            hi -= 10
        r = ((hi << 4) | (lo & 15)) & 0xFF
        self.setf(x=c, c=c)
        if r:
            self.setf(z=0)
        self.undef |= 0x0A
        return r

    def bcd_sub(self, dst, src):
        lo = (dst & 15) - (src & 15) - self.X
        borrow_lo = lo < 0
        if borrow_lo:
            lo += 10
        hi = (dst >> 4) - (src >> 4) - borrow_lo
        c = hi < 0
        if c:
            hi += 10
        r = ((hi << 4) | (lo & 15)) & 0xFF
        self.setf(x=c, c=c)
        if r:
            self.setf(z=0)
        self.undef |= 0x0A
        return r

    def bcd_pair(self, op, fn):
        rx, ry = (op >> 9) & 7, op & 7
        if op & 8:
            s = self.ea(4, ry, 0)
            d = self.ea(4, rx, 0)
        else:
            s, d = ('d', ry), ('d', rx)
        self.wr(d, 0, fn(self.rd(d, 0), self.rd(s, 0)))

    # ..................................................................
    def line5(self, op):
        mode, reg = (op >> 3) & 7, op & 7
        sz = (op >> 6) & 3
        cc = (op >> 8) & 15
        if sz == 3:
            if mode == 1:                               # DBcc
                base = self.pc
                disp = sx(self.fetch16(), 16)
                if not self.cond(cc):
                    v = (self.d[reg] - 1) & 0xFFFF
                    self.set_d(reg, 1, v)
                    if v != 0xFFFF:
                        self.pc = (base + disp) & M32
                        self.flow = True
                return
            if mode == 7 and reg in (2, 3, 4):          # TRAPcc
                if reg == 2:
                    self.fetch16()
                elif reg == 3:
                    self.fetch32()
                if self.cond(cc):
                    raise Trap(7, 2, True)
                return
            self.check_ea(mode, reg, DALT)              # Scc
            o = self.ea(mode, reg, 0)
            self.wr(o, 0, 0xFF if self.cond(cc) else 0)
            return
        self.check_ea(mode, reg, ALT)
        if mode == 1 and sz == 0:
            raise illegal()
        q = (op >> 9) & 7 or 8
        if mode == 1:
            v = self.get_a(reg)
            self.set_a(reg, v - q if op & 0x100 else v + q)
            return
        o = self.ea(mode, reg, sz)
        v = self.rd(o, sz)
        self.wr(o, sz, self.sub(v, q, sz) if op & 0x100 else self.add(v, q, sz))

    def line6(self, op):
        cc = (op >> 8) & 15
        base = self.pc
        disp = sx(op, 8)
        if disp == 0:
            disp = sx(self.fetch16(), 16)
        elif disp == -1:
            disp = sx(self.fetch32(), 32)
        if cc == 1:
            self.push(2, self.pc)
            self.pc = (base + disp) & M32
            self.flow = True
        elif self.cond(cc):
            self.pc = (base + disp) & M32
            self.flow = True

    def line7(self, op):
        if op & 0x100:
            raise illegal()
        v = sx(op, 8) & M32
        self.d[(op >> 9) & 7] = v
        self.logic_flags(v, 2)

    # ..................................................................
    def logic_line(self, op, fn):
        """OR / AND, both directions."""
        mode, reg = (op >> 3) & 7, op & 7
        sz = (op >> 6) & 3
        dn = (op >> 9) & 7
        if op & 0x100:
            self.check_ea(mode, reg, MALT)
            o = self.ea(mode, reg, sz)
            r = fn(self.rd(o, sz), self.d[dn]) & MASK[sz]
            self.wr(o, sz, r)
        else:
            self.check_ea(mode, reg, DATA)
            r = fn(self.rd(self.ea(mode, reg, sz), sz), self.d[dn]) & MASK[sz]
            self.set_d(dn, sz, r)
        self.logic_flags(r, sz)

    def line8(self, op):
        sz = (op >> 6) & 3
        if sz == 3:
            return self.divw(op, op & 0x100)
        if op & 0x100 and not op & 0x30:
            if sz == 0:
                return self.bcd_pair(op, self.bcd_sub)
            return self.pack(op, sz == 1)
        self.logic_line(op, lambda a, b: a | b)

    def predec1(self, reg):
        # the unpacked side's two bytes move the register by one each, A7 too
        # (WinUAE's cputest; the manual does not say).  Musashi moves A7 by two.
        if reg == 7 and self.q("pack-unpk-a7-steps-two"):
            return self.ea(4, reg, 0)
        a = (self.get_a(reg) - 1) & M32
        self.set_a(reg, a)
        return ('m', a)

    def pack(self, op, is_pack):
        rx, ry = (op >> 9) & 7, op & 7
        adj = self.fetch16()
        if is_pack:
            if op & 8:
                lo = self.rd(self.predec1(ry), 0)
                hi = self.rd(self.predec1(ry), 0)
                if self.q("pack-unpk-byte-order"):
                    lo, hi = hi, lo
                v = (hi << 8) | lo
            else:
                v = self.d[ry] & 0xFFFF
            v = (v + adj) & 0xFFFF
            r = ((v >> 4) & 0xF0) | (v & 0x0F)
            if op & 8:
                self.wr(self.ea(4, rx, 0), 0, r)
            else:
                self.set_d(rx, 0, r)
        else:
            if op & 8:
                v = self.rd(self.ea(4, ry, 0), 0)
            else:
                v = self.d[ry] & 0xFF
            r = ((((v << 4) & 0x0F00) | (v & 0x0F)) + adj) & 0xFFFF
            if op & 8:
                if self.q("pack-unpk-byte-order"):
                    r = ((r << 8) | (r >> 8)) & 0xFFFF
                self.wr(self.predec1(rx), 0, r & 0xFF)
                self.wr(self.predec1(rx), 0, r >> 8)
            else:
                self.set_d(rx, 1, r)

    def addsub_line(self, op, is_add):
        mode, reg = (op >> 3) & 7, op & 7
        sz = (op >> 6) & 3
        dn = (op >> 9) & 7
        fn = self.add if is_add else self.sub
        if sz == 3:                                     # ADDA / SUBA
            size = 2 if op & 0x100 else 1
            self.check_ea(mode, reg, ALL)
            v = sx(self.rd(self.ea(mode, reg, size), size), BITS[size])
            a = self.get_a(dn)
            self.set_a(dn, a + v if is_add else a - v)
            return
        if op & 0x100:
            if mode in (0, 1):                          # ADDX / SUBX
                if mode:
                    s = self.ea(4, reg, sz)
                    d = self.ea(4, dn, sz)
                else:
                    s, d = ('d', reg), ('d', dn)
                self.wr(d, sz, fn(self.rd(d, sz), self.rd(s, sz), sz,
                                  xin=self.X, zsticky=True))
                return
            self.check_ea(mode, reg, MALT)
            o = self.ea(mode, reg, sz)
            self.wr(o, sz, fn(self.rd(o, sz), self.d[dn], sz))
            return
        self.check_ea(mode, reg, ALL)
        if sz == 0 and mode == 1:
            raise illegal()
        v = self.rd(self.ea(mode, reg, sz), sz)
        self.set_d(dn, sz, fn(self.d[dn], v, sz))

    def line9(self, op):
        self.addsub_line(op, False)

    def lineD(self, op):
        self.addsub_line(op, True)

    def lineB(self, op):
        mode, reg = (op >> 3) & 7, op & 7
        sz = (op >> 6) & 3
        dn = (op >> 9) & 7
        if sz == 3:                                     # CMPA
            size = 2 if op & 0x100 else 1
            self.check_ea(mode, reg, ALL)
            v = sx(self.rd(self.ea(mode, reg, size), size), BITS[size])
            self.sub(self.get_a(dn), v, 2, setx=False)
            return
        if op & 0x100:
            if mode == 1:                               # CMPM
                s = self.rd(self.ea(3, reg, sz), sz)
                d = self.rd(self.ea(3, dn, sz), sz)
                self.sub(d, s, sz, setx=False)
                return
            self.check_ea(mode, reg, DALT)              # EOR
            o = self.ea(mode, reg, sz)
            r = self.rd(o, sz) ^ (self.d[dn] & MASK[sz])
            self.wr(o, sz, r)
            self.logic_flags(r, sz)
            return
        self.check_ea(mode, reg, ALL)                   # CMP
        if sz == 0 and mode == 1:
            raise illegal()
        v = self.rd(self.ea(mode, reg, sz), sz)
        self.sub(self.d[dn], v, sz, setx=False)

    def lineC(self, op):
        sz = (op >> 6) & 3
        if sz == 3:
            return self.mulw(op, op & 0x100)
        if op & 0x100 and not op & 0x30:
            rx, ry = (op >> 9) & 7, op & 7
            if sz == 0:
                return self.bcd_pair(op, self.bcd_add)
            sel = (op >> 3) & 0x1F
            if sel == 0x08:                             # EXG Dx,Dy
                self.d[rx], self.d[ry] = self.d[ry], self.d[rx]
            elif sel == 0x09:                           # EXG Ax,Ay
                x, y = self.get_a(rx), self.get_a(ry)
                self.set_a(rx, y)
                self.set_a(ry, x)
            elif sel == 0x11:                           # EXG Dx,Ay
                x, y = self.d[rx], self.get_a(ry)
                self.d[rx] = y
                self.set_a(ry, x)
            else:
                raise illegal()
            return
        self.logic_line(op, lambda a, b: a & b)

    # ............................................................. shifts
    def shift(self, kind, left, size, v, count):
        bits = BITS[size]
        m = MASK[size]
        v &= m
        x = self.X
        c = 0
        vflag = 0
        if kind == 2:
            c = x                     # ROXd with count 0: C = X
        for _ in range(count):
            if kind == 0:                               # arithmetic
                if left:
                    c = (v >> (bits - 1)) & 1
                    nv = (v << 1) & m
                    if (nv ^ v) & MSB[size]:
                        vflag = 1
                    v = nv
                else:
                    c = v & 1
                    v = (v >> 1) | (v & MSB[size])
                x = c
            elif kind == 1:                             # logical
                if left:
                    c = (v >> (bits - 1)) & 1
                    v = (v << 1) & m
                else:
                    c = v & 1
                    v >>= 1
                x = c
            elif kind == 2:                             # rotate through X
                if left:
                    c = (v >> (bits - 1)) & 1
                    v = ((v << 1) | x) & m
                else:
                    c = v & 1
                    v = (v >> 1) | (x << (bits - 1))
                x = c
            else:                                       # rotate
                if left:
                    c = (v >> (bits - 1)) & 1
                    v = ((v << 1) | c) & m
                else:
                    c = v & 1
                    v = (v >> 1) | (c << (bits - 1))
        self.setf(n=v & MSB[size], z=v == 0, v=vflag, c=c)
        if kind != 3:
            self.setf(x=x)
        return v

    def lineE(self, op):
        sz = (op >> 6) & 3
        mode, reg = (op >> 3) & 7, op & 7
        left = op & 0x100
        if sz == 3:
            if op & 0x800:
                return self.bitfield(op, mode, reg)
            self.check_ea(mode, reg, MALT)
            o = self.ea(mode, reg, 1)
            self.wr(o, 1, self.shift((op >> 9) & 3, left, 1, self.rd(o, 1), 1))
            return
        kind = (op >> 3) & 3
        if op & 0x20:
            count = self.d[(op >> 9) & 7] & 63
        else:
            count = (op >> 9) & 7 or 8
        self.set_d(reg, sz, self.shift(kind, left, sz, self.d[reg], count))

    def bitfield(self, op, mode, reg):
        kind = (op >> 8) & 7
        # BFTST BFEXTU BFCHG BFEXTS BFCLR BFFFO BFSET BFINS
        readonly = kind in (0, 1, 3, 5)
        self.check_ea(mode, reg, (CTRL if readonly else CALT) | {M_DN})
        ext = self.fetch16()
        dn = (ext >> 12) & 7
        if ext & 0x800:
            offset = sx(self.d[(ext >> 6) & 7], 32)
        else:
            offset = (ext >> 6) & 31
        if ext & 0x20:
            width = self.d[ext & 7] & 31
        else:
            width = ext & 31
        width = width or 32
        ffo_base = offset       # BFFFO adds the whole offset, for a data register too (WinUAE's cputest)
        if mode == 0:
            offset &= 31
            if self.q("bfffo-register-offset-mod-32"):
                ffo_base = offset
            v = self.d[reg]
            # the field wraps around inside the register
            rot = ((v << offset) | (v >> (32 - offset))) & M32 if offset else v
            field = rot >> (32 - width)
            nbytes = 0
        else:
            base = self.ea(mode, reg, 0)[1]
            addr = (base + (offset >> 3)) & M32
            bo = offset & 7
            nbytes = (bo + width + 7) >> 3
            raw = 0
            for i in range(nbytes):
                raw = (raw << 8) | self.mem.r8(addr + i)
            field = (raw >> (nbytes * 8 - bo - width)) & ((1 << width) - 1)
        fmask = (1 << width) - 1
        self.setf(n=field >> (width - 1), z=field == 0, v=0, c=0)
        new = None
        if kind == 1:
            self.d[dn] = field
        elif kind == 3:
            self.d[dn] = sx(field, width) & M32
        elif kind == 5:
            n = 0
            while n < width and not (field >> (width - 1 - n)) & 1:
                n += 1
            self.d[dn] = (ffo_base + n) & M32
        elif kind == 2:
            new = field ^ fmask
        elif kind == 4:
            new = 0
        elif kind == 6:
            new = fmask
        elif kind == 7:
            new = self.d[dn] & fmask
            self.setf(n=new >> (width - 1), z=new == 0)
        if new is None:
            return
        if mode == 0:
            rot = (rot & ~(fmask << (32 - width)) & M32) | (new << (32 - width))
            v = ((rot >> offset) | (rot << (32 - offset))) & M32 if offset else rot
            self.d[reg] = v
        else:
            sh = nbytes * 8 - bo - width
            raw = (raw & ~(fmask << sh)) | (new << sh)
            for i in range(nbytes):
                self.mem.w8(addr + i, raw >> (8 * (nbytes - 1 - i)))
