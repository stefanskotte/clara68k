#!/usr/bin/env python3
"""Runs the probe on a pretend Amiga whose 68882 is our own model (tools/fpu/fpu_model.py).  Session A10, part 2.

usage: sim.py program libsimcpu.dylib outfile [--break NAME]

It loads the AmigaOS load file itself, supplies the few exec and dos calls the program makes, and carries out
every coprocessor 1 instruction in Python.  With an unbroken model the program has to report no difference at
all; with --break it has to report some.  Two of the broken ones test that nothing can end the program: `trap`
answers 64 of the cases in user state with each vector of TRAPS in turn, `nofpu` every FPU instruction with line F.
In every run the program must reach END with all cases in the file, and leave the vectors, the VBR, the status
register, the stack and the registers as they were.  This tests the program, not the real chip.
"""
import ctypes, functools, os, struct, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import fpu_model as M

REG = dict(PC=16, SR=17, SP=18, USP=19, ISP=20, VBR=24)
LIBE, LIBD, LIBT, TASK, TRAP, BASE, TOP, HANDLER = 0x3000, 0x5000, 0x5800, 0x6000, 0x7000, 0x10000, 0x3f0000, 0x6800
transc, store = functools.lru_cache(None)(M.transc), functools.lru_cache(None)(M.store)   # the timing loops repeat themselves
NANREG = 0x7fff << 64 | (1 << 64) - 1
ALIAS = {5: 4, 7: 6, 0xb: 0xa, 0x13: 0x12, 0x17: 0x16, 0x1b: 0x1a, **{c: 0x28 for c in range(0x29, 0x30)},
         0x39: 0x38, 0x3b: 0x3a, 0x3c: 0x38, 0x3d: 0x38, 0x3e: 0x3a, 0x3f: 0x3a}
TRANSC = {2, 6, 8, 9, 0xa, 0xc, 0xd, 0xe, 0xf, 0x10, 0x11, 0x12, 0x14, 0x15, 0x16, 0x19, 0x1c, 0x1d} | set(range(0x30, 0x38))
SIZE = {0: 4, 1: 4, 2: 12, 3: 12, 4: 2, 5: 8, 6: 1}
FMT = 'LSXPWDB'
TRAPS = [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 14, *range(48, 55)]
KEPT = [*range(2, 8), *range(10, 15)]                                # D2-D7, A2-A6: a program gives them back
OFFS = (30, 36, 48, 60, 198, 240, 294, 372, 378, 384, 414, 552, 444, 450)

