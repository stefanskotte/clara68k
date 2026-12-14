# cr68020 memory and system interface

First version, written in session S3 together with the architecture
(`docs/ARCH.md`). The signal list is the module port list of
`rtl/cr68020.v`. S4 and S5 may still add to it (they are listed under
"Open points"); anything that changes will be changed here first.

All signals are synchronous to `clk` (rising edge). `rst` is a
synchronous, active-high reset. Addresses are byte addresses. Data is
big-endian, as on the 68020.

## Overview

The core has two memory ports, so that instruction fetch and data access
never wait for each other:

- the **instruction port** only reads, always whole long words at
  addresses that are multiples of 4, always from program space;
- the **data port** reads and writes bytes, words and long words at any
  address.

The adapter (not part of the core) connects both ports to caches, SDRAM
and the Amiga bus.

| Signal | Dir | Width | Meaning |
|---|---|---|---|
| `clk`, `rst` | in | 1 | clock, synchronous reset |
| `i_req` | out | 1 | instruction read request |
| `i_addr` | out | 30 | long-word address, bits 31-2 |
| `i_super` | out | 1 | 1: supervisor program space (FC = 6), 0: user program (FC = 2) |
| `i_ack` | in | 1 | read data valid (see timing) |
| `i_rdata` | in | 32 | the long word at `i_addr`, most significant byte = lowest address |
| `i_berr` | in | 1 | with `i_ack`: bus error on this fetch |
| `d_req` | out | 1 | data access request |
| `d_we` | out | 1 | 1: write |
| `d_addr` | out | 32 | byte address of the access (any alignment) |
| `d_size` | out | 2 | 0: byte, 1: word, 2: long word, 3: three bytes (bit-field instructions only, since S4d) |
| `d_wdata` | out | 32 | write data, right-justified (a byte in bits 7-0, a word in 15-0, three bytes in 23-0) |
| `d_rdata` | in | 32 | read data, right-justified; the upper bits are ignored |
| `d_fc` | out | 3 | function code of the access: 1 user data, 2 user program, 5 supervisor data, 6 supervisor program, 7 CPU space |
| `d_rmw` | out | 1 | the read that is starting, and the write that follows it, form one read-modify-write (TAS, CAS, CAS2) |
| `d_ack` | in | 1 | access complete (see timing) |
| `d_berr` | in | 1 | instead of `d_ack`: the access ended with a bus error |
| `d_avec` | in | 1 | with `d_ack` on an interrupt acknowledge: use the autovector |
| `ipl` | in | 3 | interrupt priority level requested, 0 = none, active high (the inverse of the chip's IPL pins) |
| `reset_out` | out | 1 | high for 124 clocks when the RESET instruction runs; the instruction ends when it falls |
| `halted` | out | 1 | the core has stopped after a double bus fault |
| `dbg_insn`, `dbg_pc` | out | 1, 32 | test bench only: a pulse and the address for every instruction started |

## Who handles alignment: the adapter

The data port gives the adapter a byte address and a size. **The adapter
does the byte-lane steering and splits an access that crosses a long-word
boundary** into two bus or cache accesses. The core always sees one
access with right-justified data.

Why the adapter and not the core:

- the adapter has to steer lanes anyway (cache long words, the 16-bit
  Amiga bus, 8-bit devices), so doing it once is smaller than doing it
  twice;
- compiled code keeps long words at addresses of the form 4n+2 (675 of
  the data accesses in the timed pass of bench c are such long words). A
  core that split them itself would spend extra clocks and micro-words
  on every one; an adapter with a cache can serve most of them without a
  second bus cycle;
- the 68020's dynamic bus sizing (8-, 16- and 32-bit ports) belongs to
  the bus side in any case.

The cost is on the adapter's side: a 4-way lane mux for reads and writes
and a small two-step sequencer, which this project estimates at 130 to
200 LUT4. That logic is **not** in the core's LUT4 figure and has to be
counted when the adapter is built.

The instruction port needs none of this: fetches are whole aligned long
words.

## Timing of the instruction port

- The core raises `i_req` with `i_addr`. They are outputs of registers.
- `i_ack` in clock n answers the address that was on `i_addr` in clock
  n-1, and `i_rdata` is valid in the same clock as `i_ack`. A hit
  therefore takes 2 clocks: one with the request, one with the answer.
  A miss simply delays `i_ack`.
- The core registers `i_rdata` directly (no logic before the register).
- When the program flow changes, the core changes `i_addr` without
  waiting for a pending answer. It ignores an `i_ack` in the clock in
  which the new address first appears. The adapter must therefore never
  answer an older address later than that: once the address has changed,
  only the new address may be acknowledged.
- `i_req` can stay high for back-to-back fetches; each fetch still takes
  at least 2 clocks.
- The core fetches ahead by up to two long words. A fetch may touch an
  address the program never executes. `i_berr` (given together with
  `i_ack`) for such a fetch only takes effect if execution arrives at
  one of the two words: the core then stops fetching, and a change of
  flow before that point forgets the error.

## Timing of the data port

- The core raises `d_req` together with `d_addr`, `d_size`, `d_we`,
  `d_fc`, `d_wdata` and `d_rmw`; all are register outputs and stay
  stable until the access ends.
- `d_ack` (or `d_berr`) is accepted from the second clock of the request
  on, and that clock is the last one of the access. A hit takes 2
  clocks. `d_rdata` must be valid in the clock of `d_ack`.
- The core registers `d_rdata` after sign extension to the access size
  (one mux level).
- After the access the core lowers `d_req` for at least one clock.
- A read-modify-write is a read with `d_rmw` = 1, then a write to the
  same address; `d_rmw` stays high from the start of the read to the end
  of the write. The adapter must not let another master in between
  (on the Amiga bus this is the 68000-style TAS cycle).
- Since S4d (CAS, CAS2) the locked sequence has three more shapes:
  - CAS whose compare fails: the read with `d_rmw` = 1 and **no write**;
    `d_rmw` falls a few clocks after the read, when the instruction
    ends.
  - CAS2: two reads with `d_rmw` = 1 (two addresses), then either no
    write or two writes, first to the first address. `d_rmw` stays high
    from the start of the first read to the end of the last write,
    also between the accesses, when `d_req` is low.
  So the adapter must treat `d_rmw` as a level ("the bus stays locked"),
  not count on one read and one write.
- A **three-byte access** (`d_size` = 3) is made by the bit-field
  instructions only, when a field lies in three bytes: the bytes at
  `d_addr`, `d_addr` + 1 and `d_addr` + 2, right-justified in bits 23-0
  of the data buses (bits 31-24 of `d_rdata` are ignored). The 68020
  has the same transfer size on its SIZ pins. A bit-field instruction
  reads and writes only the bytes that hold a part of the field: one
  access of 1 to 4 bytes at any address, and one more single byte for a
  field that reaches into a fifth. Its write-back is not a locked
  sequence (`d_rmw` = 0), as on the 68020.
- Interrupt acknowledge is a byte read with `d_fc` = 7 at address
  `$FFFFFFF1` + 2 x level (the CPU-space address the manual defines: the
  level in bits 3-1, all other bits 1). The adapter answers in one of
  three ways:
  - `d_ack` with the vector number in `d_rdata` bits 7-0;
  - `d_ack` together with `d_avec`: the core uses vector 24 + level;
  - `d_berr` instead of `d_ack`: spurious interrupt, vector 24.
- MOVES uses the function code in SFC (read) or DFC (write) on `d_fc`,
  whatever it holds; a value of 7 there is an ordinary access to the
  adapter, told from an acknowledge by `d_we` and the address.
- The reads of exception processing (the vector) are supervisor data
  accesses (`d_fc` = 5); the stack frame writes too.
- Address space of the memory indirect modes (since S4c; SPEC D-21): the
  pointer of an An-based mode is an ordinary data read (long word). For
  a PC-based mode the pointer and the operand are both program-space
  reads, also when the base register is suppressed. MOVE with a
  PC-relative source and a memory indirect destination reads the
  destination's pointer from data space. MOVES reads a pointer from
  ordinary supervisor data space; only the operand uses SFC or DFC.
- The pointer is a long word at any address, aligned or not: like every
  other access it is one request, and the adapter splits it if it must.
- `d_rmw` is raised for the operand read of TAS, CAS and CAS2 only, not
  for the pointer read that a memory indirect mode makes before it.

## Interrupts (since S4b)

- `ipl` is the requested level, 0 for none. It must be synchronous to
  `clk` (the adapter synchronises the Amiga's pins), but its three bits
  may change in different clocks: the core samples it every clock and
  acts on a value only when two successive samples are equal.
- A level above the mask in SR is taken at the next instruction
  boundary. Level 7 is taken whatever the mask, once for each change of
  `ipl` from a lower level to 7. (If `ipl` stays at 7 and a handler
  lowers the mask, no second interrupt follows: `[open]`, see below.)
- A trace exception due at the same boundary is processed first, then
  the interrupt.
- The level that is acknowledged, and that goes into the mask, is the
  one sampled when the interrupt is taken. The request should stay until
  the acknowledge cycle; if it has gone, the adapter can answer the
  acknowledge with `d_berr` (spurious interrupt).
- From a change on `ipl` to the start of interrupt processing it takes
  3 clocks plus the rest of the instruction in progress. Interrupt
  processing itself takes about 36 clocks with 2-clock memory (55 with
  the second, "throwaway" frame when M = 1) up to the first instruction
  of the handler.
- In the stopped state (STOP) both ports are quiet. An interrupt that
  is taken, or a reset, ends it. There is no "stopped" output.

## Bus error, address error and `halted` (since S4e)

`docs/ARCH.md` section 15 has the design; this is what the adapter and a
handler need to know.

- `d_berr` in place of `d_ack` ends the access. A read gives no data.
  The adapter must not have changed memory for a write it answers with
  `d_berr`, or must accept that the write comes again: RTE repeats it.
- After a `d_berr` the core starts no other access until it has begun
  the bus error exception. The first accesses after it are the writes
  of the frame on the supervisor stack.
- **A write fault is reported late.** The core goes on while a write is
  pending, so instructions that use only registers may have run by the
  time the exception is taken. The frame's PC is where execution stood,
  not the instruction that wrote; the frame's fault address, data output
  buffer, size and function code describe the write, and RTE runs it
  again unless the handler cleared DF.
- A read fault is taken inside the instruction; the instruction is run
  again from its start after RTE (address registers are put back first).
- `i_berr` with `i_ack`: see the instruction port. The frame's special
  status word is `$B000`.
- An odd instruction address makes no bus cycle. The address error
  (vector 3, frame `$A`, the odd address as the PC, status word `$3000`)
  is taken when the first instruction would be fetched from it; a trace
  or interrupt due at that boundary comes first and stacks the odd
  address.
- Frames: `$A` (32 bytes) at an instruction boundary, `$B` (92 bytes)
  inside an instruction. Version number 1. Internal fields and the stage
  images are not written; RC and RB are always set.
- `d_rmw` falls when a bus error is taken.
- `halted` rises on a double bus fault (a bus or address error during
  the processing of a bus error, address error or reset, up to the
  dispatch of the handler's first instruction; or while RTE loads a bus
  fault frame). Both ports are then quiet; only `rst` ends it.
- `d_berr` on an interrupt acknowledge is still the spurious interrupt.

## What the speed target assumes

"Instruction and data reads hit in 2 clocks" (CLAUDE.md) is exactly the
timing above: request in one clock, `ack` and data in the next. The
clocks-per-instruction estimate in `docs/ARCH.md` uses this for every
access.

## Open points

- `ipl`, `d_avec` and `d_berr` on an interrupt acknowledge work since
  S4b; `i_berr`, `d_berr` on every other access and `halted` since S4e
  (section "Bus error" above).
- The reset vectors cannot be made to fault in the test bench, so that
  path to `halted` is untested.
- `reset_out` lasts 124 clocks (1.46 microseconds at 85.13 MHz). The
  real chip holds RESET for 512 of its clocks; the adapter can stretch
  the pulse if the Amiga side needs longer. To be settled with the
  adapter.
- Level 7 held while the mask is lowered below 7: the manual's wording
  can be read as a second level 7 interrupt in that case. The core does
  not produce one (neither does Musashi). To be checked against the
  manual text in S-final.
- Timing budget inside the clock for `i_ack`, `d_ack` and `d_rdata`
  (how late in the clock they may arrive) will be fixed when the
  adapter is designed. In the skeleton `i_ack` and `d_ack` go through 2
  to 3 LUT levels before a register.
- Whether the adapter needs a "this access is the last of an
  instruction" hint for the Amiga bus is undecided.
