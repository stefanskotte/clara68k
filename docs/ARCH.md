# Clara68k: the core's architecture (module `cr68020`)

Session S3. This document describes the organisation of the core as it is
built in `rtl/cr68020.v`, why it has that shape, and what was measured.
It is the working reference for S4 (implementation of the instruction
set), which fills in microcode and the units that are still missing.

The memory interface is in `docs/INTERFACE.md`. The micro-word layout has
a single definition, `tools/ucode/ucode.py`, which generates everything
under `rtl/gen/`.

## 1. Result in short

**After A5b** (timing inside the complete adapter; details in section
19): 4,896 LUT4 (4,077 LUT4 cells when synthesized without wide LUTs),
2,168 flip-flops, 9 block RAMs, 4 DSPs; worst path of the core alone
10.27 ns on the worst of 4 seeds (the others 9.81, 9.98, 9.60 ns), a
margin of 1.48 ns. In the complete design: 10.01 to 10.74 ns over seeds
1 to 16. Bench c: **4.202** clocks per instruction, unchanged: no clock
was spent. The reference passes (33,936 records).

**After A2b** (timing for the full top level of phase 2; details in
section 18): 4,992 LUT4 (4,082 LUT4 cells when synthesized without wide
LUTs), 1,920 flip-flops, 9 block RAMs, 4 DSPs; worst path of the core
alone 10.74 ns on the worst of 4 seeds (the others 10.69, 10.19,
10.66 ns), a margin of 1.01 ns. In the full top level of the adapter:
10.15 to 10.89 ns over 16 seeds. Bench c: **4.202** clocks per
instruction (4.058 before): the early decode now waits one clock for a
word that went through an empty prefetch queue. The reference passes
(33,936 records).

**After S-polish** (timing by structure, the 68020's address error, the
cache control port; details in section 17): 5,185 LUT4 (4,111 LUT4 cells
when synthesized without wide LUTs), 1,826 flip-flops, 8 block RAMs, 4
DSPs; worst path 10.93 ns on the worst of 4 seeds (the others
10.65, 10.69, 10.87 ns), a margin of 0.82 ns. Bench c: 4.058 clocks per
instruction, unchanged. The reference passes (33,936 records; the 63
traced jumps to odd targets are left out, see section 17). The flow ROM
holds 967 of its 1,024 words.

**After S-final** (WinUAE's cputest as the independent check; details in
section 16): 4,943 LUT4 (3,861 LUT4 cells when synthesized without wide
LUTs), 1,716 flip-flops, 8 block RAMs, 4 DSPs; worst path 11.47 ns on
the worst of 4 seeds (the others 10.98, 10.79, 11.21 ns). Bench c: 4.058
clocks per instruction, unchanged. The reference passes (33,999
records). The flow ROM holds 967 of its 1,024 words.

**After S4e** (bus error, address error, frames `$A` and `$B`, RTE of
them, the halted state; details in section 15): 4,874 LUT4 (3,819 LUT4
cells when synthesized without wide LUTs), 1,717 flip-flops, 8 block
RAMs, 4 DSPs; worst path 10.84 ns on the worst of 4 seeds (the others
10.69, 10.78, 10.73 ns). Bench c: 4.058 clocks per instruction,
unchanged. The whole reference passes (33,800 records). The flow ROM
holds 968 of its 1,024 words. Fault recovery restarts the instruction;
it does not continue it in mid-flight, and a write fault is reported
late (section 15 lists what follows from that).

**After S4d** (the rest of the instruction set: long multiply and divide,
PACK/UNPK, CHK2/CMP2, CAS/CAS2 and the bit fields; three registering
changes first; details in section 14): 4,680 LUT4 (3,686 LUT4 cells when
synthesized without wide LUTs), 1,601 flip-flops, 8 block RAMs, 4 DSPs;
worst path 10.64 ns on the worst of 4 seeds (the others 10.42, 10.36,
10.35 ns). **Bench c runs on the core: 4.058 clocks per instruction,
measured** (the estimate was 4.06). The flow ROM holds 933 of its 1,024
words.

**After S4c** (the full-format addressing modes added, the dispatch
address path restructured first; details in section 13): 4,809 LUT4,
1,564 flip-flops, 8 block RAMs, 4 DSPs; worst path 10.87 ns on the worst
of 4 seeds (the others 10.76, 10.29, 10.07 ns); bench c estimate 4.06
clocks per instruction. The LUT4 figure is the noisy one: the same logic
content measured 4,282 one step earlier (section 13).

**After S4b** (exceptions, privileged instructions, trace and interrupts
added; details in section 12): 4,450 LUT4, 1,545 flip-flops, 8 block
RAMs, 4 DSPs; worst path 11.12 ns on the worst of 4 seeds (the others
10.83, 10.61, 10.21 ns); bench c estimate 4.06 clocks per instruction.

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
| block RAM (DP16KD) | 8 (9 since A2b, section 18) | about 10 |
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
   (Since A2b the bits that steer it come from a class ROM in block RAM,
   read when the word enters the prefetch queue, and the first word's
   fields from a small table: section 18.)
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
   mask, scale index, step the MOVEM mask) happen in the operand clock,
   all others in the ALU clock.
6. (S4b, changed in S4c) The dispatch term of a word (`disp`) is formed
   when the word is loaded, a clock before its operand clock. It sees
   the state the words before it left (their extension word loads
   included), never the word's own actions. A first word may only use
   the dispatches that need no extension word and no return address
   (`ucode.py` asserts it); its dispatch code comes from the early
   decode.
7. (S4b) An instruction with its own extension word and an effective
   address loads the word in its first micro-word (EWLD). An indexed
   address then overwrites the extension word register; the first flow
   word after the address routine brings the instruction's word back
   with EWRST before using it.
8. (S4b) A word that stops the processor (STOP) or writes SR is never
   the last word of its instruction: the next dispatch is decided a
   clock ahead, with the old state.
9. (S4b) VECK sets the vector and marks "exception processing": reads
   after it are data-space reads whatever the opcode's addressing mode.
   With 32 added to its number it also cancels the trace of the
   instruction (it did not execute).
10. (S4c) A first word that is followed by the EA routine or the
   full-format tree does not choose its successor itself: the entry is
   forced, and the continuation the row would have chosen (`next`, its
   dispatch term and its condition) is saved as the return address. So
   a row's continuation for an indexed mode must be right for both
   formats; the condition of such a first word must depend on the mode
   only.
11. (S4c) The immediate source "8-bit displacement of the stream head"
   reads as zero when the head is a full-format extension word. It is
   for index extension words only.
12. (S4d) A flow word is loaded in the clock after the ALU clock of the
   word before it. Everything that is prepared at load (register
   addresses, the dispatch term, the shift controls) therefore sees what
   the word before wrote: the extension word, the bit-field latches,
   the flags. (A5b: the field mask and the "fifth byte" condition are
   registered behind the bit-field latches and need one word in between.)
13. (S4d) The Scc value (immediate source CC) is all ones in the operand
   clock and is inverted in the ALU clock when the condition is false.
   It can only be used as a B operand that is passed, or-ed or and-ed.
14. (S4d) In the rows of MULx.L and DIVx.L the action MULS multiplies
   signed only if bit 11 of the latched extension word is set, and the
   dispatch OPX gives twice bits 11-10 of that word (four pairs). In
   every other row OPX gives opcode bits 10-8.
15. (S4d) In the bit-field rows the action SHIFT takes its type,
   direction and count from `k` (section 14), and `sz` = ISZ is the
   size of the field's memory access (1, 2, 3 or 4 bytes), valid from
   the second word after the one that latched the width.
16. (S4d) A word whose B operand is a MISC source and whose A code is
   SPC gets the shift result as A operand (it waits for the shifter).
   A MISC source with bit 5 of `k` set also loads the bit-field offset
   latch (`k` even) or width latch (`k` odd) from the word's result.
17. (S4d) The special source MISC with `k` = 0, 1, 2 and the BFFFO
   count (`k` = 7) are functions of the **last result**: the word
   before must have produced the value, whether it wrote it or not.
18. (S4d) `d_rmw` rises with a read started as RMWRD and falls by
   itself: after the last write of the instruction, or at its end when
   it writes nothing. Microcode has nothing to do for it.
19. (A5b) The special sources other than SR, CCR and the BFFFO count, the
   `k` field and the undo values are read in the **decode** clock of a
   flow word, not in its operand clock. A condition on the mode, the
   opcode, C, V, the frame word in the data-in register, or the MOVEM
   mask is evaluated in the word's operand clock; the word's own step of
   the MOVEM mask is counted. `ucode.py` asserts which codes each
   register-file port and a first word may use (section 19).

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


## 12. State after S4b

S4b did two things: it shortened the dispatch path that S4a left as the
limit, and then added exceptions, the privileged instructions, trace and
interrupts on top.

### The dispatch path, restructured first

Before any exception logic was added, the end-of-instruction decision
was moved a clock ahead (commit "dispatch and stall paths restructured"):

- **Decided in the operand clock, used in the ALU clock.** `fin_q`
  ("this word ends the instruction and nothing redirects") and `rdq`
  ("this word redirects") are registered when the word goes to execute.
  `dok` ("the next opcode and its early decode are ready") is a
  flip-flop too. The dispatch condition is now an AND of flip-flops.
- **Per-word constants registered with the word:** whether it is
  dropped (`kill_r`), and how many stream words it consumes (`cons_r`),
  both from the early decode for a first word.
- **Queue valid bits relative to the read pointer** (`rv[3:0]`, with the
  three possible next values prepared for a take of 0, 1 or 2 words), so
  the stall test reads flip-flops instead of indexing by the pointer.
  The pointer increment is written at gate level.
- **The entry ROM is addressed by the registered opcode**, and the
  MOVEM register number is registered (the mask is stepped a clock
  earlier, in the operand clock).

Result of that step alone: worst path 11.17 ns to 10.27 ns over the
same 4 seeds (9.93, 10.27, 10.01, 9.83), at 4,270 LUT4.

### What was added for S4b

- **Exception entry in microcode**, three chains by frame kind: format
  `$0` with the PC of the instruction (illegal, privilege, A-line,
  F-line, format error), format `$0` with the next PC (TRAP), format
  `$2` (CHK, TRAPV, TRAPcc, zero divide, trace). They share the tail
  that pushes PC and SR, reads the vector at VBR + 4 x vector and
  refills the stream. The SR image is taken, and S set and T cleared,
  by one action (SETS) before the pushes.
- **A first word that must not run** (illegal class, or privileged in
  user state) is dropped and the flow continues at a fixed address
  (`UA_EXC`); the vector, 4 or 8, is set by the same event. A forced
  address is taken as it is, without the condition select (`frc`).
- **Validity** is the row's validity class against the mode class, as
  before, now exact (see the tests). **Privilege** is one generated
  function of the whole operation word (`pre_privx`), registered with
  the early decode.
- **Interrupts:** `ipl` is sampled every clock; a value seen twice
  running is the request. `irq_p` (request above the mask, or a level 7
  edge) and the level are flip-flops. At the end of an instruction a
  pending interrupt takes the flow to `UA_INT` instead of dispatching.
  The flow does the acknowledge (a CPU-space byte read), takes the
  vector from the answer (the byte, 24 + level with `d_avec`, 24 on
  `d_berr`), pushes a format `$0` frame, and with M = 1 a second,
  format `$1` frame on the interrupt stack.
- **Trace:** `tp` ("a trace is due after this instruction") is set at
  dispatch from T1, or from T0 for NOP and STOP, and by any redirect
  while T0 was set when the instruction began (`t0q`). At the end of the
  instruction `tp` takes the flow to `UA_TRACE`, before an interrupt.
  An instruction that did not execute clears it. A group 2 trap leaves
  it set, so the trace follows the trap's processing at once.
- **STOP:** a `stopped` flip-flop blocks dispatch; the idle word keeps
  ending, so a pending interrupt (or the trace of a STOP under T1) is
  taken exactly as at any other boundary.
- **Privileged instructions:** MOVE to and from SR, the immediate forms
  to SR, MOVE USP, MOVEC (the control register is picked by the
  extension word; SFC, DFC and CACR are flip-flops, the others register
  file entries), MOVES (function code from SFC or DFC), RTE (formats
  `$0`, `$1` in chains, `$2`; anything else is a format error), RESET
  (a 124-clock pulse, the instruction waits for its end).
- **The instruction's own extension word** has a second register (`iw`),
  because an indexed address reuses the first (rule 7 in section 4).

New or changed micro-word codes: special actions SETI, CLRM, STOP,
FCALT, EWRST, VECK with the "not executed" flag; conditions GT, CRBAD,
EW11, MC9UP, RF02, RF2, RF1, M, RSTBUSY; the control-register pick for
register addresses; a third variant of the address routines ("address
only, for a write"). The flow ROM holds 599 words of 1,024 (highest
address 610); 896 of the 1,024 entry rows have microcode.

### Measured clock costs (2-clock memory, from the directed test)

| | clocks |
|---|---|
| TRAP #n, to the first instruction of the handler | 37 |
| illegal, A-line, F-line, privilege violation | 34 |
| format `$2` traps (CHK, TRAPV, TRAPcc, zero divide) | 43 to 49 |
| interrupt, from the boundary to the handler | about 36; 55 with the throwaway frame |
| RTE, format `$0` | 33 |
| MOVE #,SR and the other SR writers | 10 |
| MOVEC | 8 (to a control register), 11 (from one) |
| MOVE USP | 5 |
| CHK without a trap 11, TRAPV without a trap 8, NOP 5 | |
| RESET | 134 |

Exception entry is slow for what it does (four or five 3-clock flow
words between the bus cycles). It is rare, so nothing was spent on it;
if interrupt latency matters on the Amiga, the pushes can be overlapped
later.

### Size and clock

| | after S4a | dispatch restructured | after S4b | limit |
|---|---|---|---|---|
| LUT4 (TRELLIS_COMB) | 4,387 | 4,270 | 4,450 | 5,700 |
| flip-flops | 1,494 | 1,502 | 1,545 | |
| worst path, worst of 4 seeds | 11.17 ns | 10.27 ns | 11.12 ns | 11.75 ns |
| the other seeds | 10.79, 10.76, 10.42 | 10.01, 9.93, 9.83 | 10.83, 10.61, 10.21 | |

The first measurement with all of S4b in was 4,550 LUT4 and 11.34 ns:
the limit was the path from the entry ROM's output through the choice of
the first micro-word to the B operand mux select. That select now comes
from the early decode (a small generated table, registered with the
opcode), like the register addresses already did: 4,450 LUT4 and
11.12 ns.

**The margin is 0.63 ns, less than the 1.48 ns the restructuring had
bought.** Three different paths are now within 0.5 ns of each other:

1. micro-word `disp` field, dispatch-address mux, the forced addresses
   (exception, trace or interrupt, address routine), flow ROM address:
   8 levels (11.12 ns);
2. the queue's stall chain into the opcode register (10.83 ns);
3. the early decode itself, opcode register to `pd`: 11 levels
   (10.61 ns).

What S4c should do before adding the full-format modes (which use the
dispatch on the extension word, path 1): form the OR-term of the
dispatch address when the word is loaded, not when it is used. For a
flow word all its inputs (mode class, opcode fields, extension word) are
stable then; for a first word it can come from the early decode, as the
B select now does. The address is then "next OR a registered term", one
level. Path 3 can be cut by registering the mode class and the row's
table outputs separately and combining them in the dispatch clock only
where the result is needed late.

### Tests

See `tests/README.md` (directed tests) and the log. In short: 13,242 of
13,242 reference records of the S4b scope, 79,432 of 79,432 of a second
seed, the operation-word classes exact against the opcode map, and two
directed programs for what single-instruction records cannot show.

### Left for the later steps

- Bus error and address error (plan row S4e): nothing of them exists
  yet. A `d_berr` on an ordinary access ends it like a `d_ack`; an odd
  instruction address is used with bit 0 dropped.
- The S4d instructions take the illegal-instruction trap for now; the
  list is `NOT_YET` in `tb/opmap_check.py` (1,708 operation words).
- RESET's pulse length and the level 7 corner are open points in
  `docs/INTERFACE.md`.
- CACR holds two bits (enable and freeze), CAAR 32; there is no cache in
  the core, so they do nothing.


## 13. State after S4c

S4c did what section 12 asked for first, then added the full extension
word format.

### The dispatch address, restructured first

The address of the next flow word used to be formed in the operand clock
of the word that names it: `disp` field, an 8-way mux of mode class,
opcode fields, extension word and return address, an OR with `next`,
then the forced addresses, then the flow ROM's address pins (8 levels,
11.12 ns, the worst path after S4b).

Now the OR term is a register (`dterm`), loaded with the word:

- for a flow word in its decode clock, from the mode class, the opcode,
  the latched extension word or the saved return address, all of which
  are stable by then;
- for a first word at dispatch, from the row's dispatch code, which the
  early decode supplies (`pre_disp`, three more bits of `pd`), so it
  does not wait for the entry ROM.

The address is "next OR term" (one level), or the term alone for a
return. The entry of the EA routine after a first word is a register
too (`eaddr`, with the flag `eargo`).

Measured before anything else was added: 4,406 LUT4, worst paths 10.57,
10.67, 10.29 and 10.82 ns on seeds 1 to 4 (11.12 ns before). The
dispatch address is on none of the four worst paths any more.

One behaviour changed with it and is now relied on: the return address
of the EA routine is the continuation the row's first word would have
chosen, with the row's dispatch term and condition applied (rule 10).
Before, it was the bare `next` field, which was only right for the rows
that used the routine in S4a and S4b.

