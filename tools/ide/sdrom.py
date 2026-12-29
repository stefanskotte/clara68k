#!/usr/bin/env python3
"""tools/ide/sdrom.py: the card side's program (rtl/adapter/b64_sdspi.v, docs/IDE_SPEC.md section 7).

The card's side is a bit engine, a few registers and a table of 36-bit words in one block RAM; this script
holds the table as a program and writes it into b64_sdspi.v, between the two marker lines.

    python3 tools/ide/sdrom.py            write the table into rtl/adapter/b64_sdspi.v
    python3 tools/ide/sdrom.py --check    fail if the table in the file is not this program's
    python3 tools/ide/sdrom.py --list     print the program, a word a line

A word: [8:0] where to go, or (a word that does not branch) a constant; [14:9] the condition; [15] its
inverse; [18:16] the byte to send (0: none); [19] the byte is a block's (repeated to the block's end);
[25:20] what to do when the word is over; [26] the card is let go as the word begins, [27] selected;
[28] the time-out is set, [30:29] to which time; [31] the counter is counted up when the word is over;
[32] the command check sum is cleared as the word begins.
A word is over when its byte has been sent and taken (at once, without a byte); then its condition is
looked at, with the byte that came.
"""
import re, sys, os

COND = ['true', 'rx7', 'rxFF', 'rxFE', 'rx00', 'rx01', 'rxAA', 'rx2', 'rx71z', 'rxlo1', 'wresp', 'rxtok', 'r1wait',
        'tokwait', 'cnt15', 'tmo0', 'tries2', 'ccs', 'bok', 'szok', 'sh0', 'sec31', 'sec0', 'kq0', 'kq15', 'rowdone',
        'elast', 'req', 'kind0', 'kind1', 'sess0', 'sess1', 'sess2', 'wfail', 'canfb', 'f1', 'f2', 'f3', 'f4', 'f5', 'f6']
OPS = ['none', 'dead', 'cntld', 'triesinc', 'v2set', 'crconset', 'ccs0', 'ccsrx', 'blk', 'cap0', 'size1', 'shl', 'hs0',
       'srchinit', 'fast1', 'kqinc', 'rlinc', 'rl0', 'found', 'enext', 'started', 'accept', 'ack', 'err', 'sess',
       'closed', 'fastr', 'fastw', 'crcstart', 'cen0', 'crcsh', 'bokset', 'bok0', 'bok1', 'again', 'recov', 'rend', 'cnt0']
SRC = {'ff': 1, 'imm': 2, 'lba': 3, 'crc7': 4, 'data': 5, 'crc16': 6, 'hcs': 7}
T_INIT, T_RD, T_WR = 0, 1, 2
OPS_IMM = ('dead', 'cntld', 'blk', 'err', 'sess', 'crcstart')
# the bits of `err`'s constant
E_RD, E_WR, E_TO, E_BYTO, E_ACK, E_WFAIL, E_FIRST = 1, 2, 4, 8, 16, 32, 64

prog = []          # (label or None, dict)
_n = [0]
def uniq(s):
    _n[0] += 1
    return '%s_%d' % (s, _n[0])
def lab(name):
    prog.append((name, None))
def w(send=None, imm=None, rep=0, op='none', br=None, cshi=0, cslo=0, tld=None, cinc=0, c7=0):
    assert not (imm is not None and br is not None), 'a word with a constant cannot branch'
    assert (op in OPS_IMM) == (imm is not None and send not in ('imm', 'lba')) or send in ('imm', 'lba'), (op, imm, send)
    prog.append((None, dict(send=send, imm=imm, rep=rep, op=op, br=br, cshi=cshi, cslo=cslo, tld=tld, cinc=cinc, c7=c7)))

