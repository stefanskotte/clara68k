#!/usr/bin/env python3
"""tools/ide/sdprog.py: the card side's program (rtl/adapter/b64_sdc.v, docs/IDE_SPEC.md sections 7 and 7A).

The card's side is a bit engine, a few registers and a table of 36-bit words in two block RAMs; this script
holds the table as a program and writes it into b64_sdc.v, between the two marker lines.  The program has two
parts: the card's own mode (one data line or four; labels that begin with q) and SPI mode, which is the
program of tools/ide/sdrom.py (revision 9 to 11, b64_sdspi.v) and is the last way back.

    python3 tools/ide/sdprog.py            write the table into rtl/adapter/b64_sdc.v
    python3 tools/ide/sdprog.py --check    fail if the table in the file is not this program's
    python3 tools/ide/sdprog.py --list     print the program, a word a line

A word: [9:0] where to go, or (a word that does not branch) a constant; [15:10] the condition; [16] its
inverse; [19:17] the byte to send (0: no unit); [20] the unit is a block's byte (repeated to the block's end);
[26:21] what to do when the word is over; [27] (SPI) the card is let go as the word begins, [28] selected;
[30:29] a time-out is set (1 the start-up's, 2 a block's, 3 a busy card's); [31] the counter is counted up
when the word is over; [32] the command check sum is cleared as the word begins; [33] the unit is on the
data lines (the card's own mode; 0: the command line); [35:34] the unit's length: 0 a byte (on four data
lines two half bytes), 1 one bit, 2 seven bits, 3 eight clocks with every line taken (check sums, waiting).
A word is over when its unit has been sent and taken (at once, without a unit); then its condition is
looked at, with what came.
"""
import sys, os

COND = ['true', 'rx7', 'rxFF', 'rxFE', 'rx00', 'rx01', 'rxAA', 'rx2', 'rx71z', 'rxlo1', 'wresp', 'rxtok', 'r1wait',
        'tokwait', 'cnt15', 'tmo0', 'tries2', 'ccs', 'bok', 'szok', 'sh0', 'sec31', 'sec0', 'kq0', 'kq15', 'rowdone',
        'elast', 'req', 'kind0', 'kind1', 'sess0', 'sess1', 'sess2', 'wfail', 'canfb', 'f1', 'f2', 'f3', 'f4', 'f5', 'f6',
        # the card's own mode
        'c7ok', 'rxb0', 'answ', 'dwait', 'tok', 'tokcrc', 'w4', 'retry', 'ssr4', 'ste', 'stt', 'rdy', 'werr',
        'wasf', 'fk4', 'ftok', 'own']
OPS = ['none', 'dead', 'cntld', 'triesinc', 'v2set', 'crconset', 'ccs0', 'ccsrx', 'blk', 'cap0', 'size1', 'shl', 'hs0',
       'srchinit', 'fast1', 'kqinc', 'rlinc', 'rl0', 'found', 'enext', 'started', 'accept', 'ack', 'err', 'sess',
       'closed', 'fastr', 'fastw', 'crcstart', 'cen0', 'bokset', 'bok0', 'bok1', 'again', 'recov', 'rend', 'cnt0',
       # the card's own mode
       'spi1', 'w4', 'rcah', 'rcal', 'slow', 'retry', 'kqld', 'v2', 'r1a', 'r1b', 'r1c', 'r7a', 'r7b', 'ocr', 'ste',
       'werr1']
SRC = {'ff': 1, 'imm': 2, 'lba': 3, 'crc7': 4, 'data': 5, 'crc16': 6, 'hcs': 7}
T_INIT, T_RD, T_WR = 1, 2, 3
OPS_IMM = ('dead', 'cntld', 'blk', 'err', 'sess', 'crcstart', 'w4', 'retry', 'kqld', 'v2', 'ste')
UL_BIT, UL_7, UL_ALL = 1, 2, 3
# the bits of `err`'s constant
E_RD, E_WR, E_TO, E_BYTO, E_ACK, E_WFAIL, E_FIRST = 1, 2, 4, 8, 16, 32, 64
# the bits of `blk`'s constant, above the length (0 16 bytes, 1 64, 2 512)
B_SEC, B_CAP, B_HS, B_SSR = 4, 8, 16, 32

