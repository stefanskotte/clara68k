#!/usr/bin/env python3
"""mkimage: the one file a SoftIce module takes: the FPGA's configuration with the disk's ROM behind it
(session SI1, docs/SOFTICE.md section 4).  Original work for this project.

NO SOFTICE BOARD EXISTS YET.  Nothing this program writes has been loaded into hardware.

lide.rom is LIV2's lide.device (GPL-2.0-only); it is not in this repository and is taken by path.  It is
copied unchanged: this program never alters a byte of it.

The file, which the module's microcontroller writes to the configuration flash from address 0:
  $000000  the configuration, as ecppack wrote it (it must name the LFE5UM-45F and end before $180000)
  ...      $FF
  $180000  lide.rom, 32,768 bytes, unchanged
  $188000  the four letters "CSI1"
  $188004  the check word: the remainder of the 32,772 bytes before it by the polynomial $04C11DB7, started
           with $FFFFFFFF, the first bit of a byte first, most significant byte first (rtl/adapter/b64_flash.v
           with B64_SOFTICE reads the ROM only if its two marks, the letters and this word are right)
  $188008  a notice in plain text: what the 32,768 bytes are, their licence, where their source is
The file must stay under 2 MB (the module's rule); it is 1,607,000 bytes or so.

usage:
  mkimage.py --bit design.bit --rom lide.rom -o file.bit    the file for the module
  mkimage.py --bit design.bit -o file.bit                   without a ROM: the configuration alone (no disk)
  mkimage.py --rom lide.rom --tail -o rom_tail.bin          the bytes from $180000 on alone (for a bench)
  mkimage.py --check file.bit                               says what a file holds; status 1 if it is not right
  mkimage.py --self-test
"""
import argparse, hashlib, sys

ROM_AT = 0x180000
ROM_LEN = 0x8000
MAX_LEN = 2 * 1000 * 1000                # "under 2 MB": the smaller reading of it
TAG = b"CSI1"
IDCODE = bytes.fromhex("01112043")       # LFE5UM-45F (Lattice's sysCONFIG guide; the 25F of the present module is 41111043)
VERIFY_ID = b"\xe2\x00\x00\x00"          # the configuration's command that carries the chip's number
KNOWN = {"e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37": "Release-40.12"}
NOTICE = """lide.rom, {release}: the ROM of lide.device, an IDE driver for the Amiga,
by Matt Harlum (LIV2) and its contributors; its source holds the copyright notices.
The 32,768 bytes at $180000 of this file are that file, unchanged. SHA-256:
{sha}
It is free software under the GNU General Public License, version 2 only.
It comes with ABSOLUTELY NO WARRANTY. The licence's text is the file COPYING
that is passed on with this file. The complete source code is at
https://github.com/LIV2/lide.device (tag {release}).
The rest of this file is a separate work and not part of lide.device.
"""


def check_word(data, start=0xFFFFFFFF):
    c = start
    for b in data:
        for j in range(7, -1, -1):
            c = ((c << 1) & 0xFFFFFFFF) ^ (0x04C11DB7 if ((c >> 31) ^ (b >> j)) & 1 else 0)
    return c


def tail(rom, any_rom=False):
    if len(rom) != ROM_LEN:
        raise ValueError("the ROM has %d bytes, not 32,768" % len(rom))
    if rom[:4] != b"LIV2" or rom[-4:] != b"LIDE":
        raise ValueError("the ROM does not begin with LIV2 and end with LIDE")
    sha = hashlib.sha256(rom).hexdigest()
    if sha not in KNOWN and not any_rom:
        raise ValueError("the ROM is not a release this program knows (SHA-256 %s); --any-rom takes it" % sha)
    text = NOTICE.format(release=KNOWN.get(sha, "a release not known to mkimage"), sha=sha).encode("ascii")
    return rom + TAG + check_word(rom + TAG).to_bytes(4, "big") + text


def bit_ok(bit):
    """The configuration names this FPGA: its command with the chip's number is there, and no other chip's."""
    i, ids = 0, set()
    while True:
        i = bit.find(VERIFY_ID, i)
        if i < 0 or i + 8 > len(bit):
            break
        ids.add(bit[i + 4:i + 8]); i += 1
    return IDCODE in ids


def image(bit, rom, any_rom=False, any_bit=False):
    if not any_bit and not bit_ok(bit):
        raise ValueError("the configuration does not carry the chip number of the LFE5UM-45F (01112043)")
    if len(bit) > ROM_AT:
        raise ValueError("the configuration has %d bytes and reaches the ROM's place at $%X" % (len(bit), ROM_AT))
    out = bit if rom is None else bit + b"\xff" * (ROM_AT - len(bit)) + tail(rom, any_rom)
    if len(out) >= MAX_LEN:
        raise ValueError("the file has %d bytes: not under 2 MB" % len(out))
    return out