def cmd(n, args=(0, 0, 0, 0), stream=False, lba=False, hcs=False):
    """a command and its answer byte (which is the byte the next word sees)"""
    if not stream:
        w(send='ff', cshi=1)                       # a byte with the card let go, a byte with it selected
        w(send='ff', cslo=1)
    w(send='imm', imm=0x40 | n, c7=1)
    for i in range(4):
        if lba: w(send='lba', imm=i)
        elif hcs and i == 0: w(send='hcs')
        else: w(send='imm', imm=args[i])
    w(send='crc7')
    if stream: w(send='ff')                        # inside a stream a byte that is not looked at comes first
    w(op='cnt0')
    r = uniq('r1'); lab(r)
    w(send='ff', cinc=1, br=('r1wait', r))         # up to 16 bytes for the answer

def rdblock():
    """a block from the card: its start, its bytes, its check sum; `bok` says how it went"""
    t, b, f, e = uniq('tok'), uniq('blk'), uniq('nocrc'), uniq('end')
    w(op='cnt0')
    lab(t); w(send='ff', cinc=1, br=('tokwait', t))
    w(br=('rxFE', b))
    w(op='bok0', br=e)
    lab(b); w(op='crcstart', imm=0)
    w(send='ff', rep=1)
    w(br=('f1', f))
    w(send='ff')
    w(send='ff', op='bokset', br=e)
    lab(f); w(op='bok1')
    lab(e)

def flush():
    """bytes at the start-up rate until 15 in a row are $FF (or the time is up)"""
    l, z, o = uniq('fl'), uniq('flz'), uniq('flo')
    w(op='cnt0')
    lab(l); w(send='ff', br=('!rxFF', z))
    w(br=('tmo0', o))
    w(cinc=1, br=('!cnt15', l))
    w(br=o)
    lab(z); w(op='cnt0', br=('!tmo0', l))
    lab(o)

def rest0():
    """the card brought to rest when no stream is open (the start-up's reads)"""
    w(op='recov', tld=T_WR)
    flush()
    w(send='ff', cshi=1)
    w(op='rend')

def dead(n):
    w(op='dead', imm=n)

