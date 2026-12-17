# The FPU: a first sketch, with its size, clocks and timing risks

Session A10, part 1 (16 December 2026). This is an **estimate**, not a
design: no RTL was written and nothing was synthesised, placed or timed.
`docs/FPU_SPEC.md` says what the FPU must do; this file says what hardware
could do it, what that should cost, and what would give way if it does not
fit. The verification plan is `tests/FPU_TEST_PLAN.md`.

How to read the numbers:
- **counted**: worked out here from the sketch, step by step;
- **modelled**: run in `tools/fpu/method_model.py` (integers against mpmath; its
  heading says how to run it and what it simplifies);
- **measured**: taken from this project's earlier placed designs.

Part 2 must replace the counted figures by measured ones before any
instruction is built (section 9).

## 1. Result in short

| | Estimate | Left today (14x build) | Left afterwards |
|---|---|---|---|
| LUT4 cells | **4,600** (3,600 to 5,500) | 7,900 to the 18,000 line, 14,190 to the end | about 3,300 to the 18,000 line (2,400 to 4,300) |
| Block RAMs | **13** (9 for the FPU, 4 for a larger flow ROM in the core) | 24 | 11 |
| Multipliers | **4** | 24 | 20 |
| Clock | 10.07 ns looks possible path by path; **the margin of the whole design is the risk** (0.26 ns on the worst seed today) | | |

| Clocks, register to register, core's part included | This FPU (counted) | 68882 (FPUM 8-13) |
|---|---|---|
| FADD | 18 | 56 |
| FMUL | 19 | 76 |
| FDIV | 53 | 108 |
| FSQRT | 61 | 110 |
| FMOVE | 11 | 21 |
| FSIN | 130 | 394 |
| FETOX | 100 | 500 |

At 99.3 MHz that is about 4 to 10 times a 68882 at 50 MHz and 6 to 15 times
one at 33 MHz (section 7). It fits without any of the fallbacks of section 8.

## 2. How the FPU is attached

**Recommended: built into the core**, without coprocessor interface
registers (CIRs). The core decodes line F with coprocessor number 1,
computes the effective address and moves the operand as it does for its own
instructions. The FPU is a unit beside the multiplier and the divider, with a
command word, a 32-bit data path each way and its own sequencer.

| | Built in | Separate, with CIRs on an internal bus |
|---|---|---|
| What documented software sees | the same (`spec/fpu-encoding.md` part C) | the same |
| Frame `$9`, RTE | one case: an exception of FMOVE to memory | every case, and RTE has to resume a dialogue |
| MOVES to the CIRs in CPU space | not there | there |
| Extra clocks, FADD FPm,FPn | none | command write and response read: about 4 to 8 |
| Extra clocks, FADD.D (An),FPn | none | the same, and every long word moves twice: about 10 to 14 |
| Extra cells | none | about 400 to 700: the processor's side of the dialogues and the registers |

The only thing software could miss is the CIRs themselves. On an MC68020 the
manuals use them for diagnosis after a protocol violation, which a built-in
FPU cannot have. This is a question for the owner all the same, because it
changes what software can see: F-1 in `FPU_SPEC.md`.

**Overlap with integer instructions** is for later, and the sketch keeps it
possible:
- the FPU has its own sequencer and register file, so the core need not stay
  in the instruction once the operand has moved;
- an exception is a *pending* flag in the FPU, looked at when the next FP
  instruction starts. The 68882 does that too, so nothing changes for
  software when the overlap comes;
- the first version simply makes the core wait until the FPU is idle. The
  later one waits only at the next FP instruction, at FNOP, at FSAVE and
  before a trace exception.

With overlap FADD would hold the core for about 4 clocks instead of 18.

## 3. The data path

```
 core DIN --> operand words (3 x 32) --> format in --+
                                                     v
 register file and constants (3 block RAMs) --> A, B (sign, exponent 17, mantissa 72)
      ^                                              |
      |        +--------------+--------------+-------+-------+---------------+
      |        | 72-bit adder | shifter and  | multiplier    | exponent      |
      |        |              | leading-zero | row 72 x 18   | adder         |
      |        +--------------+--------------+---------------+---------------+
      |                                              v
      +------------------ round, pack <----- result (72 bits + sticky) --> format out --> core DOUT
```

**Width: 72 bits.** The basic operations need 64 bits and guard, round and
sticky (67; the 68882 has the same 67). 72 is 4 x 18, the width of the
multiplier blocks, and its five spare bits are what keeps the transcendental
functions' error small.

| Block | Sketch | Clocks |
|---|---|---|
| Register file | FP0 to FP7, about 24 temporaries, the FMOVECR constants and all tables and polynomial coefficients in **one** memory of 512 x 108 bits: 3 block RAMs, one read and one write a clock, output registers used. About 350 words are taken. | 3 to the first operand, 1 more for the second |
| Adder | 72 bits with subtraction. The operand with the larger magnitude goes to the same side, so the result is not negative except when the exponents are equal (then one more clock) | 1 |
| Shifter | one for both directions (bit order reversed at input and output), 7 count bits, sticky bit | 2 |
| Leading zeros | tree by nibbles, as the core's `clz32` | 1 |
| Multiplier | 4 MULT18X18D in a row: 72 x 18 bits a clock. Four rows, least significant first, go into an accumulator that moves right by 18 bits each time; what falls out becomes the sticky bit | 7 for 72 x 72, 4 for one row |
| Divide | on the multiplier row: section 4 | 49 in the FPU |
| Square root | the same way | 57 in the FPU |
| Round | position for single, double or extended; increment; exponent range check, packing, condition codes. A result below the range goes through the shifter once more first | 3 |
| Sequencer | microcode, 1,024 x 72 bits (4 block RAMs, output registers used); about 850 words expected: basic operations 150, formats 80, packed decimal 150, transcendentals 350, exceptions and state frames 120 | |

