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
| `d_size` | out | 2 | 0: byte, 1: word, 2: long word |
| `d_wdata` | out | 32 | write data, right-justified (a byte in bits 7-0, a word in 15-0) |
| `d_rdata` | in | 32 | read data, right-justified; the upper bits are ignored |
| `d_fc` | out | 3 | function code of the access: 1 user data, 2 user program, 5 supervisor data, 6 supervisor program, 7 CPU space |
| `d_rmw` | out | 1 | the read that is starting, and the write that follows it, form one read-modify-write (TAS, CAS, CAS2) |
| `d_ack` | in | 1 | access complete (see timing) |
| `d_berr` | in | 1 | instead of `d_ack`: the access ended with a bus error |
| `d_avec` | in | 1 | with `d_ack` on an interrupt acknowledge: use the autovector |
| `ipl` | in | 3 | interrupt priority level requested, 0 = none, active high (the inverse of the chip's IPL pins) |
| `reset_out` | out | 1 | high for 124 clocks when the RESET instruction runs |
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
  address the program never executes. `i_berr` for such a fetch is
  remembered with the word and only takes effect if the word is used
  (S5).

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
- Interrupt acknowledge is a byte read with `d_fc` = 7 and the level in
  address bits 3-1 (the CPU-space address the manual defines). The
  adapter answers with the vector number on `d_rdata`, or with `d_avec`.

## What the speed target assumes

"Instruction and data reads hit in 2 clocks" (CLAUDE.md) is exactly the
timing above: request in one clock, `ack` and data in the next. The
clocks-per-instruction estimate in `docs/ARCH.md` uses this for every
access.

## Open points

- `i_berr`, `d_berr`, `d_avec`, `ipl` and `halted` are in the port list
  but the skeleton does not act on them yet (S4 interrupts, S5 bus
  errors).
- Timing budget inside the clock for `i_ack`, `d_ack` and `d_rdata`
  (how late in the clock they may arrive) will be fixed when the
  adapter is designed. In the skeleton `i_ack` and `d_ack` go through 2
  to 3 LUT levels before a register.
- Whether the adapter needs a "this access is the last of an
  instruction" hint for the Amiga bus is undecided.