# ------------------------------------------------------------------ the start-up
lab('pwr'); w(br=('!tmo0', 'pwr'))
w(op='cntld', imm=6)
lab('dummy'); w(send='ff', cinc=1, br=('!cnt15', 'dummy'))            # ten bytes with the card not selected
lab('c0'); cmd(0)
w(br=('rx01', 'c8'))
w(op='triesinc', br=('!tries2', 'c0'))
dead(2)
lab('c8'); cmd(8, (0, 0, 1, 0xAA))
w(tld=T_INIT, br=('rx7', 'dead3'))
w(op='v2set', br=('rx2', 'c59'))                                        # "illegal command": a card of the first version
w(send='ff'); w(send='ff')
w(send='ff', br=('!rxlo1', 'dead4'))                                   # the last two of the four bytes must come back
w(send='ff', br=('!rxAA', 'dead4'))
lab('c59'); cmd(59, (0, 0, 0, 1))
w(op='crconset')                                                       # check sums on, if the card will
lab('a55'); cmd(55)
w(br=('!rx71z', 'dead5'))
cmd(41, hcs=True)
w(br=('rx00', 'c58'))
w(br=('!rx01', 'dead6'))
w(br=('tmo0', 'dead6'))
w(br='a55')
lab('c58'); cmd(58)
w(op='ccs0', br=('!rx00', 'c16'))
w(send='ff', op='ccsrx')                                               # the first byte of the OCR register
w(send='ff'); w(send='ff'); w(send='ff')
w(br=('ccs', 'c9'))
lab('c16'); cmd(16, (0, 0, 2, 0))
w(br=('!rx00', 'dead9'))
lab('c9'); cmd(9)
w(op='blk', imm=8, tld=T_RD)                                           # 16 bytes, kept for the size
w(br=('!rx00', 'dead10'))
rdblock()
w(op='cap0', br=('!bok', 'dead11'))
w(op='size1', br=('!szok', 'dead12'))
lab('sz'); w(br=('sh0', 'sze'))
w(br=('sec31', 'dead13'))
w(op='shl', br='sz')
lab('sze'); w(br=('sec0', 'dead13'))
cmd(6, (0x80, 0xFF, 0xFF, 0xF1))                                       # the switch to high speed
w(op='blk', imm=1, tld=T_RD)                                           # 64 bytes of status
w(br=('!rx00', 'ygo'))                                                 # a card without the command
rdblock()
w(br=('bok', 'ygo'))
w(op='hs0'); rest0()
# the search for the fast clock's sampling point
lab('ygo'); w(op='srchinit')
lab('ypt'); w(op='fast1', br=('kq0', 'yc10'))
cmd(9); w(br='yr')
lab('yc10'); cmd(10)
lab('yr'); w(op='blk', imm=0, tld=T_RD)
w(br=('!rx00', 'ybad'))
rdblock()
w(br=('!bok', 'ybad'))
w(op='kqinc', br=('!kq15', 'ypt'))
w(op='rlinc', br=('!rowdone', 'ynx'))                                   # a right point; the last of a row that is long enough:
w(op='found', br='yf2')                                                # the row's middle is the point
lab('ybad'); rest0()
w(op='rl0')
lab('ynx'); w(op='enext', br=('!elast', 'ypt'))
lab('yf2'); w(op='started')
# ------------------------------------------------------------------ the disk's requests
lab('idle'); w(br=('!req', 'idle'))
w(op='accept')
w(br=('kind0', 'rd'))
w(br=('kind1', 'wr'))
# kind 2: the end of a stream
w(tld=T_WR, br=('sess0', 'ackok'))
w(br=('f3', 'clx'))
w(br=('sess1', 'cl12'))
w(br=('wfail', 'cl12'))
w(send='imm', imm=0xFD)                                                # the stop token of a write stream
w(send='ff')
w(br='clw')
lab('cl12'); cmd(12, stream=True)
w(send='ff')
lab('clw'); w(send='ff', br=('rx00', 'clwb'))                          # the card holds its output low while it is busy
w(br='cld')
lab('clwb'); w(br=('!tmo0', 'clw'))
w(br=('!sess2', 'cle'))                                                # still busy: the write did not end
w(op='err', imm=E_TO)
w(br='cle')
lab('cld'); w(br=('!sess2', 'cle'))
w(br=('f4', 'cle'))
cmd(13)                                                                # after a write stream: the card's status, two bytes
w(br=('f6', 'clsw'))
w(br=('f5', 'cls2'))
w(br=('rx7', 'clst'))
w(br=('!rx00', 'clsw'))
lab('cls2'); w(send='ff', br=('f5', 'cle'))
w(br=('rx00', 'cle'))
lab('clsw'); w(op='err', imm=E_WR | E_FIRST)
w(br='cle')
lab('clst'); w(op='err', imm=E_TO | E_FIRST)
lab('cle'); w(send='ff', cshi=1)
w(op='closed', br='idle')
lab('clx'); w(cshi=1)
w(op='closed', br='idle')
lab('ackok'); w(op='ack', br='idle')
# kind 0: a sector from the card
lab('rd'); w(op='blk', imm=6, tld=T_RD)
w(br=('!sess0', 'rdt'))
w(op='fastr')
cmd(18, lba=True)
w(br=('rx00', 'rds'))
w(br=('canfb', 'again'))
w(cshi=1)
w(op='err', imm=E_RD | E_ACK)
w(br='idle')
lab('rds'); w(op='sess', imm=1)
lab('rdt'); rdblock()
w(br=('!bok', 'rdf'))
w(op='ack', br='idle')
lab('rdf'); w(br=('canfb', 'again'))
w(op='err', imm=E_BYTO | E_ACK)
w(br='idle')
# kind 1: a sector to the card
lab('wr'); w(tld=T_WR, br=('!sess0', 'wrd'))
w(op='fastw')
cmd(25, lba=True)
w(br=('rx00', 'wrs'))
w(br=('canfb', 'again'))
w(cshi=1)
w(op='err', imm=E_WR | E_ACK)
w(br='idle')
lab('wrs'); w(op='sess', imm=2)
w(send='ff')
lab('wrd'); w(send='imm', imm=0xFC)
w(op='crcstart', imm=1)
w(send='data', rep=1)
w(op='cen0')
w(send='crc16')
w(op='crcsh')
w(send='crc16')
w(op='cntld', imm=7)
lab('wrp'); w(send='ff', br=('wresp', 'wra'))                           # the card's answer to the block: xxx0sss1
w(cinc=1, br=('!cnt15', 'wrp'))
w(br=('canfb', 'again'))
w(op='err', imm=E_WFAIL | E_TO)
w(br='wrb')
lab('wra'); w(br=('rxtok', 'wrb'))                                     # sss 010: taken
w(br=('canfb', 'again'))
w(op='err', imm=E_WFAIL | E_WR)
lab('wrb'); w(send='ff', br=('f2', 'wrk'))
w(br=('!rx00', 'wrk'))
w(br=('!tmo0', 'wrb'))
w(br=('canfb', 'again'))
w(op='err', imm=E_WFAIL | E_TO | E_ACK)
w(br='idle')
lab('wrk'); w(op='ack', br='idle')
# something went wrong at the fast clock: never again; the card is brought to rest at the start-up rate and the
# request, which still stands, is taken anew at the slow clock
lab('again'); w(op='again')
w(op='recov', tld=T_WR)
w(br=('sess1', 'rec12'))
w(br=('sess0', 'recf'))
flush()
w(send='imm', imm=0xFD)
flush()
lab('rec12'); cmd(12, stream=True)
lab('recf'); flush()
w(send='ff', cshi=1)
w(op='rend', br='idle')
# where the start-up stops (the number is shown on the debug line)
for n in (3, 4, 5, 6, 9, 10, 11, 12, 13):
    lab('dead%d' % n); dead(n)