### The full extension word format

`docs/spec/addressing.md` A2.9 is the specification. What the core does:

1. **The built-in first step is the same as for the brief format.**
   For a row with a built-in effective address, "MAR := base + d8, XS :=
   the scaled index, latch the extension word" also serves a full-format
   word: its displacement field reads as zero (rule 11), so MAR holds
   the base (An, or the address of the extension word for a PC mode).
   The dispatch then forces the flow to the tree instead of running the
   second built-in step. The entry is `UA_FTR` (the instruction reads
   its operand) or `UA_FTN` (address only), plus three bits taken
   straight from the extension word in the queue: base suppress and the
   base displacement size. So the first flow word is already the right
   one of eight.
2. **Eight words: MAR := (MAR or 0) + bd** (none, word or long from the
   stream). Each dispatches sixteen ways on index suppress and the
   index/indirect field (`EWI`).
3. **Sixteen ways:**
   - no indirection: MAR := MAR + XS (or + 0), the final word;
   - pre-indexed: read the long word at MAR + XS, then MAR := that
     pointer + od, final;
   - post-indexed: read the long word at MAR, MAR := pointer + od, then
     MAR := MAR + XS, final;
   - index suppressed: read at MAR, MAR := pointer + od, final.
4. **The final word** starts the operand read and returns (tree `r`),
   only returns (tree `n`), or, in the third tree (`d`), writes T0: that
   is MOVE's destination.

Rows that reach their effective address through the microcoded routine
(immediate operations, static bit numbers, MOVEM, MOVES: an extension
word of their own comes first) enter at the routine's table as before.
Its indexed entry latches the extension word and then chooses brief or
full by bit 8; the full side scales the index and dispatches into the
same eight-word table.

**MOVE to an indexed destination** dispatches on the source's mode class
now (16 ways: register, memory, immediate), where it had a two-way
choice and a wasted word for an immediate. Its second word chooses
brief or full. For the full format the data goes to T0 first (the
pointer read would overwrite the read register), then tree `d`.

**Reserved encodings** do not trap (SPEC D-6): base displacement size 00
is no displacement, I/IS 100 is no indirection, index suppress with
I/IS 1xx behaves as 0xx, bit 3 is ignored. They are table entries, not
logic. No record tests them.

**Address spaces** (SPEC D-21): a pointer read through an An-based mode
is a data read; with a PC-based mode pointer and operand are program
reads, which the data port already did for any read of an instruction
whose mode is PC-relative. Tree `d` forces data space for its pointer
(new action FCDATA), because the opcode's mode field there is the
source's. `d_rmw` is raised for the byte read of TAS only, not for a
pointer read.

New or changed micro-word codes: dispatches `EWB` and `EWI` (in place of
three that were never used), action `FCDATA`, tables of 8 and 16 words
and tables at a fixed address in `ucode.py`. The flow ROM holds 740
words of 1,024 (highest address 751); the three trees take 90 words, table copies included.

### Measured clock costs (2-clock memory)

| MOVE.L of the operand to a data register | clocks |
|---|---|
| (d8,An,Xn), brief, any scale | 8 |
| (bd,An,Xn), (bd,Xn), full format without indirection | 12 |
| ([bd,An,Xn],od), pre-indexed | 16 |
| ([bd,An],Xn,od), post-indexed | 19 |
| ADDQ.B #1,(bd,Xn) (to the start of the next instruction) | 12 |
| LEA (bd,An,Xn),An | 11 |
| MOVE.L Dn,(bd,Xn) | 14 |
| MOVE.L Dn,([bd,An],Xn,od) | 21 |

The first version went through the routine's table for every full-format
word and took 18 clocks for the plain read and 25 with post-indexing;
entering the tree from the built-in step (point 1 above) saved 6.
What is left over the brief format is one flow word for the base
displacement, which could be folded into the built-in step for the
common "no displacement" and "base suppressed" cases if it ever matters.

### Size and clock

| | after S4b | dispatch restructured | full format, first version | final | limit |
|---|---|---|---|---|---|
| LUT4 (TRELLIS_COMB) | 4,450 | 4,406 | 4,282 | 4,809 | 5,700 |
| flip-flops | 1,545 | 1,561 | 1,563 | 1,564 | |
| worst path, worst of 4 seeds | 11.12 ns | 10.82 ns | 10.38 ns | 10.87 ns | 11.75 ns |
| the other seeds | 10.83, 10.61, 10.21 | 10.67, 10.57, 10.29 | 10.35, 9.94, 9.72 | 10.76, 10.29, 10.07 | |

**The LUT4 column needs reading with care.** The last step (entering the
tree from the built-in step) removed logic: a mux term and two special
cases at dispatch went away, one 10-bit register input was added. Yet
the figure rose by 527. The cause is the mapping, not the design:
`synth_ecp5 -abc9` built 318 six-input and 973 five-input functions
where it had built 87 and 671 a step earlier, each from two or four
LUT4s. With the wide functions switched off (`-nowidelut`, not the flow
the requirements name, timing not measured) the two versions come to
3,438 and 3,444 LUT4 cells: the same logic. Section 11 described this
noise for S4a; it is larger than was assumed there (about 300). No
source ordering was tried to move the number. For planning: the logic
content after S4c is about what it was after S4b, and a single LUT4
measurement can be 500 off in either direction.

**Clock.** 0.88 ns of margin on the worst seed, 1.37 ns in the version
before. The four seeds of the final run have four different worst
paths, none through the dispatch address:

1. seed 4, 10.87 ns: divider or multiplier busy, the stall, the stream
   take, the fetch control (the queue's stall chain of section 12);
2. seed 1, 10.76 ns: micro-word action field, shift count, 32 minus the
   count, power of two, multiplier input register;
3. seed 3, 10.29 ns: stream take, the queue's word mux, the register
   address of "the register the extension word names";
4. seed 2, 10.07 ns: the early decode, opcode register to `pd`.

In the version before, all four seeds had the same worst path: entry
ROM output, the choice of the first micro-word, its immediate-source
field (5.61 ns of block RAM, then four levels: 9.72 to 10.38 ns).

What S4d should look at first, since it adds shift and bit-field logic
next to path 2: register the shift controls (count, direction, type)
with the micro-word, as the register addresses and the B select already
are. The entry ROM path breaks the rule of section 2 (one mux level
after a block RAM output) and can be cut the way the B select was: the immediate
source of a first word is already in the early decode (`pd[28:25]`) for
every case except the status-register sources.

### Bench c

The estimate is 4.06 clocks per instruction, unchanged (29,946 clocks;
the full-format cost in `tools/bench/estimate.py` is now the measured 4
extra clocks instead of the planned 6). The timed pass has 60
instructions with a scaled brief index, 24 with a full-format word
(ADDQ to `(bd,An,Xn*4)` and `(bd,Xn)`, both without indirection) and 19
MULx.L.

On the core itself bench c now runs until the first MULS.L (at
`$080100B0`, the 696th instruction of the first pass): 695 instructions
at the same addresses as Musashi's first pass, in 2,846 clocks, 4.09
clocks per instruction. It cannot finish before S4d: MULS.L and MULU.L
still take the illegal-instruction trap.

### Left for the later steps

- S4d: the instructions in `NOT_YET` of `tb/opmap_check.py`. Their
  effective addresses come after an extension word of their own, so
  they use the routine's table (rule 7 in section 4 applies: bring the
  instruction's word back with EWRST after an indexed address).
- Reserved full-format encodings are untested.
- A traced jump through a memory indirect or indexed address to an odd
  target is left out of the scope (63 records of the two reference
  files), as in S4b: it needs the address error of S4e.

## 14. State after S4d

The whole instruction set of the requirements is in the microcode:
every operation word now gets the class the reference gives it
(`make -C tb opmap`: 131,072 runs, 0 differences, no exceptions listed).

### Three registering changes, made first

Section 13 asked for the shift controls to be registered before S4d put
more logic in front of the multiplier. Done, together with two other
changes on paths that were at or near the top:

1. **Shift controls** (count, type, direction, "count from the B
   operand") are worked out when the micro-word is loaded and registered
   with it (`shctl`). The path into the multiplier's input registers now
   starts at flip-flops.
2. **The first word's immediate or special source** comes from the early
   decode (`pd`), not from the entry ROM, like its register codes.
3. **The Scc value** was the longest path once the others were cut:
   result register, zero detect, condition, B operand mux, 32 flip-flops
   (11.77 ns on one seed). The operand is now a constant of all ones,
   and the ALU clock inverts it when the condition, registered in the
   operand clock, is false.

| state | LUT4 | without wide LUTs | seeds 1 to 4 (ns) |
|---|---|---|---|
| S4c as committed | 4,809 | 3,444 | 10.76, 10.07, 10.29, 10.87 |
| changes 1 and 2 | 4,445 | | 11.77, 10.33, 10.99, 11.58 |
| change 3 as well | 4,120 | 3,412 | 9.79, 10.36, 10.08, 10.31 |

### What was added

| instructions | how | flow words |
|---|---|---|
| MULU.L, MULS.L | The row latches the extension word and dispatches on the mode class (register, memory, indexed memory, immediate). One multiply word for both signs (rule 14), then one word for a 32-bit result (flags: MUL, with V for a product that does not fit, signed or unsigned) or two for a 64-bit one: high half first, then the low half with the new flag rule ZS, "Z stays set only if this half is zero too". | 14 |
| DIVU.L, DIVS.L | The divisor goes to T0; one dispatch on signed, 64-bit and "divisor is zero" (8 ways). Unsigned: the existing 64 by 32 divider, after "high half < divisor" (else overflow). Signed: magnitudes in T2:T1 and T0 (a 64-bit negate over two words with the hidden carry), the same divider, then the range check of the quotient and the signs; the remainder's sign comes from the dividend, which is still in its register. Dr is written before Dq. | 48 |
| PACK, UNPK | Three rearrangements of the last result as a special source (MISC: packed byte, unpacked word, low byte). Register forms 2 and 3 words; memory forms 9 and 8, byte by byte with -(An). | 22 |
| CHK2, CMP2 | Both bounds are read (they arrive sign-extended), the register is sign-extended from the operand size (a data register) or taken whole (an address register), and everything is compared as 32 bits: out of bounds when (Rn - lower) > (upper - lower), unsigned. This serves signed and unsigned bounds alike. | 27 |
| CAS, CAS2 | One flow for the three sizes. "Dc := operand" is written before the outcome is used: it changes nothing when the compare holds. CAS2 keeps the first extension word in `iw` and brings it back with EWRST; when both compares hold it writes (Rn1) and then (Rn2); when the first fails it writes Dc2 and then Dc1, and skips Dc1 if they are the same register (condition DCSAME), which gives "operand 2 wins" as the reference has it. | 19 |
| bit fields | see below | 36 |

(Flow words with the copies that the dispatch tables hold; 27 more table
slots hold copies of the "illegal", "done" and "zero divide" words. The
flow ROM went from 740 to 933 words.)

New in the core for these: the register codes "Du" and "bit-field
offset / width register" (through KREG), the special source MISC, the
flag rule ZS, the conditions EW10, EW15, DCSAME and BF5 (MMLAST was the
same test as MMEMPTY and gave its code up), the dispatch OPX, the
validity classes MALTI and CALTDN, and the `d_rmw` rule (18).

### Bit fields

Two 5-bit latches hold the offset (its low five bits) and the width
(0 for 32). A word "T0 := register + MISC" loads each: the register is
the one the extension word names, or the zero register when the word
holds the number itself, and the MISC source is that number or zero.
From the latches the core derives, without microcode: the number of
bytes that hold the field (1 to 5), the size of the memory access (the
instruction size while a bit-field instruction runs), the field mask,
and the shift counts.

The field is brought to the top of a long word, "L":

- a data register is rotated left by the offset;
- memory: MAR := address + (offset >> 3, arithmetic); **one access of
  1, 2, 3 or 4 bytes** reads the bytes that hold the field, shifted
  left by 32 - 8 x bytes + (offset mod 8). If the field reaches into a
  fifth byte, that byte is read on its own (address + 4) and its top
  bits are or-ed in. Only bytes that hold a part of the field are read
  or written, as the manual says of these instructions; a 3-byte access
  is `d_size` = 3 (`docs/INTERFACE.md`).

T1 := L AND mask sets N and Z (flag rule LOGIC on a left-justified
field is exactly the bit-field rule) and is the start of every tail
(dispatch OPX on opcode bits 10-8):

| | tail |
|---|---|
| BFTST | none |
| BFEXTU, BFEXTS | shift T1 right by 32 - width, logical or arithmetic, into Dn |
| BFFFO | Dn := T0 + count, where the count (zeros in front of the first one of the last result, or the width when it is zero) is registered from the result register every clock; for a data register T0 is first reduced to five bits |
| BFCHG, BFCLR, BFSET, BFINS | T1 := the bits that change (the mask; the field; the field's complement within the mask; the field exclusive-or the new value, which was shifted left by 32 - width and gave the flags). Then T1 is rotated right by the offset and exclusive-or-ed into the register; or shifted right by the read alignment and exclusive-or-ed onto the bytes read, which are written back with the same size. With five bytes the first four are kept in T2, and the fifth byte gets T1 shifted left by 8 - (offset mod 8). |

All shifts use the multiplier-shifter; a shift word in these rows takes
type, direction and count selector from `k` (count: the offset, 32 -
width, the memory alignment, 3, or 8 - bit offset).

### Measured clock costs (2-clock memory)

| instruction | clocks |
|---|---|
| MULS.L Dn,Dn; MULS.L #imm,Dn | 10 |
| MULU.L Dn,Dh:Dl (64-bit) | 13 |
| MULS.L (An),Dn | 14 |
| DIVU.L Dn,Dq; DIVU.L Dn,Dr:Dq | 51; 54 |
| DIVS.L Dn,Dq; DIVS.L (An),Dr:Dq | 87; 91 |
| PACK Dn,Dn; UNPK Dn,Dn | 8; 12 |
| PACK -(An),-(An); UNPK -(An),-(An) | 33; 29 |
| CMP2.L (An),Dn; CHK2.W d16(An),Dn; CMP2.B (An),An | 41; 37; 40 |
| CAS (An) or d16(An), either outcome | 21 |
| CAS2, first compare fails | 28 |
| BFTST Dn; BFEXTU Dn; BFEXTS Dn (offset and width in registers) | 19; 24; 24 |
| BFFFO Dn; BFCHG Dn; BFINS Dn | 28; 27; 35 |
| BFTST (An); BFEXTU d16(An); BFFFO d16(An) | 31; 36; 34 |
| BFSET d16(An); BFINS d16(An) | 39; 47 |
| five bytes: BFEXTS (An); BFCLR d16(An); BFINS d16(An) | 51; 66; 74 |

These are correct, not fast. The signed divide spends about 50 clocks in
sign handling around the 32-clock divider, and a bit-field instruction
is six to twelve micro-words of 3 clocks plus two or three waits for the
shifter. None of them occurs in bench c apart from MULx.L. If Amiga
software turns out to lean on bit fields, the first things to shorten
are the two latch words (static offset and width could be latched when
the extension word is) and the separate flag word.

### Size and clock

`syn/run.sh` now prints two size figures: the normal one (the
requirement: TRELLIS_COMB after place and route) and the LUT4 cell count
of a second synthesis with `-nowidelut`, which S4c suggested because it
does not jump with the mapper's choice of wide functions.

| state | LUT4 | without wide LUTs | seeds 1 to 4 (ns) |
|---|---|---|---|
| after the registering changes | 4,120 | 3,412 | 9.79, 10.36, 10.08, 10.31 |
| MULx.L | 4,238 | 3,474 | 9.94, 10.15, 10.04, 10.75 |
| DIVx.L, PACK/UNPK, CHK2/CMP2, CAS/CAS2 | 4,477 | 3,496 | 10.44, 10.19, 10.61, 10.52 |
| bit fields (final) | 4,680 | 3,686 | 10.35, 10.64, 10.36, 10.42 |

Final: 4,680 LUT4 (limit 5,700), 1,601 flip-flops, 8 block RAMs, 4
DSPs; worst path 10.64 ns (limit 11.75). The four seeds have four
different worst paths (the adder carry into V twice, the prefetch valid
bits, the early decode); none is in the logic S4d added. S4d as a whole
cost 274 LUT4 cells in the steady figure (3,412 to 3,686), of which the
bit fields are 190.

### Bench c, measured

`build/tb/tb_core build/bench/bench_c.bin 1` (2-clock hits on both
ports, second pass timed): D0 = $61FEF797, the oracle's value; the
instruction addresses of the timed pass equal Musashi's trace for all
7,381 instructions. **29,958 clocks for 7,383 instructions (the 7,381 of
`run()` and two of the start-up stub): 4.058 clocks per instruction.**
The estimate of `tools/bench/estimate.py` was 4.06 (29,946 clocks for
the 7,381).

### Left for the later steps

- S4e: bus error and address error. 63 reference records (33 JMP and 30
  JSR, traced, with an odd indexed or indirect target) wait for it.
  (Done: section 15.)
- The flow ROM has 91 free words. S4e needs some; if it needs more, the
  two 16-word mode tables of MULx.L and DIVx.L can become 4-word tables
  with one more micro-word for the immediate form, and the CHK2/CMP2
  chain can use the instruction size instead of three copies (about 35
  words together).
- All 32 special actions, all 32 conditions, all 8 dispatches, all 16
  flag rules and all 16 special sources are in use. A new one has to
  share a code the way SHIFT, MULS and OPX now do (by row), or the
  micro-word has to grow (it is 72 bits: two block RAMs of 36).

## 15. State after S4e

Bus error, address error, the bus fault frames, RTE of them and the
halted state. The whole reference passes (33,800 of 33,800 records);
size and clock are at the end of this section.

### How a fault is recognised

Three kinds, each kept in a flip-flop until the fault is taken:

- **Data access** (`df_p`, with `df_w` for a write): `d_berr` ended an
  access that was not an interrupt acknowledge. The data port then stays
  closed (`pbusy`, which the stall logic reads in place of `d_req`), so
  the port's registers (`mar`, `dout`, `d_size`, `d_we`, `d_fc`) keep
  the faulted access until the frame is written.
- **Instruction fetch** (`fbad`): `i_berr` came with `i_ack`. The pair
  never becomes valid and nothing more is fetched. No exception follows
  unless execution arrives there: a word that waits for a stream word
  that will not come, or the dispatch of the next opcode (`istarve`). A
  redirect clears `fbad`, which is how an unused prefetch is forgotten.
- **Odd address** (`pc0`): a redirect keeps bit 0 of its target, and with
  it set nothing is fetched. The PC that exception frames hold is
  `{spc, pc0}`, so a trace or interrupt due at that boundary stacks the
  odd address (this is what the 63 reference records wanted) and the
  address error follows only if an instruction would be fetched there.
  **Changed in S-polish** (section 17): the address error is taken
  inside the redirecting word, and no trace or interrupt comes first.

A fault is taken where nothing else can happen, so that no micro-word is
cut off half way:

- inside an instruction (`mid_dead`): a word in its operand clock that
  waits for the closed port, for the data of a faulted read, or for a
  stream word behind `fbad`. Frame `$B`.
- at a boundary (`bnd_dead`): the idle word, with no trace or interrupt
  pending. A pending data fault stops the dispatch (`dok`), so the idle
  word is reached. Frame `$A`.

The condition is registered (`flt_r`); in the clock after, the sequencer
goes to the flow address `UA_BERR` (10), the vector becomes 2 or 3, and
`bfm` (below) is set.

### What this means for the instruction that faulted

The core does not continue an instruction in mid-flight. It has two
simpler rules, and software sees the manual's contract through them.

1. **A read fault, or a fetch fault on an extension word: the
   instruction is abandoned and run again after RTE.** The stacked PC is
   the instruction's address. Address registers it had already changed
   by a small constant ((An)+, -(An), pops and pushes) are put back
   first, from an undo log of the last two such updates (`ul0`, `ul1`:
   register, direction, amount; cleared at every dispatch). Flags are
   not a problem: every instruction reads all its operands before it
   changes a flag.
2. **A write fault is a late fault.** The core does not wait for a write
   to end before it goes on, so when `d_berr` arrives the instruction
   may be over and register-only instructions behind it may have run.
   The frame holds the address, the data (data output buffer), the size
   and the function code of the write, and **RTE runs that write again**
   (or does not, when the handler cleared DF). The stacked PC is where
   execution stood: the next instruction at a boundary, or the
   instruction that was waiting for the port. That instruction is run
   again as in rule 1; if it is the one that made the write (MOVEM,
   MOVEP, CAS2, a five-byte bit field, exception processing), it repeats
   its earlier writes.

Exception processing that is abandoned this way leaves the SR as it
found it (`sr_sh`: T1, T0, S, M and the mask, saved by the first SETS or
SETI). For a trace or interrupt (`evx`) the stacked PC is the next
instruction; the interrupt is still pending and is taken again, the
trace is lost. For a TRAP or another instruction-caused exception the
instruction runs again.

### The frames

Only the defined fields are written; the internal fields keep what the
stack held.

| offset | written | value |
|---|---|---|
| `+$00` | yes | SR before the exception |
| `+$02` | yes | PC as above (an odd address for an address error) |
| `+$06` | yes | `$A008`/`$B008` (bus error), `$A00C`/`$B00C` (address error) |
| `+$0A` | yes | special status word, below |
| `+$0C`, `+$0E` | no | stage images: not kept; RC and RB are always set, which says so |
| `+$10` | yes | fault address (the port's address register; meaningful with DF = 1) |
| `+$18` | yes | data output buffer (the port's write register; meaningful for a write) |
| `+$2C` | no | data input buffer (long frame): for the handler to fill |
| `+$36` | yes, long frame | `$1008` or `$100C`: version number 1 |

Special status word: a data fault gives `$3100` + RM (`$80`) + RW
(`$40`, read) + size (`$10` byte, `$20` word, `$30` three bytes, `$00`
long) + the function code; a fetch fault gives `$B000` (FC, RC, RB); an
address error `$3000` (RC, RB).

### RTE of the frames

Format `$A` or `$B`: read the special status word; long frame: read the
version word (not 1: format error, frame intact) and the data input
buffer; then, with `bfm` set, the fault address, the PC and the data
output buffer; SP over the frame, the SR, and:

- DF = 1 and RW = 0: the write is run again from the frame (address,
  data, size and function code as recorded), also when RM = 1; a fault
  on it is an ordinary new bus error.
- DF = 0, RW = 1, RM = 0, long frame: the first instruction after the
  RTE takes the data input buffer for its read at the fault address
  (`sub_a`, `sub_d`; a read waits one clock for the compare while this
  is armed). An interrupt or a trace before that instruction drops the
  substitution, and the read then faults again.
- Otherwise nothing: the instruction at the stacked PC runs (again).
  RC and RB are not looked at: the stream is always fetched again.

### Double fault

`bfm` is set by reset, by taking a bus or address error, and by RTE from
its first read of the frame proper; it is cleared when the next
instruction is dispatched (the handler's first, or the one RTE returns
to) and by RTE's rerun write. A fault taken while it is set sets
`halted`. Halted holds the sequencer, the queue and the data port in
their reset state (`hrst`); only `rst` ends it.

### Microcode and codes

34 new flow words: the entry (15) and RTE's part (19); with one word
copied into a second pair, 968 of 1,024 words are used and 56 are free. The codes came from ones no row used:

| code | was | is now |
|---|---|---|
| special action 22 | HALT | BF: with a read, `bfm` is set; with a write, the write uses the frame's size and function code and clears `bfm`; alone, `k` = 1 takes the status word, 2 the data input buffer, 4 the fault address, 0 halts |
| conditions 8, 11, 12, 15 | ISZL, S, EAKRD, DIVBUSY | RFAB (format `$A`/`$B`), RRW (write to rerun), FB12 (bit 12 of the format word), FMID (the fault was inside an instruction) |
| special source 11 | RPC | SSW |
| immediate sources 14, 15 | free | UNDO0, UNDO1: what puts the logged register back |
| KREG `k` = 36, 37 | free | the registers of the undo log |

Rules added to section 4's list:

19. (S4e) In bus fault processing (`bfm` set) a write with `dsel` = RPC
    leaves the write register as it is: that is how the data output
    buffer reaches the frame. It must be the first write of the entry.
20. (S4e) The entry reads the special status word (source SSW) before
    its first bus access: the word is made from the port's registers.
21. (S4e) FMTVEC with `k` = 10 gives format `$A` or `$B` by itself.
22. (S4e) A word that adds a constant of 16 or more to an address
    register is not logged for undo; one that adds less (SIZE or K, same
    register read and written) is. RTE's steps over a frame use 32 and
    60 for that reason.
23. (S4e) Every read of an instruction must be consumed by a word that
    waits for it (`need[2]`), or the fault of that read is only seen at
    the boundary, as a short frame.

### Size and clock

| | LUT4 | LUT4 cells, no wide LUTs | FF | block RAM | DSP | worst path, 4 seeds |
|---|---|---|---|---|---|---|
| S4d final | 4,680 | 3,686 | 1,601 | 8 | 4 | 10.64 ns |
| fault machinery, frames, RTE | 4,857 | 3,764 | 1,641 | 8 | 4 | 10.79 ns |
| S4e final (with SR shadow and data input buffer) | 4,874 | 3,819 | 1,717 | 8 | 4 | 10.84 ns |

Seeds 1 to 4 of the final design: 10.69, 10.78, 10.84, 10.73 ns (limit
11.75 ns; margin 0.91 ns). Limit 5,700 LUT4. Nothing was restructured:
the fault logic starts and ends at flip-flops, the stall signal has the
same inputs as before (`pbusy` for `d_req`), and the flow address mux
has one more leg, driven by a flip-flop.

bench c: 4.058 clocks per instruction, D0 = `$61FEF797`, unchanged.

### Limits of the recovery, to be known by whoever writes a handler

- Not mid-instruction continuation: an instruction that is run again
  repeats the reads and writes it had done. That matters for devices
  with side effects.
- MOVEM from memory with the base register in the list, faulting after
  that register was loaded, runs again with the wrong base.
- CAS2 and a five-byte BFCHG, BFSET or BFCLR whose **first** write
  faults: RTE runs that write again and then the instruction again,
  which now sees the changed memory (CAS2 fails its compare, BFCHG
  flips its fifth byte back, BFSET and BFCLR give wrong flags). A fault
  at the second write is right, because it is the last access. (This
  line said it the other way round until 20 December 2026; the restart
  sweep, `tb/restart`, showed which write it is.)
- DF = 0 with RM = 1 (TAS, CAS, CAS2 completed by software): the
  instruction is run again, not skipped. The handler must set the
  stacked PC behind it.
- A write fault under trace, or one taken at a boundary, loses the trace
  exception of the instruction that wrote.
- UNLK and other instructions that load A7 from elsewhere before a read
  faults are not undone (running them again gives the same A7).
- The undo log holds two updates. No instruction is known to make more
  before its last read (the two-operand -(An) and (An)+ forms make two).
- The pushes of an exception frame count too. If the second or a later push
  of an exception that the instruction itself causes takes a bus error, An of
  the instruction's operand is no longer in the log, and after RTE the
  instruction steps it again: DIVU (A1)+,D0 by zero, and with the FPU
  FMOVE to (A1)+ with frame `$9`. It takes a supervisor stack that faults.
- The same pushes leave the **supervisor stack pointer 2, 4 or 6 bytes
  too low** after RTE: the log holds two of the frame's three or four
  pushes (`tb/restart`, 35 points in 12 forms; under trace, 736 of the
  1,210 points inside the trace exception's own processing).
- RTD whose read of the return address faults adds its displacement to
  the stack pointer twice: the displacement is a word from the stream,
  not one of the logged steps (`tb/restart`, 1 point).
- RTE of a frame `$0` or `$2` whose read of the PC faults after the SR
  was loaded: the bus fault frame stacks the new SR and RTE runs again
  under it; for a return to user state that is a privilege violation
  (`tb/restart`, 2 points). It takes a supervisor stack that faults.
- LINK.L whose displacement's second word takes a fetch fault after A5
  was pushed and loaded pushes the new A5 when it runs again
  (`tb/restart`, 1 point).
- A fetch fault for the instruction that the bus error handler's RTE
  returns to is a double bus fault and halts: it comes while `bfm` is
  still set. So a handler that returns to a PC whose page still faults
  halts the machine instead of faulting again (`tb/restart`: 379 of 670
  points with a completing handler and the instruction's first word in
  the faulting long word).
- STOP reached with a write fault pending is run again after RTE.
- A fault in the reset vectors' reads, or an odd reset PC, halts. This
  follows from `bfm` but no test reaches it (the bench cannot make the
  reset vectors fault).

### What a real MC68030 does in the same places

Added on 20 December 2026 from the MMU probe's run on the owner's 68030
(`docs/spec/mmu-chip.md` section 7; row A15). Nothing in the core was
changed for it. This core is a 68020 and its frames are its own; the
list is here because whoever builds the continuation (step 5a of
`docs/STUDY_68030.md` 8.2) starts from this section.

| Place | This core, as above | The chip |
|---|---|---|
| A read fault | frame `$B`, the instruction's PC | the same |
| A single write that faults (MOVE to memory) | frame `$A`, the next instruction's PC (a late fault) | the same format and the same PC |
| A write fault inside MOVEM, or of a traced instruction | frame `$B` at the instruction that waits for the port | frame `$B` at the instruction itself |
| Special status word of a data fault | `$3100` and the access: RC and RB always set, the undefined bits zero | `$0700` and the access: **RC and RB clear**; bits 10 and 9 set, bit 3 set for a word or a long word (undefined bits) |
| Special status word of a fetch fault | `$B000` | `$B24D`, `$B60D`: FC, RC and RB with undefined bits and a stale low byte |
| Stage images at +`$0C`, +`$0E` | not written, not read by RTE | written; RTE takes a stage's word from the frame when its rerun bit is clear |
| Version word at +`$36` | `$1008`, `$100C` | top four bits `$F`, the rest internal |
| After RTE with DF cleared, a read | the instruction is run again and takes the data input buffer once | the instruction goes on from where it faulted; its next faulting access is a new bus error |
| TAS with DF cleared | run again | taken as done |
| A fault and a pending trace | the trace is lost for a late write | bus error, then the trace exception |
| A write that crosses from a valid page into an invalid one | (one request at the port; the adapter decides) | the first part is written, the frame has the second page's address and the size that is left |

The first two rows are why a handler written for the chip finds the
PC it expects here. The rows on the stage images, on going on after
RTE and on RC and RB are rows e, c, d and f of the study's 4.6.1.

## 16. State after S-final

S-final added no structure. It ran WinUAE's cputest data on the core
(`tests/WINUAE.md`) and changed the core where the data, the manual and
`docs/SPEC.md` said so. The changes, with where they are:

| Change | Where |
|---|---|
| ABCD, SBCD, NBCD clear V; C and X of a subtraction also take the borrow of the low-digit correction | `FL_BCD` in the flag logic; `bcd_c` beside the decimal adjust |
| T0 tracing: NOP is no change of flow; ORI, ANDI and EORI to CCR are | bit 45 of the early decode |
| No trace exception after a format error | `rte_bad` uses `NOTRACE` |
| cpSAVE and cpRESTORE with an allowed mode are privileged | `PRIV_WORDS` in `tools/ucode/ucode.py` (the generated `pre_privx`) |
| LINK stores the register as it was before the instruction (matters for A7) | the entry word of LINK lowers SP and starts the write; the second word copies SP |
| 64-bit multiply writes the low half first, so Dh = Dl keeps the high half; N comes from the second write | `ml64`, `ml64b`; the "Z only" flag state of S4d is gone, `FL_ZS` is sticky Z with N |
| PACK and UNPK step by 1 on the two-byte side, A7 too | a constant 1 in place of the size source in those words |
| BFFFO adds the whole offset for a data register | the two words that masked the offset are gone |
| The address error of an odd exception vector keeps the SR that the exception's processing left | the SR restore of an abandoned exception excludes the address error |
| Reset clears VBR | one more word in the reset flow (`rst1b`) |

The last one was a bug that no oracle run could show (every bench
loads VBR after reset); it was found while the reset section of
`docs/INTERFACE.md` was written, and `berr.s` now checks it on its
three halts.

What was **not** changed is the address error model of section 15 and
SPEC D-28 (frame `$A` at the instruction boundary). WinUAE's data shows
the 68020 taking it inside the transferring instruction with frame
`$B`; the manual allows both. `docs/REPORT.md` lists the differences.
(S-polish changed it: section 17.)

Size and timing (`syn/run.sh`, seeds 1 to 4, LFE5U-25F-6, 85.13 MHz):

| state | LUT4 | without wide LUTs | seeds 1 to 4 (ns) |
|---|---|---|---|
| S4e (for comparison) | 4,874 | 3,819 | worst 10.84; the others 10.69, 10.78, 10.73 |
| after the BASIC fixes | 4,821 | 3,818 | 11.30, 10.74, 10.85, 10.92 |
| final | 4,943 | 3,861 | 10.98, 10.79, 11.47, 11.21 |

Seeds 5 to 8, run once for the spread and not to choose one, gave
10.87, 11.16, 11.02 and 10.59 ns. All eight meet 11.75 ns. The worst
path of the slowest seed runs from the address register through the
data port's request logic to the "data valid" flip-flop: 8 LUT levels,
9.0 ns of its 11.5 ns in routing, three nets of 1.6 to 2.2 ns. It is a
placement effect on logic that S4e built, not logic this session added;
nothing was restructured. The margin is 0.28 ns where S4e had 0.91 ns,
so the next change to the core should look at that path first.

## 17. State after S-polish

A hardening session: no new instruction, three changes of behaviour and
a set of timing changes. Everything below is in `rtl/cr68020.v` unless
it says otherwise.

### Timing, by structure

S-final ended with a worst path of 11.47 ns. Five paths were within
about 0.5 ns of each other; each was cut by moving work to a clock where
it has room, not by trying seeds.

| Path (from, through, to) | What was done |
|---|---|
| address register, compare with the faulted address, "data valid" (`sub_hit`) | The read substitution after a bus fault (section 15) compares MAR with the frame's fault address in a clock of its own: `d_hold` takes two clocks, the compare result `sub_eq` is a flip-flop. Only an instruction run again by RTE from a long frame pays the clock. |
| data output or ALU result, zero detect, condition, redirect | Z no longer comes from the registered result. Three "byte is zero" flags (`zb`) are worked out beside the adder, without its carry chain: a sum is zero up to bit n exactly when every bit's `a ^ b` equals the carry a zero sum below would give (the carry in for bit 0, `a | b` of the bit below otherwise). They are registered with the result, and Z at the operand size is two gates from them. N is still bit 7, 15 or 31 of the result. |
| B operand register, inversion, adder | The inversion of the B operand (subtract, compare, NOT, bit clear) is done before the operand register, in the operand clock. The logic unit that needs the operand as it was (bit test, Scc) inverts it back; the shifter, multiplier and divider never see an inverted word (the generator asserts it). |
| X flag, carry in, adder, V flag | The carry in is chosen in the operand clock and registered with the operands (`cin`). This is safe because X is written only in an ALU clock, and the operand clock and the ALU clock of different words never overlap. |
| IRD, early decode, "dispatch needs an extension word", `istarve` | `istarve` (a fetch fault at a boundary, section 15) is taken from the registered early decode one clock later (`pdv` says that `pd` belongs to the word in IRD). The path from the decode to `dok` remains; it is the decode's own clock. |

Tried and taken out again: a second copy of IRD for the early decode
alone. Synthesis merged it at first; when it was made to survive it cost
18 LUT4 and the worst seed stayed where it was (10.87 against 10.86 ns).

| state | LUT4 | without wide LUTs | flip-flops | seeds 1 to 4 (ns) |
|---|---|---|---|---|
| S-final | 4,943 | 3,861 | 1,716 | 10.98, 10.79, 11.47, 11.21 |
| `sub_hit` and the zero flags | 4,928 | 3,976 | | 10.93, 10.89, 10.45, 10.75 |
| B inversion before the register | 5,047 | 3,992 | 1,721 | 10.54, 10.49, 9.99, 10.19 |
| the 68020's address error, DBcc | 5,036 | 4,091 | 1,754 | 10.79, 11.04, 10.70, 10.68 |
| carry in registered, cache control port | 5,134 | 4,143 | 1,825 | 10.53, 10.43, 10.33, 11.37 |
| `istarve` from the registered decode (IRD copy merged away) | 5,109 | 4,108 | 1,826 | 10.75, 10.35, 10.49, 10.86 |
| the same with a real IRD copy (not kept) | 5,127 | 4,098 | 1,842 | 10.25, 10.36, 10.87, 10.82 |
| **final** (the logic of the row above the last, the copy taken out) | **5,185** | **4,111** | **1,826** | **10.65, 10.93, 10.69, 10.87** |

From the cache-port row on, the place-and-route wrapper (`syn/pnr_top.v`)
folds 36 more outputs into its pin, which is about 12 LUT4 and 36
flip-flops of the figures and not the core's.

The final margin is 0.82 ns on the slowest seed (S-final: 0.28 ns).

The table also shows what the figures are worth: the last three rows
are the same logic twice and once with 16 more flip-flops, and the LUT4
count moves by 76 between the two that are equal (the count without wide
LUTs by 3). Likewise the same logic moves by
0.3 to 0.5 ns between seeds and between builds (the address error row
changed nothing on the paths that then came out worst). The paths that
are left on top are the early decode (IRD through the pre-decode to
`dok`, 8 LUT levels) and the next flow word's selection (`xq`); both are
one full clock of logic by design, and shortening them means another
pipeline register and a clock per instruction.

### The address error as the 68020 takes it

Until S-final a redirect to an odd address only set `pc0`, and the
address error came when the next instruction would have been fetched
(frame `$A`, after a trace or interrupt). WinUAE's data shows the 68020
doing it inside the transferring instruction; SPEC D-28 has the rules.
The core now does the same:

- `redir & r0[0]` is the event. In the clock of the redirect the trace
  bit is dropped (`tp`), a pending interrupt is held back (`irq_p`), and
  `aej` is set: it stops the bus cycle of the word that follows (the
  write of the return address by JSR and BSR, whose stack pointer has
  already been lowered). The fault flow then starts as for a fetch fault
  at `pc0`, with the long frame: `f_ae` selects format `$B`.
- The stacked PC is chosen when the fault is taken (`ipc`): the
  instruction's address as it stands for Bcc, BRA, BSR, RTS, RTE and
  RTD; `ipn`, registered one clock after the dispatch, for JMP (the
  address + 2, or + 6 with an indexed mode: the 68020 has fetched ahead
  by then) and RTR (+ 2); the odd target for JSR and DBcc; and 4 x the
  vector number while `exf` says that an exception is being processed
  (TRAP sets `exf` now, like the others).
- DBcc: the word that ends a DBcc whose counter has expired (`db_x`,
  which takes the skip word's place in that pair; the flow ROM still
  holds 967 words) is a conditional redirect to the branch target
  that is taken only when the target is odd, so the fall-through path
  costs nothing when it is even.
- The 63 reference records of a traced JMP or JSR to an odd target
  describe the earlier behaviour (Musashi has no address error); they
  are left out of every scope now (`tb/select.py`).

Not known from any oracle, and chosen by analogy: RTD (like RTS), JMP
with a full-format indexed mode (like the brief format), and the stacked
PC when the trace exception's own vector is odd (4 x 9, like every
other vector; the generator of the data cannot produce that case,
`tests/WINUAE.md`).

### The cache control port

`cache_en` and `cache_frz` are CACR's two stored bits; `cache_clr` and
`cache_clre` are flip-flops set for one clock by the MOVEC word that
writes CACR with bit 3 or bit 2 set; `cache_caar` is a 32-bit copy of
CAAR, written by the same word when the register is CAAR (the register
file keeps its own copy for reading back). `docs/INTERFACE.md` has the
contract. Cost: 34 flip-flops and their enables.

### Tests added

`berr.s` case 22 (the halt while RTE loads a frame) builds its short
frame from a late write fault now, and case 23 is new (the fetch fault
that `istarve` reports); `exc2.s` case G drives the cache control port.
The bench of WinUAE's data lost its address-error-model allowance.

## 18. State after A2b

A timing session for phase 2. The core alone closed with 0.82 ns of
margin after S-polish, but inside the adapter's full top level (the core,
the bus master, the skeleton of SDRAM and caches: 8,400 cells and 27
block RAMs) its paths were 0.5 to 1 ns longer and one seed in four
missed 11.75 ns. The goal was a margin of about 0.8 ns on the worst of 8
seeds, measured in the full top level, by structure. Everything below is
in `rtl/cr68020.v` and `tools/ucode/ucode.py`.

### How the paths were found

Place and route reports one path per seed. `syn/depth.py` reads the
netlist yosys writes and estimates every register-to-register path, so
the groups standing close behind the worst one can be seen before a
change is made. Two things were learned with it.

1. A LUT level costs about 1.15 ns once it is routed in the full
   design, and a block RAM output without its register 5.8 ns. Eight
   routed levels land between 10.6 and 11.4 ns; seven or fewer were
   wanted everywhere.
2. **The mapper makes every path as long as its longest one.** abc9
   first maps for the shortest delay, then recovers area on every path
   that has slack against the longest path *in its own delay model*
   (`syn/depth.py -abc` uses that model: the library's pin delays, 0.3 ns
   of wire per LUT input, nothing for a register-file read, every
   register and block RAM output at time 0). So many unrelated groups
   sit at exactly the same depth, and cutting one of them changes
   nothing. Cutting the one cone the mapper sees as longest shortens all
   of them at once. The table shows it:

   | step | longest path in the mapper's model | full top level, worst of 8 seeds |
   |---|---|---|
   | before (S-polish) | (not measured) | 11.93 ns |
   | class ROM, control flip-flops (part 1) | 5.53 | 11.41 ns |
   | `qx`, `brd_w`/`brd_l` (part 2) | 5.30 | 10.96 ns |
   | first-word table as a `case` | 6.21 | 11.17 ns |
   | the same as equations, validity class in it (part 3) | 5.66 | 10.85 ns |

   Changing the mapper's wire delay, or mapping for delay only, did not
   help and is not used.

### What was changed

1. **The row class ROM.** The early decode of the opcode was 515 LUT4
   and the deepest logic of the core: tables on opcode bits 15 to 6,
   then the choices that depend on them. The bits that steer the decode
   are now read from a block RAM (`rtl/gen/prom.hex`, 1,024 words of 18
   bits) when a pair of words *enters the prefetch queue*: one read
   through the RAM's two ports in the clock after the fetch, the output
   registered (a block RAM output is too late in the clock to use), then
   copied to the class registers of the pair's two slots. The decode of
   the word in IRD starts from those registers. The instruction port's
   data itself cannot address the RAM: it arrives late in the clock
   from the adapter's cache (tried: 13 to 14 ns).
   *Cost:* the class is there two clocks after the word entered the
   queue. A word that waited in the queue has it when it reaches IRD, as
   before. A word that went straight through (the first one after every
   change of flow, or when the queue ran empty) waits one clock (`rok`).
   On bench c that is 1,063 clocks: 4.058 to 4.202 clocks per
   instruction. The pair may be fetched again while its word waits in
   IRD, so the decode is taken once (`pdw`).
2. **The first word's fields from a small table.** The fields of a
   row's first micro-word that the decode only passes on (three register
   codes, immediate source, stream words, B select, dispatch code, what
   it waits for) and the row's validity class were five tables on ten
   opcode bits. The 1,024 rows have only 64 different combinations of
   them, so the class ROM holds a six-bit number and `pre_tup`
   (`rtl/gen/predecode.vh`) gives the fields: six inputs, one LUT level
   with the slice's muxes. It is written as one equation per bit; as a
   `case` yosys turns it into a block RAM, whose output then reaches the
   validity check at 11.2 to 12.2 ns.
3. **The B operand's source is decoded when the word is loaded.** The
   immediate and special sources were chosen in the operand clock from
   the micro-word's B select, source and k fields: a wide mux with a
   deep select, in front of the B mux. The B select `bm` is now four
   bits and names the source itself (16 codes), worked out at the load
   from the flow ROM's registered word, or by the early decode for a
   first word. Sources that depend only on the opcode (its low byte,
   the quick value, the constants) are computed at the load and held in
   `cq_r`. The rest are read in the operand clock as before: stream
   words, special sources, XS, the one-hot register, the undo values,
   the size, the k field. Nothing changes in when a value is read.
4. **Flip-flops of their own for the control hub.** "The word is in its
   ALU clock" (`exi`), "... and it ends the instruction" (`endq`) and
   "the next opcode can be dispatched and no interrupt is pending"
   (`dgo`) were combinations of four to six registers in front of every
   decision at the end of an ALU clock. They are set where their parts
   are set.
5. **Smaller cuts.** The register field of the word behind the opcode,
   used for the register-file addresses at dispatch, comes from a
   flip-flop (`qx`) instead of the queue's output mux. The branch
   displacement's choice uses `brd_w` and `brd_l` instead of comparing
   the opcode's low byte again. The multiplier's operand choice does not
   wait for "the word runs". The three zero flags are chosen among
   three zero detects (ALU, register, read data) instead of detecting
   zero behind a 32-bit choice.

A build with `` `define CR_CHECK `` compares each new flip-flop with the
expression it replaces in every clock and prints a line on a difference;
the reference runs clean with and without wait states.

### Numbers

| | LUT4 | LUT4 cells, no wide LUTs | FF | block RAM | DSP | core alone, 4 seeds |
|---|---|---|---|---|---|---|
| S-polish | 5,185 | 4,111 | 1,826 | 8 | 4 | 10.65, 10.93, 10.69, 10.87 ns |
| A2b | 4,992 | 4,082 | 1,920 | 9 | 4 | 10.69, 10.74, 10.19, 10.66 ns |

Full top level (core, bus master, skeleton), seeds 1 to 16: 10.80,
10.40, 10.62, 10.85, 10.69, 10.47, 10.15, 10.54, 10.89, 10.43, 10.68,
10.60, 10.34, 10.36, 10.15, 10.69 ns; mean 10.54 ns. The worst of the
first 8 leaves 0.90 ns, the worst of 16 leaves 0.86 ns. Before: 10.53 to
11.93 ns on 8 seeds, three of them over the limit.

Bench c: D0 = `$61FEF797`, 31,021 clocks for 7,383 instructions,
**4.202** clocks per instruction (4.058). Full-system estimate
(`tb_est`): **4.793** (4.649).

### Limits, and what stands next in line

- The first-word table has exactly 64 entries, which is what six bits
  number. One more different first word and the generator stops with a
  message; the validity class then goes back to a table of its own, or
  the ROM gets a second block RAM.
- The result depends on which cone the mapper sees as longest, so a
  change anywhere in the core can move every path. `syn/depth.py -abc`
  shows that cone after each change; it should be looked at whenever the
  core changes.
- The cones that are longest in the mapper's model now, in order: the
  flow condition (a 32-way choice) to the flow word register `xq`; the
  multiplier's A operand (sign and size from the opcode register); the
  register-file addresses through the A7 mapping (`sr_s`, `sr_m`); the
  zero flags. Each needs its own look at what may be registered
  earlier (the operand size of a bit-field instruction changes one
  clock after its registers, for example), so none was done blind.
- The clock that a word waits after a change of flow could be won back
  only by a class that is as early as the word; the instruction port
  would have to deliver it, which is the adapter's cache.

## 19. State after A5b

The second timing session, in the real context: the complete adapter
with its caches, SDRAM controller and control board. There the design
met 11.75 ns on all of 16 seeds, but with 0.07 ns to spare on the worst,
and 15 of the 16 worst paths were in the core. The goal was a worst seed
of about 10.9 ns, by structure. Everything below is in `rtl/cr68020.v`;
`tools/ucode/ucode.py` has new assertions and one small new table.

### How the paths were found

As in section 18 (`syn/depth.py -abc` for the mapper's longest cone),
plus `syn/arrivals.py` (new). Place and route can write the arrival time
of every register (`DETAIL=1 syn/adapter/run.sh`); the script ranks the
registers by their mean over all seeds. That shows on routed numbers
what stands behind the one worst path of each seed. Before the session:
the early decode, the multiplier's operand registers and zero flag, the
flow word register, the register-file addresses.

### The idea: the word does not change between its two clocks

A micro-word stays in `uw` from its operand clock to its ALU clock, and
the operand clock is always the clock right before. So whatever the ALU
clock decodes from the word can be decoded one clock earlier and
registered, and costs no clock. One word is different: the idle word acts
in every clock and has no operand clock, so the registered controls would
still be the last instruction's. It is now loaded with `kill` set and
does nothing at all.

### What was changed

1. **Controls of the ALU clock** are flip-flops: the operand size
   (`szq`), the flag classes, the special functions that write SR, the
   vector and the control registers, the undo log's enable, "in its
   operand clock" (`opi`), what the multiplier is started with. `szq`
   counts the size that a bit-field instruction takes at that same edge.
2. **Shift count.** The path was second operand, count, size, power of
   two, multiplier operand. The count now comes from port B of the
   register file directly, in the operand clock (the words that take a
   count from a register have no other B operand), and the position of
   the one in the power of two is registered. Row A4b had expected
   this to cost a clock in every shift and multiply; it costs none.
   The operand's zero flag is three flags, put together later. The two
   overflow flags come from the result register, a clock after the
   result; the first word that can use them does so in the clock after
   that.
3. **The flow condition.** The 32-way choice is made in the operand clock
   and registered. Only what can still change at that clock's end (N, Z
   and the extension word) is chosen in the ALU clock, by a registered
   select.
4. **Register-file addresses.** A flow word and a first word are never
   loaded in the same clock, so there is one set of candidates and
   choices for both, from an opcode register (`irs`) that is chosen a
   clock earlier. Codes a port is never given are don't-cares.
5. **B operand.** The special sources of flow words, the `k` field and
   the undo values are taken in the word's decode clock into the
   register that held the opcode's constants (`cq_r`). SR and CCR (a
   pending N and Z) and the BFFFO count (registered one clock after the
   result) stay in the operand clock.
6. **Early decode.** What the operation word alone says (mode class and
   its groups, the special cases, privilege) is worked out in the clock
   in which the class ROM is read, and held beside the class in the
   word's queue slot. The branch displacement cases are resolved by the
   same small code as the built-in operands.
7. **X, C, V:** the sources that come out of the adder stand last, next
   to the flip-flops. The bit-field mask is registered.

Not kept: working out more of the early decode on the way from the class
ROM to the slot (12 to 13.9 ns). The registers there called `pa0` and
`pa1` *are* the block RAM's outputs, 5.8 ns into the clock, so there is
room for nothing between them and the slot. The mapper does not know
that (it takes every block RAM output at time 0), and `syn/depth.py -abc`
does not show it either; `syn/depth.py` without `-abc` does.

A build with `` `define CR_CHECK `` compares the new flip-flops and
choices with the expressions they replace in every clock, the early
decode with its A2b form included. It is silent on the reference with and
without wait states.

### Numbers

Complete design (`b64_top`), seeds 1 to 16; every step passed the
reference with and without waits and the self-check:

| Step | Cells | Worst, mean (ns) |
|---|---|---|
| before (A6) | 8,587 | 11.68, 10.63 |
| items 1 to 3, shared addresses, steering of the decode in the slots (four copies) | 8,945 | 12.10, 11.54 |
| + steering on the way from the ROM to the slot (two copies); address codes, `opi` | 8,765 | 12.96, 12.24 |
| + the displacement cases there too | 8,841 | 13.92, 13.33 |
| only the word's own facts in the slot (item 6 as built) | 8,485 | 10.88, 10.45 |
| + item 5, overflow flags, flag classes | 8,650 | 11.66, 10.70 (the carry into X stood first in a chain) |
| **+ item 7** | **8,657** | **10.74, 10.44** |

| | LUT4 | LUT4 cells, no wide LUTs | FF | block RAM | DSP | core alone, 4 seeds |
|---|---|---|---|---|---|---|
| A2b | 4,992 | 4,082 | 1,920 | 9 | 4 | 10.69, 10.74, 10.19, 10.66 ns |
| A5b | 4,896 | 4,077 | 2,168 | 9 | 4 | 9.81, 9.98, 9.60, 10.27 ns |

Seeds 17 to 32 of the same netlist: 9.93 to 10.69 ns, mean 10.32. Bench
c: D0 = `$61FEF797`, 31,021 clocks, 4.202 clocks per instruction, as
before.

### What stands next in line

- The early decode is still the core's longest cone: 10 of the 16 worst
  paths end in its registers, most of them starting at the stream
  pointer's two low bits, which choose the slot and drive the queue's
  muxes as well. A copy of those two bits for this choice alone would be
  the next step.
- Then the register-file addresses, the zero flags, and "redirect" and
  "ends the instruction" from the pending Z.
- In the adapter: the instruction cache's recent-line registers and the
  data port's acknowledge (`docs/ADAPTER_ARCH.md` 9.9).

## 20. State after A7, part 3

The core's part of finding the timing margin of the complete design again
(`docs/ADAPTER_ARCH.md` 9.11 has the whole story and the numbers). No
clock is spent, and the core does the same in every clock.

**What was wrong.** The long path was the one section 19 names as next in
line: the stream pointer's low bits choose the queue slot, the early
decode follows, and the result goes into `pd` and `pvc`. On 12 of 16
seeds it did not end where the source says. `pvc` (the validity class) is
the address of the mask table `vmask`, which was written as a `case`.
Yosys makes a ROM of such a table, sees a register in front of its
address, and moves the register *behind* the ROM. The table's logic then
no longer stands at the start of the next clock, where there was room,
but at the end of the longest path of this one. The registers it made
had no name of the source, which is why they were not recognised before.

**What changed:**

1. `vmask` is thirteen sum-of-products equations, written by the
   generator. There is no table, so nothing is moved. All 512 input values
   give the same answer as before.
2. `idx_n`: the one bit of the early decode that the dispatch decision
   needs in the same clock (a built-in indexed step) is worked out beside
   each queue slot and chosen last.
3. `spn`: the slot choice has its own copy of the stream pointer's two low
   bits, as section 19 proposed. It is kept inverted, because the
   synthesis merges two registers that are always equal.

`CR_CHECK` compares `idx_n` and `spn` with what they replace in every
clock; it is silent on the whole reference with and without wait states.

**Rule for the generator:** no `case` table in a function whose input is a
register. Write equations, or put the register behind the table on
purpose. (`casez` with one-bit results, as in `pre_privx`, became logic
and not a ROM in this version of Yosys.)

The generator also writes its files in one step each now. Before, a
second `make` that ran it emptied `predecode.vh` for some seconds while
another was compiling.

## 21. State after A9, part 1

The core's part of the timing round for 14x (10.07 ns). The adapter's part,
the mapper settings and the numbers of the whole design are in
`docs/ADAPTER_ARCH.md` 9.13. No clock is spent: bench c on the core is
31,021 clocks, 4.202, as before.

**How the cones were found.** The mapper lengthens every cone that has room
until it is as deep as the deepest one, so a list of deep paths does not
say which of them *have* to be deep. `syn/cones.py` (new) cuts the netlist
before mapping into one small module per register, maps each alone, and
ranks them. Before the session three cones stood out: the BFFFO count
(6.54 ns on its scale), the early decode (6.21) and, in the adapter, the
instruction cache's acknowledge (6.53). Everything else was near 5.

**What changed:**

1. **BFFFO's count** (`clz32`) works by nibbles with a tree behind them.
   Before, each bit waited for the bits above it. 6.54 to 4.15.
2. **Early decode.** The class ROM's bits 7 and 6 now say directly what the
   row does with a memory mode, an immediate or a displacement, and the
   word's own facts hold the code of the operand its mode gives. One
   lookup behind the slot choice replaces two. The ROM has the same size;
   `tools/ucode/ucode.py` asserts the rules the new code rests on.
3. **Zero flag of a move to memory** (`zbd_q`): its data is steady in the
   operand clock already, so the zero detect is made and registered there.
   The register file's read no longer stands in front of it in the ALU clock.
   This one gave the most: mean 10.20 to 9.69 ns over 16 seeds.

`CR_CHECK` compares the new decode and `zbd_q` with what they replace in
every clock; it is silent on the whole reference with and without waits.

**Tried and not kept:** choosing the stream pointer's step from registers
and leaving only "whether" to the stall logic. The late signal then fed the
enable and the choice, the cone grew from 5 levels to 6, and the mean went
from 9.6 to 9.9 ns.

**What stands next in line** (the same at 14x and 16x): the flow ROM's
output into `uw` (5.8 ns of the clock are the block RAM's own), the constant
register `cq_r`, the multiplier's operand registers behind the register
file, the flags behind the adder, the stall logic into the stream pointer.
They are all within about 0.4 ns of each other, so the next step is not one
more cut but a pipeline stage (`docs/ADAPTER_ARCH.md` 9.14).

## 22. State after A14b: three micro-code matters, and the branch predictor

Session A14b (18 December 2026, branch `pipe-study`). The numbers are in
`docs/PIPELINE_STUDY.md` section 9 and in the log; this section says how the
things work.

### 22.1 DBcc: the branch first

DBcc's first micro-word is built into the core (`use_dbf`, an early-decode
bit like the built-in steps of the memory modes). It adds the displacement
word to its own address and redirects there when the condition is false
**and** the counter's low word is not zero. The counter is read through the
register file's port B in that word's operand clock; the ALU does not use
it. The count (`db0`, one flow word) follows as the second and last word,
while the target is being fetched.

| Case | Words | Clocks before | Clocks now |
|---|---|---|---|
| condition true | the first word, which is then the last | 8 | 2 |
| counter not zero: branch | first word (redirect), count word during the refill | 17 | about 8.3 (the refill) |
| counter zero: falls through | first word (no redirect), count word | 11 | 5 |

An odd target redirects whatever the counter says, because the 68020 has
asked for the target by then and takes its address error (section 17);
the displacement word is the stream head in that clock, so its bit 0 is
at hand. FDBcc keeps its own, older order.

### 22.2 Shifts: the sum of a shift is an OR

A shift is a multiplication by one power of two. Of the four 18 x 18
partial products at most two are then not zero, and those two have no bit
in common, so their sum is their OR: one level of logic behind the
multipliers' output registers. A shift takes its result from there, one
clock before a multiplication's sum is registered (`fo` in `cr_mulsh`;
`CR_CHECK` compares it with the adder's sum on every shift).

The word that writes the result back reads it in the shifter's last clock,
past the result register (`sh_res` is the register or, in that one clock,
its input); the unit is not busy for that clock. An arithmetic shift to the
left is the exception: its overflow flag is worked out one clock after the
result, from the registered sum, so its word waits one clock more.

A register shift or rotate takes 5 clocks (7 before), ASL 6. It is still
two micro-words. The clock that is left between "5" and the study's "4"
is the operand register in front of the multipliers: to save it, the
shifter would have to start from the register file in the operand clock,
which is what the overlap of operand read and execute (P-5) is about.

### 22.3 CMPM: the first read is a built-in word

CMPM sits in the row of EOR to memory, as "mode 001". Its first word was
dropped there (the row's alternative), and four flow words did the work.
Now the early decode gives it a built-in first word, the read of (Ay)+,
exactly the built-in step of that addressing mode (`use_cmpm`). Three flow
words follow: one keeps the first operand in T0 and starts the read at
(Ax), one steps Ax while that read is on its way, one compares. 18.5
clocks before, 14.5 now, with reads that take two clocks.

### 22.4 The branch predictor: what it is

A table at the instruction fetch remembers where the stream went after a
given instruction the last time. When the fetch comes by that place again,
it goes on at the remembered target instead of the next address, so the
words at the target are in the queue when the branch executes. The branch
executes as it always did and works out its real target; that target is
compared with the remembered one. Equal: nothing is thrown away. Not
equal, or no branch at all: the queue is emptied and filled again from the
right address, as after any redirect today. **The predictor only ever
changes when words are fetched, never which instructions execute or what
they do.**

It can be switched off: parameter `PRED` of `cr68020` (1: built, the
default; 0: not built, and the core is then clock for clock the core of
section 22.3). `PRED_LOG2` is the table's size (5: 32 entries, the
default; at least 2). `PRED_WCMP` chooses which stores end a guess
(0, the default: every one; section 22.7). `PRED_X0M`, `PRED_X0V`,
`PRED_X1M` and `PRED_X1V` name two ranges of targets that are never
guessed (none by default; section 22.7). The defaults of the first three
can be set from the command line with `CR_PRED`, `CR_PRED_LOG2` and
`CR_PRED_WCMP`.

**What is predicted.** Every instruction that redirects outside exception
processing: Bcc, BRA, BSR, DBcc, JMP, JSR, RTS, RTD, RTR, and FBcc and
FDBcc when the FPU is built. Not predicted: RTE, TRAP and every other
exception, STOP, RESET.

### 22.5 The table and the return stack

**The table** is two halves of distributed RAM, 16 entries each when
`PRED_LOG2` is 5, both read with bits 5 to 2 of the address of the long
word being fetched. An entry belongs to **the last word of a branch
instruction**: the first half holds the branches that end in the first
word of their long word, the second half those that end in the second. So
two branches in one long word do not share an entry, and a half of 16 is
one level of RAM cells.

| Field | Bits | Meaning |
|---|---|---|
| tag | 11 | address bits 16 to 6 of that long word |
| ret | 1 | the instruction is RTS, RTD or RTR |
| target | 31 | where the stream went (bit 0 is not kept: an odd target is never remembered) |
| counter | 2 | in a small RAM of its own: 2 or 3 "predict", 0 or 1 "do not" |

The tag is short on purpose. Two branches whose addresses differ only
above bit 16 share an entry; the price is a wrong guess, which costs
clocks and nothing else.

**Reading it.** A fetch takes two clocks at least, so the entry is read
while the fetch is on its way and registered (`ph_hit`, `pe_end`, `ptg`,
`pn`); when the long word arrives, the hit comes from flip-flops. If both
halves have a predicting entry, the first word's goes first, unless the
stream does not have that word (it entered the long word at its second
word).

**Writing it.** All writes happen in the clock after a redirect, from
registers (the return address latch gives the place, the stream pointer
the target):

- a redirect that was not predicted, by anything but exception processing
  and RTE, to an even address: the entry is written new, counter 2;
- a prediction that came true: counter 3;
- a prediction that did not (other target, no redirect, or an instruction
  that is longer than the entry says): counter down by one. From 3 the
  entry still predicts once more with its old target, which is what a loop
  needs: its exit is one wrong guess, and the next entry into the loop is
  predicted again. The target of an entry changes only when it no longer
  predicts and the branch redirects again.

**The return stack** holds four return addresses. BSR and JSR push the
address behind themselves in the clock after they redirect; RTS, RTD and
RTR pop there. An entry with `ret` set predicts the top of this stack
instead of its own target field, but only while no other prediction is on
its way (then the stack is exactly what the program has done so far);
otherwise it uses its target field, the place the instruction returned to
last time. A stack that is too shallow or out of step gives wrong guesses,
nothing worse.

### 22.6 The queue with a change of stream in it

Until now a queue slot was chosen by address bits 2 and 1 of the word in
it. That only works for a straight stream. The slots are now positions:
`sl` is the slot of the stream head (it took the place of the stream
pointer's two low bits), `wsl` the pair of slots the next fetch fills (it
took the place of the fetch address's bit 2). After a redirect both are
set from the target's address bits. With `PRED` 0 they are the address
bits themselves, as before.

When a long word arrives and the table has a predicting entry for it
(`hit`):

- the fetch address becomes the target (the first word is skipped if the
  target is the second word of its long word, as after a redirect);
- the jump is recorded (`jv`): `js`, the slot of the branch's last word,
  `bs`, the slot of the first target word, `jT`, the predicted target, and
  the entry's place and counter;
- a word that is in the queue but not in the predicted stream is never
  made valid: the second word of the branch's long word, if the branch
  ends in its first.

The stream then lies in the queue as two pieces: A, up to and including
slot `js`, and B, the words at the target. **Until the stream head has
passed the jump, piece B is not visible**: its valid bits are kept aside
(`bv`, counted from `bs`), so nothing can take a target word as if it were
the next word of the straight stream. Nothing is fetched into a slot that
holds a word of piece B.

One detail of the queue matters here. When the head register (IRD) holds
a word, that word's slot is free and may already hold the word four places
on. So "the slot `js`" does not say whether the jump's last word is the
one in IRD or one a whole round later: a flag says it (`jh`, set when IRD
is loaded from slot `js` while the jump is recorded).

**Passing the jump** (`pass`). In the clock in which the jump's last word
is taken (the branch's opcode at its dispatch, or its last extension word
in an operand clock), the slot pointer goes to `bs` and piece B's valid
bits become the queue's. From here until the branch has redirected, the
state is "passed" (`jp`): the head register is loaded with the first
target word and decoded early, but **it does not count as valid for
anything that executes** (`ird_v` stays 0), and no instruction is
dispatched.

**The branch redirects** (in "passed": `rkeep`). The stream pointer takes
the real target and the return address latch the address behind the
branch, as always; the queue is left alone. The real target is compared
with the guess in the same clock. The compare does not wait for the
adder's result, which is the end of a carry chain: "A + B + carry in = K"
holds exactly when every bit's carry in, as A, B and K ask for it, is the
carry out the bit below then gives, and that is one XOR and one
AND-OR per bit and a wide equality (`jeq`). A word that passes its B
operand (the returns) is the same with A zero. A redirect by any other
ALU function counts as a wrong guess, and so does a redirect by exception
processing, and any redirect while the guesses in the queue are void
(`wst`, section 22.7). (`CR_CHECK` compares `jeq` with the equality on
the adder's result at every such redirect.)

- equal (`jxo`): the head becomes valid and is dispatched. If the head
  register was loaded from the head's slot a clock before (`ibh`), the
  instruction at the target starts after **one** idle clock; otherwise
  after two. (Six to seven without the predictor.) For DBcc there is no
  idle clock: the count word runs meanwhile.
- not equal (`jc`, a clock later): the queue is emptied and filled from
  the stream pointer (`pflush`). Two clocks more than an unpredicted
  redirect.

**Everything else that can happen with a jump in the queue is a wrong
guess**, and is answered by `pflush`, the refill from the stream pointer,
which is right in every case because nothing has been taken from piece B:

| What happens | Signal | Why it is a wrong guess |
|---|---|---|
| passed, and the instruction ends without a redirect | `pfl_t1` | the branch was not taken, or it is no branch (code changed, or two addresses share the entry) |
| passed, and a word of the instruction asks for another stream word | `pfl_t2` | the instruction is longer than the entry says: its words go on behind the jump |
| not passed, the head is the jump's last word, and the word behind it is asked for (in an operand clock, or by the dispatch of an indexed mode) | `pfl_t3` | the same; the word would never come, because piece B is not visible |
| passed, and a redirect to an odd address, or by exception processing | the compare | an odd target never equals a guess; a handler's address equals it only if the handler is at the guessed target, and then the queue holds the handler's words, which is as right |

A redirect by an instruction **before** the jump (and any redirect while
a jump is recorded but not passed) empties the queue as today and forgets
the recorded jump.

After `pfl_t2` and `pfl_t3` the first long word fetched is not looked up
(`nopred`): the instruction is in the middle of its words, and the same
entry would give the same wrong guess. After `pfl_t1` and a failed
compare the refill starts behind the instruction or at its target, which
is another place, and the entry's counter has gone down; progress is
certain in each case because an entry that guesses wrong twice no longer
predicts.

**Two at a time.** One jump can be recorded and waiting to be passed while
the one before it has been passed and waits for its branch. A table hit
for a long word that arrives while a jump is still recorded (`dhit`) is
not recorded at once: the lookup registers hold their values, nothing more
is fetched (`dh`), and it becomes the recorded jump in the clock after the
one before it has been passed (`dprom`). That is what makes a loop of two
or three words predict itself round after round.

### 22.7 Why this is safe: stores, the memory map, the caches, exceptions, RTE

The words at a guessed target are fetched **earlier** than a core without
guesses would fetch them: before the jump, not after it. Anything that
can change what those addresses hold, and that the program does between
that fetch and the jump, must therefore end the guess. (The first version
of this session did not do that, and the adapter's test ROM found it: its
cache test writes an instruction and calls it at once.) While a jump is
recorded or passed, each of these makes every guess in the queue void
(`wnow`, kept in `wst` until the queue is emptied); a void guess never
comes true, so the branch's redirect is followed by a refill, which
fetches the words again:

| What | Why |
|---|---|
| a write on the data port, in every clock it is there | it may be a store into the target's words (self-modifying code, a loader), or a write to a register that changes the memory map (on the Amiga: the overlay bit, autoconfig, MapROM); the core cannot tell which |
| the RESET instruction's output | it changes the memory map too (the overlay comes back). `reset ; jmp (a0)` is how the Amiga restarts |
| a change of the supervisor bit | it is part of every fetch's address (`i_super`). The core fetches again behind a MOVE to SR by a redirect of its own; that redirect is guessed like any other, so its guess must not come true |
| a redirect by exception processing | never a right guess |

What the memory system has to do is what the adapter does already
(`docs/ADAPTER_SPEC.md`, "what a fetch sees after a write"): a fetch whose
address appears after the clock in which a write was asked for gets the
new contents. So only fetches made before the write can be stale, and
those belong to a jump that is recorded or passed while the write is on
the port. One more case follows from the same rule: the fetch that is on
its way when the queue is emptied for a void guess was asked for before
the write, and if the refill starts at the same address the request
would simply go on. Its answer is not taken (`fdrop`); the next fetch is
asked for behind the write.

With these rules a program sees what it would see without the predictor,
whatever it stores and wherever: the words in the queue behind a jump are
never older than a core without guesses would have them. The sequential
prefetch is as it was (up to two long words ahead, as on a 68020).

**The price, and the faster variant.** A loop with a store in front of its
branch loses its guess every round, and a void guess costs two clocks
more than no guess. `PRED_WCMP` = 1 lets a write end a guess only if it
can touch the words fetched at the target: at a target T those are at
most the long words T, T + 4 and T + 8, and a write may begin three bytes
below its last byte, so with 16-byte blocks it is the target's block, the
one below and the one above (address bits 23 to 4 are compared; RESET and
the mode end a guess as before). That is exact for stores into code, and
**not** for a write that changes the memory map just in front of a jump
that has been there before: the directed test's case 10 fails with it, as
it must. It is not the default. To have its speed and be exact, the
adapter would have to tell the core when the map changes (it knows: it
clears its own instruction cache then), which is an addition to the
interface; or the core could fetch the target again at once when a store
has made a guess void, instead of waiting for the branch. Both are open
(the numbers are in `docs/PIPELINE_STUDY.md` section 9).

The rest:

- **Code that changes under the table** (self-modifying code, code loaded
  over old code). The table may say anything about a place whose code has
  changed. Whatever it says, the instruction that is really there
  executes, from the words the fetch delivered for the straight stream,
  and decides itself where the stream goes; a remembered target is only
  ever compared with that.
- **CACR and cache flushes.** The table is not a cache of code: it holds
  no instruction words. Clearing or disabling the instruction cache needs
  no action here, and none is taken.
- **Exceptions, interrupts, trace.** They redirect through exception
  processing, which is never predicted, never makes a guess right and
  never trains the table or the return stack. If one arrives while a jump
  is recorded, the queue is emptied as at any redirect. An interrupt or a
  trace is taken between instructions, and the head behind a passed jump
  is not an instruction until the compare has said so.
- **RTE** is not predicted and does not train. It leaves the return stack
  alone, so a handler does not disturb the stack of the program it
  interrupted (calls inside the handler push and pop in pairs; if they do
  not, guesses go wrong until the stack is in step again).
- **Bus errors of the fetch.** A bus error on a long word fetched while a
  jump is recorded or passed is not the stream's fetch fault. It is kept
  aside (`bbad`): nothing more is fetched, and the compare is made to
  fail. The refill then fetches the same address as the stream's own, and
  if the stream really goes there the bus error comes again and is taken
  as always.
- **Reset.** The table is distributed RAM and is not cleared by reset; the
  jump records, the return stack's pointer and the flags are. A stale
  entry is a wrong guess at worst. (In simulation the table starts as
  zeros.)
- **Places where nothing may be fetched ahead.** Two ranges of addresses
  can be named by parameters (mask and value over address bits 31 to 16).
  Three rules keep the predictor out of such a range. A redirect into it
  does not train the table. A return address in it is marked on the
  return stack and not used. And a long word fetched from it finds no
  entry: the tag is 11 bits, so an entry learnt 128 KB away (or a multiple)
  would fit a long word of the range, the guess would be wrong, and the
  words behind it would be fetched a second time. So no guess has a
  target in the range, none is made on code in it, and no word of it is
  fetched before the program goes to it or twice because of a guess. The adapter names the ROM space, `$F80000` -
  `$FFFFFF` and `$E00000` - `$E7FFFF`, because a device in the Kickstart
  socket may count the reads (`docs/ADAPTER_SPEC.md` section 8.1, W-1).
  The price: code in the ROM space is never guessed, also when MapROM has
  put it into the SDRAM, since the core does not know the map.
- **What the bus sees.** Fetches at predicted targets. A target in the
  table is always an address the program jumped to before, so the fetch
  reads what was code then: memory. This is the same kind of read as the
  prefetch behind a taken branch, which the core has always done. A
  memory system in which a mere read does something (clears a flag,
  switches a bank) at an address that has been executed is not supported
  with the predictor on; the Amiga has none.

### 22.8 What it costs when it guesses, in clocks

| Case | Idle clocks after the branch's ALU clock |
|---|---|
| no prediction, branch taken | 6 to 7 (as before) |
| predicted, right | 1, or 2 when the head register did not hold the target's first word yet (0 for DBcc) |
| predicted, other target, or the guess made void by a store | 8 to 9 |
| predicted taken, not taken | 7 to 8 (was 0) |
| not predicted, not taken | 0 |

What is left on the table, for later: a PC-relative branch's target is
known in its operand clock, so its compare could be made a clock earlier
and the last idle clock would go; a return could take the stack's top
when a guess is on its way too, if the stack were kept at the fetch as
well as in execute; and a bigger table (measured: `docs/PIPELINE_STUDY.md`
section 9).

## 23. State after A20's session S3: the 68030 personality

Session S3 of `docs/MMU_SPEC.md` section 16 (22 December 2026, branch `a20-s3`). The core is a 68030 when it
is built with the define `CR68030`; without it the preprocessed source is token for token the 68020 of
section 22. This section says how the 68030's part works; the port is in `docs/INTERFACE.md` ("The 68030
build"), the numbers are in the log.

### 23.1 What the define selects

- **The micro-code.** `tools/ucode/ucode.py` writes four sets of ROM files: the two of the 68020 (unchanged,
  byte for byte) and `_030`, `_030_fpu`. In the 68030's sets the entry row of `$F000` to `$F03F` is no
  longer the line F trap, and the second flow bank (which the 68020 has only with the FPU) exists in both,
  with a block of 26 words at entry 992 for the MMU instructions. Text that exists only for the 68030 is
  written with the macro `` `SM() `` in the core; `` `CR_BANK2 `` is "the FPU or the 68030".
- **CACR** keeps bits 4, 8, 9, 12 and 13 beside the 68020's two and gives the two data cache pulses.
- **Coprocessor number 0.** `$F000` to `$F03F` are privileged: in user state they take vector 8, before the
  command word is looked at (the chip's group X). Every other word of line F is as on the 68020 (the FPU's
  number 1 if it is built, vector 11 otherwise), and the save and restore forms of numbers without a
  coprocessor follow the rule the chip showed (privileged when their mode is valid), which the core had
  already.

### 23.2 The four instructions

The first word's routine is the one of every instruction with an extension word: it loads the command word.
In the ALU clock of that first word the command word is checked against the list of `MMU_SPEC.md` section 3
(`pm_ok`: the same test as the model's): a word not in the list, or a mode the form does not allow, takes
the line F trap (vector 11) with the instruction's own address. PFLUSHA and PFLUSH by function code alone do
not have an address: they go straight to the flow (and do not consume extension words of the mode field,
which they ignore). Every other form runs the ordinary routine of its control mode, which leaves the address
in the address register of the data port and returns to the block's entry `pm_code`:

| `pm_code` | Form | What the flow does |
|---|---|---|
| 0, 1 | PMOVE memory to TC, TT0, TT1 (32 bits), to CRP, SRP (64) | one or two long reads, shifted into `mmu_wdata`; the command; wait; configuration exception if refused; refill |
| 2 | PMOVE memory to MMUSR | one word read; the command; wait; refill (the same path as the other registers) |
| 3, 4, 5 | PMOVE register to memory | one or two long writes, or a word write, of `mmu_rdata` |
| 6 | PFLUSH, PLOAD, PTEST | the function code from the word, a data register, SFC or DFC; the command; wait; for PTEST with an address register, `mmu_daddr` into it; refill but for PTEST |

A few of the micro-code's codes mean something else while an MMU instruction runs (`pm_on`): the divider's
"high word" special shifts a read into `mmu_wdata`, the two function code specials start the command and
take the function code, three conditions read `mmu_cfg`, "not answered yet" and "not PTEST", and the
register field of the extension word is PTEST's address register. They cost no new micro-word fields.

The core begins no bus cycle between `mmu_go` and `mmu_done`. The refill is the redirect every change of
flow uses, to the next instruction's address.

### 23.3 The configuration exception

Vector 56 with frame format `$2`: the stacked program counter is the next instruction's, the address field
is the PMOVE's own. It is taken after the register was loaded (the block has cleared E), from the flow, by
the micro-code's vector step with a number it has only for this line.

### 23.4 Choices where the specification leaves room

- **Trace.** With T0 set, the refill after PMOVE to a register, PFLUSH and PLOAD counts as a change of flow
  (it is one in this core). A traced PMOVE that takes the configuration exception: the trace exception is
  processed at once behind it, as for every exception of an instruction that ended (so its handler runs
  first).
- **MULU.L and DIVU.L rows** use the wider mode class of the FPU build in every 68030 build (an address
  register is refused by the table, the result is the same).
- **The frames' version** (the 68030's short and long bus error frames, `MMU_SPEC.md` section 10) is session
  S6's; in S3 a bus error makes the 68020's frames.
- **The stub** (`rtl/cr_mmu_stub.v`) answers two clocks after `mmu_go`: its check of TC (a sum of six fields
  and a compare) has a clock of its own, because with one clock it was the build's worst path (11.43 ns).
  The block of S4 takes its place at the same port in S5; in `b64_top` the stub stands outside the core.

### 23.5 What tests it

`make -C tb CPU=030 ref opmap directed smoke` (the 68020's regressions on the core as a 68030; the three
places where they differ are written in `tb/mmu_rx/ref030.py`, `tb/opmap_check.py --030` and
`tests/directed/exc.s`); `make -C tb mmu-rx` (the chip's groups R and X as one program, and 14 cases of our
own for what the chip's lines cannot show with a stub); `make -C tb kick CPU=030` (a Kickstart on the core
in a small model of an Amiga, `tb/kick/tb_kick.cpp`; the ROM is outside the repository).

## 24. State after A20's session S5: the MMU block in the design

Session S5 of `docs/MMU_SPEC.md` section 16 (22 December 2026, branch `a20-s5`). What is said here is only
with `CR68030`; without it the core's and the top level's source is, as the preprocessor gives it, that of
the 68020 (checked against commit 4f0cd93 for seven define sets). The numbers are in the log.

### 24.1 Where the block sits

`rtl/adapter/b64_top.v` has `cr030_mmu` (the glue with `cr_mmu` inside) between the core's two ports and the
adapter's. The adapter is not changed. With TC's E clear both ports pass through the block in the same clock.
`rtl/mmu/cr68030.v` is the same pair for the core's benches.

### 24.2 What the core does for the block

- **`i_spec`** marks a fetch that is the branch predictor's guess. A guess the block refuses (its page has no
  entry in the translation cache) comes back as a bus error and is dropped with the guess; if the guess was
  right the core asks again (`spq`, `spx`) and the block searches the tables then.
- **`i_ok`, `i_flt`**: the fetch's answer is the adapter's own `i_ack`, valid only when the block says it
  belongs to the address the core shows, or the block's own fault.
- **`d_part`**: a data fault in the second part of an access over the end of a page moves the address in the
  frame on by the bytes done and shrinks the size.
- **`mmu_aw`**: PTEST writes its address register only when the block says so. The flow's branch on bit 8
  of the command word is taken in the ALU clock from the registered select (`CS_EW8`), and that is where the
  block's word is joined in (and in the checker's copy, `COND_EW8`).
- A fault of the MMU is taken as today's bus error is: the long frame, the instruction run again by RTE.
  The frame's special status word is the core's, not yet the chip's (S6, S7), and a fault of a fetch of the
  exception's own first instruction is still a double fault.

### 24.3 Two rules the block's delay made necessary

Both come from the core running on while a write waits for its acknowledge, which the adapter was built
around; with the block an access reaches the adapter three clocks, or a table search, after the core asked.

- **The interrupt level** is hidden from the core from the clock it asks for a data access until the block
  shows that access to the adapter (`ipl_blk` in `b64_top.v`); from there the adapter's own hiding goes on
  (`MMU_SPEC.md` 11.5).
- **A fetch does not start in the block while a write of the core is in the block** and has not been shown
  to the adapter (`d_wpend` in `cr_mmu.v`; `MMU_SPEC.md` 12.3).

### 24.4 Timing

The translation cache's memory has an output register (a look-up is three clocks), a command's value has a
register in the glue, and the adapter's fetch answer goes to the core beside the block. The block is not
kept as a unit of its own in synthesis (`keep_hierarchy` only on the core, as before).

### 24.5 After session S5b: the function code in the translation cache's index (O-180)

Session S5b (23 December 2026, branch `a20-s5b`). Only `rtl/mmu/cr_mmu.v` changed.

- **The index** of the translation cache is the 9 address bits above the page offset with the top bit
  flipped by function code bit 2 and the next by function code bit 0 (one exclusive-or at the end of
  `tlb_ix`). A page's code and data, and its user and supervisor accesses, have entries of their own: four
  places for one page. Function codes that differ only in bit 1 share a place and replace each other, as
  before.
- **PFLUSH with an address** walks the page's four places with a counter of its own (`fx`, exclusive-ored
  into the two top index bits of the look and of the write), one look of four clocks each, and clears an
  entry when the page is the same and the entry's function code is the command's under the mask (`gM`, a
  registered part beside the others). It removes exactly what the chip removes.
- **Why a counter and not the function code register:** the first form counted the places by changing the
  held function code (`wfc`). That put logic in front of the registers a search starts from, on the path
  from the core's supervisor bit, and two of eight placements without the FPU had only 0.10 and 0.11 ns of
  margin (11.65 and 11.64 ns).
  With `fx` the search's registers have S5's logic.

## 25. State after A20's session S6: the frames and the stream

Session S6 of `docs/MMU_SPEC.md` section 16 (23 December 2026, branch `a20-s6`). Everything here is inside
`CR68030`; the 68020's source as the preprocessor gives it and its ROM images are the bytes they were. What a
frame holds and what RTE does with it is `MMU_SPEC.md` 9.2, 9.3, 9.5 and 10.10; this section says where it
is in `rtl/cr68020.v` ("stream record", behind the queue's slot logic).

### 25.1 The ring

`rwe` and `rwo` are two memories of eight words (the even and the odd places of a ring of sixteen); `wix` is
the next place. A write stage of one clock (`s_a`, `s_b`, `s_w`, `s_n`) takes the one or two words the queue
gives up in a clock (`take`). At an instruction's start (`ld_disp`) `wix` is moved to a place of the kind of
the instruction's address (bit 1), so the ring's pairs are the stream's long words. `nw` counts the
instruction's words. When a fault is taken (`flt_r`) the word in IRD and the queue's next word are written to
the pair behind the instruction's words, and three flip-flops keep what the queue held: `rc_q`, `rb_q`
(an image is not held) and `fb_q`.

### 25.2 The frame

The frame's flow reads the ring through the data path's `RPC` leg, counted by `fq`: first the data output
buffer, then six pairs, then the pair of images. FMTVEC with `k` = 12 gives the version word and with `k` = 13
the offset of a fetch fault's address from the stream pointer (0 or 2, by `rc_q`). The micro-words are
`bf_s0` to `bf_s2`, `bfx_f`, `bfx_r0` to `bfx_r5` and `bf_i` (the 68030's flow bank only).

### 25.3 RTE

The special function BF with a count in `k` tells the core which of the frame's fields is on the data bus:
1 the special status word (`rrc`, `rrb`, and `rm0`: a read-modify-write read marked as done), 8 the version
word (`nwl`, `pdl`, `roff`), 16 one of the record's six long words (into the ring; from the first of these a
bus error halts), 24 the PC, 32 the images (`rn`, the count of words the record gives, is formed here and the
replay is armed), 4 the fault address for the read that is given the buffer (`SUBA`: the operand's own address
when bytes were done), 2 the data input buffer. `rmd` sends the flow to the stage B address − 2.

### 25.4 The replay

At RTE's jump `rp_on` is set when the record holds words and the target's kind of address fits the ring's
place. While it is set the instruction port's data is the ring's pair (`rpair`) and its bus error is not
seen; the requests go out as always. `rhalf` (one word left, and the fetch is for a long word's first word)
takes the first word and makes the fetcher ask for the same long word again as if it had jumped to its second
word. That request is made, like every request, only when both slots of the pair are free, so the first word
has left the queue by then. The branch predictor makes no guess while `rp_on`. Any other emptying of the queue,
and any fault taken, ends the replay.

### 25.5 What else changed

- `d_pdata[31:8]`, a new input: the bytes of a page-crossing read already done (`docs/INTERFACE.md`). The
  block had the output since S5.
- CAS2's flow as a 68030 takes its second extension word before its first read (`c2_0` to `c2_11`;
  `MMU_SPEC.md` 10.10): two micro-words and two clocks more than the 68020's.
- `rtl/mmu/cr030_mmu.v`: the command's fields go to the block through a register (O-183). No clock is added:
  the request has always come two clocks after `mmu_go`.
- The flow words of the 68030's bank: 992 used without the FPU and 996 with it (highest address 1,006 of
  1,024); the 68020's two sets are 960 and 964 as before. A long frame's flow writes ten more fields than S5b's
  (the stage B address, the data input buffer, a fetch fault's address, six long words of the record, the
  version word's low bits) and RTE's reads six more long words and the images: a fault and its return take
  that many bus cycles more. No load of the profiler takes a fault.

## 26. State after A20's session S7: the record's other half

Session S7 of `docs/MMU_SPEC.md` section 16 (24 December 2026, branch `a20-s7`). Everything here is inside
`CR68030`; the 68020's source as the preprocessor gives it and its ROM images are the bytes they were
(`tb/pp020.sh`). What a frame holds and what RTE does with it is `MMU_SPEC.md` 9.2 and 10.11; this section says
where it is in `rtl/cr68020.v` ("the record's other half", behind the stream record) and in
`tools/ucode/ucode.py`.

### 26.1 The ring's output (O-192)

`rpair`, the pair of ring words that the frame and the replay read, is a register of 32 flip-flops loaded
every clock with the pair at `rra`. The ring's read is no part of the fetch path any more. The read address is
known a clock before the pair is used, so no clock is lost.

### 26.2 Counts and values

`na` (6 bits) counts every `bus_go` of an instruction, `nv` (3 bits) the values. `rval` is a distributed RAM of
eight long words; its write data is always `din`: one clock after a read that was really made (`vwq`), at RTE's
reads of the frame's values, and at RTE's read of the data input buffer when the frame says that a read is done
(`rap`). Its registered output `rvq` is the replay's value and the value the frame's flow writes. `rleft`
counts what is still to be answered from the record; `rep` says that the access now starting is one of them.
`rec_ok` says that the fault that was taken is not one of an exception's own flow; with `fmid` (the instruction
has begun) the frame gets the counts, else 0.

### 26.3 The replay at the data port

A read with `rep` takes the path of the 68020's single substituted read (`d_hold`, `d_hold2`) without its
address compare and gets `rvq`; a write with `rep` makes no request and does not set `pbusy`. The macros
`HOLDC`, `NREQ`, `PBSY`, `SUBHIT` and `SUBD` keep the 68020's text as it was.

### 26.4 The frame and RTE

`fq` (4 bits) is the place in the frame for the fault's flow and for RTE alike: 0 the data output buffer, 1 to
4 the values 0 to 3, 5 to 10 the six long words of the stream, 11 and 12 the values 4 and 5, 13 the images.
The frame's flow is a loop of one micro-word for the long words behind +`$38` (`bfx_l`, ended by `fq` = 12
through the condition MMEMPTY, which means that only while a frame is written). The flags word is XSTAT's upper
half with the version word (`flg_f`), the list's mask the upper half of the long word with the special status
word (`msk_f`). RTE's flow reads the same long words (`rab_v0` to `rab_v5`, `rab_e0` to `rab_e2`, `rab_o0`,
`rab_o1`) and the special function BF tells the core what is on the data bus: `k` = 1 the status word and the
mask, 8 the flags and the version word, 2 the data input buffer, 16 a long word of the record.
The codes of the instruction's start (`cc0`, taken one clock after `ld_disp`) are put back by hardware when
RTE loads the SR from a long frame.