The multiplier row could be doubled (8 multipliers, 72 x 36 bits a clock). It saves
only about 1 clock in 19, because adding the partial products takes another
stage, and about 160 more cells. Not proposed.

## 4. Divide and square root

The quotient comes 15 bits at a time from the multiplier row:
1. A table (one block RAM, 1,024 x 18) gives 1/D to 10 bits; one step of
   Newton's method on single rows makes it 17 bits, always a little low
   (9 clocks).
2. Five times: the top 18 bits of the remainder times that value are the next
   digit; the digit times D, one row, is taken off the remainder (6 clocks).
3. One correction, then rounding.

The remainder is exact at every step, so "is there anything left" is exact,
and that is all that correct rounding needs in any mode and precision. The square
root works the same way with a second table and 2Q + digit in place of D.

**Modelled:** 100,025 divisions and 101,010 square roots, corner cases and
exact squares among them: the quotient and the root to 75 bits and the
remainder flag equal exact integer arithmetic in every case. The digit is
never too large; the correction at the end is at most 1 (divide) or 2 (root).
That is evidence, not a proof; the bound for the digit should be proved in part 2.

| Alternative for the divide | Clocks of FDIV | Extra cells |
|---|---|---|
| **15 bits a step on the multiplier row** | **53** | control only |
| 1 bit a clock, as the integer divider | about 85 | about 150 |
| 2 bits a clock, three subtractors | about 52 | about 350 |

## 5. Transcendental functions

*(The sketch. Section 10.2.1 says what was built: the same idea, but as programs made of whole FPU instructions, which takes 4 to 5 times the clocks.)*

**Method: a table and a short polynomial in 72-bit fixed point** on the same
multiplier row and adder. Each function brings its argument into a small
range, evaluates a polynomial by Horner's rule (one product and one addition,
8 clocks a step), and puts the parts together.

| Function | Reduction | Table | Horner steps |
|---|---|---|---|
| FETOX, FTWOTOX, FTENTOX | x = k ln2 / 64 + r, with ln2 / 64 in two words | 2^(j/64), 64 entries | 7 |
| FSIN, FCOS, FSINCOS, FTAN | x = k pi/2 + r, with pi/2 in three words | none | 9 to 10 |
| FLOGN, FLOG2, FLOG10, FLOGNP1 | mantissa times c near its reciprocal, minus 1, exact; an argument near 1 meets c = 1, so nothing cancels | c and -ln c, 97 entries | 9 |
| FATAN | one divide: (x - c) / (1 + xc), or (1 - cx) / (x + c) above 1 | atan(j/64), 65 entries | 4 |
| FASIN, FACOS | square root, then FATAN | | 4 |
| FSINH, FCOSH, FTANH, FETOXM1 | from e^x and its reciprocal; near 0 a polynomial of its own | | 7 to 9 |
| FATANH | one divide, then FLOGNP1 | | 9 |

**Accuracy.** The 68882's manual allows one unit in the last place of double
precision in the worst case, which is 2,048 units of extended precision (the
manual's text says 4,096, a misprint: `spec/fpu-model.md` E-FM-12), and calls 64
units of extended typical.

| Function (modelled, 10,000 to 20,000 random arguments each) | Worst error before the last rounding, in units of extended | Polynomial terms | With one term fewer | With two fewer |
|---|---|---|---|---|
| e^x | 0.012 | 6 | 0.50 | 638 |
| sin x | 0.019 | 10 | 1.5 | 844 |
| cos x | 0.019 | 11 | 0.07 | 37 |
| ln x, near 1 too | 0.061 | 10 | 5 | 490 |
| atan x | 0.013 | 5 | 28 | 6 x 10^5 |

The rounding to 64 bits adds at most 0.5. So the results would be within about
0.6 units of extended precision: far better than the 68882 needs to be,
at no cost in hardware. Dropping one more term would still be inside the
manual's typical 64 units everywhere, and would save 8 clocks a function (6 to
8 %). Not proposed: the margin also covers what is not modelled yet.

What is not modelled: the functions built from these (tan, the arc sine and cosine,
the hyperbolic ones, FETOXM1 and FLOGNP1), and arguments of sin and cos above
2^31. Three words of pi/2 (160 bits after the point in the model) should carry to
about 2^60, 10^18; the manual promises nothing above about 10^20 (F-23). The
full clocks of the long reduction are in the count for FSIN.

**Why not CORDIC:** one function takes 64 to 70 iterations, each with two shifts
by a variable count and three additions. With one shifter and one adder that
is 4 to 5 clocks an iteration, about 300 clocks a function; a second and third
adder and a second shifter bring it to about 150 for about 900 more cells.

## 6. Packed decimal

*(The sketch. Section 10.2.2 says what was built.)*

Microcode only. In: 17 digits by "times ten plus digit" (about 3 clocks each),
then one product per bit set in the decimal exponent with the powers 10^1, 10^2,
10^4 to 10^4096 (which FMOVECR needs anyway, kept to 72 bits), and one divide for a
negative exponent. Out: the same backwards, digits by "times ten, take the top"
(4 clocks each).

