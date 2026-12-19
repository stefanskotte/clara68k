#!/usr/bin/env python3
"""Runs fpucheck on the probe's pretend Amiga (tools/fpu/probe/sim.py: Musashi for the integer instructions, the
reference model tools/fpu/fpu_model.py as the FPU, a few exec and dos calls served by Python).

usage: simcheck.py fpucheck libsim.dylib outdir

Three runs: (1) as it is: every case must be right and the file must end with RESULT and END; (2) a machine without
an FPU (every FPU instruction takes line F, AttnFlags without the FPU bits): the program must say so and run nothing;
(3) an FPU that exec did not see (AttnFlags without the bits, the FPU there): the cases run all the same.  In every
run the registers, the stack and the task's tc_TrapCode must be as they were.  This tests the program, not a chip.
"""
import ctypes, os, sys
here = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(here, '..', 'probe', 'sim.py')).read()
assert src.rstrip().endswith('\nmain()')
g = {'__name__': 'sim', '__file__': os.path.join(here, '..', 'probe', 'sim.py')}
exec(compile(src.rstrip()[:-len('main()')], 'sim.py', 'exec'), g)
Sim, TOP, KEPT, LIBE, TASK = g['Sim'], g['TOP'], g['KEPT'], g['LIBE'], g['TASK']
prog, lib, out = sys.argv[1:4]
ncases = sum(1 for _ in open(os.path.join(here, 'cases.exp')))

def run(name, broken, attn):
    s = Sim(prog, lib, broken)
    s.wr(LIBE + 296, attn, 2)
    ctypes.c_int.in_dll(s.L, 'stop_now').value = 0                   # (left set by the run before)
    s.L.sim_run(60000)
    if s.err: print(*s.trail, sep='\n', file=sys.stderr); raise s.err
    bad = ctypes.c_int.in_dll(s.L, 'badaddr').value
    assert not bad, 'address $%X used, PC $%X' % (bad, s.r('PC'))
    assert s.r('VBR') == 0 and not s.r('SR') & 0x2700, 'VBR or SR not restored'
    assert s.r('SP') == TOP - 0x10000 + 4 and s.r('ISP') == TOP, 'a stack pointer is not restored: %X %X, %r' % (s.r('SP'), s.r('ISP'), s.screen)
    assert all(s.r(i) == 0x5a000000 + i for i in KEPT), 'registers not restored'
    assert s.rd(TASK + 50, 4) == 0, 'tc_TrapCode not restored'
    (fname, text), = s.files.values()
    open(os.path.join(out, 'sim_%s.txt' % name), 'wb').write(text)
    open(os.path.join(out, 'sim_%s.screen' % name), 'wb').write(s.screen)
    lines = text.decode().splitlines()
    assert fname == 'fpucheck.txt' and lines[-1] == 'END' and lines[-2].startswith('RESULT'), 'the file is not complete'
    return lines, s.screen.decode()

lines, screen = run('fpu', None, 0x33)
print(screen)
ok = [l for l in lines if l.endswith('| OK')]
assert len(ok) == ncases + 1 and not [l for l in lines if 'WRONG' in l], [l for l in lines if 'WRONG' in l][:5]
assert sum(l.startswith('  Z0') for l in lines) == 10 and lines[-2] == 'RESULT: the FPU is there and every answer is right'
assert 'found a 68020 and a 68882' in lines[1] and 'WRONG' not in screen and len(screen.splitlines()) < 24, 'the screen'
lines, screen = run('nofpu', 'nofpu', 0x03)
print(screen)
assert 'NO FPU' in lines[1] and 'vector 11 (line F)' in lines[2] and lines[-2].startswith('RESULT: no FPU') and len(lines) == 5
lines, screen = run('unseen', None, 0x03)
assert 'NO FPU' in lines[1] and lines[-2] == 'RESULT: the FPU is there and every answer is right'
print('fpucheck on the pretend Amiga: %d cases and FSAVE right; without an FPU it says so; three runs, everything restored' % ncases)
