#!/usr/bin/env python3
"""uae_ref.py -- the reference for tb/boot: the same Kickstart in the owner's WinUAE port, as a black box.

Written from scratch for this project (clean-room rule in CLAUDE.md).  The emulator is started with a configuration
of an A500 with a 68020 (512 KB Chip RAM, fast RAM in the Zorro II space, no trapdoor memory, no cycle limit), left
alone for some seconds, then stopped through its gdb server (README_unix.md, "GDB debugging": the only thing of the
emulator that was read).  What is read is memory: exec's public structures (exec/execbase.h, exec/memory.h,
exec/nodes.h), as tb_boot prints them, and Chip RAM and fast RAM as files.  The emulator is stopped by its PID only.

usage: uae_ref.py ROM OUTDIR [seconds=20] [fast=8] [port=2391] [chipset=ocs] [frames=N] [df0=ADF] [node=HEX]

df0=ADF puts a disk image (write-protected by its file mode: give a read-only copy) in drive 0;
node=HEX prints the name and type of the exec node at that address (session A7-guru: whose task is $00203290).
"""
import os, socket, subprocess, sys, time, json

UAE = os.environ.get("UAE", os.path.expanduser("~/Devel/winuae-alice/build-cosim/winuae"))


class Gdb:
    def __init__(self, port):
        self.s = socket.create_connection(("127.0.0.1", port), timeout=30)
        self.buf = b""

    def send(self, body):
        pkt = b"$" + body.encode() + b"#" + b"%02x" % (sum(body.encode()) & 255)
        self.s.sendall(pkt)

    def recv(self):
        while True:
            a = self.buf.find(b"$")
            b = self.buf.find(b"#", a + 1) if a >= 0 else -1
            if a >= 0 and b >= 0 and len(self.buf) >= b + 3:
                body = self.buf[a + 1:b]
                self.buf = self.buf[b + 3:]
                self.s.sendall(b"+")
                return body.decode("latin1")
            d = self.s.recv(65536)
            if not d:
                raise RuntimeError("the gdb server closed the connection")
            self.buf += d

    def cmd(self, body):
        self.send(body)
        return self.recv()

    def mem(self, a, n):
        out = b""
        while n:
            k = min(n, 0x800)
            r = self.cmd("m%x,%x" % (a, k))
            if r.startswith("E") and len(r) == 3:
                raise RuntimeError("read of $%08X refused: %s" % (a, r))
            d = bytes.fromhex(r)
            out += d
            a += len(d)
            n -= len(d)
        return out

    def monitor(self, text):
        r = self.cmd("qRcmd," + text.encode().hex())
        while r.startswith("O") and r != "OK":
            r = self.recv()
        try:
            return bytes.fromhex(r).decode("latin1")
        except ValueError:
            return r


