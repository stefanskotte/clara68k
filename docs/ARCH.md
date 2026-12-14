# cr68020 architecture

Session S3. This document describes the organisation of the core as it is
built in `rtl/cr68020.v`, why it has that shape, and what was measured.
It is the working reference for S4 (implementation of the instruction
set), which fills in microcode and the units that are still missing.

The memory interface is in `docs/INTERFACE.md`. The micro-word layout has
a single definition, `tools/ucode/ucode.py`, which generates everything
under `rtl/gen/`.

## 1. Result in short

**After S4a** (the 68000 user-mode instruction set built and passing its
reference records; details in section 11): 4,387 LUT4, 1,494 flip-flops,
8 block RAMs, 4 DSPs; worst path 11.17 ns on the worst of 4 seeds (the
others 10.76, 10.79, 10.42 ns); bench c estimate 4.06 clocks per
instruction. The table below is the S3 skeleton, kept for the record.

Measured on the skeleton (LFE5U-25F-6BG256C, yowasp-yosys `synth_ecp5
-abc9`, yowasp-nextpnr-ecp5 at 85.13 MHz, seeds 1 to 4; `syn/run.sh`):

| | measured | limit |
|---|---|---|
| LUT4 (TRELLIS_COMB, whole wrapper) | 3,859 | 5,700 |
| flip-flops | 1,459 | |
| block RAM (DP16KD) | 8 | about 10 |
| DSP (MULT18X18D) | 4 | 10 |
| worst path, worst of 4 seeds | 10.76 ns (92.9 MHz) | 11.75 ns (85.13 MHz) |
| worst path, the other seeds | 10.62, 10.22, 9.47 ns | |
| bench c estimate | 4.02 clocks per instruction | below 7.0 |

The LUT4 figure includes about 35 LUT4 of the measurement wrapper. It
does **not** include logic that S4 and S5 still have to add; section 9
gives an allowance for that (about 1,100 LUT4, so about 5,000 in the
end). The skeleton runs a starter instruction set only; section 10 lists
what is missing.

156 MHz is not reachable with this organisation: see section 8.

## 2. The measurements that shaped the design

Primitive delays on this device and speed grade, from small experiments
placed and routed before any design decision (`build/exp/`, not kept):

| experiment | result |
|---|---|
| block RAM read, no output register: clock to data out | 5.6 to 5.8 ns |
| block RAM read with the output register | 0.96 ns |
| block RAM out, 2 LUT levels, back into a block RAM address | 10.69 ns in total |
| 32 x 32 LUT-RAM register file, adder, back into the file | faster than the line above |
| block RAM as the register file, then an adder and flags | 16.2 ns (61.6 MHz): too slow |

The rule that follows: **a block RAM output without its output register
may be followed by one mux level before a register, and nothing more.**
The first organisation broke this rule in several places and missed the
clock; the revisions below all come from applying it.

History of the skeleton on the same flow (seed 1 unless noted):

| step | LUT4 | Fmax | worst path was |
|---|---|---|---|
| first organisation: one execute clock; register addresses, immediates and checks decoded in it | 3,505 | 51.7 MHz (19.33 ns, 7.58 ns too slow) | opcode register, register-number select, file read, B mux, adder, zero flag |
| register-file addresses registered with the micro-word; N and Z worked out a clock later | 3,745 | 62.6 MHz | file read, bit-number decoder, adder, merge, file write |
| byte-wise write enables instead of a merge mux; bit mask registered; early decode forced into LUTs | 3,916 | 57.5 MHz | lazy Z, flow condition, pair select, address select |
| flow ROM read registered, plus a decode clock for flow words | 3,681 | 64.6 MHz | immediate muxes in front of the adder |
| B operand prepared at load time | 3,931 | 66.3 MHz | first-word validity checks, stream pointer |
| checks moved to dispatch | 3,970 | 66.0 MHz | file read, B mux, adder, write: the datapath itself |
| **execute split into an operand clock and an ALU clock** | 3,353 | 86.4 MHz | stall logic, stream advance, entry ROM address |
| early decode registered next to the opcode (two copies, on the queue outputs) | 3,877 | 86.7 to 90.0 MHz (4 seeds) | the same control hub |
| wait conditions worked out at load time; stream pointer pre-added | 3,955 | 81.5 to 86.3 MHz (4 seeds, one seed fails) | early decode behind the queue mux |
| **final: one early decode, registered one clock after the opcode** | 3,859 | 92.9 to 105.6 MHz (4 seeds) | entry ROM output to the micro-word register |

