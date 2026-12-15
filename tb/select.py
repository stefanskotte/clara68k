#!/usr/bin/env python3
"""Pick the reference records that belong to an implementation step.

Usage: select.py SCOPE in.t68[.gz] > out.t68        (SCOPE: s4a | s4b | s4c | s4d | all)
       select.py SCOPE in.t68[.gz] --count          (records per instruction)

Scope s4a (docs/PLAN.md): the instructions a 68000 has in user mode, with
the 68000 addressing modes (the brief indexed format with a scale factor
included), started with both trace bits clear, and ending without an
exception.  Everything else belongs to S4b, S4c or S4d:

  S4b  exceptions, privilege, interrupts, trace: records that end in an
       exception (zero divide included), start with T1 or T0 set, the
       privileged instructions, TRAP, TRAPV, TRAPcc, CHK, STOP, RESET, RTE,
       MOVEC, MOVES, BKPT, ILLEGAL, line A and line F;
  S4c  the full-format extension words (labels ixf, ixpre, ixpost, ixind
       and their pc forms);
  S4d  bit fields, CAS, CAS2, CHK2, CMP2, PACK, UNPK, MULx.L, DIVx.L.

Scope s4b is s4a without the two restrictions (trace bits clear, no
exception) plus the instructions of the S4b line above, still with the
68000 addressing modes only.  It contains every s4a record.

Scope s4c is s4b without the restriction to the 68000 addressing modes:
the same instructions with the full-format extension words as well.  It
contains every s4b record.

A few 68010/68020 additions that are plain variations of a 68000
instruction are counted in s4a because they cost nothing extra: RTD,
LINK.L, EXTB.L, MOVE from CCR, the 32-bit branch displacement, TST and
CMPI with the modes the 68020 added.
"""
import gzip
import sys

CC = ["t", "f", "hi", "ls", "cc", "cs", "ne", "eq", "vc", "vs", "pl", "mi", "ge", "lt", "gt", "le"]
S4A = set("""ori andi subi addi eori cmpi ori_to_ccr andi_to_ccr eori_to_ccr
 btst_dyn bchg_dyn bclr_dyn bset_dyn btst_imm bchg_imm bclr_imm bset_imm
 movep move movea negx clr neg not move_from_ccr move_to_ccr lea pea ext extb swap nbcd
 link unlk movem tst tas divs.w divu.w muls.w mulu.w nop rts rtd rtr jsr jmp addq subq
 moveq or and abcd sbcd add sub adda suba addx subx cmp cmpa eor cmpm exg_dd exg_aa exg_da
 asl asr lsl lsr rol ror roxl roxr bra bsr""".split())
S4A |= {"s" + c for c in CC} | {"db" + c for c in CC} | {"b" + c for c in CC[2:]}
# S4b adds the exceptions, the privileged instructions, trace and interrupts
S4B = set("""andi_to_sr ori_to_sr eori_to_sr move_from_sr move_to_sr move_from_usp move_to_usp
 movec_from movec_to moves reset rte stop trap trapv chk bkpt illegal line_a line_f""".split())
S4B |= {"trap" + c for c in CC}
MODES_68000 = {"dn", "an", "ind", "post", "pre", "d16", "ix8", "absw", "absl", "pcd16", "pcix8", "imm"}


def base_name(name):
    """'irq3+add.w_r2m:ind#1.5' -> ('add', 'add.w_r2m', ['ind'])"""
    n = name.split("#")[0].split("+")[-1]
    mn, _, modes = n.partition(":")
    b = mn
    for suf in ("_r2m", "_m2r", "_mem", "_reg", "_imm"):
        if b.endswith(suf) and not b.startswith(("btst", "bchg", "bclr", "bset")):
            b = b[:-len(suf)]
    if b in ("divs.w", "divu.w", "muls.w", "mulu.w"):
        return b, mn, modes.split(",") if modes else []
    if b.split(".")[0] in ("divs", "divu", "muls", "mulu"):
        return "long-muldiv", mn, []
    b = b.split(".")[0]
    return b, mn, modes.split(",") if modes else []


# S4d, by the start of the record's mnemonic; grows as session S4d implements them
S4D = ("muls.l", "mulu.l", "divs", "divu", "pack", "unpk", "chk2", "cmp2", "cas", "bf")


def in_s4b(rec, all_modes=False, s4d=False):
    b, mn, modes = base_name(rec["name"])
    if s4d and mn.startswith(S4D):
        pass
    elif not ((b in S4A or b in S4B) and (all_modes or all(m in MODES_68000 for m in modes))):
        return False
    return not odd_traced(rec)


def odd_traced(rec):
    # A traced jump whose target is odd (a scaled index can make one) is an
    # address error on the real processor; the reference stacks the odd
    # address in the trace frame instead.  tests/FORMAT.md says records
    # never jump to an odd address, so these few are left out.  (S4e ran
    # them, because the core then took the trace exception first; since
    # S-polish the core takes the address error inside the jump, as the
    # 68020 does, and WinUAE's AE set tests that with and without trace.)
    if rec["E"] == "9":
        for d in rec.get("W", []):
            if len(d) >= 16 and d[12:16] == "2024" and int(d[4:12], 16) & 1:
                return True
    return False


def in_s4a(rec):
    b, mn, modes = base_name(rec["name"])
    if b not in S4A:
        return False
    if any(m not in MODES_68000 for m in modes):
        return False
    if int(rec["R"].split()[18], 16) & 0xC000:
        return False
    return rec["E"] == "-"


def records(path):
    f = gzip.open(path, "rt") if path.endswith(".gz") else open(path)
    lines, rec = [], {}
    for line in f:
        lines.append(line)
        k = line[0]
        if k == "T":
            rec = {"name": line[2:].strip()}
        elif k in "RE":
            rec[k] = line[2:].strip()
        elif k == "W":
            rec.setdefault("W", []).append(line.split()[2])
        elif k == ".":
            yield rec, lines
            lines = []


def main():
    scope, path = sys.argv[1], sys.argv[2]
    count = "--count" in sys.argv
    tally = {}
    n = 0
    for rec, lines in records(path):
        if (scope == "all" and not odd_traced(rec)) or (scope == "s4b" and in_s4b(rec)) or (scope == "s4c" and in_s4b(rec, True)) or (scope == "s4d" and in_s4b(rec, True, True)) or (scope == "s4a" and in_s4a(rec)):
            n += 1
            if count:
                b = base_name(rec["name"])[0]
                tally[b] = tally.get(b, 0) + 1
            else:
                sys.stdout.write("".join(lines))
    if count:
        for b in sorted(tally):
            print("%-14s %d" % (b, tally[b]))
    print("%s: %d records" % (scope, n), file=sys.stderr)


if __name__ == "__main__":
    main()