### 26.5 The register lists

A word with BF and `k` = 40 in the flows of MOVEM from memory (`mmr0`) and of FMOVEM from memory (`fm_i1`)
sets `lmode` and keeps the count at that moment (`lb`). MMNEXT in `lmode` puts `na` and `nv` back to `lb` and
sets `lin` (a register of the list is done). RTE of a frame with the list bit sets `larm`, which becomes `lfix`
at the instruction's start: the instruction's own loads of the mask are held off, the flows' test of an empty
mask is true once, and the flow takes its address from T2, where RTE has put the fault address less the bytes
of the register in progress (`rab_cl`; FMTVEC with `k` = 14 gives that number, `lcon`).

### 26.6 Trace

`evt_tr` keeps `tp` when an event is taken; a fault taken for an instruction that is over (`evx`) with it sets
`tpf`, and `ipc` is then not moved to the next instruction (`EVXI`), so the frame's other address is the traced
instruction's. RTE sets `tp` and `t4v` when the frame has the bit and the loaded SR has T1 or T0; the trace
flow then takes the instruction address from T4 (`trc0` by the condition RFAB, `exc2t`, `e2t`).

### 26.7 Size

Measured on the build with the IDE board and the FPU: 514 cells more than the same source without the record's
other half (23,563 against 23,049; 425 on the source two lines before the end, so about 90 of it are the
mapper's), of which eight are the cells of the value memory. The estimate made before
building (O-193) was 170 to 230 cells; it left out the multiplexers that the frame's new fields and the
replay's value put into the data paths (`dout`, the value given to `din`, XSTAT, the mask's load).