In the final version the limiting paths start at a block RAM output and
end in a register after one or two LUT levels, which is the floor this
device sets for a ROM-driven design. That is what "closed by structure"
means here: no long LUT path is left that a different placement could
make critical.

## 3. Organisation

```
 i-port --> prefetch queue (4 words) --> IRD (head word) --> early decode pd (registered)
                                            |
                                  entry ROM (1024 x 72, opcode bits 15-6)
                                            |  first micro-word          flow ROM (1024 x 72, read as pairs)
                                            v                                   |  registered, then a decode clock
                                   +------------------- micro-word register uw ------------------+
                                   |   with it: register-file addresses, B-mux select, waits     |
                                   +--------------------------------------------------------------+
   operand clock:  register file (LUT RAM, 32 x 32, two read ports) / SPC / MAR / DIN / immediate --> A, B registers
   ALU clock:      A, B --> adder or logic --> register file, MAR, DOUT, flags, redirect, bus start
   units:          data port, multiplier-shifter (4 DSP), divider (1 bit per clock), MOVEM mask, BCD adjust
```

### 3.1 Instruction stream

- The instruction port fetches whole long words into a queue of four
  16-bit words, indexed by address bits 2-1. A fetch is requested when
  the pair of slots it would fill is empty.
- `IRD` holds the head word of the stream, `SPC` its address. `IPC` is the
  address of the opcode in execute (for exception frames), `RPC` the
  return address latched by a redirect.
- A micro-word takes 0, 1 or 2 words from the stream (or as many as the
  branch displacement needs) in its operand clock.
- A redirect (branch taken, JMP, JSR, RTS, exception) loads `SPC` and the
  fetch address from the adder and empties the queue. The first opcode
  executes 7 clocks after the branch started.

### 3.2 Decode: three sources for the first micro-word

The first micro-word (W1) of an instruction is built from three things,
because no single one is both fast enough and small enough:

1. **Entry ROM**, addressed by opcode bits 15-6 of the word that is about
   to enter `IRD`, so that its output is there when the opcode is. It
   supplies the action fields of W1 and the address of the continuation.
   Rows that are shared by several instructions (for example $4E40-$4E7F)
   mark W1 as "applies only if" and continue in the flow ROM through a
   dispatch on low opcode bits.
2. **Early decode** (`pd`), LUT logic generated from the same table as
   the ROM (`rtl/gen/predecode.vh`), registered one clock after the
   opcode enters `IRD`. It supplies everything the dispatch must not wait
   for: the EA mode class and kind, the operand size, the register-file
   address codes of W1, what W1 waits for, the validity class, the
   privilege bit and the "W1 does not apply" bit.
3. **Built-in EA steps.** For the simple memory modes ((An), (An)+,
   -(An), d16(An), absolute, d16(PC)) the first step of the effective
   address is always the same, so it is hardwired: W1 is replaced by
   "MAR := address, start the read, update An" and the instruction's own
   word runs as the continuation, with the operand in `DIN`. For
   address-only instructions (LEA, JMP, JSR, PEA) only the operands of W1
   are substituted, so W1 itself produces the address. An immediate
   source is substituted the same way. The brief indexed modes take a
   second built-in step. Full-format extension words go to a microcoded
   routine (S4) and return through a saved flow address.

Checks (mode not allowed for this instruction, privilege violation) are
registered at dispatch. A failing W1 is dropped and the flow continues at
the exception entry.

### 3.3 Flow ROM

Each flow word names its successor. The ROM returns a pair of words
(addresses a and a+1 through the two ports) and a condition picks one,
so a two-way branch costs nothing. Multiway dispatch ORs a field (EA
mode class, opcode bits, extension-word bits) into the address.

