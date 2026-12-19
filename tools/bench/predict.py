#!/usr/bin/env python3
"""Branch prediction on an instruction trace of the Musashi oracle (tools/bench/musashi_bench): how many
changes of flow a small predictor at the fetch would have known.  For docs/PIPELINE_STUDY.md.

usage: predict.py trace.txt [refill clocks per change of flow]

A change of flow is an instruction whose successor is not the next address.  The predictor is a table
indexed by the low bits of the instruction's address (direct mapped, with a tag), holding the target and
a two-bit counter, and a small stack of return addresses for RTS/RTD.  The trace is run twice and the
second run is counted (the timed pass of a load is its second pass too).
"""
import sys

def load(path):
    out = []
    for line in open(path):
        if line.startswith('#') or not line.strip(): continue
        f = line.split('|')[0].split()
        out.append((int(f[0], 16), int(f[1]), int(f[2], 16)))
    return out

def kind(op):
    if op in (0x4E75, 0x4E74, 0x4E73, 0x4E77): return 'ret'
    if (op & 0xFFC0) == 0x4E80 or (op & 0xFF00) == 0x6100: return 'call'
    if (op & 0xFFC0) == 0x4EC0: return 'jmp'
    if (op & 0xFF00) == 0x6000: return 'bra'
    if (op & 0xF000) == 0x6000: return 'bcc'
    if (op & 0xF0F8) == 0x50C8: return 'dbcc'
    return None

def run(tr, entries, stack_n, counter=True):
    tab = {}            # index -> [tag, target, counter]
    stack = []
    res = None
    for rnd in range(2):
        n = dict(insn=0, flow=0, taken=0, hit=0, wrong_taken=0, missed=0, wrong_target=0, nt_ok=0)
        for i in range(len(tr) - 1):
            pc, ln, op = tr[i]; nxt = tr[i + 1][0]
            k = kind(op)
            n['insn'] += 1
            taken = nxt != pc + ln
            if k is None:
                if taken: n['taken'] += 1; n['missed'] += 1     # exceptions and the like
                continue
            n['flow'] += 1
            pred = None
            if k == 'ret' and stack_n:
                pred = stack.pop() if stack else None
            elif entries:
                e = tab.get((pc >> 1) % entries)
                if e and e[0] == pc and (e[2] >= 2 or not counter): pred = e[1]
            if k == 'call' and stack_n:
                stack.append(pc + ln)
                if len(stack) > stack_n: stack.pop(0)
            if taken:
                n['taken'] += 1
                if pred == nxt: n['hit'] += 1
                elif pred is None: n['missed'] += 1
                else: n['wrong_target'] += 1
            else:
                if pred is None: n['nt_ok'] += 1
                else: n['wrong_taken'] += 1
            if entries and not (k == 'ret' and stack_n):
                idx = (pc >> 1) % entries
                e = tab.get(idx)
                if taken:
                    if e and e[0] == pc: e[1] = nxt; e[2] = min(3, e[2] + 1)
                    else: tab[idx] = [pc, nxt, 2]
                elif e and e[0] == pc: e[2] = max(0, e[2] - 1)
        res = n
    return res

def main():
    tr = load(sys.argv[1])
    refill = float(sys.argv[2]) if len(sys.argv) > 2 else 6.8
    base = run(tr, 0, 0)
    print(f"{sys.argv[1]}: {base['insn']} instructions, {base['flow']} flow instructions, {base['taken']} taken "
          f"({base['taken'] / base['insn']:.3f} per instruction); refill {refill} clocks")
    print("entries stack   known  wrong-taken wrong-target  not-known   clocks/instruction saved (1 clock left per known one)")
    for entries, st in ((0, 4), (16, 0), (16, 4), (32, 4), (64, 4), (128, 4), (256, 4), (1024, 8)):
        n = run(tr, entries, st)
        saved = (n['hit'] * (refill - 1) - n['wrong_taken'] * refill) / n['insn']
        print(f"{entries:7d} {st:5d} {n['hit'] / n['taken']:7.1%} {n['wrong_taken'] / n['insn']:11.4f} {n['wrong_target'] / n['insn']:12.4f} "
              f"{n['missed'] / n['taken']:10.1%}   {saved:.3f}")

main()
