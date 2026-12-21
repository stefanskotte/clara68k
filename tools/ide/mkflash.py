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

usage:
  mkflash.py --bit design.bit --rom lide.rom -o flash.bin     the whole image, from address 0
  mkflash.py --rom lide.rom --slot -o lide_slot.bin           the 64 KB at $100000 alone (icesprog -o 0x100000)
  mkflash.py --check flash.bin                                says what an image holds
  mkflash.py --self-test
"""
import argparse, hashlib, sys, zlib

ROM_AT = 0x100000
ROM_LEN = 0x8000
SLOT_LEN = 0x10000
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


def image(bit, rom, any_rom=False):
    if len(bit) > ROM_AT:
        raise ValueError("the bitstream has %d bytes and reaches the ROM's place at $%X" % (len(bit), ROM_AT))
    return bit + b"\xff" * (ROM_AT - len(bit)) + slot(rom, any_rom)


def check(img):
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
    print("mkflash self-test: PASS %d checks" % n)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--bit"), ap.add_argument("--rom"), ap.add_argument("-o", "--out")
    ap.add_argument("--slot", action="store_true"), ap.add_argument("--any-rom", action="store_true")
    ap.add_argument("--check"), ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args()
    if a.self_test:
        return self_test()
    if a.check:
        print(check(open(a.check, "rb").read()))
        return
    if not a.rom or not a.out or (not a.slot and not a.bit):
        ap.error("--rom and -o are needed, and --bit or --slot")
    try:
        rom = open(a.rom, "rb").read()
        out = slot(rom, a.any_rom) if a.slot else image(open(a.bit, "rb").read(), rom, a.any_rom)
    except ValueError as e:
        sys.exit("mkflash: " + str(e))
    open(a.out, "wb").write(out)
    print("mkflash: %s, %d bytes; %s" % (a.out, len(out), "the slot for $%X" % ROM_AT if a.slot else check(out)))


if __name__ == "__main__":
    main()
