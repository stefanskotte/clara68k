# Carol68k: the FPU: a first sketch, with its size, clocks and timing risks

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

(Note of 20 December 2026: "the 18,000 line" here and in section 8 is no longer a
limit. It came from the experience of the owner's other build, not from this
design. By the owner's decision of that date this design's timing decides: all 8
seeds at 12x with about 0.5 ns of margin. The chip's 24,288 cells are the only
limit on the count. See the budget at the top of `PLAN.md`.)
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
| Register file | 1,024 x 90 bits, 5 block RAMs (until the speed round of 18 December 2026: 512 x 108 bits, 3 block RAMs); FP0 to FP7, the rest is for constants, tables and temporaries: 812 numbers are in use (10.5) |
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

### 10.2.1 The transcendental functions, as built (part 4; the methods are those of the speed round, 10.5)

**They are programs made of the FPU's own instructions**, not a data path of their own. A second, small program memory holds *macro words* of 36 bits
(`tools/ucode/fpmacro.py` makes them, `rtl/gen/fpu_macro.hex`): an operation, its source, the second operand, where the result goes, or a branch. The function's microcode
puts the argument into a temporary and hands over; from there each macro word starts one of the unit's instructions (FADD, FMUL, FDIV, FINT, FSCALE ...) when the one before writes its result. So
the functions needed about 420 cells and one block RAM, and no new column in the microcode. The price was clocks: 4 to 5 times the sketch of section 5, because a step of a polynomial was an FMUL and an FADD
with all their words, not one product and one addition. *The speed round of 18 December 2026 (10.5) gave the polynomials steps of their own, in fixed point, and shorter ways to the argument's rest: about 2 to 2.5 times
the sketch now.*

| | |
|---|---|
| Temporaries | 72 bits of mantissa and 17 of exponent, cut and not rounded; they stand in the register file beside the constants and tables |
| The last word | gives the result, with FPCR's precision, rounding and exceptions. INEX2 is set whatever that step says, where the function is not exact (F-22) |
| Branches | on the last compare, the argument's sign and kind, bits of the last whole number, bits of the function's own code. So functions share their parts: e^x, 2^x, 10^x, e^x - 1, sinh, cosh and tanh are one program |
| `xen` | an exponent of `$7FFF` in a temporary is a number, not an infinity: only the argument can be one |

| Function | How (since the speed round; what it was before stands in 10.5) |
|---|---|
| FETOX, FTWOTOX, FTENTOX, FETOXM1, FSINH, FCOSH, FTANH | x = N ln 2/128 + r, N = 128 k + j; tables of 2^(j/128), 128 entries; e^r by a polynomial of degree 6 in fixed point. e^x - 1 needs e^r - 1 as exactly as r: a polynomial of degree 5 and a table of 2^(j/128) - 1. The hyperbolic ones are put together from e^x - 1 or e^x, with one division |
| FLOGN, FLOG2, FLOG10, FLOGNP1, FATANH | x = 2^e m; c = j/128 near m; v = (m - c) 128/j with 128/j from a table (no division); ln(1 + v)/2 by a polynomial of degree 7 in fixed point; table of ln(c)/2, 97 entries. FLOGNP1 and FATANH near 0: the odd series of artanh, degree 4 in fixed point |
| FATAN, FASIN, FACOS | above 1 the reciprocal; c = j/64, table of 65 entries; arctan((y - c)/(1 + yc)) by the odd series, degree 4 in fixed point. FASIN and FACOS through a square root and one division, which is made the way round that the arc tangent wants |
| FSIN, FCOS, FTAN, FSINCOS | below 1/2 no reduction; below 2^10 x less a multiple of pi/2 in two parts (three if the rest is tiny, and from 2^10 on); above 2^31 in two steps and seven parts; then one polynomial each, degree 7 in fixed point. Above 2^67 the argument's mantissa is taken (F-23: nothing is promised there) |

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

**Part 4: clocks of the new instructions**, from the unit's bench (from the command to the result; add about 3 for the core, and a memory operand's words). *This is the table from before the speed round: the transcendental functions' clocks of today are in 10.5. Packed decimal is as it stands here.*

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

So against a 68882 at 33 MHz FSIN and FETOX were 2.1 and 2.7 times as fast at 14x, not 9 and 15 times as section 7 sketched, and against one at 50 MHz 1.4 and 1.8 times. A shorter way through a polynomial's step
(no normalising between product and sum) was the first thing to look at; the speed round below took it.

### 10.5 The speed round (18 December 2026)

The owner asked for the slowest instructions to be made faster without losing accuracy or room, with "at least 2x on FSIN and FETOX at the same cells, or say what it costs" as the target.
**FSIN is 2.05 times as fast and FETOX 2.26 times, with 204 cells fewer; the cost is 2 block RAMs** (47 of 56 in the design now) for a register file of twice the length. Nothing that the probe on the real 68882 is to settle was touched.

#### Where the clocks went

A profile of the macro words (`FPU_PROF` in `tb/fpu/tb_fpu.cpp`, read by `tools/fpu/profile.py`) on the unit as it was:

| | Clocks | Of FSIN's 549 |
|---|---|---|
| A step of a polynomial: an FMUL (18) and an FADD (15), each with its normalising and its cut | 33 a step, 10 steps | 60 % |
| The argument less a multiple of pi/2: a product, FINT, three products and three differences | 136 | 25 % |
| The rest: r^2, the products after the polynomial, the last difference, branches of 3 clocks each | 83 | 15 % |

FETOX was alike: 8 steps of a polynomial, the reduction by ln 2/32 in two parts, and a table too coarse for a short polynomial. The single operations cost: FADD or FSUB 15, FMUL 18, FINT 19, FDIV 86, FSQRT 82, a branch 3.

#### What was changed