### 26.8 Two flags that had to be put right

- `evt_tr` (a trace exception was due at the last event) is cleared at every instruction's start. It kept its
  value otherwise, and a later fault at a boundary could be marked "trace pending".
- `aej` (a jump to an odd address: the instruction starts no more bus cycles) is cleared by the fault that
  follows it. That clearing sits in the branch of the queue's block that a flush does not take, and a jump that
  went past a remembered entry of its own (`rkeep`) with a wrong guess has the flush (`pflush`) and the fault
  (`flt_r`) in one clock: the flag stayed up through the fault's flow, whose writes and vector read were then
  not made, and S7's loop over the frame never counted to its end. In the 68030 build the flush's branch
  clears it too. The 68020 build was left as it was in S7 (question O-205) **and has the same line since
  26 December 2026** (session S8, second part): the line is no longer inside `CR68030`. Its test is
  `tests/directed/aej.s` in `make -C tb directed` (five cases: JMP at both word positions, more rounds, JSR,
  and the plain case without the jump memory), which never ended on the 68020 before and equals its
  hand-written log on both processors now. No clock of the 68020 moves: the flag is only cleared earlier in
  a clock in which a fault is taken.

### 26.9 What the record made dead

The address a completed read was found by (`sub_a`, `sub_eq`, and the 68030's form of `SUBA` for a read over a
page's end) is not used in the 68030 build since the replay answers by the place in the record (`SUBHIT` is
`d_hold2` alone). The text is still there; synthesis removes it. `pdl`, the bytes done, is still used: a list
goes on at the register's own address (`lcon`).

