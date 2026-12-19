# WinUAE cputest data against the core

Session S-final ran the test data of WinUAE's cputest against the core as
the independent final check. This file says where the data is, how it is
read, how a test is run on the core, and what is compared. The results
are in `docs/REPORT.md` and in the log.

## The data

The data is **not in this repository** (it is WinUAE's output and it is
large). It was generated on this Mac by the owner, outside the
repository:

- data: `~/Devel/m68k-ref/cputest-data/68020/`, sets `2_BASIC`, `2_IRQ`,
  `2_EXTSRC`, `2_EXTDST`, `2_AE`, `2_ODDSTK`, `2_ODDEXC`, `2_ODDIRQ`
  (347 MB, data format version 24);
- how it was built: `~/Devel/m68k-ref/WinUAE-full/macbuild/PORT_NOTES.md`
  and `cputestgen.full.ini` there; `macbuild/run_set.sh` regenerates a
  set.

A set is a directory with the two starting memory images (`tmem.dat`,
2 MB of test memory at `$00500000`; `lmem.dat`, 32 KB of low memory at
0) and one directory per instruction and size (`ADD.B`, `MVSR2.W`, ...).

## The reader and the runner

| File | What it is |
|---|---|
| `tb/tb_wuae.cpp` | The reader and the Verilator test bench in one program: it decodes one instruction's data and runs every round on the core. Written from scratch for this project. |
| `tools/wuae/wuae_run.py` | Runs a whole set, one `tb_wuae` process per instruction, and adds the results up. |

```sh
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
make -C tb wuae SET=BASIC            # also IRQ, EXTSRC, EXTDST, AE, ODDSTK, ODDEXC, ODDIRQ
make -C tb wuae SET=BASIC WAITS=3    # with 0 to 3 random wait states on both ports
build/tb/tb_wuae ~/Devel/m68k-ref/cputest-data/68020/2_BASIC NOP -d 1    # decode and print, run nothing
build/tb/tb_wuae ~/Devel/m68k-ref/cputest-data/68020/2_BASIC ADD.B -o 17 -v   # one round, every instruction boundary
```

Results go to `build/wuae/SET-wN.txt` (one line per instruction and a
total) and `build/wuae/SET-wN/NAME.txt` (the first 40 failures of an
instruction in full).

**No WinUAE code is in the repository.** The format below was learned by
reading WinUAE's runner and generator sources as documentation (the log
entry of S-final lists the files and functions), then described here in
this project's words, and the reader was written from this description.

## The data format (version 24), as this reader understands it

All numbers are big-endian.

### Files and chunks

An instruction's directory holds `0000.dat`, `0001.dat`, ... Each file is
a row of chunks. A chunk is the bytes `$AF 'M' 'R' 'G'`, a 32-bit length,
and that many bytes; a length of 0 ends the file. The first chunk of
`0000.dat` is the header; every other chunk is a piece of the test
stream with a 16-byte prefix (version, time stamp of the run, the
operand size code, zero). A stream chunk ends with `$FF` and one more
byte. Every stream chunk starts again from the memory images and from
registers of zero.

### Header

24 long words, then the instruction's name (16 bytes):

| Long word | Content |
|---|---|
| 0 | data version (24) |
| 1 | time stamp, repeated in every stream chunk |
| 2 | high word: high memory absent (`$8000`) or ROM flag; low word: the same for low memory |
| 3, 4 | test memory address and size |
| 5 | opcode memory address: where the instruction under test is put (inside the test memory) |
| 6 | flags: bit 31 a 32-bit address space, bits 29 and 28 loop modes, 27-26 interrupt mode, 25-23 "safe memory" mode, 22-20 the lowest interrupt mask, 19-16 CPU level (2 = 68020), 15-0 a mask of SR bits |
| 7 | bits 2-0 the interrupt mask every round starts with, bits 5-3 an interrupt level asserted from the start |
| 8, 9 | zero |
| 10 | FPU model |
| 11, 12 | low memory start and end |
| 13, 14 | high memory start and end (`$FFFFFFFF`: none) |
| 15, 16 | safe memory start and end (`$FFFFFFFF`: none) |
| 17, 18 | user stack and supervisor stack addresses |
| 19 | "exception vectors": if not zero, every vector from 4 up holds this address (the ODDEXC and ODDIRQ sets use an odd one) |
| 20 | loop mode count |
| 21, 22 | zero |

The reader refuses data that uses high memory, safe memory, a loop mode
or the timed interrupt modes; the eight 68020 sets use none of them.