| # | Change | Where |
|---|---|---|
| 1 | **A polynomial's step in fixed point**, on the multiplier's rows: S becomes S u / 2^72 + C, with no normalising and no rounding between. Three routines of the microcode that a macro word names (bits 8 to 5): the first step (5 clocks), a middle step (9), the last step, which normalises (13). The sum goes from the adder straight into the multiplier's operand. All coefficients are positive, which a shift of the variable arranges (u = 1 - z/2 for the sine, r + 3/256 for e^r, and so on), and u's sign is dropped where it is loaded: only its size counts. The coefficients are not Taylor's: they meet the function at Chebyshev nodes of the range (`fit()` and `poly()` in `fpmacro.py`), which saves two to three steps; the constant term makes up for what the cuts lose on average | `fpucode.py` (`hmul`, `hrn`, `hrnl`), `rtl/cr_fpu.v` |
| 2 | **The register file has 1,024 numbers** of 90 bits (it had 512 of 108). The new half holds the three tables of e^x (128 entries each), the reciprocals for the logarithms and most of the coefficients | 2 block RAMs |
| 3 | **e^x with a table of 128** (it had 32): x = N ln 2/128 + r, so |r| is below 0.0028 and a polynomial of degree 6 will do. N comes from FINT's integer latch: its last 7 bits choose the table's entry and FSCALE takes k from the rest, so neither needs an instruction | macro words: an index of 7 bits |
| 4 | **Sine and cosine: no reduction below 1/2, and pi/2 in two parts below 2^10** (62 and 72 bits, so the first product is exact). What is left is wrong by 2^-122 at most. If it is tiny itself (below 2^-40), and from 2^10 on, the three parts as before | a branch on an exponent |
| 5 | **A macro branch on the exponent of the number written last** against a constant in the word, and on "k is 0" | 7 bits of the branch word |
| 6 | **Two macro words a function in the entry table**: a program starts at twice its code, and where the argument's size decides first, that test is the first word, so it costs no jump | the macro program counter's load |
| 7 | **Logarithms without their division**: v = (m - c) 128/j with 128/j from a table of 97 entries, and ln(1 + v)/2 as a polynomial of degree 7 in fixed point. They had divided (m - c) by (m + c): 86 clocks | 97 numbers of the register file |
| 8 | **The odd series of the arc tangent and of artanh in fixed point**, degree 4 | |
| 9 | **FASIN and FACOS with one division**: the quotient of x and the root of 1 - x^2 is made the way round that is below 1 or just above (from 181/256 on: the root over x, at most 1.0003), and goes into the half of the arc tangent that wants it. They had made x over the root and then, above 1, its reciprocal: a second division. FACOS of a negative argument takes the root of (1 + x)/(1 - x) the same way | macro words only |

What the nine cost together: the macro programs have 948 of 1,024 words (613 before), the register file 812 of 1,024 numbers, the microcode 897 of 1,024 words (866) and no new column. The cells rose by 55 with step 1 and fell by 11 with step 2 and by 248 with step 3,
204 fewer in all. Why step 3 took so many off was not looked into: what it changed is small (where the multiplier's operand is loaded from, and the macro program counter's load), and the mapper's result moved by more than that.

#### Clocks, before and now

From the unit's bench, from the command to the result (add about 3 for the core). The source is a register, the precision extended, rounding to nearest; 300 arguments for each of three ranges (1/64 to 1/2, 1/2 to 8, 8 to 1,000; FASIN, FACOS and FATANH: up to 1), spread evenly in the logarithm, either sign. The
means of the two columns are over the same arguments. A 68882's clocks are those of the manual's table of execution times, register to register, with their effective address part (0). Its clock lasts 30 ns at 33.33 MHz and
20 ns at 50 MHz; this FPU's lasts 11.75 ns at 12x. The last two columns say how many times as fast this FPU is, for the arguments from 1/2 on.

| Function | Before (mean) | Now, below 1/2 | Now, from 1/2 to 1,000 | Now to before | 68882 | Against 33.33 MHz | Against 50 MHz |
|---|---|---|---|---|---|---|---|
| FSIN | 549 | 170 | 268 (261 to 279) | **2.05** | 394 | 3.8 | 2.5 |
| FCOS | 541 | 152 | 271 (261 to 279) | 2.0 | 394 | 3.7 | 2.5 |
| FTAN | 956 | 358 | 461 | 2.07 | 476 | 2.6 | 1.8 |
| FSINCOS | 876 | 275 | 384 | 2.28 | 454 | 3.0 | 2.0 |
| FETOX | 543 | 240 | 240 | **2.26** | 500 | 5.3 | 3.5 |
| FTWOTOX | 474 | 228 | 228 | 2.08 | 570 | 6.4 | 4.3 |
| FTENTOX | 558 | 261 | 261 | 2.14 | 570 | 5.6 | 3.7 |
| FETOXM1 | 570 | 274 (270 to 324) | 324 | 1.76 | 548 | 4.3 | 2.9 |
| FSINH | 704 | 421 (416 to 473) | 473 | 1.49 | 690 | 3.7 | 2.5 |
| FCOSH | 656 | 359 | 359 | 1.83 | 610 | 4.3 | 2.9 |
| FTANH | 687 | 414 (392 to 458) | 453 (449 to 458) | 1.52 | 664 | 3.7 | 2.5 |
| FLOGN | 454 | 342 (328 to 361) | 341 (328 to 361) | 1.33 | 528 | 4.0 | 2.6 |
| FLOG10 | 457 | 344 | 344 (331 to 364) | 1.33 | 584 | 4.3 | 2.9 |
| FLOG2 | 431 | 317 | 318 (304 to 337) | 1.36 | 584 | 4.7 | 3.1 |
| FLOGNP1 | 484 below 1/2, 499 | 371 | 386 (371 to 404) | 1.29 | 574 | 3.8 | 2.5 |
| FATAN | 421 below 1, 525 above | 382 | 382 below 1, 486 above | 1.08 | 406 | 2.1 (above 1) | 1.4 |
| FASIN | 654 to 758 | 615 | 625 (615 to 633) | 1.14 | 584 | 2.4 | 1.6 |
| FACOS | 636 to 740 | 598 (589 to 607) | 597 (589 to 607) | 1.15 | 628 | 2.7 | 1.8 |
| FATANH | 584 to 596 | 471 | 483 (466 to 499) | 1.23 | 696 | 3.7 | 2.4 |