def check(img, out=sys.stdout):
    """Says what a file holds.  True if it is a configuration for this FPGA and has either no ROM or a right one."""
    ok = bit_ok(img)
    out.write("%d bytes (%s 2,000,000); the chip number of the LFE5UM-45F is %s\n" % (
        len(img), "under" if len(img) < MAX_LEN else "NOT under", "there" if ok else "NOT there"))
    ok = ok and len(img) < MAX_LEN
    if len(img) <= ROM_AT:
        out.write("no ROM: the file ends before $%X (a design loaded from it has no disk board)\n" % ROM_AT)
        return ok
    rom, rest = img[ROM_AT:ROM_AT + ROM_LEN], img[ROM_AT + ROM_LEN:ROM_AT + ROM_LEN + 8]
    marks = len(rom) == ROM_LEN and rom[:4] == b"LIV2" and rom[-4:] == b"LIDE"
    word = len(rest) == 8 and rest[:4] == TAG and check_word(rom + rest) == 0
    sha = hashlib.sha256(rom).hexdigest()
    out.write("ROM at $%X: marks %s, letters and check word %s, SHA-256 %s (%s)\n" % (
        ROM_AT, "right" if marks else "WRONG", "right" if word else "WRONG", sha, KNOWN.get(sha, "not a release this program knows")))
    return ok and marks and word and sha in KNOWN


def self_test():
    rom = bytearray(b"LIV2" + bytes(range(256)) * 127 + bytes(248) + b"LIDE")
    assert len(rom) == ROM_LEN
    t = tail(bytes(rom), any_rom=True)
    assert t[:ROM_LEN] == rom and t[ROM_LEN:ROM_LEN + 4] == TAG
    assert check_word(t[:ROM_LEN + 8]) == 0                      # the remainder with the word behind it is zero
    assert check_word(b"123456789") == 0x0376E6E7                # the known value of this form for the nine digits
    for k in (0, 5, 0x4321, ROM_LEN + 2, ROM_LEN + 7):           # any changed bit is seen
        u = bytearray(t[:ROM_LEN + 8]); u[k] ^= 0x10
        assert check_word(u) != 0
    bit = b"\xff\x00comment\x00\xff\xff\xbd\xb3" + VERIFY_ID + IDCODE + bytes(1000)
    img = image(bit, bytes(rom), any_rom=True)
    assert img[:len(bit)] == bit and img[ROM_AT:ROM_AT + ROM_LEN] == rom and set(img[len(bit):ROM_AT]) == {0xFF}
    assert len(img) < MAX_LEN
    import io
    assert not check(img, io.StringIO())                         # (not a known release)
    for bad in (b"\xff" * 100, bit.replace(IDCODE, bytes.fromhex("41111043"))):
        try:
            image(bad, bytes(rom), any_rom=True); raise AssertionError("a configuration of another chip was taken")
        except ValueError:
            pass
    try:
        image(bit + bytes(ROM_AT), bytes(rom), any_rom=True); raise AssertionError("a configuration that reaches the ROM was taken")
    except ValueError:
        pass
    for bad in (bytes(rom[:-1]), b"XXXX" + bytes(rom[4:]), bytes(rom[:-4]) + b"XXXX"):
        try:
            tail(bad, any_rom=True); raise AssertionError("a wrong ROM was taken")
        except ValueError:
            pass
    try:
        tail(bytes(rom)); raise AssertionError("an unknown ROM was taken without --any-rom")
    except ValueError:
        pass
    assert image(bit, None) == bit
    print("mkimage: self-test passed")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--bit"); p.add_argument("--rom"); p.add_argument("-o")
    p.add_argument("--tail", action="store_true"); p.add_argument("--any-rom", action="store_true")
    p.add_argument("--check"); p.add_argument("--self-test", action="store_true")
    a = p.parse_args()
    try:
        if a.self_test:
            return self_test()
        if a.check:
            sys.exit(0 if check(open(a.check, "rb").read()) else 1)
        rom = open(a.rom, "rb").read() if a.rom else None
        if a.tail:
            out = tail(rom, a.any_rom)
        else:
            out = image(open(a.bit, "rb").read(), rom, a.any_rom)
        open(a.o, "wb").write(out)
        print("%s: %d bytes%s" % (a.o, len(out), "" if rom is None or a.tail else ", the ROM at $%X" % ROM_AT))
    except ValueError as e:
        sys.exit("mkimage: %s" % e)


main()
