"""Run the manual-derived model on a test record."""
import m68k_model as mm
from fmt import REGS


def load(rec):
    mem = mm.Mem(rec.seed)
    mem.log = False
    r = rec.regs
    if rec.hbase is not None:
        for n in range(256):
            mem.write(r[20] + 4 * n, 2, rec.hbase + 8 * n)
    for a, b in ([rec.code] if rec.code else []) + rec.mem:
        for i, v in enumerate(b):
            mem.w8(a + i, v)
    mem.log = True
    cpu = mm.Cpu(mem)
    cpu.d = list(r[0:8])
    cpu.a = list(r[8:15])
    cpu.usp, cpu.isp, cpu.msp, cpu.sr, cpu.pc = r[15:20]
    cpu.vbr, cpu.sfc, cpu.dfc, cpu.cacr, cpu.caar = r[20:25]
    return cpu


def state(cpu):
    return (cpu.d + cpu.a + [cpu.usp, cpu.isp, cpu.msp, cpu.sr, cpu.pc,
                             cpu.vbr, cpu.sfc, cpu.dfc, cpu.cacr, cpu.caar])


def run_model(rec):
    cpu = load(rec)
    cpu.step(rec.irq)
    return cpu


def initial_byte(rec, addr, _cache={}):
    """Value of a memory byte before the test ran."""
    key = id(rec)
    if _cache.get("key") != key:
        cpu = load(rec)
        _cache.clear()
        _cache["key"] = key
        _cache["mem"] = cpu.mem
    return _cache["mem"].r8(addr)
