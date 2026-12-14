#!/usr/bin/env python3
"""Clocks-per-instruction estimate for bench c on the cr68020 organisation.

Input: the instruction trace of the timed pass, written by musashi_bench
(one line per instruction: pc, length, the instruction words, and the data
reads and writes).  The trace only supplies the instruction mix, the
branches taken and the memory accesses; the clock costs below are this
core's own, from docs/ARCH.md, and were checked against the RTL in the
Verilator test bench for the instruction classes the skeleton implements.

Memory model: instruction fetches and data reads hit in 2 clocks.
"""
import sys
from collections import defaultdict

# ---- cost model (clocks), see docs/ARCH.md "Clock costs"
C = dict(
    reg=2,            # one micro-word: operand clock + ALU clock
    rd=6,             # operand read, simple mode: (An) (An)+ -(An) d16 abs d16(PC)
    rd_idx=8,         # operand read, brief indexed mode
    full=4,           # extra for a full-format extension word without memory indirection: measured (S4c),
                      # 12 clocks for the read against 8 (one flow word more, and its dispatch)
    flow=3,           # one further micro-word of a register-only flow (decode, operand, ALU)
    taken=7,          # taken branch, BSR, JSR, JMP (ALU clock, refill of the prefetch queue, early decode)
    rts=11,
    ext=1,            # a 2-clock instruction with extension words: the next opcode's early decode is not ready
    shift=7,
    mul64=17, mul32=14, div=50,       # not built yet: counted from the planned flows
    # MOVEM as built in S4a, measured in the test bench: 18 and 54 clocks for 2 and 11 registers to -(An),
    # 28 and 91 clocks from (An)+
    movem_wr_base=10, movem_wr_reg=4, movem_rd_base=14, movem_rd_reg=7,
    swap=10,          # measured (S4a)
    bus_tail=2,       # the data port is busy for 2 clocks after a write is started
)


def mclass(mode, reg):
    return mode if mode != 7 else (7 + reg if reg <= 4 else 12)


def ea_words(mc, size, words, at):
    """Number of extension words of an EA whose first extension word is words[at]."""
    if mc in (5, 7, 9):
        return 1
    if mc == 8:
        return 2
    if mc == 11:
        return 2 if size == 4 else 1
    if mc in (6, 10):
        ew = words[at]
        if not ew & 0x100:
            return 1
        n = 1
        n += {0: 0, 1: 0, 2: 1, 3: 2}[(ew >> 4) & 3]
        n += {0: 0, 1: 0, 2: 1, 3: 2}[ew & 3]
        return n
    return 0


def rd_cost(mc, words, at, o):
    """Clocks until the operand of a memory mode is in the core (the instruction's first part)."""
    if mc in (6, 10):
        if words[at] & 0x100:
            o['full'] = True
            return C['rd_idx'] + C['full']
        return C['rd_idx']
    return C['rd']