**Modelled** (10,000 cases each): in, 0.022 units of extended before rounding, at any
exponent; out to 17 digits, 0.50006 units of the last digit over the whole
range of extended precision. The manual allows 0.97 in round-to-nearest.

About 190 clocks in and 250 out, against 891 and 2,006.

## 7. Clocks per instruction

Counted for the first version, in which the core waits. 4 clocks are the
core's: the operation word, the command word, the hand-over and the next
dispatch.

| Instruction, register to register | Steps in the FPU | Clocks |
|---|---|---|
| FADD, FSUB | read 4, exponents 1, align 2, add 1, count 1, normalise 2, round 3 | 18 |
| FMUL | read 4, exponents 1, product 6, normalise 1, round 3 | 19 |
| FSGLMUL | the same with two rows | 17 |
| FDIV | read 4, exponents 1, reciprocal 9, digits 30, correct 2, round 3 | 53 |
| FSGLDIV | two digits instead of five | 35 |
| FSQRT | read 3, exponents 1, reciprocal root 13, digits 35, correct 2, round 3 | 61 |
| FMOVE, FABS, FNEG | read 3, classify 1, round 3 | 11 |
| FCMP | read 4, exponents 1, compare 3 | 12 |
| FINT | read 3, classify 1, shift, round, shift 8 | 16 |
| FETOX | reduce 27, polynomial 56, put together 13 | 100 |
| FSIN | reduce 35, polynomial 79, put together 12 | 130 |
| FLOGN | reduce 13, polynomial 72, put together 22 | 111 |
| FATAN | reduce 17, divide 40, polynomial 46, put together 18 | 125 |

Functions made of these: FSINCOS about 210, FTAN 255, FASIN and FACOS 195,
FSINH and FCOSH 155, FTANH 165, FATANH 165. FMOD and FREM: about 35, and 6 more for every 15
bits by which the exponents differ.

A source in memory at (An), with reads that hit in 2 clocks, adds about 6 (S), 9 (D),
12 (X) and 10 (L, which needs normalising). FMOVE to (An): about 18 for D, 16 for X.

**Against a real 68882.** Its clocks are from FPUM Table 8-3 (register to
register; a 32-bit bus without wait states). This FPU is at 14x, 99.3 MHz.

| | This FPU | ns | 68882 | ns at 33.33 MHz | ns at 50 MHz | Times faster than at 33 / 50 |
|---|---|---|---|---|---|---|
| FMOVE | 11 | 111 | 21 | 630 | 420 | 5.7 / 3.8 |
| FADD | 18 | 181 | 56 | 1,680 | 1,120 | 9.3 / 6.2 |
| FMUL | 19 | 191 | 76 | 2,280 | 1,520 | 11.9 / 7.9 |
| FDIV | 53 | 534 | 108 | 3,240 | 2,160 | 6.1 / 4.0 |
| FSQRT | 61 | 614 | 110 | 3,300 | 2,200 | 5.4 / 3.6 |
| FSIN | 130 | 1,309 | 394 | 11,820 | 7,880 | 9.0 / 6.0 |
| FETOX | 100 | 1,007 | 500 | 15,000 | 10,000 | 14.9 / 9.9 |
| FADD.D (An) | 27 | 272 | 77 | 2,310 | 1,540 | 8.5 / 5.7 |
| FMUL.D (An) | 28 | 282 | 97 | 2,910 | 1,940 | 10.3 / 6.9 |
| FMOVE.D to (An) | 18 | 181 | 46 | 1,380 | 920 | 7.6 / 5.1 |

Two things make the comparison kinder to this FPU than well-written code will be:
a real 68882 overlaps the start of one instruction with the end of the one before
(17 of the 56 clocks of FADD, for example), and runs integer instructions
beside the long ones. The first version here does neither. Even with the
full overlap (39 clocks) a 68882 at 50 MHz needs 780 ns for an FADD.

**Interrupts** *(the sketch; as built: 10.3.1)* are taken between instructions, so the longest one sets the
delay: packed decimal out, about 250 clocks or 2.5 us, and a little more for FTAN
of an extended operand in memory. FMOVEM of eight registers: about 100 clocks.

## 8. Size against the budget

Cells (TRELLIS_COMB as nextpnr counts them: one per LUT4, two per 4:1
multiplexer bit, one per adder bit). Counted:

| Block | Cells |
|---|---|
| Operand multiplexers, 2 x 72 bits | 290 |
| Adder | 80 |
| Shifter, both directions, with sticky | 690 |
| Leading-zero count | 110 |
| Multiplier row: digit choice, two adders | 240 |
| Rounding and packing | 190 |
| Result multiplexer to the register file | 150 |
| Exponents: two adders, constants, range checks | 210 |
| Formats in and out: B, W, L, S, D, X, digits | 430 |
| Special operands, NaNs, choice of the result | 120 |
| FPCR, FPSR, FPIAR, the 32 conditions | 250 |
| Sequencer and microcode decoding | 370 |
| FMOVEM, FSAVE and FRESTORE, pending exceptions | 140 |
| In the core: line-F decoding, operand transfer, frame `$9` and its RTE, waiting | 300 |
| **Sum** | **3,570** |
| **with 30 % for what was forgotten and for copies made for timing** | **about 4,600** |

The range given in section 1 is the bare sum to the sum with 55 % on top. For
calibration: S3's forecast for the finished core was about 5,000 cells, and the core came out
between 4,900 and 5,200.

Flip-flops: about 1,500 (4,780 of 24,288 are used).