- **Every function is faster than a 68882 at 50 MHz, by 1.4 to 4.3 times**, and than one at 33.33 MHz by 2.1 to 6.4 times. The arc tangent is the nearest: its division (86 clocks) is still there, and above 1 a second one.
- The steps, for the commonest path between 1/2 and 128: FSIN 567 (the unit as it was), 384 (step 1: the polynomials in fixed point), 276 to 300 (step 2: the short reduction), 268 on average (step 3: 9 clocks a step and the entry table).
  FETOX 543, 411, 253, 240. The logarithms and the arc functions kept their clocks through steps 1 and 2 and lost 15 and 39 in step 3; in step 4 the logarithms and FATANH lost 98 more, FASIN and FACOS 86 more in their slower half.
- What is left of FSIN, 279 clocks where the rest lies in a quarter turn that needs the sine (261 where it needs the cosine): the start 7, the two-part reduction 103, r^2 and the polynomial's variable 33, the polynomial 72, the two products after it 36,
  the last difference with its rounding 13, five branches 15.
- **Packed decimal was not shortened.** A store takes 2,569 clocks on its commonest path, and 70 % of that are the loops that turn the digits from base 16 to base 10: 94 clocks a round, about 19 rounds. Unrolling the loop takes its
  branches out (70 clocks a round, 18 % of the whole) but needs about 64 macro words, and 76 are free. Anything better needs a routine of its own in the data path, which was reckoned at 100 to 150 cells and not built: the
  owner asked for it only if it came cheaply. It stands as it was: in 578 to 700 clocks for exponents of ordinary size and up to 2,316, out up to 3,460. A 68882 takes 891 and 2,006 clocks, which are 26.7 and 60.2 us at 33.33 MHz and
  17.8 and 40.1 us at 50 MHz; this FPU's longest are 27.2 and 40.7 us, its commonest store 30.2 us. So the longest store is as fast as a 68882's at 50 MHz and no faster, and the longest conversion inwards (a decimal exponent of thousands) takes as long as a 68882's at 33.33 MHz; with exponents of ordinary size it takes 6.8 to 8.2 us.

#### Accuracy

The rule is as before: a result may be one unit of its precision away from the correctly rounded one, and INEX2 is set as before. The model of the programs against mpmath at 400 bits, units of extended precision before the last
rounding (`fpmacro.py test`): 50,000 arguments of the ordinary kind for each function, and 20,000 that stand at the programs' own borders (`EDGES=1`: powers of two, the tables' entries and the middles between them,
multiples and half multiples of the reductions' steps, multiples of pi/2 with a small rest; each of them itself, a few units to either side, or a small part of itself to either side).

| Function | Ordinary arguments | Worst | Mean | Border arguments | Worst | Mean | Worst before the round |
|---|---|---|---|---|---|---|---|
| FSIN | 50,000 | 0.031 | 0.0023 | 20,000 | 0.034 | 0.0031 | 0.034 |
| FCOS | 50,000 | 0.025 | 0.0022 | 20,000 | 0.030 | 0.0031 | 0.030 |
| FTAN | 50,000 | 0.052 | 0.0060 | 20,000 | 0.053 | 0.0081 | 0.052 |
| FSINCOS | 100,000 | 0.034 | 0.0030 | 40,000 | 0.037 | 0.0057 | 0.034 |
| FETOX | 50,000 | 0.014 | 0.0046 | 20,000 | 0.014 | 0.0047 | 0.014 |
| FTWOTOX | 50,000 | 0.014 | 0.0045 | 20,000 | 0.014 | 0.0050 | 0.014 |
| FTENTOX | 50,000 | 0.014 | 0.0045 | 20,000 | 0.014 | 0.0055 | 0.014 |
| FETOXM1 | 50,000 | 0.023 | 0.0025 | 20,000 | 0.023 | 0.0029 | 0.079 |
| FSINH | 50,000 | 0.031 | 0.0063 | 20,000 | 0.030 | 0.0075 | 0.089 |
| FCOSH | 50,000 | 0.021 | 0.0047 | 20,000 | 0.062 | 0.0048 | 0.021 |
| FTANH | 50,000 | 0.022 | 0.0017 | 20,000 | 0.021 | 0.0026 | 0.086 |
| FLOGN | 50,000 | 0.030 | 0.0064 | 19,989 | 0.019 | 0.0064 | 0.018 |
| FLOG10 | 50,000 | 0.028 | 0.0079 | 19,985 | 0.027 | 0.0077 | 0.027 |
| FLOG2 | 50,000 | 0.030 | 0.0026 | 19,990 | 0.027 | 0.0010 | 0.027 |
| FLOGNP1 | 35,902 | 0.018 | 0.0049 | 20,000 | 0.018 | 0.0059 | 0.018 |
| FATAN | 50,000 | 0.014 | 0.0047 | 20,000 | 0.014 | 0.0051 | 0.014 |
| FASIN | 45,614 | 0.066 | 0.0124 | 20,000 | 0.061 | 0.0177 | 0.066 |
| FACOS | 45,543 | 0.125 | 0.0175 | 20,000 | 0.132 | 0.0234 | 0.124 |
| FATANH | 45,583 | 0.498 | 0.0291 | 20,000 | 0.482 | 0.0099 | 0.498 |