prog = []          # (label or None, dict)
_n = [0]
def uniq(s):
    _n[0] += 1
    return '%s_%d' % (s, _n[0])
def lab(name):
    prog.append((name, None))
def w(send=None, imm=None, rep=0, op='none', br=None, cshi=0, cslo=0, tld=None, cinc=0, c7=0, ln=0, ul=0):
    assert not (imm is not None and br is not None), 'a word with a constant cannot branch'
    assert (op in OPS_IMM) == (imm is not None and send not in ('imm', 'lba')) or send in ('imm', 'lba'), (op, imm, send)
    prog.append((None, dict(send=send, imm=imm, rep=rep, op=op, br=br, cshi=cshi, cslo=cslo, tld=tld, cinc=cinc, c7=c7, ln=ln, ul=ul)))

# =================================================================== the card's own mode
def qcmd(n, args=(0, 0, 0, 0), lba=False, rca=False, hcs=False):
    """a command on the command line: 48 bits"""
    w(send='imm', imm=0x40 | n, c7=1)
    for i in range(4):
        if lba: w(send='lba', imm=i)
        elif rca and i < 2: w(send='lba', imm=4 + i)
        elif hcs and i == 0: w(send='hcs')
        else: w(send='imm', imm=args[i])
    w(send='crc7')

def qans(noans, bad=None, b=(None, None, None, None), chk=True):
    """an answer of 48 bits.  noans: where to go when none comes in 255 clocks; bad: when its check sum is
    wrong; b: what is done with each of the four bytes behind the first (never a branch: an answer is always
    taken to its end)"""
    l = uniq('qa')
    w(op='cnt0')
    lab(l); w(send='ff', ul=UL_BIT, cinc=1, br=('answ', l))
    w(br=('rxb0', noans))
    w(send='ff', ul=UL_7, c7=1)
    for k in b: w(send='ff', **(k or {}))
    w(send='ff')                                   # the check sum and the end bit
    if chk: w(br=('!c7ok', bad or noans))
    w(send='ff')                                   # eight clocks more

def qans2(noans, cap=False):
    """an answer of 136 bits: its first byte, then 16 bytes with a check sum of their own"""
    l = uniq('qa')
    w(op='cnt0')
    lab(l); w(send='ff', ul=UL_BIT, cinc=1, br=('answ', l))
    w(br=('rxb0', noans))
    w(send='ff', ul=UL_7)
    w(op='blk', imm=B_CAP if cap else 0)
    w(send='ff', rep=1, c7=1)
    w(br=('!c7ok', noans))
    w(send='ff')

def qtake():
    """whatever comes on the command line in the next 48 clocks or so, not looked at"""
    l = uniq('qt')
    w(op='cnt0')
    lab(l); w(send='ff', ul=UL_BIT, cinc=1, br=('answ', l))
    w(send='ff', ul=UL_7)
    for i in range(5): w(send='ff')
    w(send='ff')

def qblock():
    """a block on the data lines: its start (the time-out must be set), its bytes, each line's check sum, its
    end bit; `bok` says how it went"""
    l, b, e = uniq('qd'), uniq('qb'), uniq('qe')
    lab(l); w(send='ff', ln=1, ul=UL_BIT, br=('dwait', l))
    w(br=('!rxb0', b))
    w(op='bok0', br=e)
    lab(b); w(op='crcstart', imm=0)
    w(send='ff', ln=1, rep=1)
    w(send='ff', ln=1, ul=UL_ALL)
    w(send='ff', ln=1, ul=UL_ALL, op='bokset')
    w(send='ff', ln=1, ul=UL_BIT)                  # the end bit
    lab(e)