| Block RAMs | |
|---|---|
| Registers, constants, tables | 3 |
| FPU microcode | 4 |
| Starting values for divide and square root | 2 |
| The core's flow ROM from 1,024 to 2,048 words | 4 |
| **Sum** | **13** |

The flow ROM is a fact to plan with: 967 of its 1,024 words are used. The FP
instructions' address modes, FMOVEM, the conditionals, the state
frames and the frame `$9` need about 120 to 180 words. The 4 block RAMs can be
saved if the FPU's own sequencer drives the operand transfer, at the price of
a more complicated border between the two.

**The total:** 10,101 cells today at 14x, and about 14,700 with the FPU (15,600 at
the upper end), against the line of 18,000 above which routing gets hard.
45 of 56 block RAMs, 8 of 28 multipliers. The SD card and the other later stages of
`PLAN.md` would have about 2,400 to 3,300 cells under the line.

**What does not fit:** nothing in the list. These did not make the list,
because they would not fit comfortably: a second shifter and adder so that an
addition can start every clock (about 1,100), CORDIC hardware (900), and a 64 x 64
multiplier in one clock (12 more multipliers, 500 cells, and 2 clocks gained).

**Fallbacks, in the order they would be used:**

| | Saves | Costs |
|---|---|---|
| 1. Shift on the multiplier row (times 2^n, then whole 18-bit steps) as the core does for its own shifts; the shifter goes | about 450 cells | FADD 18 to about 23 clocks |
| 2. The operands' multiplexers cut to one; B only from the register file | about 120 cells | 1 clock in most instructions |
| 3. The FPU's sequencer drives the operand transfer; no larger flow ROM | 4 block RAMs | a more complicated border |
| 4. Packed decimal by trap to software | about 100 cells, 150 words | **not a 68882 any more**: the owner's decision |
| 5. The FPU only in builds at 12x | no cells; 1.68 ns of time | 14 % of the speed |

## 9. Timing: what is at risk at 10.07 ns

Delays measured in this project's placed designs (from the nextpnr reports in
`build/`): flip-flop 0.525 ns, LUT 0.236, entry to a carry chain 0.447, 0.071 for
every 2 bits of it, exit 0.443; with its wire one LUT level costs about 1.2 ns. A
block RAM read without its output register takes 5.6 to 5.8 ns.

| Path | Estimate | Risk |
|---|---|---|
| 72-bit adder with one multiplexer in front and one behind | 2.5 ns of carry, about 7.5 in all | low |
| 90-bit accumulator of the multiplier row | 3.1 ns of carry, about 7.5 in all | low |
| Multiplier block, input and output registers used | not measured here at this width; the core's 33 x 33 bits meet 10.07 | low |
| Shifter, two 4:1 steps a clock | 5 to 6 ns; the count drives about 150 cells, so it needs copies | medium |
| Digit of the divide: 18 x 18, then its row | a register after each block | low |
| Rounding: sticky over 64 bits for three precisions, then the decision | 4 levels, about 6 ns | medium |
| Microcode: condition to the next address | as in the core, whose flow ROM output is among its worst paths today. With the output register a conditional jump takes 3 clocks; long loops hide it | **high** |
| FPU result to the core's data output and back | register on both sides | low |
| **The core's and the adapter's own paths in a fuller device** | the worst of 16 seeds has 0.26 ns of margin at 14x now; 4,600 more cells push blocks apart | **highest** |

The last line is the real risk, and no calculation settles it. At 12x the margin is
1.91 ns. So the FPU itself should be able to run at 14x, but the first build of the
whole may need another timing round as in A5b and A9, or may meet 12x only.
Why the rows above are guesses with reasons, not results: 14x at 41 % of
the cells took several timing rounds, and the FPU takes the device to about 61 %.

**So part 2 should start as S3 did:** a skeleton of the data path, the register file
and the sequencer, placed with the whole design on 8 seeds at 12x and 14x,
before any instruction is built.

## 10. As built (session A10, parts 2 to 4)

Sections 3 to 9 are the sketch from before the RTL. This section says what exists, and it wins
where it differs.

### 10.1 What runs and what traps

The FPU is a build option of the core that is **off** unless asked for: `CR68020_FPU`, a Verilog define
(`FPU=1 syn/adapter/run.sh`, `+define+CR68020_FPU` for Verilator). Without it every line-F word takes the
line-F trap, as before. It was a module parameter first. But the mapping step
depends on the order in which names are made, so even a parameter that folds away to nothing gave another netlist (29 LUTs
more in the core, and 156 fewer in the untouched rest). With a define the tools see the
source from before, and the netlist of `b64_top` is the same one, cell by cell and wire by wire.

With the FPU these command words run:

| Command class | Runs | Still takes the line-F trap |
|---|---|---|
| 000, register to register | FMOVE, FABS, FNEG, FADD, FSUB, FMUL, FCMP, FTST; since part 3 FDIV, FSGLDIV, FSQRT, FSGLMUL, FINT, FINTRZ, FGETEXP, FGETMAN, FSCALE, FMOD, FREM; since part 4 the transcendental functions, and the redundant codes | codes with bit 6 set, which do not exist |
| 010, EA to register | the same operations, formats B, W, L, S, D, X and (part 4) P; Dn for B, W, L, S; immediates; FMOVECR, every offset | modes the instruction does not have |
| 011, register to EA | FMOVE in the formats B, W, L, S, D, X and (part 4) P, with a static or a dynamic k-factor, to memory; B, W, L, S to Dn | modes the instruction does not have |
| 100 and 101, control registers | every list, the empty one included (it means FPIAR); Dn and an immediate where the specification has them; An for FPIAR | modes the instruction does not have |
| 110, 111, FMOVEM of FP0 to FP7 | every list, both orders, also with the list in a data register | modes the instruction does not have |