(FSINCOS: two results an argument. Fewer than 50,000 or 20,000: arguments outside the function's domain are left out. "Before the round" is the table of part 4, with 10,000 to 50,000 ordinary arguments.)

- **Two functions have a larger worst error than before, both far below what matters; FSINH, FTANH and FETOXM1 have a smaller one** (0.03 and 0.02 where they had 0.09 and 0.08). The model as it was before the round was run on the same
  arguments where the table shows more than it did: FLOGN has 0.030 where it had 0.018 (near 1), and FCOSH 0.062 where it had 0.020, at the border of 2^-33 below which it is now 1 + x^2, a number that only has to lie a little above 1.
  FLOG2, FLOG10 and FACOS are as before on the same arguments (the older table had fewer). FATANH's 0.498 is at 0.0117, where it was before: its argument's quotient is cut there.
  A result whose error before the last rounding is below 1 unit is at most one unit from the correctly rounded one.
- **The run found a fault of the round, which is put right**: sine, cosine and tangent of arguments from 2^64 to 2^67 had errors up to 1.7 units (FSINCOS 5.5). Above 2^31 the reduction has two steps, and the second step's whole number of
  quarter turns was taken before a part of the first step's product (up to 0.19) was taken off, so the rest could be that much beyond pi/4. The polynomials in fixed point are made for pi/4 and a little more (z up to 0.63), where
  the ones before did not mind. The whole number is now taken of what is left less that part: one FSUB more above 2^31. The numbers above are from after that. `fpmacro.py test` ends with an error now if a function's worst is above 0.6.
- On the RTL (`tb/fpu/trans.sh`, against the reference model that rounds correctly): 380,000 cases with ordinary arguments and 380,000 at the borders, none wrong; 5,121 of 393,764 and 4,960 of 393,637 results are one unit of their precision
  from the nearest number (1.3 %; before the round 1.3 %), all others are the nearest. INEX2 is set as before: FPSR is compared in every case.
- `tools/fpu/paths.py` compares, for every case, the macro words the unit went through with those of the model of the programs: a result can be right on a path that was not meant, only slower. 0 differences in 559,000 cases;
  2 cases are ties (twice the argument over pi is a whole number and a half to the last bit of a temporary), where either way is right.

#### Size and time

`b64_top` with the FPU, seeds 1 to 16 for the last row and for the row before the round, 1 to 8 for the steps between. 11.75 ns is the limit at 12x, 10.07 at 14x.

| | Cells | Flip-flops | Block RAMs | Multipliers | Mean (ns) | Worst (ns) | Margin |
|---|---|---|---|---|---|---|---|
| Before the round, 12x (9.18 of `ADAPTER_ARCH.md`) | 15,620 | 6,850 | 45 | 8 | 9.92 | 10.87 | 0.88 |
| Step 1, the polynomials in fixed point (8 seeds) | 15,675 | | 47 | 8 | | 10.17 | 1.58 |
| Step 2, e^x and the short reduction (8 seeds) | 15,664 | | 47 | 8 | | 10.24 | 1.51 |
| Step 3, 9 clocks a step, the entry table (8 seeds) | 15,416 | 6,878 | 47 | 8 | | 10.97 | 0.78 |
| **Step 4 (macro words and tables only), 12x, 16 seeds** | **15,416** | 6,878 | **47** | 8 | 10.02 | **11.16** | **0.59** |
| Step 4, 14x, 16 seeds, for information | 15,573 | 6,921 | 47 | 8 | 9.81 | 10.20 | -0.13: 3 of 16 miss (before: -0.18, 1 of 16) |

- **12x passes on all 16 seeds, but the worst seed has 0.29 ns less than before the round** (0.59 against 0.88), and the mean is 0.10 ns slower. The worst seed's path (seed 9) is not in the FPU: it runs from the core's data address
  through the port's decoder to the autoconfig registers, 6 levels, and 9.45 of its 11.16 ns are wire. The next ones are the FPU's count of leading zeros to its shifter (seed 6, 10.97 ns, 9.22 ns wire; that logic was not changed) and the core's
  register address (seed 4, 10.89). The paths that the round did change (the macro program counter with its new branch conditions) are the worst of seeds 2 and 12, at 9.73 and 10.06 ns.
- The same netlist, asked for 10.07 ns instead of 11.75, comes to 10.20 ns at worst over 16 seeds (before the round: 10.25). So what the design can do did not get worse; what place and route leaves when it is asked for less did.
  Whether a margin of 0.59 ns on the worst of 16 seeds is acceptable is the owner's to say (`docs/LOG.md`, open points).

### 10.6 Against the real 68882: the probe's timing loops (18 December 2026)

The owner asked for a comparison like for like with the real chip. The probe `fpuprobe 3` ran on the owner's A1200 with a Blizzard accelerator (a 1230 MkIV, the processor marked MC68030RC50C; O-47, 20 December 2026): a 68030 and an MC68882, both clocked from the same 50 MHz clock (the owner:
"the blizzard is clocked synchronously 50mhz for 68030 cpu and 68882 fpu"). Its group Z times ten loops of 1,000 turns with timer.device's `ReadEClock` (709,379 ticks a second on that machine). The same ten loops, byte for byte,
were run on this design in simulation: `b64_top` with the FPU, the loops and their data in fast RAM, user state, the caches as they are after a reset (on), at 12x and at 14x. **Nothing here was run on the board, and no RTL was changed.**

How it was measured, and what the numbers do and do not say:
- **The chip.** Each loop was measured 5 times in each of 2 runs; the least of the 10 is used (the program measures with multitasking and interrupts on, so the larger values hold a task switch or an interrupt). The ticks,
  least to most: Z00 112 to 175, Z01 381 to 611, Z02 607 to 608, Z03 874 to 876, Z04 1,332 to 1,565, Z05 1,344 to 1,412, Z06 5,336 to 5,565, Z07 5,309 to 6,078, Z08 19,533 to 20,644, Z09 653 to 655. One tick over 1,000 turns
  is 1.41 ns a turn, 0.07 clocks of 50 MHz. The time holds everything between the two calls of `ReadEClock`: the loop, a JSR, an RTS and a part of the calls themselves (well under a tick). Where the program and its data lay
  on that machine, and whether the 68030's caches were on, the files do not say.
- **Ours.** `tb/fpu/chiptime.sh` (new) builds a small ROM (`tb/adapter/rom/fputime.s`) that holds the probe's loops, made with the probe's own macro, checks that their 138 bytes equal those of `tools/fpu/probe/harness.s`,
  copies them to fast RAM at `$08010000` and calls each twice with the registers as the probe sets them (FPCR 0, FP1 = `3FFF.C000000123456789`, FP0 = `4000.C90FDAA22168C235` at the start, A2 at the double `3FF8C00001234567`).
  The bench counts the clocks of every instruction (`iprof=1`; it was `prof=1` until the merge with `pipe-study` on 19 December 2026, whose profiler keeps that name) and, in each, the clocks before the FPU is first busy, while it is busy, and after. A loop's clocks run from its MOVE.W to the end of its RTS: the CPU's
  loop, the hand-over to the FPU and the FPU are all in it, as on the chip. The second call is used; the first is up to 27 clocks longer in 1,000 turns (the caches fill their lines). No interrupt arrives.
