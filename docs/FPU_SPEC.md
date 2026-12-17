# Specification: the FPU, as a 68882

Session A10, part 1 (16 December 2026), row A10 of `docs/PLAN.md`. It says
**what** software must see: an MC68882 beside an MC68020. How it could be built,
its size and its clocks are in `docs/FPU_ARCH.md`; how it will be tested is in
`tests/FPU_TEST_PLAN.md`. What has been built of it since is in
`docs/FPU_ARCH.md` section 10.

## 1. Sources and method

- **FPUM**: the MC68881/MC68882 User's Manual, first edition. A scan whose
  text layer has errors: encodings, tables, constants and bit layouts were
  read from the page images, and each part says which pages.
- **BR509**: the MC68882 Technical Summary. **UM** and **PRM**: the two manuals
  `SPEC.md` is made from, here for the coprocessor interface and as a second
  reading of every FPU instruction. (The PRM also covers the 68040's FPU; only
  what it says of the 68881 and 68882 was used.)
- General knowledge is marked `[GK]` where it stands.
- No FPU source code of any implementation was read, and no oracle was used for
  this specification.
- Everything is restated in this project's words. Page references are to
  printed page numbers.

The owner's decisions it follows (row A10): a 68882 to software; the
transcendental instructions inside the FPU; basic operations IEEE-exact in every
rounding mode and precision; transcendentals within the documented error; overlap
with integer instructions later, but not ruled out.

## 2. The parts

| File | Tag | Contents |
|---|---|---|
| [`spec/fpu-model.md`](spec/fpu-model.md) | FM | FP0 to FP7, FPCR, FPSR, FPIAR; the formats B, W, L, S, D, X, P with denormals, unnormals, infinities and NaNs; the intermediate result, rounding and range control; output conversions; packed decimal with its k-factor; the accuracy promised; condition codes and the 32 conditional predicates |
| [`spec/fpu-instr.md`](spec/fpu-instr.md) | FI | Every instruction: encoding, operands, operation, special operands, condition codes, exceptions; the constants of FMOVECR with their bit patterns |
| [`spec/fpu-encoding.md`](spec/fpu-encoding.md) | FE | The decode map for line F with coprocessor number 1, all 128 extension codes, what is illegal and who finds it, counts for checking a decoder; the coprocessor interface as a real pair has it; **part C: what of it a program can see** |
| [`spec/fpu-exceptions.md`](spec/fpu-exceptions.md) | FX | The eight exceptions, when they are taken, the stack frames, what a handler must do; FSAVE and FRESTORE and the state frames; telling a 68881 from a 68882; what is promised about overlap |

Notation and status words are those of `SPEC.md` sections 3 and 5.

**Checks made between the parts.**
- The encodings were taken twice, from the instruction pages (FI) and from
  FPUM 4.7 to 4.9 (FE), and compared by a script: 96 forms are the same. What is
  left over on either side is four general lines of FI without a fixed
  operation, and two FMOVEM forms that differ only in how they write the EA field of -(An).
- The 22 constants of FMOVECR were calculated twice, independently, with the same bits.
- Four points were looked at again on the page images: the 68882's state frames
  (FPUM 6-30), the null frame (6-31), FATANH (4-26), and the rule for FPIAR (2-7).

## 3. What a 68882 is, in short

What a designer is most likely to get wrong:

1. **An exception belongs to the next FP instruction.** The instruction that
   causes it finishes; the trap comes when the next arithmetic or conditional
   instruction (FNOP too) starts, with that instruction's address on the stack.
   FPIAR names the culprit. Only FMOVE to memory or Dn traps on itself, after the store,
   with frame `$9`.
2. **Taking the trap does not clear it.** A handler has to FSAVE, set bit 27 of the
   BIU flags and FRESTORE, or it loops. The 68881 forgot by itself.
3. **The vector is worked out when the trap is taken**, from the exception byte and
   the enables at that moment.
4. **FMOVEM, moves of the control registers, FSAVE and FRESTORE** run with an
   exception pending and leave it alone (FSAVE saves and clears it).
5. **Extended precision is not the x87's.** Exponent field 0 weighs 2^-16383, and a
   number with exponent 0 and the integer bit set is an ordinary one. A
   reference model made for x87 is wrong at the bottom of the range.
6. **Underflow is detected before rounding,** and an exact tiny result sets it too.
7. **The rounding precision in FPCR also limits the exponent,** and applies to every
   result in FPn, moves between registers included.
8. **FSAVE** gives `$1F38` and 60 bytes when idle, a null frame after
   reset: that is how software knows a 68882.
9. **Extension codes the manual calls redundant do not trap.** Only undefined command words do.

## 4. Decisions