The other types of the operation word run too: FBcc and FNOP, FScc, FDBcc, FTRAPcc, FSAVE, FRESTORE; types 6 and 7 trap.
A line-F trap is taken before An or anything else has changed: vector 11, frame `$0`, the PC of
the first word. A register to register command ignores its EA field, as the specification says.

**Exceptions** (since the fourth step of part 3) are reported as `FPU_SPEC.md` F-27 to F-31 have it:
- An arithmetic instruction that ends with an enabled exception leaves it pending. The next arithmetic instruction or
  conditional takes it before it does anything itself (vectors 49 to 54, frame `$0`), also before its own line-F trap.
  FMOVEM, FSAVE and FRESTORE do not report it.
- FMOVE to memory or Dn takes its own exception after the store, with frame `$9`. RTE goes on behind it.
- A conditional with bit 4 of the predicate set and a NaN in the condition codes sets BSUN, and takes vector 48 if that is enabled.
- Only FSAVE or FRESTORE takes the pending exception away, not the trap.
- A reset and a null frame put the registers right (NaNs in FP0 to FP7, zeros in the control registers).

**Provisional, until the probe has run:** what an idle frame holds and that the null frame's word is `$0038` (F-30, F-31), which formats
FRESTORE refuses, and the exceptional operand of FSCALE by 2^14 or more, whose exponent field is 0 here. The frame stands in
one place in each of four files: the lines under "The state frames" in `rtl/cr_fpu.v`, `fp_n0` and `fp_i0` in `rtl/cr68020.v`, the FSAVE and
FRESTORE flows in `tools/ucode/ucode.py`, and `want_frame` in `tb/fpu/gen_core.py`.

**Since part 4 every instruction of the 68882 runs.** Whether it answers as the chip does on the provisional points, only the probe can tell.

**FMOVECR** is a move from a page of 128 words of the register file, one for each offset. An offset that the manual does not name gives +0. **Provisional** (F-24):
what the owner's 68882 answers goes into `fmovecr_constants` in `tools/ucode/fpucode.py`, and nowhere else.

**The redundant codes** (F-4) do what the decoder finds cheapest: `$05` is FSQRT, `$1B` FNEG, `$29` to `$2F` are FSUB; from `$38` to `$3F` bit 1 tells FTST from FCMP;
`$07` is FLOGNP1, `$0B` FATAN, `$13` FTENTOX, `$17` FLOG2.
These are guesses too, made in one place of `rtl/cr_fpu.v` (the registers `o_...`) and in `CODE` of `fpucode.py`.

### 10.2 The unit, `rtl/cr_fpu.v`

