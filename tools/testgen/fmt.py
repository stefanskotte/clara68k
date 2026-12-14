"""Reading and writing test records (the format is in tests/FORMAT.md)."""

REGS = ["d0", "d1", "d2", "d3", "d4", "d5", "d6", "d7",
        "a0", "a1", "a2", "a3", "a4", "a5", "a6", "usp", "isp", "msp",
        "sr", "pc", "vbr", "sfc", "dfc", "cacr", "caar"]
RIDX = {n: i for i, n in enumerate(REGS)}


class Rec:
    """One test record.  Input part: name, seed, regs (25 values), hbase,
    code (addr, bytes), mem [(addr, bytes)], irq.  Result part: final
    (dict name->value of changed registers), writes [(addr, bytes)],
    exc (vector or None), flags (list of words), undef (CCR mask),
    known (list of tags)."""

    def __init__(self, name=""):
        self.name = name
        self.seed = 0
        self.regs = [0] * 25
        self.hbase = None
        self.code = None
        self.mem = []
        self.irq = 0
        self.final = None
        self.writes = []
        self.exc = None
        self.flags = []
        self.undef = 0
        self.undef_mem = []
        self.known = []
        self.extra = []

    def final_regs(self):
        r = list(self.regs)
        for k, v in (self.final or {}).items():
            r[RIDX[k]] = v
        return r

    def write(self, f):
        w = f.write
        w("T %s\n" % self.name)
        w("S %X\n" % self.seed)
        w("R " + " ".join(("%04X" if i == 18 else "%08X") % v
                          for i, v in enumerate(self.regs)) + "\n")
        if self.hbase is not None:
            w("V %08X\n" % self.hbase)
        if self.code:
            w("C %08X %s\n" % (self.code[0], self.code[1].hex().upper()))
        for a, b in self.mem:
            w("M %08X %s\n" % (a, b.hex().upper()))
        if self.irq:
            w("Q %d\n" % self.irq)
        if self.final is not None:
            w("F" + "".join(" %s=%s" % (k, ("%04X" if k == "sr" else "%08X") % v)
                            for k, v in sorted(self.final.items(),
                                               key=lambda kv: RIDX[kv[0]])) + "\n")
            for a, b in self.writes:
                w("W %08X %s\n" % (a, b.hex().upper()))
            w("E %s\n" % ("-" if self.exc is None else self.exc))
            w("X" + "".join(" " + x for x in self.flags) + "\n")
            if self.undef:
                w("U %02X%s\n" % (self.undef, "".join(" %08X" % a for a in self.undef_mem)))
            for k in self.known:
                w("K %s\n" % k)
        for line in self.extra:
            w(line + "\n")
        w(".\n")


def read(f):
    """Yield Rec objects from an open text file."""
    r = None
    for line in f:
        line = line.rstrip("\n")
        if not line or line[0] == "#":
            continue
        k, rest = line[0], line[2:]
        if k == "T":
            r = Rec(rest)
        elif r is None:
            continue
        elif k == "S":
            r.seed = int(rest, 16)
        elif k == "R":
            r.regs = [int(x, 16) for x in rest.split()]
        elif k == "V":
            r.hbase = int(rest, 16)
        elif k in "CM":
            a, b = rest.split()
            if k == "C":
                r.code = (int(a, 16), bytes.fromhex(b))
            else:
                r.mem.append((int(a, 16), bytes.fromhex(b)))
        elif k == "Q":
            r.irq = int(rest)
        elif k == "F":
            r.final = {}
            for item in rest.split():
                n, v = item.split("=")
                r.final[n] = int(v, 16)
        elif k == "W":
            a, b = rest.split()
            r.writes.append((int(a, 16), bytes.fromhex(b)))
        elif k == "E":
            r.exc = None if rest.strip() == "-" else int(rest)
        elif k == "X":
            r.flags = rest.split()
        elif k == "U":
            parts = rest.split()
            r.undef = int(parts[0], 16)
            r.undef_mem = [int(x, 16) for x in parts[1:]]
        elif k == "K":
            r.known.append(rest)
        elif k == ".":
            yield r
            r = None
        else:
            r.extra.append(line)