**Where a suggestion in a part file differs from this section, this section wins.**
Status as in `SPEC.md`: fixed, provisional (a reasoned default, to be confirmed or
changed), design (the designer's choice). **Owner** marks a decision that changes what software
can see, or where the printed manual is set aside. The owner answered all of them on 16 December 2026,
as recommended (the log of that day, O-24 to O-26).

### 4.1 Attachment and decoding

| id | Decision | Status | Covers |
|---|---|---|---|
| F-1 | **The FPU is built into the core. There are no coprocessor interface registers (CIRs)** and no coprocessor cycles in CPU space. Everything in FE part C.1 is reproduced. Reasons: nothing the manuals tell software to do for normal use, detection, context switches or exception handling needs the CIRs; their only uses on an MC68020 are to diagnose a protocol violation and to look for a suspended FSAVE or FRESTORE, and neither can arise; and a separate unit costs clocks in every FP instruction and several hundred cells (`FPU_ARCH.md` 2). | fixed (**owner**, 16 December 2026, O-24) | |
| F-2 | MOVES with function code 7 to `$00022000`-`$0002201F` gets a bus error, as from a machine without a coprocessor there. **As built (A10, part 3), with the FPU build only:** every access with function code 7 that is not an interrupt acknowledge and would go to the Amiga's bus gets the bus error, without a bus cycle, not just the FPU's 32 bytes: there is nothing in CPU space on this machine. The core then takes vector 2. Without the FPU such an access still goes to the same address of the Amiga's 24-bit space, where **a write changes Chip RAM**, and the core takes a bus error with function code 7 for a spurious interrupt. | fixed (**owner**, with F-1) | U-FE-10 |
| F-3 | Coprocessor number 1 goes to the FPU; all others stay as `SPEC.md` D-2 says. Illegal first words, EA modes and command words take vector 11, frame `$0`, before anything has changed, as FE A.7. | fixed | |
| F-4 | The 19 redundant extension codes do not trap. Each does the operation of the last column of FE A.4; that column is a guess, so the decoder may choose another if it is cheaper. | design | U-FE-1 |
| F-5 | Odd FMOVEM forms: control register list 000 acts as FPIAR; a mode that does not fit the EA gives the order and the list layout while the EA gives the addresses; spare bits are ignored; an empty data register list moves nothing and leaves An. | provisional | U-FE-2, U-FE-3, U-FE-4, U-FI-14 |
| F-6 | FPIAR does not change on a line-F exception. | provisional | U-FE-5 |
| F-7 | FTRAPcc's operand words are skipped. FScc, FMOVE.B and FMOVE.W to Dn change only the low part. | fixed | U-FI-16, U-FI-21 |

### 4.2 Registers and NaNs

| id | Decision | Status | Covers |
|---|---|---|---|
| F-8 | After reset and after FRESTORE of a null frame: FP0 to FP7 hold `$7FFF`, mantissa all ones; FPCR, FPSR and FPIAR are 0. The RESET **instruction** does not reset the FPU; the reset input does. | provisional | U-FM-1, U-FE-11 |
| F-9 | FPCR precision 11 is stored as written and rounds as double. FPSR bits 31-28 and 2-0 read 0. | provisional | U-FM-2, U-FM-3 |
| F-10 | FPIAR is loaded at the start of an arithmetic instruction only if at least one of the enables SNAN to INEX1 is set, and by a BSUN trap. | provisional | U-FM-6 |
| F-11 | A conditional instruction that does not raise BSUN leaves the exception byte alone. | provisional | U-FM-4 |
| F-12 | A NaN the FPU makes is positive, `$7FFF` with all ones. A NaN that passes through keeps its sign and its whole mantissa, whatever the precision; the signalling bit is set to quiet. Widening from S or D sets the integer bit. An infinity written to FPn has mantissa 0; FMOVEM moves every pattern unchanged. An unnormalised zero keeps its sign. | provisional | U-FM-7, U-FM-8, U-FM-9, U-FM-10, U-FM-11 |
| F-13 | The quotient byte is left alone when FMOD or FREM ends in an operand error or a NaN. With a zero destination or an infinite source the quotient is 0 with the exclusive OR of the signs. | provisional | U-FM-5, U-FI-6 |
| F-14 | When an enabled SNAN, OPERR or DZ holds back the result, the condition codes stay as they were. FSINCOS then writes neither register. FCMP and FTST count as held back too: with SNAN enabled a signalling NaN leaves their condition codes as they were. | provisional | U-FX-4, U-FI-17 |

### 4.3 Arithmetic and formats

| id | Decision | Status | Covers |
|---|---|---|---|
| F-15 | **One rule for every instruction that writes a number to FPn**, FMOVE, FABS, FNEG, FSQRT, FINT, FINTRZ, FGETMAN, FMOVECR, FMOD, FREM and FSCALE included: round once to FPCR's precision and mode, check that precision's exponent range, set OVFL, UNFL and INEX2 by the general conditions. Some instruction pages list these bits as cleared; that is right for extended precision only. FINT rounds to an integer first. The exceptions are FMOVEM, which changes nothing, and FSGLMUL and FSGLDIV (F-17). | provisional | U-FM-12, U-FI-1, U-FI-2, U-FI-4, U-FI-12, E-FI-1, E-FI-8 |
| F-16 | Denormalised results: exponent field 0 is not special for FPn in extended precision; a single or double denormal sits in FPn as a normalised extended number. FGETEXP and FGETMAN normalise their operand first. Storing a denormalised register as X sets UNFL and is exact. | fixed (the store: provisional) | U-FM-13, U-FM-14, U-FM-17, U-FI-5, U-FI-18 |
| F-17 | FSGLMUL and FSGLDIV cut both operands to 24 significant bits without INEX2, round the result to 24 bits and keep the extended exponent range. A result below that range is shifted first and then rounded at bit 40 (U-FM-15 wins over the order on the FI page). | provisional | U-FM-15, E-FI-9 |
| F-18 | FSCALE by 2^14 or more always overflows, by -2^14 or less always underflows; the exponent field of the exceptional operand is then 0 (as built). An exactly zero remainder has the sign of the destination. FACOS and the logarithms of 1 give +0, exact. | provisional | U-FI-15, U-FI-19, U-FI-20 |
| F-19 | An integer store with OPERR does not set INEX2. A packed store sets it as if there were no OPERR. A quiet NaN stored as an integer is an operand error. | provisional | U-FM-16, U-FI-3 |
| F-20 | Packed decimal is converted as accurately as the 72-bit data path allows; the manual's bounds (0.97 units in round-to-nearest, 1.47 otherwise) are what must hold. The last digit of a real chip is not documented. Digits above 9 count with their value; a packed NaN's mantissa is copied as it is; a zero has exponent 0. | provisional | U-FM-18, U-FM-19, U-FM-20, U-FM-21 |
| F-21 | k-factor: above 17 is an operand error for every operand (a signalling NaN then sets SNAN and OPERR); at 0 or below the number of digits is kept between 1 and 17 without one. | provisional | U-FM-22, U-FM-23, U-FM-24 |
| F-22 | Transcendental functions: the limit is the manual's, one unit in the last place of double precision (2,048 units of extended; the manual misprints 4,096). The design aims at 1 unit of extended (as built, A10 part 4: at most one unit in the last place of the result's precision, the nearest number in about 99 of 100 cases). INEX2 is set for every in-range non-zero operand, also where the result happens to be exact (2^3); the special operands of the tables are exact. pi and pi/2 as results are rounded by FPCR. | design | U-FM-25, U-FI-7, U-FI-8, U-FI-10 |
| F-23 | FSIN, FCOS, FTAN and FSINCOS of an argument above about 10^20: any value in the function's range, INEX2 set. | design | U-FI-9 |
| F-24 | FMOVECR: the exact constant rounded once. Offsets not in the table give +0. | provisional | U-FI-11, U-FI-13, U-FE-12 |
| F-25 | **FATANH of +1 is plus infinity, of -1 minus infinity** (DZ set in both). FPUM 4-26, FPUM 6-13 and PRM 5-20 print it the other way round; that contradicts the function itself, and the three texts read like one text reprinted. | **owner**, 16 December 2026 (O-26): the mathematical sign. Provisional until the probe has run on the owner's 68882 (section 6) | E-FI-3, E-FX-1 |
| F-26 | FLOGNP1 of -1 is minus infinity with DZ, as FPUM 6-13 says for the logarithms; its own page says NaN. | provisional | E-FI-4 |