def main():
    rom, out = sys.argv[1], sys.argv[2]
    kv = dict(a.split("=", 1) for a in sys.argv[3:])
    secs, fast, port = float(kv.get("seconds", 20)), int(kv.get("fast", 8)), int(kv.get("port", 2391))
    os.makedirs(out, exist_ok=True)
    cfg = os.path.join(out, "cfg.uae")
    with open(cfg, "w") as f:
        f.write("use_gui=no\nchipset=%s\nchipset_compatible=A500\nntsc=false\ncpu_model=68020\ncpu_24bit_addressing=true\n" % kv.get("chipset", "ocs"))
        f.write("cpu_compatible=false\ncpu_cycle_exact=false\ncycle_exact=false\ncpu_speed=max\nchipmem_size=1\nbogomem_size=0\n")
        f.write("fastmem_size=%d\nnr_floppies=1\nfloppy0type=0\nsound_output=none\nrndseed=1\n" % fast)
        if "df0" in kv:
            f.write("floppy0=%s\nfloppy0wp=true\nfloppy_speed=100\n" % kv["df0"])
        f.write("kickstart_rom_file=%s\ndebugging_features=gdbserver\ngdb_port=%d\n" % (rom, port))
    env = dict(os.environ, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    log = open(os.path.join(out, "emu.log"), "w")
    p = subprocess.Popen([UAE, "-f", cfg], stdout=log, stderr=subprocess.STDOUT, env=env, cwd=out)
    try:
        time.sleep(secs)
        if p.poll() is not None:
            print("the emulator ended by itself, code", p.returncode)
            return 1
        g = Gdb(port)
        g.s.sendall(b"+")
        print("stop reply:", g.cmd("?"))
        print("execution-status:", g.monitor("execution-status"))
        regs = g.cmd("g")
        r = [int(regs[i * 8:i * 8 + 8], 16) for i in range(18)]
        print("D0-D7:", " ".join("%08X" % x for x in r[0:8]))
        print("A0-A7:", " ".join("%08X" % x for x in r[8:16]))
        print("SR %04X PC %08X" % (r[16] & 0xFFFF, r[17]))
        chip = g.mem(0, 0x80000)
        open(os.path.join(out, "ref.chip"), "wb").write(chip)
        fastmem = g.mem(0x200000, fast << 20) if fast else b""
        open(os.path.join(out, "ref.z2"), "wb").write(fastmem)
        rombytes = open(rom, "rb").read()

        def m8(a):
            if a < 0x80000:
                return chip[a]
            if 0x200000 <= a < 0x200000 + len(fastmem):
                return fastmem[a - 0x200000]
            if a >= 0xF80000 and a <= 0xFFFFFF:
                return rombytes[a - 0xF80000]
            return 0

        def mem(a, n):
            v = 0
            for i in range(n):
                v = v << 8 | m8(a + i)
            return v

        def s(a):
            t = ""
            for i in range(40):
                c = m8(a + i)
                if c < 32 or c > 126:
                    break
                t += chr(c)
            return t if a else "?"

        def lst(what, l, addr=False):
            n, k, names = mem(l, 4), 0, []
            while n and not n & 1 and mem(n, 4) and k < 64:
                names.append(s(mem(n + 10, 4)) + ("($%08X)" % n if addr else ""))
                n = mem(n, 4)
                k += 1
            print("  %s: %s" % (what, " ".join(names) if names else "(none)"))

        e = mem(4, 4)
        print("the long word at 4 is $%08X; at $100: $%08X $%08X" % (e, mem(0x100, 4), mem(0x104, 4)))
        if e & 1 or mem(e + 0x26, 4) != (~e & 0xFFFFFFFF):
            print("no ExecBase")
        else:
            at = mem(e + 0x128, 2)
            print("ExecBase $%08X: %s %u.%u, SoftVer %u" % (e, s(mem(e + 10, 4)), mem(e + 0x14, 2), mem(e + 0x16, 2), mem(e + 0x22, 2)))
            print("AttnFlags $%04X" % at)
            print("VBlankFrequency %u, PowerSupplyFrequency %u, MaxLocMem $%08X, MaxExtMem $%08X" % (mem(e + 0x212, 1), mem(e + 0x213, 1), mem(e + 0x3E, 4), mem(e + 0x4E, 4)))
            print("LastAlert: $%08X $%08X $%08X $%08X" % tuple(mem(e + 0x202 + 4 * i, 4) for i in range(4)))
            print("  memory:")
            n, k = mem(e + 0x142, 4), 0
            while n and not n & 1 and mem(n, 4) and k < 16:
                print("    $%08X \"%s\" pri %d attributes $%04X  $%08X-$%08X  free %u" % (n, s(mem(n + 10, 4)), (m8(n + 9) ^ 128) - 128, mem(n + 14, 2), mem(n + 20, 4), mem(n + 24, 4), mem(n + 28, 4)))
                n = mem(n, 4)
                k += 1
            lst("libraries", e + 0x17A); lst("devices", e + 0x15E); lst("resources", e + 0x150); lst("ports", e + 0x188)
            t = mem(e + 0x114, 4)
            print("  the running task: %s($%08X)" % (s(mem(t + 10, 4)) if t else "(none)", t))
            lst("tasks ready", e + 0x196, True); lst("tasks waiting", e + 0x1A4, True)
            if "node" in kv:
                a = int(kv["node"], 16)
                print("  the node at $%08X: type %u, pri %d, name \"%s\"; as a task: state %u, SPReg $%08X, SPLower $%08X, SPUpper $%08X, TrapCode $%08X" % (
                    a, m8(a + 8), (m8(a + 9) ^ 128) - 128, s(mem(a + 10, 4)), m8(a + 15), mem(a + 54, 4), mem(a + 58, 4), mem(a + 62, 4), mem(a + 50, 4)))
        print("custom registers (the emulator's snapshot): DMACONR $%04X INTENAR $%04X INTREQR $%04X" % tuple(int.from_bytes(g.mem(0xDFF000 + o, 2), "big") for o in (2, 0x1C, 0x1E)))
        shot = os.path.join(out, "shot.png")
        print("screenshot:", g.monitor("screenshot " + shot).strip())
        g.send("D")
    finally:
        p.terminate()
        try:
            p.wait(10)
        except subprocess.TimeoutExpired:
            p.kill()
    return 0


if __name__ == "__main__":
    sys.exit(main())