A flow word costs 3 clocks: decode, operand, ALU. Its successor is read
while it runs: the address goes to the ROM in the operand clock, the
pair is chosen and registered in the ALU clock, and the decode clock
prepares the register-file addresses and the B-mux select.

### 3.4 Execute: two clocks per micro-word

- **Operand clock.** Register file read (addresses already registered),
  A mux (register, `SPC`, `MAR`, `DIN`), B mux (register, register
  sign-extended from 16 or 8 bits, `DIN`, the immediate or special
  source, a multiplier or divider result). The word waits here for
  whatever it needs: stream words, read data, a free data port, the
  multiplier, the divider. Stream words are consumed here, and the
  condition for Bcc is tested here.
- **ALU clock.** A 32-bit adder (with B inversion and carry-in choice)
  and a logic unit (AND, OR, XOR, pass B); the result goes to the
  register file, `MAR`, `DOUT`; C and V are set; a data-port access or a
  redirect starts; the multiplier or divider starts. This clock never
  waits.
- N and Z are worked out in the clock after, from the result register,
  at the operation size. A first word that tests them (Bcc) sees the
  finished value.

The first organisation did all of this in one clock. It was 3.3 ns too
slow even after every other path had been shortened, because a LUT-RAM
read, a 6-way mux, a 32-bit carry chain and the write-back do not fit in
11.75 ns on this device with the routing a 32-bit datapath needs. The
split costs one clock on every micro-word; the bench estimate went from
2.60 to 4.02 clocks per instruction, against a target of 7.0.

### 3.5 Register file

32 entries of 32 bits in LUT RAM, two read ports, one write port, built
as three RAMs per port (bits 31-16, 15-8, 7-0) with separate write
enables, so that byte and word results need no merge mux.

| index | contents |
|---|---|
| 0-7 | D0-D7 |
| 8-14 | A0-A6 |
| 15 | never stored: an A7 reference is turned into 16, 17 or 28 by S and M |
| 16, 17, 28 | ISP, MSP, USP |
| 18, 19 | VBR, CAAR |
| 20-23 | T0-T3, microcode temporaries |
| 31 | reads as zero (never written) |

SFC, DFC and CACR are flip-flops. The status register is flip-flops.

### 3.6 Units

- **Data port unit:** `MAR`, `DOUT`, `DIN` (sign-extended at capture),
  one access at a time. Alignment is the adapter's job (INTERFACE.md).
- **Multiplier-shifter:** four MULT18X18D blocks form a 33 x 33 signed
  multiplier with registered inputs and outputs (3 clocks). Shifts and
  rotates are multiplications by a power of two: the low half of the
  product is the left shift, the high half the right shift, the OR of
  both a rotate. ROXL and ROXR will be microcode loops.
- **Divider:** 64 / 32 unsigned, one bit per clock; signs in microcode.
- **MOVEM:** mask register and priority encoder that names the next
  register.
- **BCD adjust**, **bit mask** (1 << n, registered).

## 4. Micro-word

72 bits. Fields (see `ucode.py` for codes): `ra`, `rb`, `wa` (register
codes, relative to the opcode or absolute), `we`, `asel`, `bsel`, `src`
(immediate or special source), `k` (constant), `binv`, `cin`, `fn`, `sz`,
`fl` (flag rule), `bus`, `mar`, `dsel`, `cons` (stream words consumed),
`sp` (special action), `last`, `next`, `disp`, `cond`. Entry rows have in
addition `vclass`, `aan`, `adn`, `amem`, `aimm`, `priv`, `am`, `m6`; these
are not stored in the ROM, they go into the early decode.

### Rules for microcode (S4 must keep these)

1. A condition is evaluated in the ALU clock of the word that carries
   it: it sees the state **before** that word's own ALU results. N and Z
   lag one more word.
2. A word that changes S or M must not be the last word of an
   instruction and must not be followed directly by a word that uses A7:
   the register addresses of the next word are prepared with the old
   mode.
3. W1 may use only immediate sources that the early decode knows
   (stream words, the opcode's 8-bit and quick fields, the size, the
   branch displacement, zero), not `k` and not the special sources. A
   size-dependent constant in W1 needs the row's size in the predecode
   table.