### 4.4 Exceptions and state frames

| id | Decision | Status | Covers |
|---|---|---|---|
| F-27 | **A pending exception is cleared only as on a 68882:** by FSAVE (which saves it), by FRESTORE of a null frame, or of an idle frame with bit 27 set. A handler that only does RTE comes back for ever. The other choice, to clear it when the trap is taken as a 68881 does, would be kinder to old 68881 handlers, but it is not a 68882, and it would break a nested handler that saves the state in between. | fixed (**owner**, 16 December 2026, O-25) | U-FX-16 |
| F-28 | A pending exception is always reported before the next instruction (frame `$0`), and FMOVE to memory or Dn reports its own after the store (frame `$9`, +`$0C` zero, +`$10` zero for Dn). If nothing is both set and enabled any more when it would be reported, it is dropped. | design | U-FE-6, U-FE-8, U-FX-1, U-FX-12, U-FX-14 |
| F-29 | **RTE accepts frame `$9`** and goes on at the stacked PC. This changes `SPEC.md` D-30. | fixed | |
| F-30 | FSAVE writes null and idle frames only. Null until the first instruction that reaches the FPU (FSAVE and illegal command words do not count); its format word is `$0038`: the manual leaves the size undefined, and so even a program that skips the FNOP finds a 68882. FRESTORE accepts version 0 of any size and `$1F38`; every other word, busy frames included, takes the format error, with An unchanged and nothing pending. | provisional | U-FX-6, U-FX-7, U-FX-8, U-FX-10, U-FE-13 |
| F-31 | Idle frame: command register, exceptional operand, operand register and BIU flags at their documented places, with the values of FX section 14. The exceptional operand is the source operand for SNAN, OPERR and DZ, for OVFL and UNFL the result rounded to 64 bits in FPCR's mode, before its precision and range are applied, as FX 4 has it (exponent: the low 15 bits), and is left alone by an inexact result. While an exception is pending the command register holds the culprit's word. FRESTORE reads these fields and bit 27 and ignores the rest. | design | U-FX-2, U-FX-3, U-FX-5, U-FX-11, U-FX-17 |
| F-32 | An FP instruction changes no FPU state and leaves An restorable until its last operand read has succeeded; after a bus error it runs again from its start (as D-29). FSAVE clears the pending exception only after its last write. The order is in FX 10.5. | design | U-FE-7, U-FX-15 |
| F-33 | Interrupts are taken between instructions. The longest FP instruction is estimated at about 250 clocks, 2.5 us at 14x (`FPU_ARCH.md` 7). **As built this does not hold for FMOD and FREM:** up to about 32,800 clocks, 330 us at 14x, with operands 32,767 powers of two apart. **The owner, 17 December 2026 (O-32): an interrupt may abandon FMOD and FREM, which then start again** (nothing has changed before their end). **Built in A10, part 4** (`FPU_ARCH.md` 10.3.1). With packed decimal and the transcendental functions built, the longest instruction that holds an interrupt off is a packed store, up to about 3,450 clocks, 35 us at 14x and 41 us at 12x. | design; **owner** for FMOD and FREM | U-FE-9, U-FX-13 |
| F-34 | A traced FMOVE to memory that traps: its exception processing, then the trace's at once (as D-27). For all others the trace comes first and the exception waits for the next FP instruction. | provisional | U-FX-9 |