## 27. State after A20's session S8, first part: the fetch request, NOP, the checks

Session S8 of `docs/MMU_SPEC.md` section 16, its first part (24 December 2026, branch `a20-s8`): what does not
depend on the 68000 bus timing. Everything is inside `CR68030`; the 68020's source as the preprocessor gives it
and its four ROM images are the bytes they were (`tb/pp020.sh`).

### 27.1 The fetch request with the port's answer last (O-204)

The request register `freq` is loaded in the 68020 build from one equation that has the port's answer
(`I_ACK`, `I_BERR`) at its start: the answer decides whether a long word goes into the queue, that decides the
queue's free places, and they decide whether the next long word is asked for. In the 68030 build the answer is
the block's (its registered "ok" and its fault with the adapter's acknowledge), and that path was the one that
missed in S7.

In the 68030 build `freq` is loaded from `fq_nx`, which is built the other way round. Three values are worked
out from flip-flops only:

| Value | When it is the next request | From |
|---|---|---|
| `fq_n` | no answer in this clock, or an answer nobody waits for | the queue's places as they are (`fq_f0`) |
| `fq_k` | an answer that is taken | the places as they will be with the long word in (`fq_f1`; `fq_f0` when the replay's record ends with a long word's first word and the same long word is asked for again, `rhalf`), and not when the word is a jump the stream follows (`hpre & jv`) |
| `fq_e` | an answer that is a bus error | as `fq_k` while a replay runs (the word comes from the record); otherwise the places as they are, and only for the sequential stream (`spx`) |