| Part | As built |
|---|---|
| Numbers | sign, 17-bit signed exponent with the bias of extended precision, 72-bit mantissa with the integer bit on top |
| Register file | 512 x 108 bits, 3 block RAMs; FP0 to FP7, the rest is for constants and temporaries |
| Microcode | 1,024 x 72 bits, read through two registers; `tools/ucode/fpucode.py`, all 72 columns in use; 4 block RAMs. A command's entry address is made of its own bits: two words for each operation code at 768 (from a register, or a memory operand that is not an integer) and 896 (an integer), for the other classes at 736 |
| Multiplier | 72 x 18 bits a clock, 4 blocks with their own registers, 4 rows for a product (since part 4 always four: FSGLMUL's operands are cut to 24 bits and take them too) |
| Shifter | one, 72 bits, right; to the left with the bits in reverse order; 2 clocks, sticky bit collected |
| Divide, root, remainder | `cr_fdiv`: one bit a clock by trial subtraction, 72 bits; the steps follow the precision (25, 54 or 65). FMOD and FREM: one step for each power of two between the operands, then the quotient's seven bits are there. What is taken off (divisor, or root with its next bit) stands in a register |
| Rounding | 3 clocks: decision, increment, choice of the result (overflow, infinity, zero). Numbers that are not to be rounded (FMOVEM, the exceptional operand, a NaN passed on) take the same way with a word that rounds nothing |
| Adder | 74 bits, with the choice of add, subtract or neither inside the carry cells (`cr_addsub`); the proof that the cells do what the simulated text says is `tb/fpu/addsub.sh` |
| Tiny results | a side path: shift right once more and round at the place the range gives, so no double rounding |
| Special operands | a table in logic, one micro-word |

**Rules of the microcode:** a jump acts one word late (one delay slot). `END` may stand
before the word that writes the result: with `END` in clock k the result can be read by a
command that arrives in clock k+4 or later. The core's earliest next command is at k+5.

### 10.2.1 The transcendental functions, as built (part 4)

**They are programs made of the FPU's own instructions**, not a data path of their own. A second, small program memory holds *macro words* of 36 bits
(`tools/ucode/fpmacro.py` makes them, `rtl/gen/fpu_macro.hex`): an operation, its source, the second operand, where the result goes, or a branch. The function's microcode
puts the argument into a temporary and hands over; from there each macro word starts one of the unit's instructions (FADD, FMUL, FDIV, FINT, FSCALE ...) when the one before writes its result. So
the functions needed about 420 cells and one block RAM, and no new column in the microcode. The price is clocks: 4 to 5 times the sketch of section 5, because a step of a polynomial is an FMUL and an FADD
with all their words, not one product and one addition.

| | |
|---|---|
| Temporaries | 72 bits of mantissa and 17 of exponent, cut and not rounded; they stand in the register file beside the constants and tables |
| The last word | gives the result, with FPCR's precision, rounding and exceptions. INEX2 is set whatever that step says, where the function is not exact (F-22) |
| Branches | on the last compare, the argument's sign and kind, bits of the last whole number, bits of the function's own code. So functions share their parts: e^x, 2^x, 10^x, e^x - 1, sinh, cosh and tanh are one program |
| `xen` | an exponent of `$7FFF` in a temporary is a number, not an infinity: only the argument can be one |

| Function | How |
|---|---|
| FETOX, FTWOTOX, FTENTOX, FETOXM1, FSINH, FCOSH, FTANH | x = (k + j/32) ln 2 + r, table of 2^(j/32), 32 entries; e^r - 1 by a polynomial of 8 terms. The others are put together from e^x - 1 |
| FLOGN, FLOG2, FLOG10, FLOGNP1, FATANH | x = 2^e m; c = j/128 near m, table of ln(c)/2, 97 entries; then artanh((m - c)/(m + c)) by 4 terms |
| FATAN, FASIN, FACOS | above 1 the reciprocal; c = j/64, table of 65 entries; arctan((y - c)/(1 + yc)) by 5 terms. FASIN and FACOS through a square root |
| FSIN, FCOS, FTAN, FSINCOS | x less a multiple of pi/2 in three parts, above 2^31 in two steps and seven parts; then one polynomial each, 10 terms. Above 2^67 the argument's mantissa is taken (F-23: nothing is promised there) |

**Accuracy** (`fpmacro.py test`: the programs, simulated with the data path's word lengths, against mpmath at 400 bits; units of extended precision, before the last rounding):

| Function | Arguments | Worst | Mean |
|---|---|---|---|
| FSINH | 50,000 | 0.089 | 0.0078 |
| FLOGNP1 | 35,902 | 0.018 | 0.0049 |
| FETOXM1 | 50,000 | 0.079 | 0.0046 |
| FTANH | 50,000 | 0.086 | 0.0042 |
| FATAN | 50,000 | 0.014 | 0.0047 |
| FASIN | 45,614 | 0.066 | 0.0123 |
| FATANH | 45,583 | 0.498 | 0.0291 |
| FSIN | 50,000 | 0.034 | 0.0050 |
| FTAN | 50,000 | 0.052 | 0.0093 |
| FETOX | 10,000 | 0.014 | 0.0037 |
| FTWOTOX | 10,000 | 0.014 | 0.0036 |
| FTENTOX | 10,000 | 0.014 | 0.0039 |
| FLOGN | 10,000 | 0.018 | 0.0061 |
| FLOG10 | 10,000 | 0.027 | 0.0074 |
| FLOG2 | 10,000 | 0.027 | 0.0022 |
| FCOSH | 10,000 | 0.021 | 0.0048 |
| FACOS | 9,056 | 0.124 | 0.0201 |
| FCOS | 10,000 | 0.030 | 0.0065 |
| FSINCOS | 20,000 | 0.034 | 0.0058 |

The 68882's documentation allows 2,048 units. On the RTL (`tb/fpu/trans.sh`) a result may be one unit of its precision away from the correctly rounded one, and about 1 to 1.5 % are; all others are
the nearest number.

### 10.2.2 Packed decimal, as built (part 4)

Two more macro programs, PIN and POUT, with the powers of ten 10^0 to 10^31, 10^(32 n) and 10^(512 n) in the register file. Those that are not exact have their last bit set, so that
a result never looks exact when it is not.

| | |
|---|---|
| Digits | 16 digits go in or out as one binary number; four or five rounds of "times 6 or 1/10, take the whole part, add" turn it from base 16 to base 10 or back, all digits at once |
| In | the digits times or divided by a power of ten, rounded once by FPCR's mode to 64 bits; then the instruction itself runs with that number as its source |
| Out | the decimal exponent is estimated from the binary one (right or one too small, then it is put right), the number is scaled, and FINT with FPCR's mode gives the digits |
| k-factor | static, or from Dn: the core sends that register as the store's only operand word |

**Accuracy:** of 75,177 conversions in, 100 are one unit of extended precision away from the correctly rounded number; of 165,287 stores, 8 differ by one in the last digit; none by more. The manual allows 0.97 units in
round-to-nearest. The points of F-20 and F-21 (digits above 9, the k-factor outside its range, NaNs) are **provisional**.

### 10.3 The border to the core

The core hands over the command word once it is known to be one that runs, then the operand in long words,
the most significant first (bytes and words right-justified), and marks the last one. A command without an
operand starts at once, the others with the last word. `busy` holds the core's last micro-word of
the instruction, so for now there is no overlap: the core waits for the result.

The core's micro-word is full: every code of `sp`, `xbus` and `cond` is in use. In the row of the
general FP instructions (`$F200` to `$F23F`) some codes mean something else, because their usual
user can't be running there:

| Code | Usual meaning | In the FP row |
|---|---|---|
| `sp = DIVHI` | load the divider's high half | hand a word to the FPU (the read data if port A selects MAR, else the ALU's result) |
| `xbus = DQ` | quotient, waits for the divider | the FPU's output word, waits for the FPU |
| `cond = RSTBUSY` | the RESET pulse runs | there are more words of this operand |
| `cond = DCSAME` | CAS2 with one compare register | the FPU is the source; with an immediate: the operand is one word long |
| immediate `SIZE` | 1, 2, 4 | the operand's length, 1 to 12 (2 for a byte at A7) |

The legality check uses the command word, which is latched by the first micro-word, so its answer comes
after the address routine has been started. It is a registered event of its own that drops the routine's first word before it acts
and sends the flow to the trap (or, for a register to register command, past the address routine). It costs no
time on the core's dispatch path.

The FP microcode needs its own images of the core's three ROMs: `erom_fpu.hex`, `from_fpu.hex`, `prom_fpu.hex`, and since the fourth step
its own `predecode_fpu.vh`; `ufields.vh` is shared.

**The flow ROM has two banks with the FPU**, 2 x 1,024 words (the first one is the integer core's). The second bank is read while an instruction of line F with
coprocessor number 1 runs and no exception is being processed (`fp_line`). It holds 135 words of its own and 120 copies: the address routine and the
first words of the exceptions stand in both banks at the same addresses. In the first bank, the FPU needs 3 words more (RTE of frame `$9`).

More codes mean something else in line F: `MMNEXT` sends the FPU the command for the next register of a list, `FCDATA` one of five fixed
commands (FSAVE, null frame, done, clear, load), `VECK` with 0 takes the vector the FPU says, and the conditions `C`, `ROX`, `RF1`, `RF02` and `MC3` ask about the FPU's condition,
an enabled exception, the frame just read and the mode. The list is at the head of `fp_flows` in `tools/ucode/ucode.py`.

**The condition** is worked out in the ALU clock of the first word and kept: the address routine of FScc puts its own words where the predicate stood.

**A bus error with function code 7** means "spurious interrupt" only for an interrupt acknowledge in this build (`d_iak`). A MOVES to CPU space gets a
real bus error, which F-2 asks for.

A bus error during the operand transfer needs nothing new: the FPU changes nothing before its last
operand word, so the instruction runs again from its start, with An put back by the undo log (12 fits its
four bits). FMOVE **to** memory has set FPSR and FPIAR when its store faults; run again, it sets them to the same
values, so only a bus error handler that looks at them can tell. If the stack itself faults while frame `$9` is being written, An is not put
back: `ARCH.md` section 15.

#### 10.3.1 An interrupt abandons FMOD and FREM (O-32, part 4)

While the divider of an FMOD or FREM has more than 256 steps left and an interrupt waits, the core abandons the instruction:
1. The FPU stops the divider and goes to rest. Nothing has been written: no register, no status, no FPIAR that the second run would not set alike.
2. The core's micro-word that waits for the FPU is dropped, as for a bus error, but with a flow of its own (`fp_a0` to `fp_a3` in `tools/ucode/ucode.py`): An is put back by the undo log, and the
   instruction jumps to its own address. The interrupt is taken at that ordinary boundary, with frame `$0` and the instruction's address. No trace is taken: the instruction has not run.
3. After RTE it starts again.

**It always ends.** After seven abandoned attempts the next one is not abandoned (`nab` in `rtl/cr_fpu.v`), however fast the interrupts come. So the longest an interrupt waits for
an FMOD is about 256 steps and the end of the instruction, or once in eight times the whole instruction (up to 330 us at 14x).

**A packed store whose address meets a bus error** (a pointer in memory) is stopped in the same way: the conversion starts with the command word, long before the address is known, and takes up to 3,400 clocks, while a handler
can be at its first FPU instruction after about 90. So the core tells the FPU of every bus error it takes (`kill`), and a packed store that is still being worked out ends there, its macro program too. Other stores are over by then.

The longest instruction that holds an interrupt is now a packed store: up to about 3,450 clocks, 35 us at 14x. (A 68882 takes about 2,000 clocks for one, 60 us at 33 MHz.)

### 10.4 Measured

`b64_top` placed on seeds 1 to 8, 16 December 2026. Without the FPU the netlist is the one from before this
session (the same file once source line numbers are taken out) and every seed gives the same time.

| | Cells | Flip-flops | Block RAMs | Multipliers | Worst path, seeds 1 to 8 (ns) | Margin of the worst |
|---|---|---|---|---|---|---|
| 12x (11.75 ns), without | 10,073 | 4,737 | 32 | 4 | 9.84 9.46 9.36 9.20 9.31 9.63 9.18 9.37 | 1.91 |
| 12x, **with** | 13,847 | 6,488 | 38 | 8 | 9.63 9.52 10.00 9.56 9.35 10.04 9.69 10.36 | **1.39** |
| 14x (10.07 ns), without | 10,101 | 4,780 | 32 | 4 | 9.20 9.35 9.18 9.60 9.63 9.07 9.81 9.36 | 0.26 |
| 14x, **with** | 13,892 | 6,531 | 38 | 8 | 9.63 9.55 10.15 10.10 9.82 10.68 9.34 9.21 | **-0.61: 3 of 8 seeds miss** |

- **12x closes with room. 14x does not close** on seeds 3, 4 and 6. *(Part 3, first step: it does now, 16 of 16 seeds, worst 9.52 ns:
  `ADAPTER_ARCH.md` 9.15. One rule for the microcode came out of it: the larger operand and the two signs stand one clock before
  the word that adds.)*
- The three misses are not in the FPU. They are the register file to the divider's input (10.15), the data address to the port's queue (10.10),
  and the stall logic, from the divider's busy flag to the prefetch queue's pointer (10.68). They have 5 or 6 levels, and 8.2 to 8.9 ns of the time is wire. The
  stall logic is the one path that the FPU itself made longer (its busy flag joins the divider's there). The FPU has the worst
  path on one seed, its 72-bit adder at 9.63 ns.
- **The FPU costs 3,774 cells** and 1,751 flip-flops so far (3,953 cells when placed by itself). The blocks built so far had been counted at
  about 2,880, so the count was about 31 % short. That is the 30 % that section 8 adds. What is missing was counted at about 690 cells;
  with the same correction the whole FPU comes to **about 4,700 cells** (4,600 were counted), and the design to about 14,800.
- Block RAMs: 6. Still to come: 2 for divide and square root, 4 for a larger flow ROM (996 of 1,024 words are in use).

Clocks on the core, reads in 2 clocks, 20 of the same instruction in a row (`tb/fpu/clocks.sh`), after the second step of part 3
(in brackets: before it, where it was more):

| | Register | (A0) single | (A0) double | (A0) extended | #double | Dn long |
|---|---|---|---|---|---|---|
| FMOVE | 10 | | 21 (27) | | | |
| FADD | 16 (counted: 18) | 23 (29) | 27 (33) | 31 (37) | 25 | 24 |
| FMUL | 19 (counted: 19) | | 30 (36) | | | |
| FCMP | 11 | | | | | |

FMOVE.X to memory takes 25 (28), a control register to Dn 8.

What was saved, and how (no block RAM, about 30 cells):
- **The transfer's direction has no word of its own any more.** The core keeps the address at which the instruction goes on after
  the address routine in a register (`xbase`). For an FP instruction it puts one of three addresses there, from the command word:
  one long word in, several in, or out. They are the block at 1,008 of the flow ROM (`FPX_ENTRY`). The routine's last word starts
  the operand's first read, as it does for the integer instructions; if the FPU is the source, the core keeps that read back.
- **A zero does not take the slow way** of numbers that are not normalised. It counts as the smaller operand whatever its exponent
  field says, and the result's "it is zero" comes from the operands where nothing is added. FMOVE.D of 0 takes 21 clocks (37), FADD.D of 0
  takes 27 (48).

A memory operand still costs 7 to 15 clocks more than a register: the address routine, then a word for each long word.

**The third step of part 3: the rest of the arithmetic that does not wait for the probe.** Clocks on the core, measured the same way:

| Register to register | Clocks | FMOVE to | Clocks |
|---|---|---|---|
| FDIV, extended | 81 (FDIV.D from (A0): 92) | memory, single | 16 |
| FSQRT, extended | 80 | memory, double | 23 |
| FSGLDIV | 41 | memory, long | 22 |
| FSGLMUL | 18 | Dn, long | 19 |
| FINT, FINTRZ | 20 | | |
| FSCALE | 16 | | |
| FGETEXP, FGETMAN | 18 | | |
| FMOD, FREM | 13 with a source larger than the destination, up to about 32,800 | | |

- **The divider gives one bit a clock**, not the two of section 4. FDIV takes 81 clocks where 53 were sketched; a 68882 takes 108. For that it needs
  no table in block RAM and no more multipliers. A faster one can take its place behind the same signals.
- **FMOD and FREM are one uninterrupted instruction**, as everything in the FPU so far. The worst case, operands 32,767 powers of two apart, holds an
  interrupt off for about 330 us at 14x. F-33 had counted on about 250 clocks. Such operands are rare; see the log, open points.
- Size and time of `b64_top`: the table in `docs/LOG.md`, session A10, part 3.

**The fourth step: conditionals, FMOVEM, the state frames.** Clocks on the core, measured the same way, (A1) in memory:

| | Clocks | | Clocks |
|---|---|---|---|
| FBcc.W, not taken (FNOP) | 6 | FMOVEM of 2 registers, out / in | 73 / 50 |
| FBcc.W, taken | 11 | FMOVEM of 8 registers, out / in | 241 / 158 |
| FScc to Dn | 8 | FMOVEM of the three control registers, out | 25 |
| FDBcc, condition true | 9 | FSAVE, idle frame | 126 |
| FTRAPcc, condition false | 8 | FSAVE and FRESTORE, idle frame | 177 |

- FMOVEM out takes 28 clocks a register: each one is a command of its own to the FPU, and the core waits for it. Reading ahead would save about 10.
- With OVFL or UNFL enabled, FDIV and FSQRT work out all 64 bits whatever the precision (65 steps), because the exceptional operand needs them.

**Part 4: clocks of the new instructions**, from the unit's bench (from the command to the result; add about 3 for the core, and a memory operand's words):

| Instruction | Clocks | 68882 at 33 MHz, in clocks of this FPU at 14x |
|---|---|---|
| FETOX, FTWOTOX, FTENTOX | 543, 474, 558 | 1,490 (FETOX) |
| FSIN, FCOS | about 550 | 1,170 (FSIN) |
| FTAN, FSINCOS | 920 to 950, 878 | |
| FLOGN, FLOG2 | 441, 417 | |
| FATAN | 421 to 525 | |
| FASIN, FACOS, FATANH | 654 to 758, 636 to 740, 228 to 612 | |
| FSINH, FCOSH, FTANH | 704, 656, 650 to 680 | |
| FETOXM1, FLOGNP1 | 570, 321 to 530 | |
| Packed decimal in | 578 to 700, up to 2,316 | 2,650 |
| Packed decimal out | 2,511 to 3,451 | 5,970 |

So against a 68882 at 33 MHz FSIN and FETOX are 2.1 and 2.7 times as fast, not 9 and 15 times as section 7 sketched, and against one at 50 MHz 1.4 and 1.8 times. A shorter way through a polynomial's step
(no normalising between product and sum) would be the first thing to look at if more speed is wanted; it costs microcode, not cells.