- **14x and 16x.** The same ROM on the 14x build gives the same clocks for every instruction of every loop in the calls that are used (in the first calls 7 of 106 differ, by 1 clock in 1,000 turns; why was not looked into), so 14x is measured in clocks and its nanoseconds follow.
  16x is a projection: the same clocks at 8.81 ns. Neither is a build the owner can have today: with the FPU, 14x misses its time on 3 of 16 seeds (10.5), and 16x was never closed (`docs/PLAN.md`, A9).
- **"A 68882 would need"** is the clock at which the owner's pair of chips would take our time, if their count of clocks stayed what it is at 50 MHz: 50 MHz times the chip's time over ours.

#### The ten loops, the loop included

A system clock lasts 11.75 ns at 12x (85.13 MHz), 10.07 ns at 14x, 8.81 ns at 16x; the chip's lasts 20 ns.

| Loop of 1,000 | The chip: ticks | ns a turn | clocks of 50 MHz a turn | Ours: clocks a turn | ns at 12x | at 14x | at 16x (projection) | The chip's time over ours, 12x | The chips would need (MHz) |
|---|---|---|---|---|---|---|---|---|---|
| Z00 the loop alone (DBRA) | 112 | 158 | 7.9 | 17.0 | 200 | 171 | 150 | **0.79** | 40 |
| Z01 FMOVE.X FP1,FP0 | 381 | 537 | 26.9 | 27.0 | 317 | 272 | 238 | 1.69 | 85 |
| Z02 FADD.X FP1,FP0 | 607 | 856 | 42.8 | 33.0 | 388 | 332 | 291 | 2.21 | 110 |
| Z03 FMUL.X FP1,FP0 | 874 | 1,232 | 61.6 | 36.0 | 423 | 363 | 317 | 2.91 | 146 |
| Z04 FDIV.X FP1,FP0 | 1,332 | 1,878 | 93.9 | 98.0 | 1,151 | 987 | 864 | 1.63 | 82 |
| Z05 FSQRT.X FP1,FP0 | 1,344 | 1,895 | 94.7 | 97.0 | 1,140 | 977 | 855 | 1.66 | 83 |
| Z06 FSIN.X FP1,FP0 | 5,336 | 7,522 | 376.1 | 282.0 | 3,313 | 2,840 | 2,485 | 2.27 | 114 |
| Z07 FETOX.X FP1,FP0 | 5,309 | 7,484 | 374.2 | 261.0 | 3,066 | 2,628 | 2,300 | 2.44 | 122 |
| Z08 FMOVE.P FP1,12(A2){#17} | 19,533 | 27,535 | 1,376.8 | 2,576.0 | 30,261 | 25,938 | 22,696 | **0.91** | 45 |
| Z09 FMOVE.D (A2),FP0 | 653 | 921 | 46.0 | 40.0 | 470 | 403 | 353 | 1.96 | 98 |

- **Seven of the nine instructions run 1.6 to 2.9 times as fast as on the owner's chips**, in their loop, at 12x. FDIV and FSQRT take more clocks than the chips do (98 and 97 against 94 and 95) and are ahead only by the shorter clock.
- **The packed store is slower than the chip's: 30.3 us against 27.5** (0.91). At 14x it would be 25.9 us.
- **The loop alone is slower too: 200 ns against 158** (0.79). A DBRA that branches takes 17 clocks here (16 on the core alone, `docs/ARCH.md` section 11, where it stands first among the instructions worth shortening); the
  68030 does it in 7.9 of its clocks. So in the short loops most of our time is the DBRA: 17 of FMOVE's 27 clocks, 17 of FADD's 33.

#### The instruction by itself: the loop alone taken off

The probe's file says to take Z00 off the others. On our side that is exact: the instruction's own clocks, counted. On the chip's side it is what the instruction adds to the loop, which may be less than the instruction takes: a 68882
lets the processor go on while it works, so a part of the DBRA can run beside it. This design does not do that yet (10.3: the core waits).

| | The chip adds: ns | clocks of 50 MHz | Ours: clocks | ns at 12x | at 14x | at 16x (projection) | The chip's time over ours, 12x | A 68882 would need (MHz) |
|---|---|---|---|---|---|---|---|---|
| FMOVE.X FP1,FP0 | 379 | 19.0 | 10 | 117 | 101 | 88 | 3.2 | 161 |
| FADD.X FP1,FP0 | 698 | 34.9 | 16 | 188 | 161 | 141 | 3.7 | 186 |
| FMUL.X FP1,FP0 | 1,074 | 53.7 | 19 | 223 | 191 | 167 | 4.8 | 241 |
| FDIV.X FP1,FP0 | 1,720 | 86.0 | 81 | 952 | 816 | 714 | 1.8 | 90 |
| FSQRT.X FP1,FP0 | 1,737 | 86.8 | 80 | 940 | 806 | 705 | 1.8 | 92 |
| FSIN.X FP1,FP0 (of 1.5) | 7,364 | 368.2 | 265 | 3,113 | 2,668 | 2,335 | 2.4 | 118 |
| FETOX.X FP1,FP0 (of 1.5) | 7,326 | 366.3 | 244 | 2,866 | 2,457 | 2,150 | 2.6 | 128 |
| FMOVE.P FP1,12(A2){#17} | 27,377 | 1,368.9 | 2,559 | 30,062 | 25,767 | 22,546 | 0.91 | 46 |
| FMOVE.D (A2),FP0 | 763 | 38.1 | 23 | 270 | 232 | 203 | 2.8 | 141 |

FADD, FMUL and FDIV work on a destination that grows or shrinks from turn to turn (FP0 is not set again inside the loop); our clocks were the same in every turn. FSIN and FETOX have the same argument in every turn, 1.5 and a
little: one point, not a mean. The chip's FSIN and FETOX at that point (368 and 366 clocks) are below the manual's figures quoted in 10.5 (394 and 500).

#### Where our clocks go

One turn of each loop, in clocks. "Before" is the instruction's start until the FPU is first busy: the two words fetched and decoded, the command word checked and handed over, and for a memory operand the address routine and the
reads. "After" is what the core still does once the FPU is free: its last micro-word, which waits for the FPU (10.3), and for a store the writes.

| | A turn | DBRA (the CPU's loop) | The instruction | Before the FPU is busy | The FPU busy | After |
|---|---|---|---|---|---|---|
| FMOVE.X FP1,FP0 | 27 | 17 | 10 | 2 | 5 | 3 |
| FADD.X FP1,FP0 | 33 | 17 | 16 | 2 | 11 | 3 |
| FMUL.X FP1,FP0 | 36 | 17 | 19 | 2 | 14 | 3 |
| FDIV.X FP1,FP0 | 98 | 17 | 81 | 2 | 76 | 3 |
| FSQRT.X FP1,FP0 | 97 | 17 | 80 | 2 | 75 | 3 |
| FSIN.X FP1,FP0 | 282 | 17 | 265 | 2 | 260 | 3 |
| FETOX.X FP1,FP0 | 261 | 17 | 244 | 2 | 239 | 3 |
| FMOVE.P FP1,12(A2){#17} | 2,576 | 17 | 2,559 | 2 | 2,537 | 20 |
| FMOVE.D (A2),FP0 | 40 | 17 | 23 | 15 | 5 | 3 |

- **The hand-over costs 5 clocks around every instruction between registers** (2 before, 3 after): half of FMOVE, a third of FADD, a quarter of FMUL. A double from memory costs 13 more before the FPU starts (the address routine and two
  reads, each word of the flow 3 clocks, a read hit of the data cache 3), so for FMOVE.D the hand-over is 18 of 23 clocks.
- **In the short loops the order is: the CPU's loop, then the hand-over, then the FPU.** FMOVE: 17, 5, 5. FADD: 17, 5, 11. FMUL: 17, 5, 14. From FDIV on the FPU is nearly all of it.
- **Inside the FPU** (the macro profiler of the speed round, `FPU_PROF` and `tools/fpu/profile.py`, on the unit's bench; the path that 1.5 takes):
  - FSIN, 261 clocks: taking off the multiple of pi/2 103 (three products, FINT, two differences), the square of the rest and the polynomial's variable 33, the polynomial of 8 steps 72, the product after it 18, the last
    difference with its rounding 13, the start 7, five branches 15.
  - FETOX, 240 clocks: the reduction by ln 2/128 103 (the same six operations), the shift of the variable 15, the polynomial of 7 steps 63, the product and the sum after it 33, FSCALE 13, the start 7, two branches 6.
  - The packed store, about 2,550 clocks: 204 macro words, of them 66 products (1,188 clocks), 22 FINTRZ (413), 27 sums and differences (405), 53 branches (159). It is the loops that turn digits between base 16 and base 10 (10.5).
  - FADD (11), FMUL (14), FMOVE (5), FDIV (76) and FSQRT (75) are single routines of the microcode; there is no profiler below a macro word, so they are not split further here. The divider gives one bit a clock (10.4).

#### What the chip did not time

Group Z has FMOVE, FADD, FMUL, FDIV, FSQRT, FSIN and FETOX between registers in extended precision, the packed store, and FMOVE of a double from memory. **It has no FSUB, FCMP or FTST, no FBcc, no FMOVE to memory in a binary
format, no arithmetic with an operand in memory, no move between Dn and the FPU, no FMOVEM and no FSAVE or FRESTORE.** For those there is no number from the chip, and none is given. Ours, in loops of the same shape on the
same ROM (the same registers; stores go to 12(A2), the extended number read is the probe's `num`, D0 is 123,456,789), the instruction by itself:

| | Clocks | Before | The FPU busy | After | ns at 12x | at 14x |
|---|---|---|---|---|---|---|
| FSUB.X FP1,FP0 | 16 | 2 | 11 | 3 | 188 | 161 |
| FCMP.X FP1,FP0 | 11 | 2 | 6 | 3 | 129 | 111 |
| FTST.X FP0 | 9 | 2 | 4 | 3 | 106 | 91 |
| FBcc.W, not taken | 6 | 6 | | | 70 | 60 |
| FBcc.W, taken | 11 | 11 | | | 129 | 111 |
| FADD.S (A2),FP0 | 24 | 10 | 11 | 3 | 282 | 242 |
| FADD.D (A2),FP0 | 29 | 15 | 11 | 3 | 341 | 292 |
| FMUL.D (A2),FP0 | 32 | 15 | 14 | 3 | 376 | 322 |
| FDIV.D (A2),FP0 | 94 | 15 | 76 | 3 | 1,104 | 947 |
| FMOVE.S (A2),FP0 | 18 | 10 | 5 | 3 | 211 | 181 |
| FMOVE.X 24(A2),FP0 | 28 | 20 | 5 | 3 | 329 | 282 |
| FMOVE.L D0,FP0 | 16 | 5 | 8 | 3 | 188 | 161 |
| FMOVE.S FP1,12(A2) | 16 | 2 | 8 | 6 | 188 | 161 |
| FMOVE.D FP1,12(A2) | 23 | 2 | 8 | 13 | 270 | 232 |
| FMOVE.X FP1,12(A2) | 25 | 2 | 3 | 20 | 294 | 252 |
| FMOVE.L FP1,D0 | 19 | 2 | 14 | 3 | 223 | 191 |
| FMOVE.L FPSR,D0 | 8 | 8 | | | 94 | 81 |

(Every loop has the 17 clocks of its DBRA besides. FMOVEM, FSAVE and FRESTORE: 10.4, on the core alone.) A compare and a branch that is taken, the commonest pair in compiled code, are 22 clocks, 258 ns at 12x.
A store costs 6 clocks a long word after the FPU has the result (a word of the flow for the write and one for the next address); a load costs 8 for its first long word, with the address routine, and 5 for each one more.

#### What would gain most (estimates; nothing built)

Ordered by what software that adds, multiplies, compares and moves would see. The clocks saved are counted from the tables above; the cells are guesses of the kind 10.4 found to be about 30 % short.

| # | Change | Where | Gain | Cost, risk |
|---|---|---|---|---|
| 1 | **The core goes on while the FPU works** (the owner's point (c) of row A10: "later"). The instruction ends for the core when the command and the operand are handed over; the next FP instruction, a store, a conditional or a move of a control register waits for the FPU | the border, 10.3 | Up to the FPU's clocks and the 3 after it, as far as integer instructions follow: FADD and FMUL would cost the core 2 to 3 clocks where they cost 16 and 19, so this loop's FADD turn 33 to about 20 and FMUL 36 to about 20, FDIV 98 to about 81. Nothing where FP instructions stand back to back | A pending exception is reported by the next FP instruction already, as a 68882's; FPIAR and FSAVE in the middle of an instruction (a busy frame) are new. The stall path was the one the FPU made longer (10.4). Guess: 150 to 300 cells |
| 2 | **The core's last word starts before the FPU is free**: the FPU says one or two clocks ahead that it ends (it has `busy_nx` already) | the border | 2 of the 3 clocks after, on every instruction that waits: FMOVE 10 to 8, FCMP 11 to 9, FADD 16 to 14, FMUL 19 to 17 (10 to 20 %) | Small (some tens of cells), but on the stall path |
| 3 | **A store's write and its next address in one word** of the flow | the core's FP microcode | 3 clocks a long word after the first: FMOVE.D to memory 23 to 20, FMOVE.X 25 to 19, FMOVEM out by 6 a register | Microcode; whether the micro-word has the room is not looked into (10.3 says it is full) |
| 4 | **A faster divider**: 15 bits a step on the multiplier's rows, as section 4 sketched and modelled (FDIV 53), or 2 bits a clock | the FPU | FDIV and FSQRT 81 and 80 to about 50 to 55: these loops 98 to about 70, which is 1.3 times fewer clocks than the chip where there are 4 % more now. The arc tangent, FASIN, FACOS and FTAN have a division each (86 clocks of theirs) | Section 4: control and two tables (2 block RAMs; 47 of 56 are in use), or about 350 cells for 2 bits a clock |
| 5 | **A read hit of the data cache in 2 clocks** where it takes 3 (`ADAPTER_ARCH.md`) | the adapter | 1 clock a long word read: FMOVE.D and FADD.D from memory 23 and 29 to 21 and 27; all integer code gains too | The adapter's timing; it was built at 3 for that reason |
| 6 | **The reductions of FSIN and FETOX in fixed point**, as the polynomials are: N times each part of the constant, taken off without normalising between | the FPU's macro programs and microcode | 103 of FSIN's 260 and of FETOX's 239 clocks are the reduction; if its four last operations (66 clocks) became two fused steps of about 10, about 45 clocks: FSIN 265 to about 220, FETOX 244 to about 200 (17 %) | Microcode words (127 of 1,024 are free) and a few macro words; the accuracy runs of 10.5 again |
| 7 | **The packed store's loops taken apart** (10.5: 18 % for 64 of the 76 free macro words), or a routine of its own in the data path (three to four times, 100 to 150 cells) | the FPU | 2,559 to about 2,100 clocks: 24.7 us at 12x against the chip's 27.4, so ahead by 1.1. With the routine about 650 to 850 clocks, ahead by 3 to 4 | As 10.5 says; the owner left it ("unless the probe's times show that software waits for it"). The probe shows only that the chip is 9 % faster here |

**Outside the FPU and its border, but the largest single item in every one of these loops: the DBRA that branches, 17 clocks.** Its flow was written for size (`docs/ARCH.md` section 11). If it came to about 9 (a taken FBcc.W, which
also adds a displacement and fills the queue again, takes 11), every turn above would lose 8 clocks: the loop alone 200 ns to about 106 (the 68030: 158), FMOVE's turn 27 to 19, FADD's 33 to 25. It is the core's microcode, so it would
need the core's whole regression and the WinUAE sets again.

**Recommendation:** 2 first (small, every FP instruction), then 1 (the largest for mixed code, and the 68882's own way), then 4 if software that divides matters; the DBRA with the next change to the core's microcode. 7 only if the
owner wants the packed store ahead of the chip at 12x.

### 10.7 The chip's results built in; speed that changes nothing (19 December 2026)

**The 11 changes** that the probe's results called for (the log of 18 December lists them) are in the model, the microcode and the RTL.
`tb/fpu/chip.sh`: 0 of 1,233 unit vectors and 0 of 73 values on the core differ from the chip, with wait states 0 and 3 (158 and 21 before).
The five deliberate differences (`spec/fpu-chip.md` section 8) stay. Where the chip was not asked and a choice had to be made, it is in
`spec/fpu-chip.md` section 6. A twelfth change came from the long core bench: a function of an infinity that carries the integer bit keeps
that bit in the RTL, and the model cleared it; the model follows the RTL now, and `tb/fpu/tb_fpu.cpp`, which had taken the difference for
"one unit off", is exact for infinities and NaNs.

The changes cost no cells: 16,154 with the FPU at 12x after them (16,202 before). The macro programs have 955 of 1,024 words in use
(948 before) and the microcode 894 of 1,024.

**Two faults that were there before, found by the long core bench and put right (change 13).** Both are about the exceptional operand of
the idle frame when it is a wrapped number whose exponent field happens to be `$7FFF` with the mantissa of 1, which looks like an infinity:
(1) FSAVE behind a store command wrote it without its integer bit (the store's rule for an infinity was applied to the frame);
(2) FRESTORE cleared the mantissa of such an operand, so FSAVE and FRESTORE of the same frame did not give the frame back. FRESTORE now
puts the operand back bit for bit, and the core bench restores made-up frames with every pattern (it left infinities and zeros out before).

**(a) The core's last word starts a clock before the FPU is free: built.** The FPU says one clock ahead that its instruction ends
(`end_nx`), from a table of the micro-code addresses that end an instruction (`uend()` in `rtl/gen/fpu_fields.vh`, written by
`tools/ucode/fpucode.py`), not from the ROM's output, which arrives too late in the clock. It says so only where the end is certain: not in
a macro program, not with an exception enabled, not where the result may be below the range. The core takes it only for the word that does
nothing but wait for the FPU (`fp_ne`), and folds it into the one register that says "the unit is busy" (`un_bsy`), so nothing new is on
the stall path. The next instruction then begins a clock sooner. That may not be a conditional unless FPSR is ready for it: so the early
end is taken when the ending word is the last one that writes FPSR (`end_c_nx`), or when the next operation word is in the queue and is not
an FPU conditional.

It is one clock, not the two of 10.6's estimate. The unit's ending word already comes three words before its register is written, and the
next instruction's first read of the register file falls on the clock after that write. A second clock needs the register file's write
passed around to its read, and the end known two clocks ahead: later, with the other experiments.

| Clocks of the instruction alone | Before | With (a) | With (a) and the divider of (b) |
|---|---|---|---|
| FMOVE.X FP1,FP0 | 10 | 9 | 9 |
| FADD.X, FSUB.X | 16 | 15 | 15 |
| FMUL.X | 19 | 18 | 18 |
| FDIV.X | 81 | 80 | 47 |
| FSQRT.X | 80 | 79 | 46 |
| FCMP.X | 11 | 10 | 10 |
| FTST.X | 9 | 9 | 9 |
| FSIN.X, FETOX.X | 265, 244 | 265, 244 | 265, 244 |
| FMOVE.P FP1,12(A2){#17} | 2,579 (2,559 before the 11 changes: F-21's test of the k-factor) | 2,579 | 2,579 |
| FMOVE.D (A2),FP0; FADD.D (A2),FP0 | 23, 29 | 22, 28 | 22, 28 |
| FDIV.D (A2),FP0 | 94 | 93 | 60 |
| FMOVE.L D0,FP0 | 16 | 15 | 15 |
| stores, FBcc, FMOVE of a control register | | unchanged | unchanged |

A turn of the probe's loops against the chip, with (a) (`tb/fpu/chiptime.sh`; the chip in clocks of 50 MHz, ours at 12x):

| A turn of the loop | The chip | Ours, clocks | The chip's time over ours |
|---|---|---|---|
| FMOVE.X FP1,FP0 | 26.9 | 14.02 | 3.27 |
| FADD.X FP1,FP0 | 42.8 | 20.02 | 3.64 |
| FMUL.X FP1,FP0 | 61.6 | 23.02 | 4.56 |
| FDIV.X FP1,FP0 | 93.9 | 85.02 (52.02 with (b)) | 1.88 (3.07) |
| FSQRT.X FP1,FP0 | 94.7 | 84.02 (51.02 with (b)) | 1.92 (3.16) |
| FSIN.X FP1,FP0 | 376.1 | 270.02 | 2.37 |
| FETOX.X FP1,FP0 | 374.2 | 249.02 | 2.56 |
| FMOVE.P FP1,12(A2){#17} | 1,376.8 | 2,588.02 | 0.91 |
| FMOVE.D (A2),FP0 | 46.0 | 27.02 | 2.90 |

With (a): 16,233 cells (79 more), 7,065 flip-flops, 47 block RAMs, 8 multipliers; eight seeds at 12x: 9.96, 10.56, 10.69, 10.43, 10.00,
10.29, 10.26 and 10.25 ns of 11.75. (A first version, with two new terms in the stall equations, had one seed at 11.80 ns and was not
kept.) **As merged, with change 13: 16,309 cells, 1,191 left of the 17,500 that was then the stop-and-ask point (O-31; dropped by the owner on 20 December 2026: 7,979 are left of the chip's 24,288); eight seeds 10.27, 11.15, 10.10, 10.31, 10.12, 10.63,
10.19 and 10.49 ns, all inside 11.75.** The timing loops are the same with change 13.

**(b) The divider at two bits a clock: built and checked, not merged (branch `a10-div2`).** `cr_fdiv` makes two bits of the quotient or
of the root a clock: three subtractions side by side (the first bit; the second after a 0; the second after a 1, through one row of
carry-save adders), and the bits choose what is left. A model of it gives the old recurrence's quotient and remainder in 300,000 cases;
the unit bench (200,000 cases), the transcendental, packed and chip benches and the short core bench pass. FDIV, FSGLDIV, FSQRT, and the
divisions inside FATAN, FASIN, FACOS and FTAN gain 33 clocks each.

It is not merged, for three reasons:

- **It is not yet shown to be equal in every case.** The long core bench (40 programs of 400 instructions) has one value that the old
  divider gets right and this one does not: an FATANH whose last bit differs (program 19, plain). The transcendental unit bench allows one
  unit and so does not see it. Some division inside a macro program uses the divider in a way the model of it did not cover. This has to
  be found first.

- **1,031 cells** and 143 flip-flops (section 4 had guessed 350): 17,264 cells on top of (a), which left **236 of 17,500** (about 160 with change 13). Since 20 December 2026 that count is not a limit (the owner: timing decides; 7,024 would be left of the chip's 24,288), so the size no longer keeps the divider out; the other two reasons do.
- **One seed of eight does not close: 11.79 ns** (the others 10.67 to 11.12). Its worst path is inside the divider: the subtraction, the
  bit, and from there the choice of the root's next half (`yr`). Timing has to close by structure, so this needs another round first:
  the divide alone at two bits with 3 x divisor kept in a register and the root left at one bit a clock, or a remainder kept in
  carry-save form.

**(c) The packed store: not built.** Taking the digit loop apart needs about 66 macro words and 15 constants of the 69 that are free, and
would leave 3 or 4 (the 11 changes themselves took 7). It helps only a store of all 17 digits (about 18 %, 2,579 to about 2,130 clocks):
with fewer digits the loop must still be left early, and the test for that would cost the other stores about 14 clocks. The faster way is
a routine in the data path (100 to 150 cells), which is outside "the free micro-code words". **Free now: 69 macro words, 130 micro-code
words.**

**Later, as experiments (they change behaviour or need more than was asked):** the core going on while the FPU works; the second clock of
(a), with a bypass of the register file; the packed store's own routine.