4. The index-register code "register named by the stream head" is for
   the built-in step only. Microcode loads the extension word first and
   uses the "extension word register" codes.
5. Actions that read the stream head (load extension word, load MOVEM
   mask, scale index) happen in the operand clock, all others in the ALU
   clock.

## 5. Clock costs

Counted in the Verilator test bench (`tb/`, memory with 2-clock hits on
both ports) for the classes the skeleton implements:

| class | clocks |
|---|---|
| register or immediate operand, result to a register (MOVE, MOVEQ, ADD, CMP, ADDQ, EXT, TST, CLR, LEA with a simple mode, Bcc not taken) | 2 |
| the same with extension words | 3 |
| store of a register to memory (simple destination mode) | 2 (3 with extension words) |
| operand read from memory, simple mode | 6 |
| operand read, brief indexed mode | 8 |
| read-modify-write of memory (ADDQ #,(An); ADD Dn,d16(An)) | 6 to 7, plus the write |
| Bcc taken, BRA, BSR, JMP, JSR | 7 |
| RTS | 11 |
| shift or rotate of a register (not ROXx) | 7 |
| two-word register flows (EXTB.L, PEA, NOP in a shared row) | 5 |
| a write holds the data port for 2 more clocks | +2 for an access that follows directly |

Known slack in these numbers, for S6 if speed is wanted: read data could
go straight into the operand registers (reads 6 to 5); the early decode
could be ready with the opcode (taken branches 7 to 6, extension words
free); the operand clock of a word could overlap the ALU clock of the
word before when there is no dependency; a LUT barrel shifter would do
shifts in 2 clocks.

## 6. Bench c estimate

`make -C tools/bench estimate`. bench c is compiled with the flags in
CLAUDE.md and run on Musashi (black box) with a per-instruction trace of
the timed second pass: 7,381 instructions, result D0 = $61FEF797.
`tools/bench/estimate.py` applies the clock costs above to the trace and
models the data-port hold after writes.

| class | share of instructions | average clocks |
|---|---|---|
| ALU, register or immediate to register | 21.6% | 2.02 |
| MOVE memory to register | 17.3% | 6.21 |
| ADDQ/SUBQ register | 11.4% | 2.00 |
| Bcc taken | 10.4% | 7.00 |
| MOVE register or immediate to memory | 10.2% | 2.44 |
| MOVE register to register, MOVEQ | 11.1% | 2.00 |
| Bcc not taken | 5.1% | 2.03 |
| LEA | 2.3% | 5.22 |
| shifts | 2.2% | 7.00 |
| MOVE memory to memory | 1.8% | 8.00 |
| RTS, JSR | 3.0% | 11, 7 |
| MOVEM, MULx.L (64-bit), ADDQ to memory, EXTB, PEA, Scc | 3.7% | 5 to 17 |

**Estimate: 29,639 clocks for 7,381 instructions, 4.02 clocks per
instruction** (target below 7.0).

How far to trust it:

- The model was checked against the RTL on `tests/smoke/smoke.s`: model
  461 clocks for 108 instructions (4.27), RTL 469 clocks for 110
  instructions (4.26; the two extra are the start-up stub).
- Classes the skeleton does not implement are counted from the planned
  flows, not measured: MOVEM (6 + 3 per register), 64-bit multiply (17),
  full-format indexed modes (+6), Scc. They are 2% of the instructions
  and 4% of the clocks.
- Every access is a 2-clock hit. 675 long-word data accesses of the
  timed pass are at addresses that are not a multiple of 4; if the
  adapter needed 2 extra clocks for each, the result would be 4.20.
- If one more clock had to be spent on every instruction, the result
  would be 5.02.

## 7. Resources

- **Block RAM: 8.** Entry ROM 1024 x 72 (4), flow ROM 1024 x 72 read
  through both ports (4). 188 of 1024 flow words are used so far.
- **DSP: 4**, all in the multiplier-shifter.
- **LUT RAM:** the register file, 32 slices.

## 8. Clock

85.13 MHz closes on all four seeds with 0.99 ns or more to spare. The
paths that limit the clock are the entry ROM output to the micro-word
register (5.6 ns clock-to-out, routing, one mux) and control paths of
8 levels around dispatch.

156 MHz (6.41 ns) is out of reach for this organisation and, on this
device, for any design that reads a microcode ROM from block RAM without
the output register: the read alone takes 5.6 ns. Reaching it would need
the output registers on both ROMs (one more clock per micro-word or a
second level of look-ahead) and a pipelined 32-bit adder. About 100 MHz
is what this structure gives.

## 9. Allowance for what is not built yet

Estimates, not measurements; S4 re-measures after each step.

| to come | LUT4 |
|---|---|
| bit-field unit (mask from offset and width, insert, BFFFO helper) | 250 |
| interrupts, exception entry control, STOP, trace | 200 |
| bus error capture and the long stack frames (S5) | 200 |
| CAS/CAS2, CHK/CHK2/CMP2 support, TAS | 100 |
| ROXx, signed divide and multiply fix-ups, BCD, PACK/UNPK | 100 |
| early decode growing as the table fills | 150 |
| MOVEC, remaining control paths | 100 |
| **sum** | **1,100** |

3,859 + 1,100 is about 5,000 LUT4, about 700 under the budget.

## 10. State of the skeleton, and risks

Implemented and running in simulation (same D0 as Musashi on the smoke
test): reset, the format $0 exception entry, MOVE/MOVEA with the simple
and brief indexed source modes and the simple destination modes, MOVEQ,
ADD/SUB/AND/OR/CMP to a data register, ADDA/SUBA/CMPA, ADD/SUB/AND/OR to
memory, ADDQ/SUBQ, Bcc/BRA/BSR, LEA, PEA, JMP, JSR, RTS, NOP, TST, CLR,
EXT/EXTB, register shifts and rotates. Everything else takes the illegal,
line-A or line-F trap.

Present in the datapath but never exercised: multiply, divide, MOVEM
mask, BCD adjust, the bit mask, function-code selection, CPU-space
access. Not present: interrupts (the request is wired off), bus errors,
trace, STOP, full-format addressing, bit fields.

Risks:

1. **LUT4 budget.** 3,859 today for a starter set; the allowance in
   section 9 is an estimate. The early decode is the part most likely to
   grow.
2. **Clock margin.** 0.99 ns on the worst seed. Adding instructions adds
   early-decode logic and muxes; S4 must run the four seeds after every
   step and keep the rule of section 2.
3. **Correctness of untested units.** The multiplier-shifter's flag
   rules (V on ASL, counts of 32 and more) and the divider have had no
   test.
4. **Microcode rules** (section 4) are easy to break and nothing checks
   them yet; `ucode.py` should assert them.
5. **Adapter cost.** Alignment and lane steering were moved to the
   adapter (130 to 200 LUT4 there), and the 2-clock data hit must hold
   for the estimate.
6. **156 MHz** is not met and will not be by this structure.

## 11. State after S4a

### What was added to the skeleton

- **A microcoded effective-address routine** (flow ROM table at address
  16: 16 entries that only form the address, 16 that also start the
  read, indexed by the mode class). Rows whose effective address comes
  after other extension words (immediate operations, MOVEM, static bit
  numbers) set the entry flag `ear`; the built-in first word then only
  takes the leading extension word (`pfx`: "T0 := immediate" or "load
  the MOVEM mask") and the routine returns to the row's `next` through
  the `XB` dispatch.
- **A four-way dispatch on the operand kind** (`EA4`: data register,
  address register, memory, indexed memory), which replaced the two-way
  one.
- **Rotate through X** on the divider's quotient register: one place per
  clock in either direction, result on the X bus.
- A hidden carry for multi-word microcode (the divide fix-ups, BCD),
  direct Z for the bit operations, BCD and divide-overflow flag rules,
  memory shifts (count 1 through the multiplier-shifter), microcode
  shifts by a constant, the MOVEM mask walked in either direction, the
  read-modify-write output for TAS, program space for PC-relative reads.
- **ADDQ/SUBQ to an address register** is the row's ordinary first word
  with the size forced to long and the flags off (one early-decode bit),
  so it takes 2 clocks instead of 5.
- A first word that changes MAR now also waits for a free data port. (A
  write still in progress could otherwise have had its address changed
  under it.)

The flow ROM holds 511 of 1,024 words; 896 of the 1,024 entry rows have
microcode.

### Measured clock costs of the new classes

Test bench, 2-clock memory, each instruction between two MOVEQs.

| class | clocks |
|---|---|
| Scc to a register; NEGX, ADDX, SUBX registers; MOVE to CCR; ADDQ/SUBQ to An | 2 |
| MOVE #imm,(An); ADDI/ANDI... to a register | 3 to 4 |
| BTST/BSET/... on a register; ABCD/SBCD registers | 5 |
| MULU.W, MULS.W (register source) | 7 |
| EXG | 8 |
| ADDI/CMPI to memory; TAS memory | 9 |
| SWAP | 10 |
| bit operation on memory; memory shift | 11 |
| ROXL/ROXR register | 7 + count |
| LINK 12, UNLK 9 | |
| DBcc: 16 when it branches, 12 when the count runs out | |
| CMPM | 16 |
| DIVU.W | about 19 |
| DIVS.W | about 80 |
| MOVEM to -(An) | about 10 + 4 per register |
| MOVEM from (An)+ | about 14 + 7 per register |
| MOVEP.L | 49 |

The slow ones are slow because every flow word costs 3 clocks and their
flows were written for size, not speed. Worth shortening later, in this
order: DBcc (common in hand-written 68000 code), MOVEM from memory (a MAR
incrementer would let one word write a register and start the next
read), SWAP, DIVS.W, MOVEP.

### Size and clock

| | S3 skeleton | after S4a | limit |
|---|---|---|---|
| LUT4 (TRELLIS_COMB) | 3,859 | 4,387 | 5,700 |
| worst path, worst of 4 seeds | 10.76 ns | 11.17 ns | 11.75 ns |
| the other seeds | 10.62, 10.22, 9.47 | 10.79, 10.76, 10.42 | |

Two things to know about these numbers:

1. **The LUT4 count is noisy.** `synth_ecp5 -abc9` maps part of the
   logic to 5- to 7-input functions built from several LUT4s, and how
   much it does so changes with tiny changes of the source. The same
   core, with only the order of the patterns in `rtl/gen/predecode.vh`
   changed (same function), synthesized to anything from 3,600 to 4,206
   LUT4 cells (the nextpnr figure is about 580 higher). The generator
   used to produce those patterns in Python's set order, so the file
   changed from run to run; it is deterministic now. One run with
   `-nowidelut` gave 3,262 LUT4 cells for the same core; that is not the
   flow the requirements name and its timing was not measured, but it
   shows where the floor is. Treat differences below about 300 LUT4
   between two steps as noise.
2. **The clock margin went from 0.99 to 0.58 ns.** The limiting path is
   the same family as in S3: from the execute state through "this word
   is dropped", "the instruction ends here", "dispatch is possible" and
   the queue's take logic to the clock enables of the PC registers: 7
   LUT levels, three quarters of it routing. It was not restructured in
   S4a. S4b adds exception and interrupt conditions to exactly this
   logic, so it should first shorten it: work out "the next opcode can be
   dispatched" (opcode and early decode valid, nothing to redirect) a
   clock ahead into one flip-flop, so that the end-of-instruction
   decision is two levels.

### Bench c estimate

4.06 clocks per instruction (29,994 clocks for 7,381 instructions), with
`tools/bench/estimate.py` updated to the measured costs: MOVEM as above
(26 MOVEMs, 829 clocks instead of the 438 planned), SWAP 10, Scc 2. The
core cannot run bench c itself yet: the program uses scaled indexing
(S4c) and MULU.L/MULS.L (S4d); it stops at the first scaled-index
instruction.

### Left for the later steps

- The validity classes are not exact yet: some words that are illegal on
  a 68020 execute something (for example byte-size ADDQ to an address
  register). The reference records of S4a never contain them; S4b makes
  the decode exact against `tests/ref/opmap.txt`.
- Divide by zero, CHK, TRAPV and the other trapping cases of S4a
  instructions go to S4b with the exception frames.
- The rules for microcode of section 4 are still only partly asserted by
  `ucode.py`.