def assemble():
    labels, n = {}, 0
    for l, d in prog:
        if d is None:
            assert l not in labels, l
            labels[l] = n
        else: n += 1
    assert n <= 512, n
    words, text = [], []
    names = {v: k for k, v in labels.items()}
    for l, d in prog:
        if d is None: continue
        x = 0
        if d['br'] is not None:
            c, t = ('true', d['br']) if isinstance(d['br'], str) else d['br']
            inv = c.startswith('!'); c = c.lstrip('!')
            x |= labels[t] | COND.index(c) << 9 | (1 if inv else 0) << 15
        else:
            x |= (d['imm'] or 0) | 1 << 15
        if d['send']: x |= SRC[d['send']] << 16
        x |= d['rep'] << 19 | OPS.index(d['op']) << 20 | d['cshi'] << 26 | d['cslo'] << 27
        if d['tld'] is not None: x |= 1 << 28 | d['tld'] << 29
        x |= d['cinc'] << 31 | d['c7'] << 32
        i = len(words)
        words.append(x)
        text.append('%3d %-8s %09X  %s' % (i, names.get(i, ''), x, ' '.join('%s=%s' % (k, v) for k, v in d.items() if v not in (None, 0, 'none'))))
    return words, text

BEGIN = '    // ---- the program (made by tools/ide/sdrom.py: do not edit) begin\n'
END = '    // ---- the program end\n'
def block(words):
    s = BEGIN
    s += "    localparam integer UN = %d;                 // words in use\n" % len(words)
    s += "    integer ui;\n    initial begin\n        for (ui = 0; ui < 512; ui = ui + 1) urom[ui] = 36'h001108000;      // (not used: the start-up stops)\n"
    for i in range(0, len(words), 4):
        s += '        ' + ' '.join("urom[%d] = 36'h%09X;" % (i + j, x) for j, x in enumerate(words[i:i + 4])) + '\n'
    s += '    end\n' + END
    return s

if __name__ == '__main__':
    words, text = assemble()
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'rtl', 'adapter', 'b64_sdspi.v')
    if '--list' in sys.argv:
        print('\n'.join(text)); sys.exit(0)
    src = open(path).read()
    a, b = src.index(BEGIN), src.index(END) + len(END)
    new = src[:a] + block(words) + src[b:]
    if '--check' in sys.argv:
        if new != src: sys.exit('rtl/adapter/b64_sdspi.v does not hold the program of tools/ide/sdrom.py')
        print('sdrom: the table in b64_sdspi.v is the program of tools/ide/sdrom.py (%d words)' % len(words))
    else:
        open(path, 'w').write(new)
        print('sdrom: %d words written' % len(words))
