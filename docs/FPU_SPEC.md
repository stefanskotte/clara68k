# Carol68k: specification: the FPU, as a 68882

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
| [`spec/fpu-chip.md`](spec/fpu-chip.md) | FC | **What a real MC68882 answered** (18 December 2026): the two runs of the probe, every point where the chip differs from what the parts had guessed, the predicates, FMOVECR's ROM, the state frames, the accuracy of the transcendental functions, the chip's speed, and what is still open. **It wins over the other parts** |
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
   causes it finishes; the trap comes when the next FP instruction of any kind
   but FSAVE and FRESTORE starts (FNOP, FMOVEM and moves of the control registers too:
   the chip, F-28), with that instruction's address on the stack.
   FPIAR names the culprit. Only FMOVE to memory or Dn traps on itself, after the store,
   with frame `$9`.
2. **Taking the trap does not clear it.** A handler has to FSAVE, set bit 27 of the
   BIU flags and FRESTORE, or it loops. The 68881 forgot by itself.
3. **The vector is worked out when the trap is taken**, from the exception byte and
   the enables at that moment.
4. **Only FSAVE and FRESTORE** run with an exception pending (FSAVE saves and
   clears it). The manuals read as if FMOVEM and moves of the control registers did
   too; on the chip they report it (F-28).
5. **Extended precision is not the x87's.** Exponent field 0 weighs 2^-16383, and a
   number with exponent 0 and the integer bit set is an ordinary one. A
   reference model made for x87 is wrong at the bottom of the range.
6. **Underflow is detected before rounding,** and an exact tiny result sets it too.
7. **The rounding precision in FPCR also limits the exponent,** and applies to
   results in FPn, moves between registers included, but not to FINT, FINTRZ and
   FGETMAN, and FMOVECR checks no range (the chip, F-15, F-24). A result below
   single or double precision's range stays unnormalised in the register.
8. **FSAVE** gives `$1F38` and 60 bytes when idle, a null frame after
   reset: that is how software knows a 68882.
9. **Extension codes the manual calls redundant do not trap.** Only undefined command words do.

## 4. Decisions

