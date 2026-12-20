# The FPU: what a real MC68882 answered (FC)

18 December 2026. The probe `tools/fpu/probe/` (disk `fpuprobe 3`) ran twice on the owner's A1200 with a
68030 and a real MC68882 (exec's AttnFlags `$8037`, exec version 39). This part says what the chip did where
the manuals are silent or the specification had guessed, and what the specification says from now on.
`docs/FPU_SPEC.md` section 4 has the decisions in short; **where another part file (FM, FI, FE, FX) says
otherwise, this file and section 4 win**: they rest on the chip.

Sources: the two result files only, kept unchanged in `tests/fpu/chip/run1/fpuprobe.txt` and
`tests/fpu/chip/run2/fpuprobe.txt`. A case is named as in those files (`D069`). No manual was opened for this
part and no FPU source of anyone was read.

**The board and its clock** (the owner, 18 December 2026, O-33: "the blizzard is clocked synchronously 50mhz for
68030 cpu and 68882 fpu"): the 68882 and the 68030 run at 50 MHz from the same clock. The board is a Blizzard 1230 MkIV and its processor is
marked MC68030RC50C (the owner, 20 December 2026, O-47). The 68882's own mask and its marking were not given:
**unknown**. Both runs were started from WebFloppy, the owner's wifi floppy emulator in DF0, not from a real
drive (the owner, the same day). Section 5 has the times in 68882 clocks. The owner's two other answers of
that day are in section 3.6 (O-35: FMOVECR follows the chip) and section 8 (O-34: five places where this FPU
does not follow the chip).

## 1. The two runs

| | Run 1 | Run 2 |
|---|---|---|
| Lines, cases read | 1,671 and 1,416 | 1,673 and 1,419 |
| Ends with `END` | yes | yes |
| Summary line | ok 724, diff 171, near 386 (worst 472), info 138, traps 64 | the same |

- **Run 1's file has a hole**: 170 zero bytes on line 1,045, from the middle of the line of `G142` to the start
  of the line of `G144` (a block of the disk that was not written, it seems; the disk was a floppy emulator,
WebFloppy, which lost seven sectors of the MMU probe's file two days later, `docs/spec/mmu-chip.md` section 1:
the emulator is the likely place, not proven). G143 is lost, G142 is cut short,
  and G144 is whole but sits behind the hole on the same line (it is the same as in run 2). The summary line
  counts all three, so the cases ran; the tools take the three from run 2. Counting verdicts in run 1 gives OK 723
  and NEAR 385 for that reason.
- **The two runs give the same result in every case but two, E051 and E057**: there the exception was
  reported with a frame `$9` in run 1 and a frame `$0` in run 2 (section 2.1). Registers and FPSR are the same.
- Otherwise only what was expected to differ does: words of the state frames that the chip does not define
  (the second word of every frame, and +`$10` to +`$27` of the idle frames of group A) and the times of group Z.
- The 64 traps are all one thing: FMOVECR with an offset of `$40` to `$7F` takes line F (C065 to C128).

## 2. Exceptions and state

### 2.1 Who reports a pending exception (F-28): changed

The specification had: only arithmetic and conditional instructions report; FMOVEM and moves of the control
registers run past a pending exception. **The chip reports it at the next FP instruction of any kind but FSAVE
and FRESTORE.** The probe's own `FMOVE.L FPSR,<ea>` behind each case took it, in every case of groups E and F
and in A21 and A23; a move **to** FPCR or FPSR takes it (E080, E082, E083), and so does FMOVEM (E084).

| Case | What ran after the culprit | The chip |
|---|---|---|
| F001, E001 to E008, E012, E021 to E026 and 12 more | (JSR's return, then) FMOVE from FPSR | frame `$0`, vector of the exception, PC of that FMOVE |
| E009 to E011, E019, E020, E027, E028, E046, E053, E054, E059, E060, E063, E065, E066 | the same | frame `$9`: PC inside that FMOVE, its address at +8, `$000F` and its operation word at +`$0C`, its operand's address at +`$10` |
| E051, E057 | the same | frame `$9` in run 1, frame `$0` in run 2 |
| E080, E082, E083 | FMOVE to FPCR or FPSR, straight behind the culprit | frame `$9` at that move. Nothing is dropped and no other vector is worked out: the old enables and the old exception byte count |
| E084 | FMOVEM to memory, straight behind | frame `$9` at the FMOVEM; after the RTE it is carried out |
| E081 | OPERR set while disabled, enabled afterwards | nothing is reported |
| A44 to A46 | FSAVE straight behind | FSAVE saves and clears it; FRESTORE of that frame brings it back |

Frame `$0` or `$9` is a matter of time on the chip: `$0` if the culprit had ended when the next command came,
`$9` if it was still running (overflow, underflow and inexact are found late, and a move straight behind the culprit
arrives early). The two runs prove it (E051, E057). **This FPU has no overlap, so it gives frame `$0` at the
instruction that reports, always**; a handler written for a 68882 must accept both anyway (a deliberate
difference, section 8).

FMOVE to memory or to Dn reports its own exception after the store with frame `$9`, as specified (E030 to
E041, E068): PC behind the instruction, its address at +8. **Changed:** +`$0C` holds `$000F` and the operation word
(the specification had 0), +`$10` the operand's address; for Dn the chip leaves an address of an earlier
instruction there (the specification had 0, which is kept: the manual defines nothing for Dn).

With OVFL disabled and INEX2 enabled an overflow takes the inexact vector (E020, E054). FX section 4 says so;
the probe's table had left it out, so these two "DIFF" lines are the probe's mistake.

### 2.2 Results that are held back (F-14): changed

With SNAN, OPERR or DZ enabled the destination register stays as it was. **The condition codes do not stay:
they are those of the result that was not written** (22 cases):

| Exception | Condition codes | Cases |
|---|---|---|
| SNAN, OPERR | NAN alone | F001, E001, E003 to E008, E021, E022, E024, E025, E052, E056, E062, E063, E067, E029 |
| DZ | those of the infinity: I, and N with its sign | E002, E023, E055, E064 (N and I); E026 (FATANH of +1: I alone) |

The quotient byte stays (E005, E006). **FSINCOS writes its cosine register all the same** (the NaN that would
have been the result: all ones for OPERR, E022; the operand made quiet for SNAN, E025) and holds back only
the sine. OVFL, UNFL and INEX write the result as specified (E009 to E020, E058 to E060).

### 2.3 Line F, FPIAR, trace

- **FMOVECR with offset `$40` to `$7F` takes line F** (C065 to C128: vector 11, frame `$0`, PC at the instruction),
  like every other command word with bit 6 set in its low part (B039 to B051).
- FPIAR after line F: unchanged when the command word does not exist (A50). **Changed:** a command that exists
  with an addressing mode that does not (FADD.X with An) has loaded FPIAR with its own address before line F is
  taken (A51; an exception was enabled, as F-10 asks).
- A pending exception and a command word that does not exist: the exception first, then line F (A52). With an
  existing command and an illegal mode the chip took line F first and reported the exception at the next
  instruction (A53): its overlap again. This FPU reports the pending exception first in both (a deliberate
difference, section 8).
- **A traced FMOVE to memory that traps (F-34): changed.** The FP exception is taken first and its handler runs
  untraced. The trace exception comes once, after the handler's RTE, with the PC behind the FMOVE and frame
  `$2` (A60, A61). The specification had the trace at once, before the handler's first instruction.

### 2.4 State frames (F-27, F-30, F-31)

- Null frame `$0038` after reset or a null FRESTORE (A00); the registers then as specified (A06).
- **An illegal command word ends the null state** (A08: FSAVE gives an idle frame after it). The specification
  had it not count. FSAVE itself does not make the state null again (A05; the probe's expected value there was
  a slip).
- Idle frame `$1F38` after every kind of instruction (A01 to A04, A07, A40 to A43) and FRESTORE of foreign
  words: as specified (A30 to A37).
- **The chip writes busy frames** (`$1FD4`, 216 bytes) when FSAVE arrives inside FMOVE.P or FMOD (A14, A15), and
  after FRESTORE the instruction ends with the right result. Behind FADD, FDIV, FSQRT, FSIN, FETOX, FATAN the
  68030 was too slow to catch it: idle (A10 to A13, A16 to A18). This FPU never writes a busy frame (design,
  as before; a deliberate difference, section 8): its FSAVE waits for the instruction's end.
- The idle frame as the chip fills it (every frame under groups A and E):

| Offset | The chip | Specification now |
|---|---|---|
| +`$00` | `$1F38`, then a word that is not defined | `$1F38`, the second word 0 |
| +`$04` | the last word written to the command or condition register: the instruction that reported (`$A800` for the probe's FMOVE from FPSR) or, with nothing pending, the last instruction | **changed**: that word (it was the culprit's) |
| +`$06` | the command word of the last instruction that used the arithmetic unit: the culprit's while pending | **changed**: the culprit's word here |
| +`$08` to +`$27` | internal; differs from run to run | not defined; FRESTORE ignores it |
| +`$28` | the exceptional operand, 12 bytes | as FX 14; a NaN from single or double has no integer bit (E029, section 3.1) |
| +`$34` | the operand register: the last long word that came from or went to memory | as specified |
| +`$38` | BIU flags: `$740EFFFF` with an exception pending, `$7C0EFFFF` or `$5C0EFFFF` without, `$660CFFFF` inside a frame `$9` report | bit 27 is what counts: clear while pending. The other bits are the designer's |

- The exceptional operand is as specified in every case that shows one: the source for SNAN, OPERR and DZ
  (E001 to E008), the rounded result with the exponent's low 15 bits for OVFL and UNFL (E009 to E011, E059), exponent
  field 0 when FSCALE's factor alone is out of range (E043 to E047, E050, E051).

## 3. Arithmetic

### 3.1 NaNs and infinities (F-12): changed in three places

- As specified: a NaN the FPU makes is `7FFF.FFFFFFFFFFFFFFFF` (D011 to D015); a NaN that passes through keeps its
  sign and its whole mantissa in every precision, with the signalling bit made quiet (D016 to D028).
- **Widening a NaN from single or double does not set the integer bit**: `$FFD23456` becomes
  `FFFF.5234560000000000`, `$7FF4000000000001` becomes `7FFF.6000000000000800` (D029, D030, D031, D339, D340).
- **An infinity that passes through keeps the integer bit it came with**: `7FFF.8000000000000000` stays so
  through FMOVE, FADD, FNEG and from packed decimal (D032 to D037, H094), and counts as an infinity (I is set). An
  infinity the FPU makes, or one from single, has mantissa 0 (D038, D039).
- **FCMP with a NaN as either operand sets NAN alone, never N** (D261 to D267). FTST of a NaN sets N from its
  sign (D268 to D271).
- An unnormalised zero becomes a true zero with its sign (D040 to D043).

### 3.2 Rounding precision and range (F-15, F-16): changed in three places

- FMOVE, FABS, FNEG, FSQRT, FMOD, FREM, FSCALE and the four basic operations round once to FPCR's precision and
  check that precision's range, as specified.
- **FINT, FINTRZ and FGETMAN do not**: whatever the precision, their result has all 64 bits and no overflow or
  underflow. FINT rounds to an integer in FPCR's mode, and that is all (D074, D075, D078, D079, D090, D091, D094,
  D095, D106, D107, D110, D111, D306).
- **A result below the range of single precision stays in the register unnormalised, with exponent `$3F81`** and
  the denormalised mantissa; one that rounds to zero is `3F81.0000000000000000` with Z set (D069, D071, D073,
  D077, D081, D083, D085, D087, D089, D093, D097, D099, D116). The value is the one specified; the specification
  had it normalised, and a true zero. Double precision was not asked with a result that small: by the same rule,
  exponent `$3C01`.
- **FMOVECR rounds the mantissa to the precision and checks no range** (section 3.6).
- The bottom of the extended range: all 44 cases as specified (D119 to D162).

### 3.3 FSGLMUL and FSGLDIV (F-17): changed in one place

- FSGLMUL cuts both operands to 24 bits and sets no INEX2 for what it cut off (D174). **FSGLDIV does not cut
  them: INEX2 is set when the full operands do not divide exactly** (D186).
- Both round to 24 bits and keep the extended exponent range (D163 to D187).
- Far below the range the result is shifted first and rounded at bit 40: rounded away from zero it is
  `0000.0000010000000000` (D325, D327, D329, D331), as WinUAE has it (`tests/WINUAE.md`, difference 12). The model
  gave the last bit of 64.

### 3.4 FSCALE, zero remainders, the logarithm of 1 (F-18): changed in one place

As specified (D192 to D210, D212, D214). **The logarithms of 1 give -0 when FPCR rounds toward minus infinity**
(D211, D213, D215), +0 otherwise; FACOS of 1 is +0 in both (D208, D209).

### 3.5 Stores (F-19 to F-21)

- **An integer store with OPERR sets INEX2 as well when the number was no integer** (D216, D217, D221, D229,
  D230, D234, D242, D243, D247, D257); an integer too large, an infinity and a NaN give OPERR alone.
- Packed decimal outwards: **every digit the chip gave is the correctly rounded one** (H062 to H070, H072, H073
  and the rest of H001 to H081), but for the smallest denormalised number, where the chip stores
  `49334000 00000000 00000000` with OPERR and INEX2 (H071), which is not a conversion of that number. This FPU
  keeps the right digits there (a deliberate difference, section 8).
- Packed decimal inwards: the chip is the nearest number in 31 of 35 cases and one unit off in 4 (H087, H088,
  H090, H105).
- **k-factor above 17 is an operand error for a number only** (H013 to H016, E042). A zero, an infinity or a NaN
  is stored as with any k, without OPERR (H024, H028, H032, H036, H040), and a signalling NaN sets SNAN alone
  (H044, E068, E069).
- **k-factor of 0 or below: a number that rounds to zero at that place is stored with digits 0 and exponent
  -|k|, INEX2 set** (H051, H052, H053, H055, H056): 0.00123456 with k = 0 gives `00000000 00000000 00000000`, with
  k = -1 `40010000 00000000 00000000`. The specification kept one digit. Not asked: a number that rounds up
  to one unit there (0.7 with k = 0); design: the correctly rounded digit.

### 3.6 FMOVECR (F-24): changed

**The owner, 18 December 2026 (O-35, "use your recommendations"): F-24 follows the chip.** FMOVECR returns the
chip's three imperfect constants and its patterns at the unnamed offsets, and offsets `$40` to `$7F` take line F.
The reason: software that was tested on real chips has seen these values and no others. The exact constants
would be better numbers, but they would be this FPU's own.

- **Offsets `$40` to `$7F`: line F** (section 2.3).
- **No range check.** In single or double precision a constant is rounded to 24 or 53 bits and keeps its exponent,
  without OVFL: `$3F` in single precision, rounding up, is `7525.C460530000000000` (C192, C196, C200, C203, C204,
  C207, C208, C211, C212, C215, C216, E075, E076).
- **Three of the 22 constants are not the correctly rounded ones.** The chip's ROM holds 64 bits and a little
  more; the four modes show how it rounds:

| Offset | Constant | To nearest and toward zero | Toward plus infinity | INEX2 | Against the exact value |
|---|---|---|---|---|---|
| `$0B` | log10 2 | `3FFD.9A209A84FBCFF798` | `…F799` | set | to nearest should be `…F799` (C012, C133, C134) |
| `$0C` | e | `4000.ADF85458A2BB4A9A` | `…4A9B` | set | to nearest should be `…4A9B` (C013, C137, C138) |
| `$0E` | log10 e | `3FFD.DE5BD8A937287195` | the same | **clear** in extended precision; set in single and double | counts as exact (C015, C145, C146) |

  The other 19 round as the exact value does in all four modes asked (C001, C014, C016, C049 to C064, C129 to C216).
- **Offsets the manual does not name** (extended precision, to nearest; other modes were not asked):

| Offset | FP0 | FPSR |
|---|---|---|
| `$01` | `4001.FE00068200000000` | `$00000000` |
| `$02` | `4001.FFC0050380000000` | `$00000000` |
| `$03` | `2000.7FFFFFFF00000000` | `$01000000` |
| `$04` | `0000.FFFFFFFFFFFFFFFF` | `$00000000` |
| `$05` | `3C00.FFFFFFFFFFFFF800` | `$00000000` |
| `$06` | `3F80.FFFFFF0000000000` | `$00000000` |
| `$07` | `0001.F65D8D9C00000000` | `$01000000` |
| `$08` | `7FFF.001E000000000000` | `$01000000` |
| `$09` | `43FF.000E000000000000` | `$00000000` |
| `$0A` | `407F.0006000000000000` | `$00000000` |
| `$10` to `$2F` | `4000.0000000000000000` | `$04000000` (Z) |

  (C002 to C011, C017 to C048.) The specification had +0 for all of them.

### 3.7 The predicates (F-11): changed

All 32 predicates for all 16 sets of condition codes (P00 to P15, `tests/fpu/chip/pred.txt`). **28 follow the
manuals' equations everywhere. OR and NE, and their signalling twins GLE and SNE, do not when Z and NAN are both
set** (P05, P07, P13, P15), a set that only a move to FPSR can make:

| Predicate | The manuals | The chip |
|---|---|---|
| OR (`$07`), GLE (`$17`) | not NAN | Z or not NAN |
| NE (`$0E`), SNE (`$1E`) | not Z | NAN or not Z |

BSUN is set by the 16 signalling predicates whenever NAN is set, as specified. WinUAE's data has the same
(`tests/WINUAE.md`, difference 5).

### 3.8 Confirmed without change

| Decision | What | Cases |
|---|---|---|
| F-3 | command words with bit 6 take line F | B039 to B051 |
| F-4 | the 19 redundant codes do what FE A.4's last column guessed | B001 to B038 (32 the same bits, 6 transcendental results within a few units) |
| F-5 | control register list 000 is FPIAR; spare bits ignored; an empty list moves nothing | D008 to D010, D334, D336, D337 |
| F-7 | FScc and byte or word stores to Dn change the low part only | D006, D228, D241, D254 |
| F-8 | registers after a null FRESTORE | A06 |
| F-9 | precision 11 rounds as double; FPSR's spare bits read 0 | D001 to D005 |
| F-10 | when FPIAR is loaded | D338, E078, E079, the IAR column of group E |
| F-13 | the quotient byte | D044 to D067 |
| F-25 | **FATANH of +1 is plus infinity, of -1 minus infinity, DZ set**: the owner's decision stands, the three manuals misprint | G001 to G008, E026 |
| F-26 | FLOGNP1 of -1 is minus infinity with DZ | G009 to G012, E064 |
| F-27 | a pending exception stays until FSAVE or FRESTORE; a handler that only does RTE comes back | A20, A44 to A46 |
| F-29 | RTE of frame `$9` | every store that trapped came back |

F-5, one case differs from the probe's table: list `$C0` with mode 10 to -(A0) leaves FP1 at the lowest address
(D335). The core as built already does that; the probe's expected value was wrong.

## 4. The transcendental functions (F-22, F-23)

The owner's rule: within the error the 68882's documentation states (one unit of double precision, 2,048
units of the last place of extended), not bit for bit. 512 results of the chip were compared (groups G, T, B and
E), each with the exact value correctly rounded (`tools/fpu/fpu_model.py` with mpmath) and with this FPU's
result for the same operand (`tb/fpu/chip.sh`). In units of the last place of extended precision, the largest
of each:

| Function | Cases | Chip from exact | This FPU from exact | This FPU from the chip | Same bits as the chip |
|---|---|---|---|---|---|
| FACOS | 27 | 57 | 0 | 57 | 7 |
| FASIN | 27 | 51 | 0 | 51 | 7 |
| FATAN | 36 | 62 | 1 | 62 | 16 |
| FATANH | 21 | 89 | 0 | 89 | 1 |
| FCOS | 22 | 131 | 0 | 131 | 0 |
| FCOSH | 24 | 98 | 0 | 98 | 8 |
| FETOX | 36 | 374 | 0 | 374 | 9 |
| FETOXM1 | 26 | 65 | 0 | 65 | 9 |
| FLOG10 | 28 | 98 | 0 | 98 | 10 |
| FLOG2 | 29 | 100 | 0 | 100 | 7 |
| FLOGN | 33 | 91 | 0 | 91 | 11 |
| FLOGNP1 | 27 | 67 | 0 | 67 | 6 |
| FSIN | 29 | 165 | 0 | 165 | 4 |
| FSINCOS | 20 | 73 | 1 | 73 | 0 |
| FSINH | 24 | 232 | 0 | 232 | 1 |
| FTAN | 21 | 342 | 0 | 342 | 1 |
| FTANH | 26 | 51 | 0 | 51 | 7 |
| FTENTOX | 29 | 472 | 0 | 472 | 5 |
| FTWOTOX | 27 | 17 | 0 | 17 | 12 |

- **The chip keeps its promise** on all 512: at most 472 units of 2,048. **This FPU is the nearest number or one
  unit from it** on the same operands, so it is always nearer to the exact value than the chip is. The two
  agree bit for bit in 121 of 512.
- **FPSR is the same in all 512**, INEX2 included (also for 2^3, 10^2, log2 1024: set, G239 to G243's kind).
- **Large arguments of FSIN, FCOS, FTAN and FSINCOS (F-23).** Of the 16 arguments between 2^11 and 2^62, the
  chip is further than 2,048 units from the exact value in 15 (T125 to T128, T141 to T144, T286 to T288, T301 to
  T304), by up to a few parts in 10,000 at 2^58: its reduction by pi loses bits as the argument grows. Above
  10^20 its results have nothing in common with the exact ones (G225 to G236). This FPU reduces exactly up to
  2^67 and so differs from the chip there (a deliberate difference, section 8). These 28 vectors are kept for
  information and are not compared.
- FSINCOS with both results to one register leaves the sine (G237, G238).

## 5. The chip's speed (group Z)

1,000 of each instruction in a loop (the instruction and a DBRA), timed with ReadEClock in ticks of the E clock,
709,379 a second on a PAL machine; the least of 5 passes in each run. The loop alone (Z00) takes 113 ticks in run 1
and 112 in run 2.

**The 68882 runs at 50 MHz, from the same clock as the 68030** (the owner, O-33), so one tick over 1,000
instructions is 50,000,000 / 709,379 / 1,000 = 0.0705 clocks an instruction, and the figures below are good to
about a tenth of a clock. The lesser of the two runs is used. "With the loop" is what was measured; "alone" has
the 112 ticks of the empty loop taken off. Both include the 68030's share of the instruction (it fetches it and
hands it and its operand to the coprocessor); the probe cannot separate that from the 68882's own work.

| Instruction | Ticks, run 1 and run 2 | 68882 clocks (50 MHz), with the loop | 68882 clocks, alone | Time, alone |
|---|---|---|---|---|
| the loop alone (DBRA) | 113, 112 | 8 | | 0.16 us |
| FMOVE.X FP1,FP0 | 382, 381 | 27 | 19 | 0.38 us |
| FADD.X FP1,FP0 | 608, 607 | 43 | 35 | 0.70 us |
| FMUL.X FP1,FP0 | 874, 875 | 62 | 54 | 1.07 us |
| FDIV.X FP1,FP0 | 1,332, 1,333 | 94 | 86 | 1.72 us |
| FSQRT.X FP1,FP0 | 1,344, 1,344 | 95 | 87 | 1.74 us |
| FSIN.X FP1,FP0 | 5,337, 5,336 | 376 | 368 | 7.36 us |
| FETOX.X FP1,FP0 | 5,309, 5,309 | 374 | 366 | 7.33 us |
| FMOVE.P FP1,(A2){#17} | 19,533, 19,534 | 1,377 | 1,369 | 27.4 us |
| FMOVE.D (A2),FP0 | 654, 653 | 46 | 38 | 0.76 us |

**Against this FPU.** One clock of the chip is 20 ns, one of this core at 12x is 11.75 ns, so a 68882 clock is
1.70 of ours. The chip's column is "alone" from the table above:

| Instruction | The chip: 68882 clocks | The same time in this core's clocks | This core, as built: its clocks | That in 68882 clocks (20 ns) |
|---|---|---|---|---|
| FMOVE.X FP1,FP0 | 19 | 32 | 10 | 6 |
| FADD.X FP1,FP0 | 35 | 59 | 16 | 9 |
| FMUL.X FP1,FP0 | 54 | 91 | 19 | 11 |
| FDIV.X FP1,FP0 | 86 | 146 | 81 | 48 |
| FSQRT.X FP1,FP0 | 87 | 148 | not measured | |
| FSIN.X FP1,FP0 | 368 | 627 | about 550 | about 323 |
| FETOX.X FP1,FP0 | 366 | 624 | 543 | 319 |
| FMOVE.P FP1,(A2){#17} | 1,369 | 2,331 | up to about 3,450 (the longest case; this operand was not measured) | up to about 2,027 |
| FMOVE.D (A2),FP0 | 38 | 65 | 21 | 12 |

- This core's column is from `FPU_ARCH.md` 10.4 and 10.2 (20 of the same instruction in a row, reads in 2 clocks) and
  is the state of `main`, before the branch `a10-fpu-speed`. It was not measured with the probe's loop, so it
  compares with "alone", and only roughly: the two were not measured the same way.
- The figure to beat is the time, not the count of clocks: this core's clock is 1.70 times faster, so it may take
  1.70 times the chip's clocks for the same speed (the third column).
- The processor: the empty loop takes 0.158 us an instruction, 8 clocks of 50 MHz.
- Some "most" values are a quarter of a millisecond higher (FDIV 1,565, FSIN 5,563): an interrupt of the system
  fell into the loop. The least is the figure.
- Not known: the chip's mask and marking, so whether 50 MHz is within what is printed on it.

## 6. Still open

| Point | Why |
|---|---|
| Does the RESET instruction reset the FPU (F-8) | not asked: it resets the Amiga too; it is the board's wiring |
| Bus errors inside an FP instruction (F-32) | not asked: not safe |
| FRESTORE of a busy frame from elsewhere (F-30) | not asked: the chip could hang. This FPU refuses busy frames |
| The unnamed FMOVECR offsets in other rounding modes and precisions | not asked; design: the pattern of section 3.6 rounded like a constant |
| A result below double precision's range under double precision (exponent `$3C01`) | not asked; by the rule of single precision |
| k-factor of 0 or below with a number that rounds up to the first place | not asked; design: the correctly rounded digit |
| Two infinities with different integer bits as operands | not asked; design: the source's |
| An infinity with the integer bit as the argument of a function that gives an infinity (FSINH, FCOSH, FETOX, FETOXM1, FTWOTOX, FTENTOX, the logarithms, FLOGNP1) | not asked; design: the result keeps the argument's integer bit, as FMOVE, FADD and FNEG do on the chip (D032 to D037). Model and RTL agree on it since 19 December 2026 |
| The condition codes of a result that an enabled SNAN, OPERR or DZ holds back, where the chip was not asked | design: those of the result that would have been written (section 2.2) |
| The idle frame's second word of long 0 | left `$FFFF` as before |
| The second register's place in the odd FMOVEM (D335) | only the first 12 bytes were recorded |
| Which mask the chip is, and what is printed on it | not given by the owner (O-33); the clock is known: 50 MHz, the same as the 68030's |

## 7. What the test benches take from this

- `tests/fpu/chip/unit.vec`: 1,261 vectors, each one command with the chip's result (`tools/fpu/probe/chipvec.py`
  writes it from the two files and the probe's table). `tb/fpu/chip.py` runs them on the unit: 686 bit for bit,
  512 transcendental (the owner's accuracy, FPSR equal), 35 packed decimal inwards (one unit), 28 for information.
- `tests/fpu/chip/pred.txt` and `const.txt`: the predicates and all of FMOVECR.
- `tb/fpu/chip_core.py`: a program for the core with the FPU, 73 values: the predicates, FMOVECR's line F, who
  reports a pending exception, the handler's frame, the trace, FSAVE, FPIAR after line F, the odd FMOVEM.
- `tb/fpu/chip.sh` runs both. **On the RTL of 18 December 2026 (before any change): 158 of 1,233 unit vectors and
  21 of 73 values on the core fail.** The log of that day lists the changes they call for.
  **On the RTL of 19 December 2026 (branch `a10-chipfix`, the 11 changes built): 0 of 1,233 unit vectors and 0 of
  73 values on the core fail**, with wait states 0 and 3. The five differences of section 8 are not asked by the
  vectors and stay.

## 8. Where this FPU does not follow the chip (the owner, 18 December 2026)

The owner on O-34, in their own words: "use your recommendations". So these five stay as built. Each is a
deliberate difference from the chip, not an open point and not a fault to be put right. None can be seen by
software written to the manuals.

| # | The chip | This FPU | Why | Decision, cases |
|---|---|---|---|---|
| 1 | reports a pending exception with frame `$0` or frame `$9`, by its own timing | **frame `$0` always**, at the instruction that reports | the chip is not repeatable here: the same case gave `$9` in one run and `$0` in the other. `$9` means the culprit was still running, and this FPU has no overlap, so it never is. A handler for a 68882 has to take both frames | F-28; E051, E057, section 2.1 |
| 2 | writes a busy frame (`$1FD4`, 216 bytes) when FSAVE arrives inside FMOVE.P or FMOD | **no busy frames: FSAVE waits** for the instruction's end and writes an idle frame; FRESTORE refuses a busy frame with the format error | without overlap there is no half-done instruction to save. Software cannot count on a busy frame: behind six other instructions the chip gave idle too. The 216 bytes are the chip's internal state, which no document describes | F-30; A14, A15, A10 to A13, A16 to A18, section 2.4 |
| 3 | sine, cosine and tangent lose accuracy above 2^11 and are outside the documented error in 15 of 16 samples | **exact reduction** of the argument up to 2^67 | the chip breaks its own documented limit there; this FPU keeps it. The owner's rule is the documented error, not the chip's bits | F-23; T125 to T128, T141 to T144, T286 to T288, T301 to T304, G225 to G236, section 4 |
| 4 | stores `49334000 00000000 00000000` with OPERR and INEX2 for the smallest denormalised number in packed decimal | **the correctly rounded digits**, as for every other number | what the chip stores is not a conversion of that number, and it is the one case of H001 to H081 where its digits are not the right ones | F-20; H071, section 3.5 |
| 5 | with an exception pending and a command that exists with an illegal addressing mode: line F first, the exception at the next instruction | **the pending exception first, then line F**, as in every other case | the chip's order there comes from its overlap; with a command word that does not exist it reports the exception first itself (A52). One rule for both | F-28; A53, A52, section 2.3 |

The chip's test vectors do not ask for the chip's behaviour in any of the five: the 28 vectors of H071 and of
the large arguments are kept for information and not compared (`tests/fpu/chip/README.md`, kind I); the program
for the core expects frame `$0` (`tb/fpu/chip_core.py`); busy frames and A53 are not in it.