### 4.5 Misprints

The parts list 77 misprints and contradictions with the reading adopted: FM 11.2, FI 9.2, FE D.2 and FX 16. The ones most
likely to trip a designer:

- PRM section 5 prints wrong second words for FATAN, FCMP, FCOSH, FETOX, FETOXM1 and
  FMOD. The FPUM's are right.
- FPUM 4-76 prints `11` for the first two bits of FMOVEM of control registers; it is `10`.
- The predicate UGE lacks the bar over N in both manuals; as printed it is ULE.
- FDBcc's displacement counts from instruction + 4.
- FPUM 4-100 gives 0 as the cosine of 0; FPUM 4-106 and the PRM differ on the
  difference of unlike zeros; the FDIV tables have a wrong sign for (+0) / negative.
- FPUM 4-88 shows the 68881's frame sizes without saying so; the 68882's are `$38` and `$D4`.

## 5. What changes in the integer specification

When the FPU is built, not before. `SPEC.md` describes the core as it stands.

| Where | Change |
|---|---|
| Section 4, D-2 | coprocessor number 1 runs the FPU (F-3) |
| D-30 | RTE accepts frame `$9` (F-29) |
| D-27 | FTRAPcc joins the instructions whose trap is followed by a trace at once |
| D-28 | FBcc and FDBcc join the odd-target rule. The stacked PC is not documented: take that of Bcc and DBcc |
| D-29 | the restart rule of F-32 |
| D-31 | T0: FBcc and FDBcc when they branch, FTRAPcc when it traps |
| `spec/exceptions.md` | vectors 48 to 54 and frame `$9` are produced; vector 13 still never |

## 6. What cannot be settled from the documents

Only a real 68882 could tell, or an owner of one:
- the last bits of the transcendental functions and the last digit of packed decimal;
- the signs of FATANH at +1 and -1 (F-25);
- the k-factor outside its useful range (F-21), and what the redundant extension codes do (F-4);
- condition codes and quotient byte after a result that was held back (F-13, F-14);
- INEX2 together with OPERR (F-19).

The owner has a 68882, on an accelerator board in an A1200 (16 December 2026, O-30). The program
`tools/fpu/probe/` asks it these questions. Until its results are back, everything here stays provisional.

Since 18 December 2026 the probe asks every provisional point of section 4 that a running Amiga can be asked, in one run; `docs/LOG.md` of that day has the
list, point by point with the cases, and says how the answers will be taken in. Not asked: whether the RESET instruction resets the FPU (F-8), bus errors inside an
instruction (F-32), and FRESTORE of a busy frame the chip did not write itself (F-30).