def qbusy():
    """the card holds data line 0 low while it is busy: bytes until one is all high, or the time is up
    (the next word looks at the last byte: rxFF says that the card is free)"""
    l, e = uniq('qy'), uniq('qz')
    lab(l); w(send='ff', ln=1, ul=UL_ALL, br=('rxFF', e))
    w(br=('!tmo0', l))
    lab(e)

def qflush():
    """data line 0 at the start-up rate until 15 bytes in a row are high (or the time is up)"""
    l, z, o = uniq('qf'), uniq('qfz'), uniq('qfo')
    w(op='cnt0')
    lab(l); w(send='ff', ln=1, ul=UL_ALL, br=('!rxFF', z))
    w(br=('tmo0', o))
    w(cinc=1, br=('!cnt15', l))
    w(br=o)
    lab(z); w(op='cnt0', br=('!tmo0', l))
    lab(o)

def qrest():
    """the card brought to rest when no stream is open (the start-up's reads)"""
    w(op='recov', tld=T_WR)
    qflush()
    w(send='ff')
    w(op='rend')

def qssr(bad, fast=False):
    """the card's status register (ACMD13): two commands at the slow clock and a block of 64 bytes on the data
    lines in use (at the fast clock in the search); `bok` says how the block went"""
    w(op='slow')
    qcmd(55, rca=True); qans(bad)
    w(op='blk', imm=1 | B_SSR, tld=T_RD)
    qcmd(13, rca=True)                             # answered with a block, which may begin under the answer
    if fast: w(op='fast1')
    qblock()
    w(send='ff', ln=1, ul=UL_ALL)                  # eight clocks more

def dead(n):
    w(op='dead', imm=n)

R1 = (dict(op='r1a'), dict(op='r1b'), None, None)

