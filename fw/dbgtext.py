#!/usr/bin/env python3
"""dbgtext.py OUT.hex [ide]: the text table of the debug channel (rtl/adapter/b64_dbg.v); with `ide`, the
table of a build with the IDE board (B64_IDE), whose S line has that board's items at its end.

Written for this project.  1,024 words of 16 bits, one block RAM.  A word is
  0x0000                        the end of a piece of text
  0x00cc                        the character cc
  0x8000 | n << 12 | s << 8 | f field f: skip s hexadecimal digits from the top of its 32 bits, then
                                print n (0 means 8); fields 28 to 31 are a single character each
The pieces start at fixed places, which b64_dbg.v knows.  The fields are listed there and below.
docs/ADAPTER_SPEC.md section 15.1 says what every item means."""
import re, sys
COUNTS = 'rd wr cia iack berr cut pf rst ri qf bg lost ref sdr aerr cfg'.split()
F = {'t': (16, 0, 4), 'id': (16, 4, 4), 'col': (17, 0, 4), 'pra': (17, 4, 2), 'vec': (17, 6, 2), 'pc': (18, 0, 8),
     'last': (19, 0, 6), 'flt': (23, 0, 6), 'age': (24, 0, 3), 'gap': (24, 3, 3), 'len': (24, 6, 2),
     'addr': (25, 0, 6), 'fc': (25, 6, 1), 'lvl': (25, 7, 1), 'data': (26, 0, 4),
     'iob': (22, 4, 2), 'b': (22, 6, 2), 'idf': (27, 0, 1), 'idb': (27, 1, 2), 'idc': (27, 3, 2), 'ids': (27, 5, 2),
     'ida': (27, 7, 1), 'RW': (28, 0, 1), 'DS': (29, 0, 1), 'HOW': (30, 0, 1), 'TR': (31, 0, 1)}
for w, names in ((20, 'lock slip run halt rst hlt br bgk'), (21, 'cfgin ipl own ac map sd late'), (22, 'z2 z2b z2s io')):
    for i, n in enumerate(names.split()): F[n] = (w, i, 1)
for i, n in enumerate(COUNTS): F['#' + n] = (i, 2, 6)

S = ('S t={t} id={id} b={b} lock={lock} slip={slip} run={run} halt={halt} rst={rst} hlt={hlt} br={br} bgk={bgk} cfg={cfgin} '
     'ipl={ipl} own={own} z2={z2}:{z2b}:{z2s} io={io}:{iob} ac={ac} map={map} sd={sd} late={late} col={col} pra={pra} '
     'pc={pc} last={last} flt={flt} vec={vec} tr={TR}\r\n')
C = 'C ' + ' '.join('%s={#%s}' % (n, n) for n in COUNTS) + '\r\n'
PIECES = {0: '\r\ncr68020 adapter id={id} b={b}  commands: s status, d last 64 cycles, D all 512, r run trace, c clear counts\r\n',
          128: S + C, 704: 'T reason={TR} t={t}\r\n',
          768: '{age} g={gap} n={len} {RW} {DS} {addr} {data} f={fc} i={lvl} {HOW}\r\n', 896: 'T end\r\n'}

# the IDE board: ide = flags (8 the ROM is there, 4 configured, 2 a card, 1 the card is starting) : base,
# cmd = the last command, sdc = (revision 12, b64_sdc.v) with a card: $10 four data lines in use, plus the fast
# clock's sampling point; without one: where the card's start-up stopped; plus $80 a read failed, $40 a write,
# $20 a wait; sp = 8 the fast clock in use, 4 high speed, 2 the fast clock given up, 1 the card's own mode
S_IDE = S[:-2] + ' ide={idf}:{idb} cmd={idc} sdc={ids} sp={ida}\r\n'

if __name__ == '__main__':
    if sys.argv[2:] == ['ide']: PIECES[128] = S_IDE + C
    rom = [None] * 1024
    for base, text in PIECES.items():
        w = []
        for m in re.finditer(r'\{([^}]+)\}|([\s\S])', text):
            if m.group(1):
                f, s, n = F[m.group(1)]; w.append(0x8000 | (n & 7) << 12 | s << 8 | f)
            else: w.append(ord(m.group(2)))
        w.append(0)
        for i, x in enumerate(w):
            assert rom[base + i] is None, 'the piece at %d runs into the next one' % base
            rom[base + i] = x
    open(sys.argv[1], 'w').write(''.join('%04x\n' % (x or 0) for x in rom))
