#!/usr/bin/env python3
"""mkflash: the build step that puts lide.rom behind the bitstream (docs/IDE_SPEC.md section 9).

Original work for the clean-room 68020 project.  lide.rom is LIV2's lide.device (GPL-2.0-only); it is not in
this repository and is taken by path.  It is copied unchanged: this program never alters a byte of it.

The image of the module's configuration flash:
  $000000  the bitstream, as ecppack wrote it
  ...      $FF
  $100000  lide.rom, 32,768 bytes, unchanged
  $108000  a notice in plain text: what the 32,768 bytes are, their licence, where their source is
  ...      $FF up to $110000
  $110000  only with --pattern, for bench test 0c (docs/PLAN.md, "A7, step by step"): a test pattern of
           64 KB.  32 bytes of header: "B64PAT01", the number of bytes behind the header, a tag that names
           the image, the CRC-32 of those bytes, the CRC-32 of the header's first 20 bytes, 8 bytes of
           zero (the numbers with their most significant byte first); then pseudo-random bytes.

usage:
  mkflash.py --bit design.bit --rom lide.rom -o flash.bin     the whole image, from address 0
  mkflash.py --rom lide.rom --slot -o lide_slot.bin           the 64 KB at $100000 alone (icesprog -o 0x100000)
  mkflash.py --bit design.bit [--rom lide.rom] --pattern 0C0D0001 -o flash.bin   with the test pattern
  mkflash.py --check flash.bin                                says what an image holds
  mkflash.py --self-test
"""
import argparse, hashlib, struct, sys, zlib

ROM_AT = 0x100000
ROM_LEN = 0x8000
SLOT_LEN = 0x10000
PAT_AT = 0x110000
PAT_MAX = SLOT_LEN - 32
KNOWN = {"e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37": "Release-40.12"}
NOTICE = """lide.rom, {release}: the ROM of lide.device, an IDE driver for the Amiga,
by Matt Harlum (LIV2) and its contributors; its source holds the copyright notices.
The 32,768 bytes before this notice are that file, unchanged. SHA-256:
{sha}
It is free software under the GNU General Public License, version 2 only.
It comes with ABSOLUTELY NO WARRANTY. The licence's text is the file COPYING
that is passed on with this image. The complete source code is at
https://github.com/LIV2/lide.device (tag {release}).
The rest of this image is a separate work and not part of lide.device.
"""


def slot(rom, any_rom=False):
    if len(rom) != ROM_LEN:
        raise ValueError("the ROM has %d bytes, not 32,768" % len(rom))
    if rom[:4] != b"LIV2" or rom[-4:] != b"LIDE":
        raise ValueError("the ROM does not begin with LIV2 and end with LIDE")
    sha = hashlib.sha256(rom).hexdigest()
    if sha not in KNOWN and not any_rom:
        raise ValueError("the ROM is not a release this program knows (SHA-256 %s); --any-rom takes it" % sha)
    text = NOTICE.format(release=KNOWN.get(sha, "a release not known to mkflash"), sha=sha).encode("ascii")
    out = rom + text
    return out + b"\xff" * (SLOT_LEN - len(out))


def pattern(tag, nbytes=PAT_MAX):
    """The 64 KB of the test pattern: the header, nbytes pseudo-random bytes (xorshift, started by the tag)."""
    if not 1 <= nbytes <= PAT_MAX:
        raise ValueError("the pattern has 1 to %d bytes" % PAT_MAX)
    x, body = (tag ^ 0x9E3779B9) & 0xFFFFFFFF or 1, bytearray()
    while len(body) < nbytes:
        x ^= (x << 13) & 0xFFFFFFFF
        x ^= x >> 17
        x ^= (x << 5) & 0xFFFFFFFF
        body += struct.pack(">I", x)
    body = bytes(body[:nbytes])
    head = b"B64PAT01" + struct.pack(">III", nbytes, tag & 0xFFFFFFFF, zlib.crc32(body))
    out = head + struct.pack(">I", zlib.crc32(head)) + bytes(8) + body
    return out + b"\xff" * (SLOT_LEN - len(out))


def image(bit, rom, any_rom=False, tag=None, nbytes=PAT_MAX):
    if len(bit) > ROM_AT:
        raise ValueError("the bitstream has %d bytes and reaches the ROM's place at $%X" % (len(bit), ROM_AT))
    out = bit + b"\xff" * (ROM_AT - len(bit)) + (slot(rom, any_rom) if rom is not None else b"")
    if tag is not None:
        out += b"\xff" * (PAT_AT - len(out)) + pattern(tag, nbytes)
    return out


def check_pattern(img):
    p = img[PAT_AT:PAT_AT + SLOT_LEN]
    if p[:8] != b"B64PAT01":
        return "no pattern"
    n, tag, crc, hcrc = struct.unpack(">IIII", p[8:24])
    if hcrc != zlib.crc32(p[:20]) or not 1 <= n <= PAT_MAX or len(p) < 32 + n:
        return "pattern at $%X with a WRONG header" % PAT_AT
    return "pattern at $%X, tag %08X, %d bytes, CRC-32 $%08X%s" % (
        PAT_AT, tag, n, crc, "" if zlib.crc32(p[32:32 + n]) == crc else " (WRONG)")


def check(img):
    return check_rom(img) + "; " + check_pattern(img)