# ------------------------------------------------------------------ the start-up
lab('pwr'); w(br=('!tmo0', 'pwr'))
# 256 clocks with every line let go: a card that was left in the middle of an answer (the longest has 136
# bits) ends it before the first command is sent; and the 74 clocks a card wants after its power came
w(op='cntld', imm=0)
lab('qdummy'); w(send='ff', cinc=1, br=('!cnt15', 'qdummy'))
w(op='cntld', imm=0)
lab('qdummy2'); w(send='ff', cinc=1, br=('!cnt15', 'qdummy2'))
w(br=('own', 'qgo'))
w(br='tospi')                                                          # (a build that is asked for SPI mode only)
# a card that was left in the middle of something stops, and finishes what it is programming
lab('qgo'); qcmd(12); qtake()
w(tld=T_WR); qflush()
qcmd(0); w(send='ff')
w(op='v2', imm=1)
qcmd(8, (0, 0, 1, 0xAA)); qans('q8n', 'tospi', b=(None, None, dict(op='r7a'), dict(op='r7b')))
w(tld=T_INIT, br=('!ste', 'qa55'))
w(br='tospi')                                                          # an answer that is not CMD8's
lab('q8n'); w(op='v2', imm=0, tld=T_INIT)                              # no answer: a card of the first version, or none here
lab('qa55'); qcmd(55); qans('tospi')
qcmd(41, (0, 0xFF, 0x80, 0), hcs=True); qans('tospi', b=(dict(op='ocr'), None, None, None), chk=False)
w(br=('rdy', 'qc2'))
w(br=('!tmo0', 'qa55'))
dead(6)
lab('qc2'); qcmd(2); qans2('tospi')
qcmd(3); qans('tospi', b=(dict(op='rcah'), dict(op='rcal'), None, None))
qcmd(9, rca=True); qans2('tospi', cap=True)
w(op='cap0')
w(op='size1', br=('!szok', 'dead12'))
lab('qsz'); w(br=('sh0', 'qsze'))
w(br=('sec31', 'dead13'))
w(op='shl', br='qsz')
lab('qsze'); w(br=('sec0', 'dead13'))
qcmd(7, rca=True); qans('tospi')
w(tld=T_WR); qbusy()
w(br=('ccs', 'qslow'))
qcmd(16, (0, 0, 2, 0)); qans('tospi')
lab('qslow'); w(op='slow')
# four lines, if four reads of the status register are right with them
qcmd(55, rca=True); qans('q1')
qcmd(6, (0, 0, 0, 2)); qans('q1', b=R1)
w(br=('ste', 'q1'))
w(op='w4', imm=1)
w(op='kqld', imm=12)
lab('qv'); qssr('qvf')
w(br=('!bok', 'qvf'))
w(br=('!w4', 'qvk'))
w(br=('!ssr4', 'qvf'))                                                 # the card must say itself that it has four lines
lab('qvk'); w(op='kqinc', br=('!kq15', 'qv'))
w(br='qhs')
lab('qvf'); w(br=('fk4', 'qhs'))
qrest()
w(br=('!w4', 'tospi'))                                                 # not with one line either
lab('q1'); qcmd(55, rca=True); qans('q1b')                             # (a card that refuses the command has one line anyway)
qcmd(6, (0, 0, 0, 0)); qans('q1b')
lab('q1b'); w(op='w4', imm=0)
w(op='kqld', imm=12)
w(br='qv')
# the switch to high speed
lab('qhs'); w(op='blk', imm=1 | B_HS, tld=T_RD)
qcmd(6, (0x80, 0xFF, 0xFF, 0xF1))
qblock()
w(send='ff', ln=1, ul=UL_ALL)
w(br=('bok', 'qsr'))
w(op='hs0'); qrest()
# the search for the fast clock's sampling point
lab('qsr'); w(op='srchinit')
lab('qpt'); qssr('qbad', fast=True)
w(br=('!bok', 'qbad'))
w(op='kqinc', br=('!kq15', 'qpt'))
w(op='rlinc', br=('!rowdone', 'qnx'))                                  # a right point; the last of a row that is long enough:
w(op='found', br='qf2')                                                # the row's middle is the point
lab('qbad'); qrest()
w(op='rl0')
lab('qnx'); w(op='enext', br=('!elast', 'qpt'))
lab('qf2'); w(op='started')
# ------------------------------------------------------------------ the disk's requests
lab('qidle'); w(br=('!req', 'qidle'))
w(op='accept')
w(br=('kind0', 'qrd'))
w(br=('kind1', 'qwr'))
# kind 2: the end of a stream, at the slow clock
w(tld=T_WR, br=('sess0', 'qackok'))
w(br=('f3', 'qcle'))
w(op='slow')
qcmd(12); qans('qc_na', b=R1)
w(br='qc_b')
lab('qc_na'); w(op='ste', imm=1)
lab('qc_b'); w(br=('!sess2', 'qc_w'))
w(br=('!ste', 'qc_w'))
w(op='werr1')                                                          # (a card shows an error bit once)
lab('qc_w'); qbusy()
w(br=('rxFF', 'qc_d'))
w(br=('!sess2', 'qcle'))
w(op='err', imm=E_TO)                                                  # still busy: the write did not end
w(br='qcle')
lab('qc_d'); w(br=('!sess2', 'qcle'))
w(br=('f4', 'qcle'))
qcmd(13, rca=True); qans('qc_st', b=(dict(op='r1a'), dict(op='r1b'), dict(op='r1c'), None))
w(br=('f6', 'qc_sw'))
w(br=('f5', 'qcle'))
w(br=('werr', 'qc_sw'))
w(br=('ste', 'qc_sw'))
w(br=('stt', 'qcle'))                                                  # back in the state between transfers: written
w(br=('!tmo0', 'qc_w'))                                                # still programming: the wait once more
lab('qc_sw'); w(op='err', imm=E_WR | E_FIRST)
w(br='qcle')
lab('qc_st'); w(br=('f5', 'qcle'))
w(op='err', imm=E_TO | E_FIRST)
lab('qcle'); w(op='closed', br='qidle')
lab('qackok'); w(op='ack', br='qidle')
# kind 0: a sector from the card
lab('qrd'); w(op='blk', imm=2 | B_SEC, tld=T_RD)
w(br=('!sess0', 'qrdt'))
qcmd(18, lba=True)                                                     # answered with blocks: the answer is not read
w(op='sess', imm=1)
w(op='fastr')
lab('qrdt'); qblock()
w(br=('!bok', 'qfail'))
w(op='ack', br='qidle')
# kind 1: a sector to the card
lab('qwr'); w(tld=T_WR, br=('!sess0', 'qwrd'))
qcmd(25, lba=True); qans('qwr_e', b=R1)
w(br=('ste', 'qwr_e'))                                                 # the card itself refuses
w(op='sess', imm=2)
w(op='fastw')
lab('qwrd'); w(send='imm', imm=0x00, ln=1, ul=UL_BIT)                  # the start bit
w(op='crcstart', imm=1)
w(send='data', ln=1, rep=1)
w(op='cen0')
w(send='crc16', ln=1, ul=UL_ALL)                                       # each line's check sum, 16 bits
w(send='crc16', ln=1, ul=UL_ALL)
w(send='imm', imm=0xFF, ln=1, ul=UL_BIT)                               # the end bit
w(op='cnt0')
lab('qwp'); w(send='ff', ln=1, ul=UL_BIT, cinc=1, br=('answ', 'qwp'))  # the card's answer to the block: 0 sss 1
w(br=('rxb0', 'qfail'))
w(send='ff', ln=1, ul=UL_BIT)
w(send='ff', ln=1, ul=UL_BIT)
w(send='ff', ln=1, ul=UL_BIT)
w(br=('ftok', 'qwr_k'))
w(br=('tok', 'qwr_k'))                                                 # 010: taken
w(br=('tokcrc', 'qfail'))                                              # 101: its check sum was wrong
w(br='qwr_e')                                                          # a write error: the card's own
lab('qwr_k'); w(send='ff', ln=1, ul=UL_BIT, br=('f2', 'qwk'))          # its end bit
qbusy()
w(br=('!rxFF', 'qfail'))
lab('qwk'); w(op='ack', br='qidle')
lab('qwr_e'); w(op='err', imm=E_WR | E_ACK | E_WFAIL)
w(br='qidle')
# Something went wrong that is not the card's own refusal.  The card is brought to rest at the start-up rate
# (the end of the stream, data line 0 until it is free); the request still stands.  Then: the card's answer to
# the end of the stream shows an error of its own: the request's error.  It was at the fast clock: once more at
# the fast clock, and after a second time in a row never again.  At the slow clock with four lines: one line
# from now on.  At the slow clock with one line: the request's error.
lab('qfail'); w(op='recov', tld=T_WR)
w(br=('sess0', 'qrecf'))
qcmd(12); qans('qr_na', b=R1)
w(br=('!ste', 'qrecf'))
w(op='werr1', br='qrecf')
lab('qr_na'); w(br=('!sess2', 'qrecf'))
w(op='werr1')                                                          # a write stream whose end the card did not answer
lab('qrecf'); qflush()
w(send='ff')
w(op='rend')
w(br=('werr', 'qe'))
w(br=('!wasf', 'qf_s'))
w(br=('retry', 'qf_g'))
w(op='retry', imm=1)
w(br='qidle')
lab('qf_g'); w(op='again', br='qidle')
lab('qf_s'); w(br=('!w4', 'qe'))
qcmd(55, rca=True); qans('qe')
qcmd(6, (0, 0, 0, 0)); qans('qe')
w(op='w4', imm=2)                                                      # one line, and it is remembered
w(br='qidle')
lab('qe'); w(br=('kind1', 'qe_w'))
w(op='err', imm=E_BYTO | E_ACK)
w(br='qidle')
lab('qe_w'); qcmd(13, rca=True); qtake()                             # (the status is read after a write stream, whatever became of it)
w(op='err', imm=E_WR | E_ACK | E_WFAIL)
w(br='qidle')
# the last way back
lab('tospi'); w(op='recov')
w(op='spi1', br='spi0')