def cost(words, nxt_pc, pc, length, nread, nwrite):
    """Return (clocks, class name, ends_with_write, first bus use at clock n or None)."""
    op = words[0]
    line = op >> 12
    mode, reg = (op >> 3) & 7, op & 7
    mc = mclass(mode, reg)
    taken = nxt_pc is not None and nxt_pc != pc + length
    o = {}
    mem = 2 <= mc <= 10

    def r(name, clocks, wr=False, bus=None):
        return clocks, name, wr, bus

    if line in (1, 2, 3):                                   # MOVE, MOVEA
        dm = mclass((op >> 6) & 7, (op >> 9) & 7)
        if dm <= 1:
            return r('move <mem>,reg' if mem else 'move reg/imm,reg', rd_cost(mc, words, 1, o) if mem else C['reg'],
                     bus=0 if mem else None)
        dst_extra = C['flow'] if dm in (6, 10) else 0       # indexed destination: one more word
        if mem:
            return r('move <mem>,<mem>', rd_cost(mc, words, 1, o) + dst_extra, wr=True, bus=0)
        return r('move reg/imm,<mem>', C['reg'] + dst_extra, wr=True, bus=0)
    if line == 7:
        return r('moveq', C['reg'])
    if line == 6:
        if (op >> 8) & 15 == 1:
            return r('bsr', C['taken'], wr=True, bus=3)
        return r('bcc taken', C['taken']) if taken else r('bcc not taken', C['reg'])
    if line == 5:
        if (op >> 6) & 3 == 3:
            if mode == 1:                                   # DBcc
                return r('dbcc', C['taken'] + C['flow'] if taken else C['reg'] + C['flow'])
            return r('scc', C['reg'] if not mem else C['rd'], wr=mem, bus=0 if mem else None)
        if mem:
            return r('addq/subq <mem>', rd_cost(mc, words, 1, o), wr=True, bus=0)
        return r('addq/subq reg', C['reg'])      # also to An (measured 2 clocks)
    if line in (8, 9, 0xB, 0xC, 0xD):
        om = (op >> 6) & 7
        if line == 0xC and om in (3, 7):                    # MULU.W, MULS.W
            return r('mul.w', C['mul32'] + (C['rd'] - C['reg'] if mem else 0), bus=0 if mem else None)
        if line == 8 and om in (3, 7):
            return r('div.w', C['div'], bus=1 if mem else None)
        if om in (0, 1, 2, 3, 7) or (line == 0xB and om in (4, 5, 6) and mode == 1):
            if mem:
                return r('alu <mem>,reg', rd_cost(mc, words, 1, o), bus=0)
            return r('alu reg/imm,reg', C['reg'])
        if mode in (0, 1):                                  # ADDX/SUBX/ABCD/EXG/CMPM register forms, EOR Dn,Dn
            if line == 0xB or (line in (9, 0xD) and mode == 0):
                return r('alu reg/imm,reg', C['reg'])
            return r('alu flow', C['reg'] + C['flow'])
        return r('alu reg,<mem>', rd_cost(mc, words, 1, o), wr=True, bus=0)
    if line == 0xE:
        if (op >> 6) & 3 == 3:
            return r('shift <mem> / bitfield', C['rd'] + C['flow'] * 2, wr=True, bus=1)
        return r('shift reg', C['shift'])
    if line == 0:
        if op & 0x100 or (op >> 8) == 8:                    # bit operations
            if mem:
                return r('bit <mem>', C['rd'] + C['flow'], wr=(op >> 6) & 3 != 0, bus=1)
            return r('bit reg', C['reg'] + C['flow'])
        isz = 4 if (op >> 6) & 3 == 2 else 2
        if mem:
            iw = 2 if isz == 4 else 1
            cmp_ = (op >> 9) & 7 == 6
            return r('alu #imm,<mem>', rd_cost(mc, words, 1 + iw, o) + C['flow'], wr=not cmp_, bus=3)
        return r('alu reg/imm,reg', C['reg'])
    if line == 4:
        if (op & 0xFFC0) in (0x4C00, 0x4C40):               # MULx.L, DIVx.L
            ew = words[1]
            if (op & 0xFFC0) == 0x4C40:
                return r('div.l', C['div'], bus=1 if mem else None)
            return r('mul.l 64' if ew & 0x400 else 'mul.l 32',
                     (C['mul64'] if ew & 0x400 else C['mul32']) + (C['rd'] - C['reg'] if mem else 0),
                     bus=0 if mem else None)
        if (op & 0xFB80) == 0x4880 and mode >= 2:           # MOVEM
            n = bin(words[1]).count('1')
            if op & 0x400:
                return r('movem', C['movem_rd_base'] + C['movem_rd_reg'] * n, bus=2)
            return r('movem', C['movem_wr_base'] + C['movem_wr_reg'] * n, wr=True, bus=2)
        if (op & 0xFFF8) in (0x4880, 0x48C0):
            return r('ext', C['reg'])
        if (op & 0xFFF8) == 0x49C0:
            return r('extb', C['reg'] + C['flow'])
        if (op & 0xFFF8) == 0x4840:
            return r('swap', C['swap'])
        if (op & 0xF1C0) == 0x41C0:                         # LEA
            return r('lea', C['reg'] if mc not in (6, 10) else 7 + (C['full'] if words[1] & 0x100 else 0))
        if (op & 0xFFC0) == 0x4840:                         # PEA
            return r('pea', C['reg'] + C['flow'], wr=True, bus=3)
        if op == 0x4E75:
            return r('rts', C['rts'], bus=0)
        if op == 0x4E71:
            return r('nop', C['reg'] + C['flow'])
        if (op & 0xFFC0) == 0x4E80:
            return r('jsr', C['taken'] + (0 if mc not in (6, 10) else 3), wr=True, bus=3)
        if (op & 0xFFC0) == 0x4EC0:
            return r('jmp', C['taken'] + (0 if mc not in (6, 10) else 3))
        if (op >> 8) in (0x42, 0x44, 0x46, 0x4A, 0x40) and (op >> 6) & 3 != 3:   # CLR NEG NOT TST NEGX
            tst = (op >> 8) == 0x4A
            if mem:
                if (op >> 8) == 0x42:
                    return r('clr <mem>', C['reg'], wr=True, bus=0)
                return r('tst <mem>' if tst else 'neg/not <mem>', rd_cost(mc, words, 1, o), wr=not tst, bus=0)
            return r('alu reg/imm,reg', C['reg'])
        if (op & 0xFFF0) in (0x4E50, 0x4E58):               # LINK, UNLK
            return r('link/unlk', C['reg'] + 2 * C['flow'], wr=not op & 8, bus=3)
    return r('OTHER %04x' % op, C['reg'] + 3 * C['flow'])