class Sim:
    def __init__(s, prog, lib, broken=None):
        s.broken, s.files, s.out, s.screen = broken, {}, b'', b''
        s.traps = s.writes = s.syncs = 0; s.biggest = 0; s.eclock = 1000; s.nfp = 0; s.took = s.mid = False
        s.L = ctypes.CDLL(lib)
        s.L.sim_init.restype = ctypes.POINTER(ctypes.c_ubyte); s.L.get.restype = ctypes.c_uint; s.L.settrace.argtypes = [ctypes.c_uint]
        s.cb = ctypes.CFUNCTYPE(None, ctypes.c_uint)(s.safe)
        s.err = None
        p = s.L.sim_init(s.cb, TRAP, TRAP + 0x800)
        s.m = (ctypes.c_ubyte * (4 << 20)).from_address(ctypes.addressof(p.contents))
        s.reset_fpu()
        s.load(prog)

    # memory and registers
    def rd(s, a, n): return int.from_bytes(bytes(s.m[a:a + n]), 'big')
    def wr(s, a, v, n): s.m[a:a + n] = list((v & (1 << 8 * n) - 1).to_bytes(n, 'big'))
    def r(s, n): return s.L.get(REG[n] if isinstance(n, str) else n)
    def w(s, n, v): s.L.set(REG[n] if isinstance(n, str) else n, v & 0xffffffff)

    def super(s):
        """Into supervisor state (Musashi leaves the stack pointers alone when SR is set from outside)."""
        sr = s.r('SR')
        if not sr & 0x2000:
            usp, isp = s.r('SP'), s.r('ISP'); s.w('SR', sr | 0x2000); s.w('USP', usp); s.w('SP', isp)
        return sr

    def load(s, prog):
        d = open(prog, 'rb').read(); w = lambda o: struct.unpack('>I', d[o:o + 4])[0]
        assert [w(4 * i) for i in (0, 1, 2, 3, 4)] == [0x3f3, 0, 1, 0, 0] and w(24) == 0x3e9, 'load file header'
        n = w(28); assert n == w(20)
        code = bytearray(d[32:32 + 4 * n]); o = 32 + 4 * n
        if w(o) == 0x3ec:
            k = w(o + 4); assert w(o + 8) == 0; o += 12
            for i in range(k):
                a = w(o + 4 * i); code[a:a + 4] = (struct.unpack('>I', code[a:a + 4])[0] + BASE & 0xffffffff).to_bytes(4, 'big')
            o += 4 * k; assert w(o) == 0; o += 4
        assert w(o) == 0x3f2 and o + 4 == len(d), 'end of the load file'
        s.m[BASE:BASE + len(code)] = list(code)
        for a in range(0, 0x400, 4): s.wr(a, TRAP + 0x400 + a // 2, 4)   # the system's vectors: to the task's tc_TrapCode, or the run stops
        s.wr(4, LIBE, 4)
        s.wr(LIBE + 296, 0x0033, 2); s.wr(LIBE + 20, 40, 2)         # 68010, 68020, 68881, 68882
        s.wr(TASK + 172, 1, 4)                                       # from a CLI
        # every library vector jumps to a trap address that only Python serves: $7000 + 2 * n for exec, $7200 for dos
        for base, t in ((LIBE, TRAP), (LIBD, TRAP + 0x200)):
            for off in OFFS:
                if base == LIBD and off > 240: continue
                s.wr(base - off, 0x4ef9, 2)
                s.wr(base - off + 2, t + OFFS.index(off) * 2, 4)
        s.wr(LIBT - 60, 0x4ef9, 2); s.wr(LIBT - 58, TRAP + 0x300, 4)   # timer.device: ReadEClock()
        s.w('VBR', 0); s.w('SR', 0); s.w('ISP', TOP)
        s.w('SP', TOP - 0x10000); s.wr(TOP - 0x10000, TRAP + 0x3f2, 4); s.w('PC', BASE)
        for i in KEPT: s.w(i, 0x5a000000 + i)

    def safe(s, pc):
        s.trail = getattr(s, 'trail', [])[-30:] + [(hex(pc - BASE), hex(s.r('SR')), hex(s.r('SP')), '%04X' % s.rd(pc, 2))]
        try:
            if TRAP <= pc < TRAP + 0x800: s.lib(pc)
            else: s.fpt(pc)
        except BaseException as e:
            s.err = e; ctypes.c_int.in_dll(s.L, 'stop_now').value = 1

    def lib(s, pc):
        if pc == TRAP + 0x3f0: raise Exception('an exception nobody took, frame ' + '%020X' % s.rd(s.r('SP'), 10))
        if pc == TRAP + 0x3f2: ctypes.c_int.in_dll(s.L, 'stop_now').value = 1; return
        if pc >= TRAP + 0x400:                                       # an exception with the system's vectors: exec gives it to the task
            n = (pc - TRAP - 0x400) // 2; tc = s.rd(TASK + 50, 4)
            if not tc: raise Exception('vector %d, and nobody took it, frame %020X' % (n, s.rd(s.r('SP'), 10)))
            a = s.r('SP') - 4; s.w('SP', a); s.wr(a, n, 4); s.w('PC', tc); return
        sp = s.r('SP'); ret = s.rd(sp, 4); i = (pc & 0x1ff) // 2
        if pc == TRAP + 0x300:                                       # ReadEClock(a0): a clock that counts FPU instructions
            s.eclock += 50 + 3 * s.nfp; s.nfp = 0
            s.wr(s.r(8), s.eclock, 8); s.w(0, 709379); s.w('SP', sp + 4); s.w('PC', ret); return
        off = OFFS[i]
        if pc < TRAP + 0x200:
            if off == 30:                                            # Supervisor(): a5 is run as an exception handler
                s.w('SP', sp + 4); sr = s.super()
                a = s.r('SP') - 8; s.w('SP', a)
                s.wr(a, sr, 2); s.wr(a + 2, ret, 4); s.wr(a + 6, 0, 2); s.w('PC', s.r(8 + 5)); return
            if off == 444: s.wr(s.r(9) + 20, LIBT, 4)                # OpenDevice(): io_Device
            d0 = {294: TASK, 552: LIBD, 414: 0, 444: 0, 450: 0}[off]
        else:
            d1, d2, d3 = s.r(1), s.r(2), s.r(3)
            if off == 30:
                a = bytes(s.m[d1:d1 + 80]); name = a[:a.index(0)].decode(); d0 = 0x900 + len(s.files); s.files[d0] = [name, b'']; s.wr(4 * d0 + 8, HANDLER, 4)
            elif off == 48: 
                t = bytes(s.m[d2:d2 + d3]); d0 = d3
                if d1 == 1: s.screen += t
                else: s.files[d1][1] += t; s.writes += 1; s.biggest = max(s.biggest, d3)
            elif off == 240:                                         # DoPkt(): only ACTION_FLUSH, to the file's handler
                assert (d1, d2) == (HANDLER, 27), 'DoPkt(%X, %d)' % (d1, d2); s.syncs += 1; d0 = 0xffffffff
            else: d0 = {36: 1, 60: 1, 198: 0}[off]
        s.w(0, d0); s.w('SP', sp + 4); s.w('PC', ret)

    # the 68882
    def reset_fpu(s):
        s.f = [NANREG] * 8; s.cr = s.sr = s.iar = 0; s.null = True; s.pend = False; s.cmd = 0; s.exop = 0
    def exception(s, pc, ret, vec, addr=None):
        """vec = vector offset; frame $0, or frame $9 with the instruction's address."""
        if s.broken == 'clear': s.pend = False                       # as a 68881: taking it clears it
        if s.broken == 'frame0': addr = None                         # a store's own exception with the short frame
        sr = s.super(); n = 8 if addr is None else 20
        s.w('SR', s.r('SR') & 0x3fff); s.took = True                # no trace inside the handler
        a = s.r('SP') - n; s.w('SP', a)
        s.wr(a, sr, 2); s.wr(a + 2, ret, 4); s.wr(a + 6, vec | (0 if addr is None else 0x9000), 2)
        if addr is not None: s.wr(a + 8, addr, 4); s.wr(a + 12, 0, 8)
        s.w('PC', s.rd(s.r('VBR') + vec, 4))
    def vector(s):
        on = s.sr >> 8 & s.cr >> 8 & 255
        for b, v in ((0x80, 0xc0), (0x40, 0xd8), (0x20, 0xd0), (0x10, 0xd4), (8, 0xcc), (4, 0xc8), (3, 0xc4)):
            if on & b: return v
        return 0
    def ea(s, op, pc, n):
        """address (or None and a register number) and the address after the extension words"""
        m, r = op >> 3 & 7, op & 7
        if m == 0: return None, pc
        a = s.r(8 + r)
        if m == 2: return a, pc
        if m == 3: s.post = (r, a + n); return a, pc
        if m == 4: s.post = (r, a - n); return a - n, pc
        if m == 5: return a + struct.unpack('>h', bytes(s.m[pc:pc + 2]))[0], pc + 2
        if m == 7 and r == 1: return s.rd(pc, 4), pc + 4
        if m == 7 and r == 4: return pc, pc + n
        raise Exception('addressing mode %d,%d at $%X' % (m, r, pc))

    def fpt(s, pc):
        """One FPU instruction, and the trace exception behind it if T1 was set (Musashi only traces what it runs itself)."""
        sr0 = s.r('SR'); op = s.rd(pc, 2); s.took = s.mid = False; s.nfp += 1
        s.fp(pc)
        # F-34: an instruction that took its own exception is traced at once, with the handler's address as the PC.
        # One that only reported an older exception has not run: no trace.
        if sr0 & 0x8000 and op != 0x4e73 and (s.mid or not s.took):
            old = s.super(); a = s.r('SP') - 12; s.w('SP', a)
            s.wr(a, old, 2); s.wr(a + 2, s.r('PC'), 4); s.wr(a + 6, 0x2024, 2); s.wr(a + 8, pc, 4)
            s.w('SR', s.r('SR') & 0x3fff); s.w('PC', s.rd(s.r('VBR') + 0x24, 4))
        s.L.settrace(s.r('SR') & 0x8000)

    def fp(s, pc):
        op = s.rd(pc, 2); s.post = None
        if op == 0x4e73:                                             # RTE of frame $9
            a = s.r('SP'); sr = s.rd(a, 2); assert sr & 0x2000
            s.w('SP', a + 20); s.w('SR', sr); s.w('PC', s.rd(a + 2, 4)); return
        if s.broken == 'nofpu': s.traps += 1; return s.exception(pc, pc, 0x2c)
        if s.broken == 'trap' and op == 0xf200 and s.rd(pc + 2, 2) >> 6 == 0x5c40 >> 6 and not s.r('SR') & 0x2000:
            v = TRAPS[s.traps % len(TRAPS)]; s.traps += 1
            return s.exception(pc, pc, 4 * v, pc if v == 13 else None)
        typ = op >> 6 & 7
        if typ == 4: a, nx = s.ea(op, pc + 2, 0); return s.fsave(op, pc)
        if typ == 5: return s.frestore(op, pc)
        cw = s.rd(pc + 2, 2); nx = pc + 4; cls = cw >> 13
        if typ in (1, 2):                                            # FScc Dn; FBcc: only FNOP is used
            if s.pend and s.vector(): return s.exception(pc, pc, s.vector())
            s.pend = False; s.null = False
            if typ == 2: assert op == 0xf280 and cw == 0; s.w('PC', nx); return
            t, bs = M.predicate(cw & 63, s.sr >> 24 & 15)
            if s.broken == 'pred' and s.sr >> 24 & 5 == 5 and cw & 15 in (7, 14): t = True      # OR and NE with Z and NAN
            if bs:
                s.sr |= 0x8080
                if s.cr & 0x8000: s.iar = pc; s.pend = True; return s.exception(pc, pc, 0xc0)   # the conditional itself is stacked
            s.w(op & 7, s.r(op & 7) & 0xffffff00 | (255 if t else 0)); s.w('PC', nx); return
        assert typ == 0
        if cls < 4 and s.pend and s.vector(): return s.exception(pc, pc, s.vector())   # also before its own line-F trap
        if cls == 1 or (cls in (0, 2) and cw & 0x40 and cw >> 10 != 0x17): return s.exception(pc, pc, 0x2c)
        if cls == 2 and op >> 3 & 7 == 1: return s.exception(pc, pc, 0x2c)             # An is no operand
        if cls >= 4:                                                  # moves that report nothing
            s.null = False
            return s.control(op, cw, nx, cls) if cls < 6 else s.movem(op, cw, nx, cls)
        s.pend = s.null = False
        if s.cr & 0x7f00: s.iar = pc
        s.cmd = cw
        if cls == 3: return s.fmove_out(op, cw, nx, pc)
        d = cw >> 7 & 7; code = cw & 127; fmt = 'X'
        if cw >> 10 == 0x17:
            res = [M.movecr(code, s.cr)]; src = 0; code = 0
            if s.broken == 'constant' and cw & 127 == 0x33: res[0] = res[0]._replace(val=res[0].val + 1)
            exop = M.movecr_exceptional_operand(cw & 127, s.cr)
        else:
            if cls == 2:
                fmt = FMT[cw >> 10 & 7]; n = SIZE[cw >> 10 & 7]
                a, nx = s.ea(op, nx, n)
                src = s.r(op & 7).to_bytes(4, 'big')[4 - n:] if a is None else bytes(s.m[a:a + n])
            else: src = s.f[cw >> 10 & 7]
            code = ALIAS.get(code, code)
            if code in TRANSC: res = transc(code, src if isinstance(src, int) else M.op(0, 0, src, 0, fmt).val, s.cr); exop = s.exop
            else: res = [M.op(code, s.f[d], src, s.cr, fmt)]; exop = M.exceptional_operand(code, s.f[d], src, s.cr, fmt)
        if s.broken == 'sign' and code == 0xd and isinstance(src, int) and src & (1 << 79) - 1 == 0x3fff << 64 | 1 << 63 and res[0].val: res[0] = res[0]._replace(val=res[0].val ^ 1 << 79)
        if s.broken == 'near' and code == 0xe and res[0].val: res[0] = res[0]._replace(val=res[0].val + 7)
        if s.broken == 'cc' and res[0].cc is None: res[0] = res[0]._replace(cc=1)
        s.sr = M.fpsr_after(s.sr, res[0])
        if len(res) == 2 and res[1].val is not None: s.f[code & 7] = res[1].val
        if res[0].val is not None: s.f[d] = res[0].val
        if exop is not None: s.exop = exop
        s.pend = bool(s.vector())
        if s.post: s.w(8 + s.post[0], s.post[1])
        s.w('PC', nx)

    def fmove_out(s, op, cw, nx, pc):
        f = cw >> 10 & 7; k = None
        if f in (3, 7):
            k = cw & 127 if f == 3 else s.r(cw >> 4 & 7) & 127
            k -= 128 if k > 63 else 0; f = 3
        b, exc = store(FMT[f], s.f[cw >> 7 & 7], s.cr, k); n = len(b)
        a, nx = s.ea(op, nx, n)
        if a is None: s.w(op & 7, s.r(op & 7) & (0xffffffff << 8 * n) | int.from_bytes(b, 'big'))
        else: s.m[a:a + n] = list(b)
        s.sr = M.fpsr_after(s.sr, M.R(None, None, exc, None))
        if s.post: s.w(8 + s.post[0], s.post[1])
        s.pend = bool(s.vector())
        if s.pend: s.exception(pc, nx, s.vector(), pc); s.mid = True
        else: s.w('PC', nx)

    def control(s, op, cw, nx, cls):
        l = cw >> 10 & 7 or 1; names = [n for b, n in ((4, 'cr'), (2, 'sr'), (1, 'iar')) if l & b]
        a, nx = s.ea(op, nx, 4 * len(names))
        for i, n in enumerate(names):
            if cls == 4:
                v = s.r(op & 15) if a is None else s.rd(a + 4 * i, 4)
                setattr(s, n, v & {'cr': 0xfff0, 'sr': 0x0ffffff8, 'iar': 0xffffffff}[n])
            elif a is None: s.w(op & 15, getattr(s, n))
            else: s.wr(a + 4 * i, getattr(s, n), 4)
        if s.post: s.w(8 + s.post[0], s.post[1])
        s.w('PC', nx)

    def movem(s, op, cw, nx, cls):
        mode = cw >> 11 & 3; l = s.r(cw >> 4 & 7) & 255 if mode & 1 else cw & 255    # (F-5: spare bits are ignored)
        regs = [i for i in range(8) if l & (0x80 >> i if mode & 2 else 1 << i)]
        a, nx = s.ea(op, nx, 12 * len(regs))
        for i, r in enumerate(regs):
            if cls == 7:
                v = s.f[r]; s.wr(a + 12 * i, (v >> 64) << 80 | v & (1 << 64) - 1, 12)
            else:
                v = s.rd(a + 12 * i, 12); s.f[r] = v >> 80 << 64 | v & (1 << 64) - 1
        if s.post: s.w(8 + s.post[0], s.post[1])
        s.w('PC', nx)

    def fsave(s, op, pc):
        n = 4 if s.null else 60
        a, nx = s.ea(op, pc + 2, n)
        if s.null: s.wr(a, 0x00380000, 4)
        else:
            s.wr(a, 0x1f380000 | 0, 4); s.wr(a + 4, s.cmd, 4); s.m[a + 8:a + 60] = [0] * 52
            s.wr(a + 0x28, s.exop >> 64 << 80 | s.exop & (1 << 64) - 1, 12)
            s.wr(a + 0x38, 0x770fffff if s.pend else 0x7f0fffff, 4)
        s.pend = False; s.null = True
        if s.post: s.w(8 + s.post[0], s.post[1])
        s.w('PC', nx)

    def frestore(s, op, pc):
        a, nx = s.ea(op, pc + 2, 0)
        fw = s.rd(a, 2)
        if fw < 0x100: s.reset_fpu(); n = 4
        elif fw == 0x1f38:
            n = 60; s.cmd = s.rd(a + 4, 4) & 0xffff; v = s.rd(a + 0x28, 12); s.exop = v >> 80 << 64 | v & (1 << 64) - 1
            s.pend = not s.rd(a + 0x38, 1) & 8; s.null = False
        else:
            s.pend = False
            return s.exception(pc, pc, 0x38)
        if s.post: s.w(8 + s.post[0], a + n)
        s.w('PC', nx)

def main():
    broken = sys.argv[sys.argv.index('--break') + 1] if '--break' in sys.argv else None
    s = Sim(sys.argv[1], sys.argv[2], broken)
    vec0 = [s.rd(a, 4) for a in range(8, 0x400, 4)]
    s.L.sim_run(60000)
    if s.err: print(*s.trail, sep='\n', file=sys.stderr); raise s.err
    bad = ctypes.c_int.in_dll(s.L, 'badaddr').value
    pc = s.r('PC')
    assert not bad, 'address $%X used, PC $%X' % (bad, pc)
    assert [s.rd(a, 4) for a in range(8, 0x400, 4)] == vec0, 'vectors not restored'
    assert s.r('VBR') == 0 and not s.r('SR') & 0x2700, 'VBR or SR not restored'
    assert s.r('SP') == TOP - 0x10000 + 4 and s.r('ISP') == TOP, 'a stack pointer is not restored'
    assert all(s.r(i) == 0x5a000000 + i for i in KEPT), 'registers not restored'
    (name, text), = s.files.values()
    open(sys.argv[3], 'wb').write(text)
    print(s.screen.decode()); print(name, len(text), 'bytes, PC $%X' % pc)
    lines = text.decode().splitlines()
    assert lines and lines[-1] == 'END', 'the file does not end with END'
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'probes.s')) as f:
        want = [l.split('"')[1] for l in f if '.asciz' in l]
    got = {l.split(' |')[0] for l in lines}
    assert len(want) > 1300 and not [n for n in want if n not in got], 'a case is missing'
    for i in [*range(9), *range(10, 19), 20, *range(30, 38), *range(40, 45), *range(50, 54), 60]:        # (21-23, 45, 46, 61 fall away with the case before)
        assert any(l.startswith('A%02d ' % i) for l in lines), 'A%02d is missing' % i
    for i in range(16): assert any(l.startswith('P%02d ' % i) for l in lines), 'P%02d is missing' % i
    for i in range(10): assert any(l.startswith('Z%02d ' % i) for l in lines), 'Z%02d is missing' % i
    assert lines.index([l for l in lines if l.startswith('SUMMARY')][0]) < lines.index([l for l in lines if l.startswith('Z00')][0]), 'the timing must come last'
    print(s.writes, 'writes, the largest', s.biggest, 'bytes,', s.syncs, 'times to the disk;', s.traps, 'traps')
    assert s.writes > 1300 and s.syncs > 80, 'results are held back'
    if broken == 'trap':
        seen = {int(l.split('TRAP vector ')[1].split(',')[0]) for l in lines if 'TRAP vector' in l}
        assert s.traps == 64 and seen == set(TRAPS), 'trapped %d, reported %s' % (s.traps, sorted(seen))
    sum_ = [l for l in text.decode().splitlines() if l.startswith('SUMMARY')]
    assert sum_, 'the program did not reach its end'
    f = sum_[0].split(); n = sum(int(f[f.index(k) + 1]) for k in ('diff', 'near', 'traps'))
    sys.exit(0 if (n == 0) == (broken is None) else 1)
main()