# =================================================================== SPI mode (tools/ide/sdrom.py's program)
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

# ------------------------------------------------------------------ the start-up
lab('spi0'); w(op='cntld', imm=6)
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
w(op='blk', imm=B_CAP, tld=T_RD)                                       # 16 bytes, kept for the size
w(br=('!rx00', 'dead10'))
rdblock()
w(op='cap0', br=('!bok', 'dead11'))
w(op='size1', br=('!szok', 'dead12'))
lab('sz'); w(br=('sh0', 'sze'))
w(br=('sec31', 'dead13'))
w(op='shl', br='sz')
lab('sze'); w(br=('sec0', 'dead13'))
cmd(6, (0x80, 0xFF, 0xFF, 0xF1))                                       # the switch to high speed
w(op='blk', imm=1 | B_HS, tld=T_RD)                                    # 64 bytes of status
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
lab('rd'); w(op='blk', imm=2 | B_SEC, tld=T_RD)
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
for n in (3, 4, 5, 9, 10, 11, 12, 13):
    lab('dead%d' % n); dead(n)
lab('dead6'); dead(6)

def assemble():
    labels, n = {}, 0
    for l, d in prog:
        if d is None:
            assert l not in labels, l
            labels[l] = n
        else: n += 1
    assert n <= 1024, n
    words, text = [], []
    names = {}
    for k, v in labels.items(): names.setdefault(v, k)
    for l, d in prog:
        if d is None: continue
        x = 0
        if d['br'] is not None:
            c, t = ('true', d['br']) if isinstance(d['br'], str) else d['br']
            inv = c.startswith('!'); c = c.lstrip('!')
            x |= labels[t] | COND.index(c) << 10 | (1 if inv else 0) << 16
        else:
            x |= (d['imm'] or 0) | 1 << 16
        if d['send']: x |= SRC[d['send']] << 17
        x |= d['rep'] << 20 | OPS.index(d['op']) << 21 | d['cshi'] << 27 | d['cslo'] << 28
        if d['tld'] is not None: x |= d['tld'] << 29
        x |= d['cinc'] << 31 | d['c7'] << 32 | d['ln'] << 33 | d['ul'] << 34
        i = len(words)
        words.append(x)
        text.append('%4d %-8s %09X  %s' % (i, names.get(i, ''), x, ' '.join('%s=%s' % (k, v) for k, v in d.items() if v not in (None, 0, 'none'))))
    return words, text