`fq_p` says whether an answer in this clock is one the core waits for (`freq & farm & ~fdrop`); `fq_c` is what
all three need (fetching is on, no fault is being taken, the stream is not held). The port's four signals then
choose: `(i_ack & i_ok) | i_flt` between `fq_n` and the other two, `(i_berr & i_ok) | i_flt` between `fq_k` and
`fq_e`. The answer enters two levels of logic in front of the register, where it entered six.

**The value is the old equation's in every clock.** Under `` `ifndef SYNTHESIS `` the 68020's equation is
written out again as `fq_20`, and the bench stops with a message in the clock where `fq_nx` differs. Every
simulation of the 68030 build runs with that check. So no request is ever shown that the 68020's equation would
not show, and no clock count changes. The other form (ask whenever the registered state allows and take the
request back a clock later) was not built because of what it does outside the core: `b64_icache.v` takes a
request as new in the first clock in which it sees one without an answer, so a withdrawn request starts a
look-up or a bus cycle of the Amiga's that nobody waits for, in the commonest case (the queue is full when the
long word arrives) and with translation off too.

Cost: 79 cells in the build with the FPU, 130 without (23,642 and 17,653). Timing: `MMU_SPEC.md` 12.7.
Must-fail copies, each with one term wrong: `fq_next`, `fq_hold`, `fq_err`, `fq_spx`, `fq_pend`, `fq_rep`
(`tb/mmu30/mutants_s8.sh`: the directed programs `rc.s`, `fr.s` and `gw.s`) and `fq_half`
(`tb/restart/mutants030.sh`: the sweep). What notices them is the check above, which stops the run: the copies
show that the tests reach the states in which each term counts. `tb/mmu30/rc.s` part 12 was written for
`fq_pend` (an answer that is dropped and is a bus error: the request must stay up), which nothing reached.

### 27.2 NOP (O-200)

In the 68030's two ROM sets NOP's word has `mar='A'`. A micro-word that uses the data port's address register
waits while the port is busy (`fneed[3]`), so NOP waits for a write whose bus cycle is not over, and that
write's bus error is taken with NOP not yet run. Nothing is loaded: the register's enable is the bus field's,
which is NONE. One bit of one word changes in `from_030.hex` and `from_030_fpu.hex`; the 68020's sets are
untouched.

### 27.3 The reads of a flow, counted (O-203)

`tools/ucode/reads.py` (`make -C tb ucode-reads`): `MMU_SPEC.md` 10.12. It reads `ucode.py`'s ROM images and
needs nothing of the RTL at run time; its model of the sequencer names the lines of `rtl/cr68020.v` it was
taken from, and must be looked at again when the dispatch (`dispt`), the built-in first steps (`w1a`, `w1k`),
the address routines' entries (`eaddr`), the second bank (`fp_bank`) or the record's count (`cnt_on`, `lmode`)
change.

## 28. State after A20's session S9: the faster form of translation

Session S9 of `docs/MMU_SPEC.md` section 16 (24 December 2026, branch `a20-s9`), run before the rest of S8. What
is said here is only with `CR68030`; the 68020's source as the preprocessor gives it is the base's, the two
caches included. The specification is `MMU_SPEC.md` 12.5 (12.5.1 the estimate, 12.5.2 what was built); the
numbers are there and in the log.

### 28.1 The form: marks, not logical keys

The study's form gave the caches' recent lines logical keys. What is built keeps every key physical and adds
one bit to each recent line, the mark: the block has brought an access to this line and the access's page is
mapped onto itself. A request that is not translated yet is shown to the cache with the core's address
(`pd_req` for a read, `pi_req` for a fetch) and is answered only from a marked line of its own address space,
in the 68020's timing. The block's own look-up runs beside it and is dropped at the acknowledge. A page that
is mapped elsewhere is never marked, and its accesses take the simple form's way.

Why this and not logical keys: with 646 cells left, the logical form needed the two tightest compares of the
adapter rebuilt wider and a translated line address carried back into the look-ahead; the marks need neither,
and the systems the target set builds (`mmu.library`, WHDLoad) map nearly all memory onto itself.

### 28.2 Where the pieces are

- `rtl/mmu/cr_mmu.v`: the parameter `FAST` (bit 0 the reads, bit 1 the fetches; 0 is the simple form to the
  clock). `pd_req`, `pd_fl`, `pi_req`, `pi_en`, `pi_fl`, and `x_chg` as before. The fetch side's states are
  numbered so that bit 3 says "the adapter's fetch address is the block's register"; with it clear, or with
  TC's E clear, the address is the core's. `cw_q` (a write of the core stood at the data port in the clock
  before) and `nopk` (a command is being carried out) keep fetches from being shown untranslated where the
  instruction cache cannot see what is on its way.
  Since S9f `pi_fl` for a request of the block's own also needs the core's supervisor bit of the clock to be
  the bit the address was looked up with (section 31).
- `rtl/adapter/b64_dcache.v`: `rl_pk` (16 marks, flip-flops), two more bits of the recent-line table's entry
  for the address space, `pk_ok` beside the recent-line hit. A read shown with `pk` that finds no marked line
  ends in the check state with nothing asked of the SDRAM or the tag memory.
- `rtl/adapter/b64_icache.v`: `im_pk`, `im_sp` (the four recent lines), `in_pk`, `in_sp` (the line ahead).
  Which lines count in a clock (`im_q`, `in_q`) comes from registers: the block says a clock early, with
  `pi_en`, whether an untranslated request can stand in this clock, and such a request and one of the block's
  own never stand in the same clock. So the marks are beside the address compares and the two requests join
  last, where the core's request joins in the 68020 build.
- `rtl/adapter/b64_ports.v`, `b64_top.v`: wires, and `pk_clr` = `x_chg` or `map_chg`.

### 28.3 What the timing asked for

The first form of the fetch side missed on one placement of eight (11.89 ns): the core's fetch address went
through the compare into the marks, into the choice between the two kinds of request, and into the block's
state. Three changes of structure: a mark is set a clock late from registers (`im_hq`, `rn_f`, guarded by
`im_wq` against a line replaced in between); the per-line qualifiers come from `pi_en`; the mark of the line
ahead is taken from the clock before the acknowledge (`nx_pkp`), as that line's address is.

With the new logic off the worst paths, the final source's placements showed the block's table search (S4's
logic) as the worst path of every seed, and four of eight missed: the limit compare of a long descriptor
(`lim_ref`, a 15-bit carry chain) led through the verdict into the enables and the choice of three wide
registers that the search shares with everything else (the address register, the write-back value, the index
shifter). They are now loaded whatever the verdict is, in the state that judges a descriptor: their values are
used only where the verdict lets the search go on (a write-back asks with its own request; the next state
loads the address again). The verdict still decides the request, the write flag, the flags and the next state,
which are single flip-flops. No behaviour changes: the vectors, the traffic test and every must-fail copy of
the block are as before.

### 28.4 What tests it

`tb/adapter/rom/xlat.s` on the whole design (tables of its own with pages that are not mapped onto
themselves), with `tb/mmu30/mutants_s9.sh`; the block's traffic test with the caches' answers (`tb_mmu -p`),
with the `p_*` copies of `tb/mmu/mutants.py`. `MMU_SPEC.md` 13.2 and 13.4.

## 29. State after A20's session S9b: the data port's answers from registers (O-242), and the margin

Session S9b changed no behaviour of the 68030 build but one clock inside the core that nothing looks at. It took
three paths out of the way of the timing rule: the data port's answers into the core's data input register
(question O-242 of S9, recommendation (b), accepted by the owner), the table search's verdict, and a compare in
the flash loader. The numbers are in `MMU_SPEC.md` 12.7. Nothing here is in the 68020 build: every change is
inside `CR68030`, or in the MMU block.

### 29.1 The path

Since S5 the MMU block stood between the adapter's two answers of the data port and the core with a gate:
`cd_ack = ad_ack && !x_noack`, `cd_berr = (ad_berr && !x_walk) || x_dberr`. The adapter's answers are
registers in `b64_ports.v`, and the block's three flags are registers too, so the gate was one level. But
behind it the core makes "this access has ended" (`dacc`) and "it ended with a fault" (`dfault`), and those
went into the choice and the enable of the 32 bits of the data input register (`din`), which since S6 has a
second load: after a bus error on the second part of a read over a page's end it takes the bytes already
read. Six levels and 9 to 10 ns of wire, from flip-flops that sit in three modules. Which placement missed
was the placer's choice (S9: two of eight without the FPU, none with it).

### 29.2 First half: the gate in front of the register

`b64_ports.v` has two more registers in the 68030 build, `c_ack` and `c_berr`. They are loaded from the same
next-clock values as its `d_ack` and `d_berr` (`d_ack_nx`, and a `d_berr_nx` that S9b names), with the block's
gate taken in:

| Register | Loaded with |
|---|---|
| `c_ack` | `d_ack_nx && !g_nak` |
| `c_berr` | `(d_berr_nx && !g_walk) || g_fnx` |

- `g_nak` is the block's `x_noack` (output `cd_nak`): the adapter's acknowledge is not the core's (an access
  of a table search, or the first part of an access over a page's end).
- `g_walk` is the block's `x_walk` (it was an output already): a bus error now is the search's own.
- `g_fnx` is new (`cd_fnx`): the block says a clock ahead that its own bus error (`x_dberr`) will be up. It is
  the two places where `x_dberr` is set, written as a function of the state and of registers: the look-up
  that refuses (`S_DCHK`), and the end of a search for a data access that the new entry refuses (`W_FIN`).

The gate needs the flags of the clock of the answer and the registers are loaded a clock before it. That is
the same thing, because `x_noack` and `x_walk` change only in a clock in which the adapter has no answer
pending for the block's request (they are set when a search starts and cleared in its last state, both
without a request of the block out).

The core's `d_ack` and `d_berr` are these two registers. The block's gate is still there and is what the
core's own benches use (`rtl/mmu/cr68030.v` has no ports module). In the whole design it drives nothing in
synthesis; in simulation `b64_top.v` compares the two pairs in every clock and stops the run in the clock
they differ, and `cr_mmu.v` compares `cd_fnx`, a clock late, with `x_dberr`.