def check_rom(img):
    if len(img) < ROM_AT + SLOT_LEN:
        return "no ROM: the image ends at $%X" % len(img)
    rom = img[ROM_AT:ROM_AT + ROM_LEN]
    if rom[:4] != b"LIV2" or rom[-4:] != b"LIDE":
        return "no ROM at $%X" % ROM_AT
    sha = hashlib.sha256(rom).hexdigest()
    end = ROM_AT
    while end > 0 and img[end - 1] == 0xFF:
        end -= 1
    notice = img[ROM_AT + ROM_LEN:ROM_AT + SLOT_LEN].rstrip(b"\xff")
    return "bitstream up to $%X; lide.rom at $%X, %s, CRC-32 $%08X, SHA-256 %s; notice %d bytes%s" % (
        end, ROM_AT, KNOWN.get(sha, "not a known release"), zlib.crc32(rom), sha, len(notice),
        "" if sha.encode() in notice and b"General Public License" in notice else " (WRONG)")


def self_test():
    rom = bytearray(b"\x5a" * ROM_LEN)
    rom[:4] = b"LIV2"
    rom[-4:] = b"LIDE"
    rom = bytes(rom)
    bit = bytes(range(256)) * 1700
    n = 0

    def ok(cond, what):
        nonlocal n
        n += 1
        if not cond:
            print("mkflash self-test: FAIL:", what)
            sys.exit(1)

    img = image(bit, rom, any_rom=True)
    ok(len(img) == ROM_AT + SLOT_LEN, "the image's length")
    ok(img[:len(bit)] == bit, "the bitstream is unchanged")
    ok(set(img[len(bit):ROM_AT]) == {0xFF}, "the gap is $FF")
    ok(img[ROM_AT:ROM_AT + ROM_LEN] == rom, "the ROM is unchanged at $100000")
    ok(b"version 2 only" in img[ROM_AT + ROM_LEN:], "the notice follows it")
    ok(hashlib.sha256(rom).hexdigest().encode() in img[ROM_AT + ROM_LEN:], "the notice names the digest")
    ok("WRONG" not in check(img) and "lide.rom at $100000" in check(img), "the check reads it back")
    ok(check(bit).startswith("no ROM"), "an image without the ROM is seen")
    ok(slot(rom, True) == img[ROM_AT:], "the slot alone is the same bytes")
    for bad, what in ((rom[:-1], "a short ROM"), (b"XXXX" + rom[4:], "a ROM without LIV2"), (rom, "an unknown ROM")):
        try:
            slot(bad)
            ok(False, what + " is refused")
        except ValueError:
            ok(True, what)
    try:
        image(b"\0" * (ROM_AT + 1), rom, True)
        ok(False, "a bitstream that is too long is refused")
    except ValueError:
        ok(True, "long")
    ok(check(img).endswith("no pattern"), "an image without the pattern is seen")
    pimg = image(bit, rom, any_rom=True, tag=0x0C0D0001)
    ok(pimg[:len(img)] == img and len(pimg) == PAT_AT + SLOT_LEN, "the pattern comes behind the ROM's 64 KB")
    ok("tag 0C0D0001, 65504 bytes" in check(pimg) and "WRONG" not in check(pimg), "the check reads the pattern back")
    ok(pimg[PAT_AT + 32:PAT_AT + 36] != pimg[PAT_AT + 36:PAT_AT + 40], "the pattern's bytes change")
    ok(pattern(1) != pattern(2) and pattern(7) == pattern(7), "another tag is another pattern")
    hurt = bytearray(pimg)
    hurt[PAT_AT + 5000] ^= 0x10
    ok(check(bytes(hurt)).endswith("(WRONG)"), "one wrong bit in the pattern is seen")
    hurt = bytearray(pimg)
    hurt[PAT_AT + 9] ^= 1
    ok("WRONG header" in check(bytes(hurt)), "a wrong header is seen")
    only = image(bit, None, tag=5, nbytes=100)
    ok(check(only).startswith("no ROM at") and "tag 00000005, 100 bytes" in check(only), "a pattern without the ROM")
    ok(set(only[len(bit):PAT_AT]) == {0xFF} and set(only[PAT_AT + 132:]) == {0xFF}, "and $FF around it")
    print("mkflash self-test: PASS %d checks" % n)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--bit"), ap.add_argument("--rom"), ap.add_argument("-o", "--out")
    ap.add_argument("--slot", action="store_true"), ap.add_argument("--any-rom", action="store_true")
    ap.add_argument("--check"), ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--pattern", metavar="TAG", help="add the test pattern of bench test 0c; TAG: 8 hex digits")
    ap.add_argument("--pattern-bytes", type=int, default=PAT_MAX)
    a = ap.parse_args()
    if a.self_test:
        return self_test()
    if a.check:
        print(check(open(a.check, "rb").read()))
        return
    if not a.out or (not a.rom and not a.pattern) or (not a.slot and not a.bit):
        ap.error("-o is needed, --rom or --pattern, and --bit or --slot")
    try:
        rom = open(a.rom, "rb").read() if a.rom else None
        tag = int(a.pattern, 16) if a.pattern else None
        out = image(b"" if a.slot else open(a.bit, "rb").read(), rom, a.any_rom, tag, a.pattern_bytes)
    except ValueError as e:
        sys.exit("mkflash: " + str(e))
    what = check(out)
    if a.slot:                                   # what lies from $100000 on, alone
        out = out[ROM_AT:]
    open(a.out, "wb").write(out)
    print("mkflash: %s, %d bytes; %s%s" % (a.out, len(out), "for $%X: " % ROM_AT if a.slot else "", what))


if __name__ == "__main__":
    main()