assert len(COND) <= 64 and len(OPS) <= 64
BEGIN = '    // ---- the program (made by tools/ide/sdprog.py: do not edit) begin\n'
END = '    // ---- the program end\n'
def block(words):
    s = BEGIN
    s += "    localparam integer UN = %d;                 // words in use\n" % len(words)
    for pre, lst in (('C', COND), ('O', OPS)):
        for i in range(0, len(lst), 6):
            s += '    localparam [5:0] ' + ', '.join("%s_%s = 6'd%d" % (pre, n.upper(), i + j) for j, n in enumerate(lst[i:i + 6])) + ';\n'
    s += "    integer ui;\n    initial begin\n        for (ui = 0; ui < 1024; ui = ui + 1) urom[ui] = 36'h000210006;     // (not used: the start-up stops)\n"
    for i in range(0, len(words), 4):
        s += '        ' + ' '.join("urom[%d] = 36'h%09X;" % (i + j, x) for j, x in enumerate(words[i:i + 4])) + '\n'
    s += '    end\n' + END
    return s

if __name__ == '__main__':
    words, text = assemble()
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'rtl', 'adapter', 'b64_sdc.v')
    if '--list' in sys.argv:
        print('\n'.join(text)); sys.exit(0)
    src = open(path).read()
    a, b = src.index(BEGIN), src.index(END) + len(END)
    new = src[:a] + block(words) + src[b:]
    if '--check' in sys.argv:
        if new != src: sys.exit('rtl/adapter/b64_sdc.v does not hold the program of tools/ide/sdprog.py')
        print('sdprog: the table in b64_sdc.v is the program of tools/ide/sdprog.py (%d words)' % len(words))
    else:
        open(path, 'w').write(new)
        print('sdprog: %d words written' % len(words))