### 29.3 Second half: the late load

In the core, the load of the bytes already read moved by one clock, behind a flip-flop of its own:

| Before | Now |
|---|---|
| in the clock of the bus error: `if (dacc & dfault & ~d_we & (d_part != 0)) din <= {d_pdata, 8'd0}` | in the clock of the bus error: `dfl_q <= dacc & dfault & ~d_we & (d_part != 0)`; in the next: `if (dfl_q) din <= {d_pdata, 8'd0}` |

So the bus error is no longer part of the choice of the register's value; it still enables the ordinary load
(a read's data), which is its one remaining load term.

Why the one clock is free: the register is looked at by the microcode, by the bus fault record and by the
frame's writes. In the clock after a bus error of a read the read's data is not valid (`din_v` is low, so no
word that waits for it runs), the port is closed (`df_p`), and the fault is taken two clocks after the bus
error at the earliest; the frame is written after that. The block holds `d_pdata` from the end of the first
part until the next access over a page's end. In simulation the core keeps a copy of the register loaded the
old way (`din_o`): the two must be equal in every clock but the one of the late load, and in that clock no
microcode word may act, no access may start or end, the fault may not be taken and nothing may go into the
record. Either stops the run. No load of the five moves by a clock (`MMU_SPEC.md` 12.7).

### 29.4 The margin: two verdicts of the search, and the flash loader

With that path gone the placements showed two others.

**The table search** (S4's logic; five of eight placements without the FPU, 12.08 ns the worst): in the state
that judges a descriptor (`W_DESC`) the next state and the write-back's request waited for "this is the last
level" (`islast`: from TC's four index fields through the count of levels and a compare with the level's
number, or from FCL) and for the limit compare of a long descriptor (`lim_ref`). Both now come from registers
(`islast_q`, `lim_q`) that follow the two wires in every clock. Their operands stand at least a clock before
`W_DESC`: the level's number and FCL change only in `W_ROOT` and `W_DESC`, and an address state and a read
come before the next `W_DESC`; a long descriptor's first word and the index are loaded before the second word
is asked for. A short descriptor has no limit, so `lim_q` is used only with `plong`. `W_ROOT` judges the root
pointer a clock after the index is loaded and keeps the compare itself. A check in simulation compares both
registers with the wires in every `W_DESC`.

**The flash loader** (`b64_flash.v`, row A12's; the worst path of the full build on one placement, 11.57 and
11.64 ns): it compares the last four bytes read with a word in the clock the last bit comes in (twice with
"LIV2", once with "LIDE"), and the result went through the state into several registers. The shift register
changes in one clock of four. In the 68030 build the compare of its 31 bits that are already there is made in
a register a clock ahead (`e_liv2`, `e_lide`), and only the incoming bit is compared in the clock itself. The
68020 build's text of the loader is as it was (`ifdef CR68030`): the tester's files are built from it.

### 29.5 What tests it

- `tb/adapter/rom/xlat.s` group 7 (the whole design, translating): the block's own bus error at a search's
  end and from an entry, a write to a write-protected page, a long read over a page's end whose second part
  faults (the frame's data input buffer holds the two bytes already read), the same read with both pages
  valid, and a table whose address the Amiga answers with a bus error (the search's own bus error must not
  reach the core as one of its own: one bus error is counted, not two). Then a fetch's bus error, which is
  not the data port's: a jump to an address the Amiga answers with a bus error, and words fetched ahead of the
  program from such a page while a read of a CIA register waits for the bus (the copy that takes any owner's
  bus error for the data port's was noticed by no run before this last check was written).
- `tb/mmu30/mutants_s9b.sh`: twelve copies (the ports' two registers, the block's three gates, the core's
  late load, the flash loader's compares). `tb/mmu/mutants.py`: `x_islast_prev_level`, `x_lim_before_word`.
- The checks in simulation of 29.2 to 29.4 are in every bench that builds these files, so every test of the
  regression runs with them.

## 30. State after A20's session S9c: the root pointer's limit from a register (O-251, form b)

Session S9c (25 December 2026, branch `a20-s9c`) changed no behaviour and no clock. It took one path of the
table search out of the way of the timing rule: the root pointer's limit compare in the search's first judging
state, which S9b's `FAST` 1 trial had shown (five of eight placements of the full build missed on it). Only
`rtl/mmu/cr_mmu.v` changed. The numbers are in `MMU_SPEC.md` 12.7.

### 30.1 The path

`W_ROOT` judged the root pointer in the clock after the first index was loaded: the index register (`idxr`) and
the root's first word (`d0`) went through the 15-bit compare of rule L (`lim_ref`) into the search's flags, its
next state, and the enables of the registers that go on to the first table (`idx`, `sh`, `pos`, `lvl`, `nx`).
S9b gave `W_DESC` registered verdicts and left `W_ROOT` its compare, because the index is loaded only a clock
before. Its own trial, the compare made on the index on its way into the register, put the shared shifter in
front of the compare and was no shorter.

### 30.2 What is built

The search needs three clocks before `W_ROOT` (`W_INIT`, `W_IS`, `W_PRE`) because the one shared shifter makes
the first index in two steps. In those clocks its operands do not change: the logical address (`wla`), the
function code, TC and the two root pointers are loaded only in `S_IDLE` and `S_DOWN`. So the block makes the
first index a second time, straight from the logical address:

| Register | Loaded in every clock with | Is the search's own from |
|---|---|---|
| `ridx_q` (15 bits) | the first index by a shifter of its own (`rsx`) | `W_IS` |
| `rlim_q` | rule L on `ridx_q` and `d0` | `W_PRE` (`d0` is the root's first word from `W_IS`) |

`W_ROOT` takes `rlim_q` where it took `lim_ref`, in both of its places (a root of type page, and a root that
leads to a table without FCL). Everything else in `W_ROOT` is as it was: the index that goes on to the first
table is still `idxr` from the shared shifter. The verdict stands a clock before it is looked at, so there is
one clock to spare.

**The shifter.** The first index is TIA bits of the logical address below the IS bits that are ignored: its
lowest bit is the address's bit 32 - IS - TIA. `rsx` is the address shifted right by that amount (the low five
bits of 0 - (IS + TIA)), one step for each bit of the amount (16, 8, 4, 2, 1), each step only as wide as the 15
wanted bits need, and then the bits above TIA taken away. Written as the two plain shifts of `W_IS` and `W_PRE`
(`({15'd0, wla << IS} << TIA)[46:32]`) the mapper built about 480 cells of it in the block; this form is about
200 (the block alone: 2,846 lookup tables before, 3,045 after, 16 flip-flops more). The estimate of O-251 was
about a hundred.

### 30.3 What shows that no clock moves

- In simulation, in every clock of `W_ROOT`: `ridx_q` must be `idxr` and `rlim_q` must be `lim_ref`, the compare
  as it was made before. The run stops in the clock they differ.
- In simulation, in every clock at all: `rsx` must be what the two plain shifts give from the same address and
  TC. And once, for every address and every IS and TIA: the two forms were given to Yosys's SAT prover as a
  miter (`sat -prove`), which found no input on which they differ (the opposite claim fails, as it must).
- The states, their order and every port signal are the same text as before; the checks are in every bench that
  builds the block, so every test of the regression runs with them.

### 30.4 What tests it

`tb/mmu/mutants.py` has ten copies for the new rules: the shifter without IS (`x_ridx_no_is`), with TIB for
TIA (`x_ridx_second_field`), with one step of the wrong width (`x_ridx_step_of_8`) and without the mask above
TIA (`x_ridx_no_mask`); the index's copy loaded before the address is (`x_ridx_before_address`); the compare
made on the shared index register, which is a clock too late (`x_rlim_shared_index`); the verdict loaded before
the root's word is there (`x_rlim_before_root`); rule L with its upper limit left out (`x_rlim_lower_only`);
and `W_ROOT` taking `W_DESC`'s register in either of its two places (`x_root_table_descriptor_verdict`,
`x_root_page_descriptor_verdict`). The first eight stop the bench on the checks of 30.3. The last two leave the
new registers right, so the checks say nothing, and the vectors notice them by themselves (46 and 20 blocks
fail). The three older copies of the root's limit (`root_limit`, `rootpage_limit`, `rootpage_limit_fcl`) now
change the register's use in `W_ROOT`, and are noticed by the vectors as before.

`syn/a20/build.sh` takes `FAST=1` (the block's parameter, set with `chparam` on `cr030_mmu`), so that the way
back from step B is a build setting and not an edit.

## 31. State after A20's session S9f: a mark's address space is its translation's (O-280)

One line of `rtl/mmu/cr_mmu.v` changed. This section says what the fault was and why the line is enough.

### 31.1 The fault

The instruction cache keeps, for each line it marks, the address space the mark is for: the supervisor bit
(section 28). It takes that bit from the instruction port (`i_super`), in the same clock in which it takes
the block's leave to mark (`pi_fl`, the cache's `i_pkf`). The port's bit is the core's status register bit
of that clock. The block's own request (its states `I_CHK` and `I_OWN`, bit 3 of the state) is for the
address in the block's register, translated with the bit the block took when the core's request came
(`il_super`). When the core's bit changes while that request stands (MOVE to SR and the like, RTE, an
exception), the block drops the request in the next clock, because a change of the bit is a change of the
fetch (section 22.7). In the one clock in between the request still stood with the leave, beside the new
bit: the cache marked the line for the new space from the old space's translation. Where one state's tables
map a page onto itself and the other's do not, the new state's later fetches of that line were then answered
untranslated from the wrong physical page.

### 31.2 The repair

`pi_fl` for a request of the block's own is given only while `ci_super == il_super`. In the clock of the
change the leave is absent, so no place of the cache can make a mark with the new bit. The cache has four
places that make a mark (its recent lines, a line it adds to them, the line ahead, the line it fills), and
each takes the leave and the space in one clock, so the term covers all four. A request of the core's own
shown untranslated (bit 3 clear) needs no term: it asks, it does not tell, and the cache answers it only from
a mark of the port's own space. The supervisor bit on the port is still the core's in every clock; the other
form (the block's own request carrying `il_super`) was built beside this one, placed and taken back by the
timing rule (S9f's log entry). `FAST` 1 makes no fetch marks and is the same logic as before.

What it costs in clocks: nothing where the bit does not change under a request of the block's own. Where it
does, the line is not marked in that clock (before, it was marked for the new space, rightly or wrongly); a
later fetch of it by the new state goes through the block once more. The five loads are the same to the
clock, translation off and on; none of them has such a clock.

### 31.3 The data side

The data cache takes a mark's space from the port's function code (bits 2 and 0). The core's function code
is a register loaded when an access starts and constant over it, the block translates with the same value,
and the block makes no request of its own ahead of the core on the data port. So a read's mark cannot get
another space than its translation's, whatever changes the supervisor bit or the function code between
accesses (MOVES, an exception's stacking, RTE's reads, a posted write still on its way: each access has its
own registered code, and a write makes no mark). The benches check it in every clock (31.4).

### 31.4 What tests it

- The block alone: `tb/mmu/tb_mmu.cpp` with `-p -u` (a mapping that depends on the supervisor bit; a mark
  made in any clock the leave allows; the look into the block and the model's verdict in every such clock).
  One seed of about 10,000 clocks finds the fault in the source before the repair. Must-fail copies `pu_` in
  `tb/mmu/mutants.py`.
- The whole design: `tb/mmu30/us_whole.sh` (`tb/mmu30/us.s`, one page with other code for user and
  supervisor, with `FAST` 3 and `FAST` 1; in `make -C tb mmu30`), its four must-fail copies (in
  `make -C tb mmu-top-mutants`), and the bench's check in every clock of every run of a 68030 build
  (`tb_adapter.cpp`, `mkchk`).

## 32. State after A20's session S9g: the data port's request and the data cache's leave from registers

A timing round by structure on the 68030 build (S9g's log entry). One change was kept. It is in
`rtl/mmu/cr_mmu.v` and moves no clock.

### 32.1 The path

After S9f the longest path of three of sixteen placements of the build without the FPU ended at the
enable of the data cache's state register. It began at the core's data request and went through the block
twice before it reached the cache:

- the block's leave for the data cache to answer a read by itself (`pd_req`, the cache's `d_pk`,
  section 28) was the core's request, then "the block is idle, its gate is closed and it translates", then
  "the translation has not just changed", with the function code and the kind of access, as lookup tables
  one behind the other;
- the request at the adapter's data port (`ad_req`) carried, beside the core's request, the verdict of a
  look-up in the translation cache: three partial compares, registered, joined with the look-up's state
  (`x_try && v_go`).

In the placed design a lookup table of such a chain costs 1.2 to 1.6 ns, nearly all of it wire: the core,
the block and the cache lie apart.

### 32.2 Two registers

- **`pd_a`**: "the block is idle, the gate is closed, E is set and no change was reported in this clock",
  as one register. Its input (`pd_nx`) says for each state of the sequencer whether the next clock will be
  such a clock: it is the sequencer's own rules for its state, the gate and the change flag, written once
  more for this one question (a request that passes as it is opens the gate and closes it with the answer;
  a request to be translated leaves the idle state; a command leaves it and comes back through the state
  that reports the change; a search for the instruction port leaves it; a search's end comes back to it
  only for the instruction port). TC's E changes only by a command, which leaves the idle state, and at
  reset, so the E of this clock stands for the next. `pd_req` is now the register, the core's request and
  the registered kind of the access: two inputs from the core and one register.
- **`x_go`**: the look-up's verdict as one register. It is loaded in the clock in which the look-up's
  state bit (`x_try`) is set, with the whole compare that the three parts make from the same registers (the
  translation cache's output register, the address, the function code, the write flags). In the clock of
  the verdict it is the three parts' AND; in every other clock it is low, as `x_try` is. `ad_req` takes it
  in place of `x_try && v_go`. The three parts stay, for the sequencer's own decisions.

Both are 68030 logic in the block's own file; the 68020 build has no line of it.

### 32.3 Why no clock moves

Each register is, in every clock, the expression it replaced. The source has a check for simulation that
stops any bench in the first clock in which `x_go` is not `x_try && v_go`, or `pd_a` is not the old four
terms (`m_idle && !d_gate && tc_e && !x_chg`). It is in every bench that has the block: the unit bench and
its traffic, core and block, the whole design. The five loads take the same clocks before and after, line
by line of the profile, with translation off and on.

One bench puts a translation into the block's registers directly, in place of a PMOVE (`tb/tb_ref.cpp`
with `TB_MMU`: TC, CRP, the gate, the state). It now sets `pd_a` with them. The check found this at once,
which shows that it looks.

### 32.4 What tests it

- `tb/mmu/mutants.py`: nine copies with one term of the two registers broken (`p_go_`, `p_pda_`), each
  noticed; five earlier copies whose text the change touched, brought to the new text. Two of them break a
  rule that is now made in two places (the M bit's verdict; the request without the verdict): a copy can
  change several texts since this session, so that those are noticed by the vectors and the traffic as
  before and not only by the block's check.
- `tb/mmu30/mutants_s9.sh` (in `make -C tb mmu-top-mutants`): three copies on the whole design. (`x_go`
  without the M bit's verdict is noticed in the unit bench only: the whole design's program never writes
  first to a page whose entry came from a read.)
- One copy was written and taken off the list as no change at all: the gate's term in `pd_nx` for the
  look-up's state, where the gate is always closed.

### 32.5 What it gave, and what the mapper does with it

The figures are in `docs/MMU_SPEC.md` section 12.7 and in the log. In short: sixteen placements of each
`FAST` 3 build before and after; the worst went from 11.43 to 11.07 ns with the FPU and from 11.62 to
11.06 ns without, and no placement of the 32 is left within 0.5 ns of the limit (before: 7).

Two things about the mapper belong here, because the next timing round will meet them again:

- It gives every hop between two lookup tables the same wire delay, and it lets every cone of logic grow
  as deep as the deepest cone of its module wherever that saves cells. So a cone that the source writes
  with three levels is built with six if the module has a six somewhere. A change of the source that takes
  a level out of an expression does not by itself take a level out of the netlist; a register does, and so
  does a cell written out by hand (`u_qne` in `b64_ports.v`).
- Two netlists of the same logic differ by several hundred cells and by a level here and there (section
  30's note). A change is therefore judged by all its placements together, and by which register the late
  paths end at (`syn/a20/fam.py`), not by one seed or one cell count.
- Telling the mapper that one net arrives late does not make what lies behind that net shallower. It was
  tried on the fetch address into the instruction cache (a box with a delay in the net's way, in a copy of
  the block's file, taken out again before place and route; not committed). The way behind it was already as
  shallow as its form allows, so the delay only made it the module's longest way by the mapper's count, and
  every other cone was then allowed to grow: about 1,000 lookup cells fewer and a level or more deeper nearly
  everywhere. What makes the mapper build the top module shallower is its deepest cones made shallower (S9g's
  log entry, section 6 and question O-300).

### 32.6 What is left nearest the limit

The instruction cache's hit: the fetch address (the core's register or the block's own, chosen by the
block's state), compared with five lines of 28 bits, the lines' marks, the hit, and from it the acknowledge
and three flags. Five levels at the least, with the core, the block and the cache apart. It is the latest
family of the builds with the other bus timing pairs (one placement of 32 there has 0.39 ns). Compared a
clock ahead, the block's own address would take the choice out of the clock of the hit, at the cost of a
clock for each fetch that the block brings in the clock in which it loads the address; that is a question
for the owner (O-301) and was not built.