def main():
    path = sys.argv[1]
    recs = []
    for ln in open(path):
        if ln.startswith('#') or not ln.strip():
            continue
        parts = [p.split() for p in ln.split('|')]
        pc, length = int(parts[0][0], 16), int(parts[0][1])
        words = [int(x, 16) for x in parts[0][2:]] + [0, 0, 0, 0]
        nr = sum(1 for p in parts[1:] if p[0] == 'R')
        nw = sum(1 for p in parts[1:] if p[0] == 'W')
        mis = sum(1 for p in parts[1:] if int(p[2]) == 4 and int(p[1], 16) & 3)
        recs.append((pc, length, words, nr, nw, mis))
    by = defaultdict(lambda: [0, 0])
    t = 0
    bus_free = 0
    fetch_wait = 0
    stalls = 0
    mis_total = 0
    for i, (pc, length, words, nr, nw, mis) in enumerate(recs):
        nxt = recs[i + 1][0] if i + 1 < len(recs) else None
        clocks, name, wr, bus = cost(words, nxt, pc, length, nr, nw)
        if length > 2 and clocks == C['reg']:
            clocks += C['ext']
        # the prefetch delivers one word per clock: a long instruction cannot be faster than that
        if clocks < length // 2 and not name.startswith(('bcc', 'bsr', 'jsr', 'jmp')):
            fetch_wait += length // 2 - clocks
            clocks = length // 2
        # wait for the data port if a write of the instruction before is still in progress
        if bus is not None and t + bus < bus_free:
            d = bus_free - (t + bus)
            clocks += d
            stalls += d
        t += clocks
        if wr:
            bus_free = t + C['bus_tail']
        by[name][0] += 1
        by[name][1] += clocks
        mis_total += mis
    n = len(recs)
    print('bench c, timed pass: %d instructions' % n)
    print('%-24s %6s %6s %8s %7s' % ('class', 'count', 'share', 'clocks', 'avg'))
    for name, (cnt, cl) in sorted(by.items(), key=lambda kv: -kv[1][1]):
        print('%-24s %6d %5.1f%% %8d %7.2f' % (name, cnt, 100.0 * cnt / n, cl, cl / cnt))
    print('total clocks %d, of which %d waiting for the data port after a write and %d for prefetch'
          % (t, stalls, fetch_wait))
    print('estimate: %.2f clocks per instruction (target < 7.0)' % (t / n))
    print('long-word data accesses at an address that is not a multiple of 4: %d' % mis_total)
    print('sensitivity: each such misaligned access +2 clocks: %.2f;  every instruction +1 clock: %.2f'
          % ((t + 2 * mis_total) / n, (t + n) / n))


if __name__ == '__main__':
    main()