### Items

The stream is made of items. The first byte of an item holds a code in
bits 4-0 and a size in bits 6-5; bit 7 marks the control bytes.

| Code | Item |
|---|---|
| 0-7, 8-15 | D0-D7, A0-A7 |
| 18 | SR |
| 19 | PC |
| 25 | cycle count (68000 data only) |
| 26 | the address where the instruction under test ends |
| 27 | branch target, followed by a mode byte |
| 28, 29 | source and destination operand addresses (for the original runner's messages) |
| 30 | one memory write |
| 31 | opcode bytes |

A **register value** (codes 0-18, 25-29) replaces part of the value the
register had before: size 0 the low byte, 1 the low word, 2 the whole
long word. So the stream can only be decoded in order from the start of
a chunk.

An **address value** (the PC in a result, and the addresses inside an
exception record) has: size 3 a signed byte and size 0 a signed word,
added to the value before; size 1 an absolute word, sign-extended;
size 2 an absolute long word.

A **memory write** is an address (size 1: absolute word, 2: absolute
long, 0: signed word offset from the opcode memory), then two register
values of code 30, the old and the new contents; their size is the size
of the write.

**Opcode bytes** (code 31 with size 3) are a byte "offset × 32 + count"
(count 0 means 32), or `$FF`, offset, count (0 means 256), then the
bytes, to be put at the opcode memory plus the offset.

Control bytes: `$C0` end of a test's set-up, also "same as the base" in
place of an address value inside an exception record; `$C1` a round the
generator skipped; `$D0` a register override before a round (a size
byte, then the value); `$80` + n the end of a round's result with
exception number n (bit 6: the instruction branched); `$80` alone also
ends a test; `$FF` ends the chunk.

### A test

A test is one instruction with one set of operands. It has:

1. **Set-up items** up to `$C0`: opcode bytes, memory writes (to be
   undone when the test is over), register values (they stay for the
   following tests), the start address, the end address, the branch
   target.
2. **Groups of rounds.** A group starts with a byte whose low 6 bits say
   how many rounds it has (2: CCR all zeros, then all ones; 32: every
   CCR value). The first group runs with T1, T0, S and M clear. After a
   group comes either `$80` (the test is over) or a byte that selects
   the next group's SR bits: bit 0 S, bit 1 T0, bit 2 T1, bit 3 M.
3. **A round**: in the interrupt sets a byte that selects the interrupt
   level (a 16-entry table: 0, 1, 1, 1, 2, 3, 3, 3, 4, 4, 4, 4, 5, 5, 6,
   6); register overrides; then either `$C1` or the result.
4. **A result**: register values that differ from the previous result of
   the test (the first result of a test differs from the starting
   registers), the SR (a long word item carries, in its upper half, a
   mask of condition codes the generator calls undefined), the PC as an
   address value relative to the previous result's PC, the memory writes
   latest first, and the end byte. After an end byte with an exception
   number comes an exception record.
5. **An exception record**: a length byte (`$FF`: the same record as the
   previous one), a byte "extra", and then for exception numbers of 2
   and above the stacked PC (address value relative to the opcode
   memory), the format and vector word, and for format `$2` the address
   field. Extra is 9 when a trace exception is stacked on top of the
   exception, `$89` when a separate trace exception came first (then its
   SR and PC follow the extra byte), with bit 6 set when the exception
   replaced another one whose number follows (an odd vector). Exception
   number 1 means "no exception, but a trace exception on the way".
   For formats `$A` and `$B` nothing after the format word is recorded.

Before every round the two words after the instruction are rewritten:
ILLEGAL then NOP in the first round, NOP then ILLEGAL in the second, and
so on in turn ("NOP" is `MOVEA.L A0,A0`). So every round ends in the
illegal instruction exception unless something else ends it first, and
the generator records that exception: a normal result has exception
number 4 and a stacked PC at the ILLEGAL. A branch target gets the same
treatment (mode 1: the two words at the target change places; mode 2:
one word toggles).

Every round starts with ISP = supervisor stack − `$80`, MSP = supervisor
stack, A7 of the data = USP, and the first 32 bytes at the user stack
copied to the ISP (so that RTE and the like find the same data in
supervisor state). The registers a result gives are those at the final
exception; A7 is always the user stack pointer; the SR is the one the
final exception stacks.

## How a round is run on the core

- The bench resets the core, answers the two reset reads with the
  round's ISP and start address, and loads the registers and the SR
  through the Verilator hierarchy when the core starts fetching (as
  `tb_ref` does). VBR points to a table in a bench region at
  `$00F00000`; SFC = DFC = 5, CACR = 1, as the original runner sets them.
- Every vector points to its own stub of two NOPs. The round ends when
  the core dispatches the second NOP: the stub gives the vector that was
  taken, the supervisor stack gives the frame, the hierarchy gives the
  registers.
- The trace vector points to `NOP; RTE`. The bench counts the trace
  exceptions, keeps the first one's frame, and the core returns, as the
  original runner's trace handler does.
- Interrupt rounds: the round's byte is the number of the Amiga
  interrupt request bit the original runner sets (bits 0 to 2 are level
  1, 3 level 2, 4 to 6 level 3, 7 to 10 level 4, 11 and 12 level 5, 13
  and 14 level 6; 15 requests nothing). The bench puts that level on
  `ipl` from the start of the round and answers the acknowledge cycle
  with an autovector request.
- Sets with odd vectors (ODDEXC, ODDIRQ): the header gives one odd
  address, and every vector from 4 up holds it, as in the original
  runner. Vectors 2 and 3 keep their stubs.
- The core's "double fault" flag, which reset sets, is cleared when the
  registers are loaded: the bench stands in for the first instruction
  of the reset handler.
- Memory outside the low memory, the test memory (plus 1 KB) and the
  bench region does not exist: an access there fails the round.
- With `WAITS=3` both ports answer after 0 to 3 extra clocks, chosen at
  random per access.

## What is compared

Everything the original runner compares, and more:

| Item | Compared with |
|---|---|
| D0-D7, A0-A6, USP | the result's registers, all sixteen in every round |
| Which exception ended the round | the end byte (a trace alone must be followed by the ILLEGAL's exception) |
| Stacked SR, all 16 bits | the result's SR. A difference only in condition codes the data marks as undefined is counted separately ("undefined-ccr") and is not a failure unless `-u` is given. The original runner compares the condition codes only. |
| Stacked PC | the result's PC (normal end) or the exception record |
| Format and vector word; the address field of format `$2` | the exception record |
| Trace exceptions | expected or not; a separate one's SR and PC; a stacked one's SR (S set, otherwise the exception's) and PC (the handler's address) |
| Memory | every recorded write holds its new value; no other byte the core wrote differs from what it was, apart from the exception frames in the supervisor stack area. The original runner does not look for unexpected writes. |
| The handler runs in supervisor state | always |

Not compared, because the data does not hold it: the bus fault frames
after the format word, function codes, the order of bus cycles, timing.

### The address error rounds

The data has the 68020's address error for a transfer to an odd address
inside the transferring instruction: frame `$B`, a stacked PC that
depends on the instruction, no return address written by JSR and BSR,
no trace exception. Since S-polish the core does the same
(`docs/SPEC.md` D-28) and these rounds are compared like all others:
the exception number, the frame's SR, PC and format word, the
registers and the memory. The "address-error-model" class that S-final
needed (the core then took the address error at the next boundary with
frame `$A`), its column and the `-a` option are gone.

One rule remains, for **odd vectors with trace** (sets ODDEXC and
ODDIRQ; 37,092 and 64 rounds). There the data's generator records the
trace exception and then goes on to the ILLEGAL that ends every round,
whose odd vector gives the address error: the data's frame has PC `$10`
(4 x vector 4). No processor can do that, because the trace exception's
own vector is odd as well: its processing ends in the address error
(PC `$24`, 4 x vector 9), and the trace handler, which the generator
assumes, never runs. The bench therefore accepts, in a round whose data
has a trace exception and the address error with PC `$10`, an address
error frame with PC `$24` that has the trace frame (format `$2`, vector
offset `$024`) directly under its 92 bytes, and compares that trace
frame's SR and PC with the data's. Everything else is compared as
always. What the 68020 itself stacks as the PC there is not in the data
(it is the same rule as for every other odd vector).

## Results (S-polish, 15 December 2026)

`pass` is the number of rounds without a failure. One class inside it
is counted separately and explained above: "undefined-ccr" (DIV, CHK
and CHK2 flags the manual leaves undefined, where the core's value is
not the 68020's). The last column counts the traced rounds, which in
ODDEXC and ODDIRQ are the ones that pass by the rule for odd vectors
with trace.

| Set | Instruction directories | Rounds | Pass | Fail | of the passes: undefined flags | traced rounds |
|---|---|---|---|---|---|---|
| BASIC | 179 | 20,643,656 | 20,643,656 | 0 | 315,800 | 0 |
| EXTSRC | 6 | 17,722 | 17,722 | 0 | 0 | 0 |
| EXTDST | 6 | 30,136 | 30,136 | 0 | 0 | 0 |
| IRQ | 29 | 293,711 | 293,711 | 0 | 0 | 0 |
| AE | 12 | 759,920 | 759,920 | 0 | 0 | 0 |
| ODDSTK | 4 | 14,560 | 14,560 | 0 | 0 | 0 |
| ODDEXC | 16 | 643,712 | 643,712 | 0 | 140,208 | 37,092 |
| ODDIRQ | 4 | 1,024 | 1,024 | 0 | 0 | 64 |
| **all** | | **22,404,441** | **22,404,441** | **0** | **456,008** | **37,156** |

The sixteen runs (eight sets, with 0 waits and with 0 to 3 random waits)
were made on one build of the final core. The figures with wait states
are the same as without in every column, so the table is given once.

No round fails. At the end of S-final 32,000 rounds failed (AE, DBcc.W:
a DBcc whose counter expires, with an odd branch target, where the data
has an address error) and 1,387,216 rounds of AE, ODDSTK, ODDEXC and
ODDIRQ passed only as "address-error-model". S-polish changed the core
in both points.

Before the core was changed in S-final, the first BASIC run had 65,296
failing rounds in 15 instruction directories. `tests/README.md` ("What
WinUAE's cputest settled") lists each one with its judgement.

## Checking the reader by hand

Before the first run the 682 bytes of `2_BASIC/NOP/0000.dat` were decoded
by hand from a hex dump and compared with `tb_wuae ... NOP -d 1`:

- header: version 24, test memory `$00500000` + `$200000`, opcode memory
  `$00600000`, CPU level 2 with a 32-bit address space, low memory 0 to
  `$8000`, no high memory, user stack `$00500400`, supervisor stack
  `$00500880`, name "NOP";
- set-up: `00 10` D0 = `$10` (low byte), `42 FFFFFFFF` D2, ... `4F
  00500400` A7; `7F 02 4E 4E` two opcode bytes at offset 0; `1E 0000 3E
  1697 3E 4E71` a word write at the opcode memory, old `$1697`, new
  `$4E71` (the NOP itself); `1A 02` the end address `$00600002`; `C0`;
- first group `02`: round 1 gives all sixteen registers as long words,
  `32 0000` SR, `73 02` PC + 2, `84` exception 4 with the record `05 00
  60 02 00 10` (no extra, stacked PC = opcode memory + 2, format word
  `$0010`); round 2 gives `12 1F` (SR low byte) and `84 05 00 60 04 00
  10`: the stacked PC is 2 further because NOP and ILLEGAL have changed
  places;
- the group selector `04` (T1): round 1 `32 8000`, `89 06 00 60 02 20 24
  C0`: a trace exception, stacked PC + 2, format word `$2024`, address
  field = the opcode memory; round 2 `84 09 89 80 1F 60 02 60 04 00 10`:
  a separate trace exception with SR `$801F` and PC + 2, then the
  ILLEGAL's exception at + 4.

The printed decode agrees item by item (32 rounds: the 16 combinations
of T1, T0, S and M, two CCR values each).

## The FPU's sets (session A10, part 4)

The five FPU sets (FBASIC, FCPX, FINT, FPACK, FILLG) are not among the data above. The generator on this Mac makes them in less than half a
minute each: copy `cputestgen.full.ini`, set `enabled=1` for the wanted `[test=...]` section and 0 for all others, set `path`, and run `macbuild/cputestgen` in that
directory. Then:

```sh
make -C tb wuae-fpu SET=FBASIC DATA=/where/the/data/is      # the core with the FPU
```

**No WinUAE source was read for this part.** What the reader needs beyond the format above was worked out from the data itself:

| Code | Meaning |
|---|---|
| `$60` to `$67` | FP0 to FP7. The next byte says what follows: `$FF` all ten bytes (sign and exponent, mantissa); else the high digit is the number of leading bytes that change and the low digit the number of trailing ones, the last byte first |
| registers 20, 21, 22 | FPIAR, FPSR, FPCR, coded like the integer registers. FPIAR starts as `$FFFFFFFF` |
| the round's number | gives FPCR's precision and mode (bits 7 to 4), and for FBcc, FDBcc, FScc and FTRAPcc the condition codes of FPSR instead |
| a set of two rounds an instruction (FILLG) | the first round has FPSR and FPCR at 0; the second has FPSR's four condition codes set (`$0F000000`) and FPCR's precision and mode all ones (`$F0`). Seen in the data: after a line-F trap, which changes neither register, the data shows these values |

A limit that the integer sets have too: the data does not list a write whose value the generator's memory already held. If this bench's memory differs there, the round is
reported ("exp unchanged") although the core is right.

### Results (waits 0)

| Set | Rounds | Differ | What differs |
|---|---|---|---|
| FBASIC | 1,353,200 | 70,288 | 1 to 4, 8, 12 |
| FINT | 1,877,120 | 79,520 | 2, 5, 6 |
| FCPX | 852,836 | 86,900 | 1, 2, 7, 9, 10 |
| FPACK | 81,756 | 3,328 | 2, 4, 8, 11 |
| FILLG | 153,324 | 1,150 | 6, 11 |

**Every difference was judged, and none is an error of the core.** Where the specification is provisional the probe on the owner's 68882 decides; nothing was changed to please the data.

| # | Difference | Ours | The data | Judgement |
|---|---|---|---|---|
| 1 | a NaN read from S or D | sets the integer bit (F-12) | leaves it 0 | provisional; the probe asks (FMOVE.S and FMOVE.D of a NaN) |
| 2 | FINT, FINTRZ, FGETMAN, FREM, FSCALE and FMOVECR's large powers of ten with FPCR at single or double | the result is rounded to that precision and its range is checked (F-15) | one or both are left out | provisional; the probe asks |
| 3 | FCMP with a negative NaN | N is the NaN's sign | N = 0 | provisional. **The probe does not ask: a case should be added** |
| 4 | FSGLDIV | both operands cut to 24 bits first (F-17), so fewer quotients are inexact | whole operands | provisional; the probe asks |
| 5 | the predicates OR and NE (`$07`, `$0E`, `$17`, `$1E`) with Z **and** NAN set | false, as the manual's equations say | true | no instruction gives this pair of condition codes; only a move to FPSR can. **The probe does not ask: a case should be added** |
| 6 | FMOVECR, offsets the manual does not name; and the last bit or INEX2 of `$0B` (log 2) and `$0E` (log e) in 24 rounds | +0; the exact constant rounded once (F-24) | values; from `$40` on a line-F trap; `$0B` one unit less, `$0E` exact | provisional; the probe asks for all 128 |
| 7 | the logarithm of 1 | exact (F-18) | INEX2 | provisional; the probe asks |
| 8 | memory "unchanged" | | | the reader's limit above |
| 9 | transcendental functions | within 1.0 unit of extended of mpmath in every case looked at, arguments below 2^67 | up to 1.4 units; sine, cosine and tangent up to 200,000 units already near 2^20 | ours is nearer. Above 2^67 nothing is promised (F-23) and the two have nothing in common. INEX2 of 2^x and 10^x with an exact result: not compared |
| 10 | a tiny argument or result: FSIN, FATAN, FMOD, FREM | sin of a denormal in round-to-zero is the next smaller number, with UNFL; an exact zero sets no UNFL | the argument itself; UNFL with a zero | ours follows the arithmetic and F-16 |
| 11 | FMOVE.P to Dn, which does not exist | line-F trap, nothing changed (F-3) | the trap, but INEX2 is set | a trace of how the emulator does it; not documented |
| 12 | FSGLMUL (48 rounds) far below the extended range, rounded away from zero | the smallest extended number, last bit of 64 (U-FM-15) | one in the last bit of 24 | provisional. **The probe asks only nearer to the range: a case should be added** |

What agreed bit for bit: FMOVE, FABS, FNEG, FADD, FSUB, FMUL, FDIV, FSQRT, FSGLMUL (but for 12) and FTST in all formats, modes and precisions with FPSR, stores in packed decimal with all their digits, FMOVEM of both
kinds, all other predicates of the conditionals, FPIAR, traces and the stacked frames.

### FILLG, and the other sets again after the speed round (18 December 2026)

FILLG is the set of command words and addressing modes that do not exist: 387 instruction directories, 153,324 rounds, each expected to end in the line-F trap
(vector 11) with nothing changed. The core agrees in 152,174 rounds, in 385 of the 387 directories. The 1,150 others are two kinds that the table above already has:

| Directory | Rounds that differ | What | Kind |
|---|---|---|---|
| FMOVECR.X | 1,024 of 1,024 | FMOVECR with offsets `$40` to `$7F`, all eight registers: the data traps (vector 11); the core loads +0 and sets Z | 6: provisional, the probe asks for all 128 offsets. Not changed |
| FMOVE.P | 126 of 636 | FMOVE.P FPn,Dn with a static k-factor: both trap, but the data has INEX2 set in FPSR's exception byte (94 rounds), or OPERR and INEX2 (32 rounds); the core leaves FPSR alone | 11: a trace of how the emulator does it. Not changed |

The four other sets were made again with the same generator and run against the faster FPU (branch `a10-fpu-speed`):

| Set | Rounds | Differ before | Differ now | |
|---|---|---|---|---|
| FBASIC | 1,353,200 | 70,288 | 70,288 | the same |
| FINT | 1,877,120 | 79,520 | 79,520 | the same |
| FPACK | 81,756 | 3,328 | 3,328 | the same |
| FCPX | 852,836 | 86,900 | 86,749 | 14 directories have other counts; the rounds were compared one by one with a run of the unit as it was |

In FCPX 381 rounds that differed agree now and 230 that agreed differ now, all of kind 9: a transcendental result that is one unit of its precision away from the data's
(FCOSH, FETOX, FSIN and FSINH: 10 new, 7 gone; FTENTOX: 220 new, 374 gone). The FTENTOX rounds are 10^n for a whole n with FPCR rounding towards zero or an infinity:
the data has the exact power of ten, and the core is one unit off in the direction of the rounding in some of them, before as now (1,527 to 1,530 rounds of
FTENTOX.L differ either way). FPSR differs in the same 17,496 rounds as before.

That run was on the branch's third step. FCPX was run once more on the finished round (the logarithms without their division, FASIN and FACOS with one division, the
reduction above 2^31 put right): 86,749 rounds differ again, with the same count for every one of the 161 instructions and the same 17,496 for FPSR. The rounds were not
compared one by one this time. FLOGN.X takes 250 clocks a round there, where it took 294.


### After the changes the real 68882 called for (19 December 2026, branch `a10-chipfix`)

The same five sets, the same data, on the core with the 13 changes of 19 December 2026 (`docs/LOG.md`) and the early end of an FP
instruction. Nothing was changed to please the data: the changes follow the owner's chip (`docs/spec/fpu-chip.md`), and where the chip and
the data disagree the chip is followed.

| Set | Rounds | Differ before | Differ now | What is left |
|---|---|---|---|---|
| FBASIC | 1,353,200 | 70,288 | 1,408 | FMOVE.B and FMOVE.W to memory, 448: kind 13 below. FMOVE.S, .D, .X to memory, 960: kind 8, the reader's limit |
| FINT | 1,877,120 | 79,520 | 960 | FMOVECR at offsets the manual does not name: kind 6, now the chip's patterns (`fpu-chip.md` 3.6) where the data has other values and INEX2 |
| FCPX | 852,836 | 86,749 | 71,821 | 127 of 161 directories, the transcendental functions (kinds 9 and 10), FMOD 80 and FREM 3,380 (kind 10: the data sets UNFL with a zero), FSCALE 32 |
| FPACK | 81,756 | 3,328 | 1,284 | FMOVE.P to memory: FPSR in 992 rounds, memory in 292: kind 14 below, and kind 8 |
| FILLG | 153,324 | 1,150 | 126 | FMOVE.P to Dn: kind 11. FMOVECR from `$40` on traps now, as the chip and the data do |

Kinds 1 to 5, 7 and 12 of the table above are gone: the chip decided each of them the data's way, or nearly (NaNs from S and D without
the integer bit; FINT, FINTRZ and FGETMAN outside FPCR's precision; FCMP with a NaN; FSGLDIV with whole operands; the predicates; the
logarithm of 1; FSGLMUL far below the range). Two kinds are new, both because the chip differs from the data:

| # | Difference | Ours, as the chip | The data | Chip's cases |
|---|---|---|---|---|
| 13 | FMOVE to a byte or word of a number that is not an integer and does not fit | OPERR and INEX2 (F-19) | OPERR alone | D216, D217, D221, D229, D230, D234 |
| 14 | FMOVE.P with a k-factor of 0 or below, or above 17 | the chip's digits and flags (F-21): no INEX2 where the data has it in the rounds looked at | INEX2, other digits | H024 to H056, E068, E069 |

How each directory's rounds differ was read from the runner's lists for FMOVE.B, FMOVE.X, FMOVECR.X, FMOVE.P and FMOD.X; the
transcendental directories were not compared round by round again. The counts are the same on every commit from change 9 to the head (FBASIC rises by 448 at change 7, where kind 13 comes in).