**Where a suggestion in a part file differs from this section, this section wins.**
Status as in `SPEC.md`: fixed, provisional (a reasoned default, to be confirmed or
changed), design (the designer's choice). **Owner** marks a decision that changes what software
can see, or where the printed manual is set aside. The owner answered all of them on 16 December 2026,
as recommended (the log of that day, O-24 to O-26).

**Since 18 December 2026 a real MC68882 has answered** (`spec/fpu-chip.md`, FC). Status **chip** means: settled by
the chip's answer, with the cases named, and no longer provisional. "Changed" means the chip differs from what this
section said before and the text here is the new one. **The RTL of that day still does what the old text said**
where a row says changed; the log of 18 December 2026 lists the changes to the RTL in order, and
`tb/fpu/chip.sh` counts what fails until they are made (158 of 1,233 vectors on the unit, 21 of 73 values on the core).

**The owner answered the three questions of that entry on 18 December 2026** (the log's entry "the owner's answers to
O-33, O-34 and O-35"):
- **O-34, "use your recommendations": five deliberate differences from the chip stay as built.** Frame `$0` always
  (F-28); no busy frames, FSAVE waits (F-30); exact reduction of large trigonometric arguments (F-23); the right packed
  digits for the smallest denormalised number, H071 (F-20); the pending exception before line F also in A53 (F-28).
  Their rows say "kept difference"; FC 8 has each with its reason.
- **O-35, "use your recommendations": F-24 follows the chip**, its three imperfect constants and its patterns at the
  unnamed offsets included.
- **O-33:** the 68882 on the owner's board runs at 50 MHz from the 68030's clock; its mask and marking were not given.
  This decides nothing in this section; FC 5 has the chip's speed in its own clocks.

### 4.1 Attachment and decoding

| id | Decision | Status | Covers |
|---|---|---|---|
| F-1 | **The FPU is built into the core. There are no coprocessor interface registers (CIRs)** and no coprocessor cycles in CPU space. Everything in FE part C.1 is reproduced. Reasons: nothing the manuals tell software to do for normal use, detection, context switches or exception handling needs the CIRs; their only uses on an MC68020 are to diagnose a protocol violation and to look for a suspended FSAVE or FRESTORE, and neither can arise; and a separate unit costs clocks in every FP instruction and several hundred cells (`FPU_ARCH.md` 2). | fixed (**owner**, 16 December 2026, O-24) | |
| F-2 | MOVES with function code 7 to `$00022000`-`$0002201F` gets a bus error, as from a machine without a coprocessor there. **As built (A10, part 3), with the FPU build only:** every access with function code 7 that is not an interrupt acknowledge and would go to the Amiga's bus gets the bus error, without a bus cycle, not just the FPU's 32 bytes: there is nothing in CPU space on this machine. The core then takes vector 2. Without the FPU such an access still goes to the same address of the Amiga's 24-bit space, where **a write changes Chip RAM**, and the core takes a bus error with function code 7 for a spurious interrupt. | fixed (**owner**, with F-1) | U-FE-10 |
| F-3 | Coprocessor number 1 goes to the FPU; all others stay as `SPEC.md` D-2 says. Illegal first words, EA modes and command words take vector 11, frame `$0`, before anything has changed, as FE A.7. The chip: B039 to B051. | fixed; **chip** |  |
| F-4 | The 19 redundant extension codes do not trap. Each does the operation of the last column of FE A.4. **The chip does exactly what that column guessed** (B001 to B038: 32 the same bits, 6 transcendental results within a few units), so the column is no guess any more and the decoder may not choose otherwise. | fixed; **chip** | U-FE-1 |
| F-5 | Odd FMOVEM forms: control register list 000 acts as FPIAR; a mode that does not fit the EA gives the order and the list layout while the EA gives the addresses; spare bits are ignored; an empty data register list moves nothing and leaves An. The chip: D008 to D010, D334, D336, D337. In D335 (list `$C0`, mode 10, to -(A0)) the lowest address holds FP1, which is what the core as built does; the probe's table and the model had FP0 there and are wrong. | fixed; **chip** | U-FE-2, U-FE-3, U-FE-4, U-FI-14 |
| F-6 | FPIAR does not change on a line-F exception for a command word that does not exist (A50). **Changed:** a command that exists, with an addressing mode that does not, has loaded FPIAR with its own address when line F is taken (A51; under the condition of F-10). | **chip**, changed | U-FE-5 |
| F-7 | FTRAPcc's operand words are skipped. FScc, FMOVE.B and FMOVE.W to Dn change only the low part. | fixed | U-FI-16, U-FI-21 |

### 4.2 Registers and NaNs

| id | Decision | Status | Covers |
|---|---|---|---|
| F-8 | After reset and after FRESTORE of a null frame: FP0 to FP7 hold `$7FFF`, mantissa all ones; FPCR, FPSR and FPIAR are 0 (the chip: A06). The RESET **instruction** does not reset the FPU; the reset input does. | fixed; **chip** for the registers. The RESET instruction: provisional, not asked (it resets the Amiga) | U-FM-1, U-FE-11 |
| F-9 | FPCR precision 11 is stored as written and rounds as double. FPSR bits 31-28 and 2-0 read 0. The chip: D001 to D005. | fixed; **chip** | U-FM-2, U-FM-3 |
| F-10 | FPIAR is loaded at the start of an arithmetic instruction only if at least one of the enables SNAN to INEX1 is set, and by a BSUN trap. The chip: D338, E078, E079 and the FPIAR of every case of group E. | fixed; **chip** | U-FM-6 |
| F-11 | A conditional instruction that does not raise BSUN leaves the exception byte alone. **Changed: four predicates are not the manuals' when Z and NAN are both set:** OR and GLE are true if Z or not NAN, NE and SNE if NAN or not Z (P05, P07, P13, P15). The other 28 are the manuals' for all 16 sets of condition codes (P00 to P15; FC 3.7). | **chip**, changed | U-FM-4 |
| F-12 | A NaN the FPU makes is positive, `$7FFF` with all ones. A NaN that passes through keeps its sign and its whole mantissa, whatever the precision; the signalling bit is set to quiet. FMOVEM moves every pattern unchanged. An unnormalised zero becomes a true zero with its sign. **Changed:** (1) widening a NaN from S or D does **not** set the integer bit (D029, D030, D031, D339, D340); (2) an infinity that passes through keeps the integer bit it came with (D032 to D037, H094), and one the FPU makes has mantissa 0 (a function of an infinity that gives an infinity counts as passing through: a design choice, the chip was not asked); (3) FCMP with a NaN sets NAN alone, never N (D261 to D267), while FTST takes N from the NaN's sign (D268 to D271). | **chip**, changed in three places | U-FM-7, U-FM-8, U-FM-9, U-FM-10, U-FM-11 |
| F-13 | The quotient byte is left alone when FMOD or FREM ends in an operand error or a NaN. With a zero destination or an infinite source the quotient is 0 with the exclusive OR of the signs. The chip: D044 to D067, E005, E006. | fixed; **chip** | U-FM-5, U-FI-6 |
| F-14 | When an enabled SNAN, OPERR or DZ holds back the result, the register stays and so does the quotient byte. **Changed: the condition codes are set for the result that was not written:** NAN alone for SNAN and OPERR, the infinity's (I, and N with its sign) for DZ (F001, E001 to E008, E021 to E026, E029, E052, E055, E056, E062 to E064, E067). **FSINCOS writes its cosine register all the same** (the NaN that the result would have been: E022, E025) and holds back the sine. FCMP and FTST with a signalling NaN set NAN like the rest. | **chip**, changed | U-FX-4, U-FI-17 |

### 4.3 Arithmetic and formats

| id | Decision | Status | Covers |
|---|---|---|---|
| F-15 | Round once to FPCR's precision and mode, check that precision's exponent range, set OVFL, UNFL and INEX2 by the general conditions: FMOVE, FABS, FNEG, FSQRT, FMOD, FREM, FSCALE and the arithmetic. Some instruction pages list these bits as cleared; that is right for extended precision only. **Changed:** (1) **FINT, FINTRZ and FGETMAN ignore FPCR's precision and its range**: FINT rounds to an integer in FPCR's mode and nothing more (D074, D075, D078, D079, D090, D091, D094, D095, D106, D107, D110, D111, D306); (2) FMOVECR rounds the mantissa and checks no range (F-24); (3) **a result below single precision's range stays unnormalised, exponent `$3F81`** with the denormalised mantissa, and `3F81.0000000000000000` with Z if that is zero (D069, D071, D073, D077, D081, D083, D085, D087, D089, D093, D097, D099, D116); for double precision `$3C01` by the same rule (not asked). The exceptions as before: FMOVEM, which changes nothing, and FSGLMUL and FSGLDIV (F-17). | **chip**, changed in three places | U-FM-12, U-FI-1, U-FI-2, U-FI-4, U-FI-12, E-FI-1, E-FI-8 |
| F-16 | Denormalised results: exponent field 0 is not special for FPn in extended precision. A single or double denormal that is **loaded** sits in FPn as a normalised extended number; one that is a **result** under single or double precision does not (F-15). FGETEXP and FGETMAN normalise their operand first. Storing a denormalised register as X sets UNFL and is exact. The chip: D119 to D162, all 44. | fixed; **chip** | U-FM-13, U-FM-14, U-FM-17, U-FI-5, U-FI-18 |
| F-17 | FSGLMUL cuts both operands to 24 significant bits without INEX2 (D174). **Changed: FSGLDIV does not cut them; INEX2 is set when the full operands do not divide exactly** (D186). Both round the result to 24 bits and keep the extended exponent range. A result below that range is shifted first and then rounded at bit 40: rounded away from zero from far below it is `0000.0000010000000000` (D325, D327, D329, D331). | **chip**, changed for FSGLDIV | U-FM-15, E-FI-9 |
| F-18 | FSCALE by 2^14 or more always overflows, by -2^14 or less always underflows; the exponent field of the exceptional operand is then 0 (E043 to E051). An exactly zero remainder has the sign of the destination. FACOS of 1 is +0. **Changed: the logarithms of 1 give -0 when FPCR rounds toward minus infinity** (D211, D213, D215), +0 otherwise. | **chip**, changed for the logarithms | U-FI-15, U-FI-19, U-FI-20 |
| F-19 | **Changed: an integer store with OPERR sets INEX2 as well when the number was not an integer** (D216, D217, D221, D229, D230, D234, D242, D243, D247, D257); an integer too large, an infinity and a NaN set OPERR alone. A packed store sets INEX2 as if there were no OPERR. A quiet NaN stored as an integer is an operand error. | **chip**, changed | U-FM-16, U-FI-3 |
| F-20 | Packed decimal is converted as accurately as the 72-bit data path allows; the manual's bounds (0.97 units in round-to-nearest, 1.47 otherwise) are what must hold. **The chip's digits are the correctly rounded ones** in every case asked (H001 to H081) but one: for the smallest denormalised number it stores `49334000 00000000 00000000` with OPERR and INEX2 (H071), and this FPU keeps the right digits there. Inwards the chip is the nearest number in 31 of 35 and one unit off in 4 (H087, H088, H090, H105); this FPU stays the nearest. Digits above 9 count with their value; a packed NaN's mantissa is copied as it is; a zero has exponent 0; a packed infinity keeps its mantissa's integer bit (H094, F-12). | fixed; **chip**. H071: kept difference from the chip (**owner**, 18 December 2026, O-34): what the chip stores there is not a conversion of the number | U-FM-18, U-FM-19, U-FM-20, U-FM-21 |
| F-21 | k-factor above 17 is an operand error **for a number only. Changed:** a zero, an infinity or a NaN is stored as with any k, without OPERR (H024, H028, H032, H036, H040), and a signalling NaN sets SNAN alone (H044, E068, E069). At 0 or below there is no operand error; **changed: a number that rounds to zero at the place k names is stored with digits 0 and exponent -&#124;k&#124;, INEX2 set** (H051, H052, H053, H055, H056), where the specification kept one digit. A number that rounds up to one unit there was not asked: the correctly rounded digit (design). | **chip**, changed | U-FM-22, U-FM-23, U-FM-24 |
| F-22 | Transcendental functions: the limit is the manual's, one unit in the last place of double precision (2,048 units of extended; the manual misprints 4,096). The design aims at 1 unit of extended. **The chip, 512 results: at most 472 units from the exact value (FTENTOX), this FPU at most 1 on the same operands; FPSR the same in all 512** (FC 4). INEX2 is set for every in-range non-zero operand, also where the result happens to be exact (2^3): the chip does the same. The special operands of the tables are exact. pi and pi/2 as results are rounded by FPCR. The owner's rule stands: within the documented error, not the chip's bits. | design; **chip** confirms | U-FM-25, U-FI-7, U-FI-8, U-FI-10 |
| F-23 | FSIN, FCOS, FTAN and FSINCOS of an argument above about 10^20: any value in the function's range, INEX2 set. **The chip loses accuracy much earlier:** above 2^11 it was more than 2,048 units from the exact value in 15 of 16 samples (T125 to T128, T141 to T144, T286 to T288, T301 to T304). This FPU reduces exactly up to 2^67 and so differs from the chip there, on the right side: the chip breaks its own documented limit, and the owner's rule is that limit, not the chip's bits. | design; kept difference from the chip (**owner**, 18 December 2026, O-34) | U-FI-9 |
| F-24 | FMOVECR. **Changed:** (1) offsets `$40` to `$7F` take line F (C065 to C128); (2) the mantissa is rounded to FPCR's precision and **no range is checked**, so single and double precision never overflow here (C192 to C216, E075, E076); (3) three constants follow the chip's ROM and not the exact value: `$0B` and `$0C` are one unit lower in round-to-nearest, `$0E` counts as exact in extended precision (C012, C013, C015, C133, C134, C137, C138, C145, C146); (4) offsets `$01` to `$0A` and `$10` to `$2F` give the patterns of FC 3.6 (C002 to C011, C017 to C048), not +0; `$0F` is +0. **The owner, 18 December 2026 (O-35): the chip is followed in all four**, the exact constants are not used: software tested on real chips has seen the chip's values. | **chip**, changed (**owner**, 18 December 2026, O-35) | U-FI-11, U-FI-13, U-FE-12 |
| F-25 | **FATANH of +1 is plus infinity, of -1 minus infinity** (DZ set in both). FPUM 4-26, FPUM 6-13 and PRM 5-20 print it the other way round; that contradicts the function itself, and the three texts read like one text reprinted. **The chip gives the mathematical sign** (G001 to G008, E026). | fixed (**owner**, 16 December 2026, O-26); **chip** | E-FI-3, E-FX-1 |
| F-26 | FLOGNP1 of -1 is minus infinity with DZ, as FPUM 6-13 says for the logarithms; its own page says NaN. The chip: G009 to G012, E064. | fixed; **chip** | E-FI-4 |

### 4.4 Exceptions and state frames

| id | Decision | Status | Covers |
|---|---|---|---|
| F-27 | **A pending exception is cleared only as on a 68882:** by FSAVE (which saves it), by FRESTORE of a null frame, or of an idle frame with bit 27 set. A handler that only does RTE comes back for ever. The other choice, to clear it when the trap is taken as a 68881 does, would be kinder to old 68881 handlers, but it is not a 68882, and it would break a nested handler that saves the state in between. | fixed (**owner**, 16 December 2026, O-25) | U-FX-16 |
| F-28 | **Changed: a pending exception is reported by the next FP instruction of any kind but FSAVE and FRESTORE:** FMOVEM and moves to or from FPCR, FPSR and FPIAR report it too (F001, A21, A23, E080, E082 to E084 and every case of group E). This FPU reports it before that instruction with frame `$0`. The chip gives frame `$0` or, when the culprit was still running, `$9` at the same instruction; which one is a matter of time (E051 and E057 differ between the two runs), so a handler must take both and this FPU need not copy it. FMOVE to memory or Dn reports its own after the store with frame `$9`; **changed:** +`$0C` holds `$000F` and the operation word, +`$10` the operand's address, 0 for Dn (E030 to E041). Whether an exception is pending is settled when its instruction ends: one that was set while disabled is not reported when it is enabled later (E081), and since control moves report before they act, nothing can drop one but FSAVE and FRESTORE. With OVFL or UNFL disabled and INEX2 enabled the inexact vector is taken (E020, E054). **A pending exception is reported before line F is taken, whatever is wrong with the instruction** (A52); the chip took line F first when the command exists and only its addressing mode does not (A53, its overlap), and this FPU does not copy that. | **chip**, changed. Kept differences from the chip (**owner**, 18 December 2026, O-34): frame `$0` always, because the chip's `$9` there is its overlap and not repeatable; the exception before line F in A53, one rule for both cases | U-FE-6, U-FE-8, U-FX-1, U-FX-12, U-FX-14 |
| F-29 | **RTE accepts frame `$9`** and goes on at the stacked PC. This changes `SPEC.md` D-30. | fixed | |
| F-30 | FSAVE writes null and idle frames only (the chip writes busy frames inside FMOVE.P and FMOD, A14 and A15; this FPU's FSAVE waits instead). Null until the first instruction that reaches the FPU; **changed: an illegal command word counts** (A08), FSAVE does not (A05). The null format word is `$0038`. FRESTORE accepts version 0 of any size and `$1F38`; every other word, busy frames included, takes the format error, with An unchanged and nothing pending (A30 to A37). | **chip**, changed for A08. No busy frames: kept difference from the chip (**owner**, 18 December 2026, O-34): without overlap there is no half-done instruction to save, and software cannot count on a busy frame | U-FX-6, U-FX-7, U-FX-8, U-FX-10, U-FE-13 |
| F-31 | Idle frame: command register, exceptional operand, operand register and BIU flags at their documented places, with the values of FX section 14. The exceptional operand is the source operand for SNAN, OPERR and DZ, for OVFL and UNFL the result rounded to 64 bits in FPCR's mode, before its precision and range are applied, as FX 4 has it (exponent: the low 15 bits), and is left alone by an inexact result: all as the chip has it (E001 to E011, E043 to E051, E059). **Changed:** +`$04` holds the command word of the last instruction that reached the FPU, the reporting one while pending, and +`$06` the culprit's (every frame of group E; E075, E076); a NaN from single or double is shown without integer bit (E029, F-12). FRESTORE reads these fields and bit 27 and ignores the rest. | **chip**, changed for +`$04` and +`$06` | U-FX-2, U-FX-3, U-FX-5, U-FX-11, U-FX-17 |
| F-32 | An FP instruction changes no FPU state and leaves An restorable until its last operand read has succeeded; after a bus error it runs again from its start (as D-29). FSAVE clears the pending exception only after its last write. The order is in FX 10.5. | design | U-FE-7, U-FX-15 |
| F-33 | Interrupts are taken between instructions. The longest FP instruction is estimated at about 250 clocks, 2.5 us at 14x (`FPU_ARCH.md` 7). **As built this does not hold for FMOD and FREM:** up to about 32,800 clocks, 330 us at 14x, with operands 32,767 powers of two apart. **The owner, 17 December 2026 (O-32): an interrupt may abandon FMOD and FREM, which then start again** (nothing has changed before their end). **Built in A10, part 4** (`FPU_ARCH.md` 10.3.1). With packed decimal and the transcendental functions built, the longest instruction that holds an interrupt off is a packed store, up to about 3,450 clocks, 35 us at 14x and 41 us at 12x. | design; **owner** for FMOD and FREM | U-FE-9, U-FX-13 |
| F-34 | **Changed: a traced FMOVE to memory that traps takes the FP exception; its handler runs untraced, and the trace exception comes once after the handler's RTE**, with the PC behind the FMOVE (A60, A61). For all others the trace comes first and the exception waits for the next FP instruction. | **chip**, changed | U-FX-9 |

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

## 6. What a real 68882 settled, and what is still open

The owner's 68882 (an accelerator board in an A1200, 16 December 2026, O-30; a Blizzard 1230 MkIV, O-47) ran the probe `tools/fpu/probe/`
twice on 18 December 2026. The result files are in `tests/fpu/chip/`, and `spec/fpu-chip.md` says what they show.
Everything this section used to list is settled: the last bits of the transcendental functions and the last digit of
packed decimal (F-20, F-22), the signs of FATANH (F-25), the k-factor (F-21), the redundant extension codes (F-4),
condition codes and quotient after a result that was held back (F-13, F-14), INEX2 with OPERR (F-19).

Still open, because the probe did not ask (FC 6 has the list with the reasons):
- whether the RESET instruction resets the FPU (F-8): it would reset the Amiga;
- bus errors inside an instruction (F-32): not safe to make;
- FRESTORE of a busy frame the chip did not write itself (F-30);
- FMOVECR's unnamed offsets in other rounding modes and precisions than extended, to nearest (F-24);
- a result below double precision's range (F-15), and a k-factor of 0 or below with a number that rounds up (F-21):
  both follow the rule the chip showed for their neighbours.

Where this FPU does not follow the chip, deliberately. **The owner confirmed all five on 18 December 2026** (O-34:
"use your recommendations"); FC 8 has the reason for each:
frame `$0` always where the chip sometimes gives `$9` (F-28); no busy frames (F-30); exact reduction of large
arguments (F-23); the right digits for the smallest denormalised number (F-20, H071); a pending exception before
line F in every case (F-28; A53, FC 2.3).

Where it follows the chip although the exact value would be the better number: FMOVECR (F-24; the owner, 18 December
2026, O-35).

Not known about the chip itself: its mask and what is printed on it (the owner gave its clock, 50 MHz, the same as
the 68030's: O-33, FC 5).
