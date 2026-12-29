# Clara68k: the core's memory and system interface (module `cr68020`)

This is the interface of the finished core (session S-final, with the
cache control port and the 68020's address error added in S-polish). It was
first written in S3 together with the architecture (`docs/ARCH.md`) and
extended in S4b (interrupts), S4c (address spaces of the memory indirect
modes), S4d (three-byte accesses, `d_rmw` as a level) and S4e (bus
error). The signal list is the module port list of `rtl/cr68020.v`.
The last two sections say what is settled, what is left to the adapter,
and give a checklist for whoever builds the adapter.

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
| `cache_en`, `cache_frz` | out | 1, 1 | CACR bit 0 (enable) and bit 1 (freeze), as levels (since S-polish) |
| `cache_clr` | out | 1 | high for one clock when MOVEC writes CACR with bit 3 set: clear the instruction cache |
| `cache_clre` | out | 1 | high for one clock when MOVEC writes CACR with bit 2 set: clear the entry that `cache_caar` names |
| `cache_caar` | out | 32 | CAAR as software last wrote it |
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
- Since A14b (the branch predictor, `docs/ARCH.md` sections 22.4 to
  22.8; parameter `PRED`, on by default) the core also fetches at the
  **remembered target of a jump before the jump executes**: up to three
  long words at an address the program jumped to before from the same
  place. The ports and their timing are unchanged. Two things follow:
  - Such a fetch may touch an address the program does not go to this
    time. `i_berr` for it takes effect only if the program really goes
    there (the core then fetches the address again).
  - Nothing new is asked of the memory system, but one thing it already
    does now matters more: **a fetch whose address appears after the
    clock in which a write was asked for on the data port gets the
    written words**, however long the write takes to be acknowledged
    (`docs/ADAPTER_SPEC.md`, "what a fetch sees after a write"). The
    core, for its part, throws away what it fetched for a guess when a
    write, the RESET instruction or a change of `i_super` comes between
    that fetch and the jump (every write, in every clock it is on the
    port: so a guess never survives a write that changes the memory
    map, and no fetch for a guess is kept that was asked for while such
    a write was on its way). It then fetches again, no earlier than a
    core without guesses fetches a jump's target; and it does not take
    the answer of a fetch that was on its way then (the request stays up
    and is answered twice: the second answer is the one used).
  - A memory in which a read alone has an effect (at an address that has
    been executed) is not supported with the predictor on, **unless its
    addresses are named** with the parameters `PRED_X0M` / `PRED_X0V`
    and `PRED_X1M` / `PRED_X1V` (two ranges, each a mask and a value over
    address bits 31 to 16; none by default). No guess has a target in a
    named range and none is made on code in it, so its words are fetched
    as a core without the predictor fetches them. The adapter names the
    ROM space, `$F80000` - `$FFFFFF` and `$E00000` - `$E7FFFF`, for the
    device in the Kickstart socket that counts reads
    (`docs/ADAPTER_SPEC.md` section 8.1).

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
  `ipl` from a lower level to 7. If `ipl` stays at 7 and the handler
  lowers the mask below 7 (MOVE to SR, RTE), a second level 7 interrupt
  is taken by the ordinary level comparison, as the manual describes
  (directed test `exc2.s`, case F). An NMI source should therefore drop
  its request when it is acknowledged, or the handler must leave the
  mask at 7 until it has.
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
  (vector 3, frame `$B`, the odd address as the fault address, status
  word `$3000`) is taken inside the instruction that transfers there,
  as on the 68020 (since S-polish; SPEC D-28 lists the stacked PC of
  each instruction). JSR and BSR have lowered A7 but written no return
  address. No trace exception follows, and a pending interrupt is taken
  after the address error's processing, not before it. The frame is not for returning: RTE
  from it runs from the stacked PC, which is not always the start of an
  instruction.
- Frames: `$A` (32 bytes) at an instruction boundary, `$B` (92 bytes)
  inside an instruction and for every address error. Version number 1. Internal fields and the stage
  images are not written; RC and RB are always set.
- `d_rmw` falls when a bus error is taken.
- `halted` rises on a double bus fault (a bus or address error during
  the processing of a bus error, address error or reset, up to the
  dispatch of the handler's first instruction; or while RTE loads a bus
  fault frame). Both ports are then quiet; only `rst` ends it.
- `d_berr` on an interrupt acknowledge is still the spurious interrupt.
  Without the FPU the core takes every `d_berr` with function code 7 that
  way, also one on a MOVES to CPU space. **With the FPU**
  (`CR68020_FPU`) only the acknowledge itself counts; MOVES gets a bus
  error, vector 2. The adapter gives one for every access to CPU space that would
  otherwise go to the Amiga's bus, `$00022000` among them (`FPU_SPEC.md` F-2).

## What the speed target assumes

"Instruction and data reads hit in 2 clocks" (CLAUDE.md) is exactly the
timing above: request in one clock, `ack` and data in the next. The
clocks-per-instruction estimate in `docs/ARCH.md` uses this for every
access.

## Reset

- `rst` high for at least one clock resets the core. It is synchronous;
  the adapter synchronises the Amiga's reset to `clk`.
- After `rst` falls the core reads two long words on the **data port**
  with `d_fc` = 5: address `$00000000` (the initial interrupt stack
  pointer) and address `$00000004` (the initial PC). Then it fetches
  from that PC on the instruction port with `i_super` = 1. (The real
  chip reads both vectors as supervisor program space, FC = 6. An
  adapter that decodes function codes must accept FC = 5 here.) SR is
  `$2700`, VBR 0, the cache control register 0; the other registers are
  not reset.
- A bus error on one of the two reads, or an odd initial PC, ends in
  `halted`.
- `reset_out` is the RESET instruction's output, not an echo of `rst`.
  It is high for 124 clocks (1.46 microseconds at 85.13 MHz); the
  instruction ends when it falls, and the core's own state is not
  changed. The real chip holds its RESET pin for 512 of its clocks
  (about 32 microseconds at 16 MHz); the Amiga's peripherals need a
  longer pulse than the core gives, so **the adapter stretches
  `reset_out`** to what the motherboard needs. The core does not wait
  for the stretched pulse: if the first accesses after RESET must not
  reach the motherboard while it is still in reset, the adapter delays
  them with wait states.

## The cache control registers and the cache control port

MOVEC to and from CACR and CAAR works as on the 68020: CACR keeps bits
0 (enable) and 1 (freeze); bits 2 (clear entry) and 3 (clear) are
requests and read as 0, like all the others. CAAR is a 32-bit register.
The core has no cache of its own. Since S-polish it tells the adapter
what software asked for, on five outputs that are all register outputs:

| Output | Meaning |
|---|---|
| `cache_en` | CACR bit 0. 0 after `rst`. |
| `cache_frz` | CACR bit 1. 0 after `rst`. |
| `cache_clr` | one clock high for each MOVEC to CACR whose value has bit 3 set |
| `cache_clre` | one clock high for each MOVEC to CACR whose value has bit 2 set |
| `cache_caar` | the value of the last MOVEC to CAAR, all 32 bits; not changed by `rst` |
| `cache_wr` | (session C1) one clock high for each MOVEC to CACR, whatever value it writes; in the same clock as the clear pulses, with the levels already new |

- The pulses come in the clock after the MOVEC's last execution clock.
  `cache_en` and `cache_frz` change at the same edge that starts the
  pulse, so in the pulse's clock they already show the new value. A
  write with both request bits gives both pulses in the same clock.
- `cache_caar` is stable whenever `cache_clre` is high (the two come
  from different MOVEC instructions). On the 68020 only bits 7-2 select
  the entry; an adapter with a different cache uses the bits it needs,
  or treats `cache_clre` like `cache_clr`.
- Writing CAAR alone, or CACR with bits 2 and 3 clear, gives no pulse.
  Nothing is signalled for a read.
- `rst` gives no pulse. The 68020 clears its cache at reset, so the
  adapter clears its own from `rst` (it has the signal). The RESET
  instruction changes neither register and gives no pulse.
- **What the adapter does with them is its choice.** The 68020's own
  rules are: enable off means no hits and no fills, but entries stay
  valid; freeze means hits but no fills; clear and clear entry work
  whatever the other two bits say; data accesses are never cached. An
  adapter that also has a data cache, or that must stay consistent by
  itself, may ignore any of this. The outputs concern instruction
  fetches only.
- **Timing against the fetches.** The core fetches ahead: when the
  pulse comes, words after the MOVEC have
  been requested or are already in the core, as on the 68020, whose
  pipeline holds words fetched before the write. Software that needs
  the new setting for the very next instructions cannot rely on it on
  either processor. The adapter must not hold back or repeat a fetch
  that is in progress because of a pulse.
- The core does not wait for the adapter: there is no acknowledge. An
  adapter that needs several clocks to clear a cache answers fetches
  with wait states (or as misses) until it is done.

Tested by case G of `tests/directed/exc2.s` (the bench counts the pulses
and shows the levels and `cache_caar` to the program).

## The 68030 build: CACR's data cache pulses and the MMU control port

Only in a build with the define `CR68030` (row A20 of `PLAN.md`, `MMU_SPEC.md` section 16, session S3). A
build without it has none of these ports and is the 68020 as before.

**CACR.** The register keeps, beside the 68020's bits 0 and 1, bits 4 (IBE), 8 (ED), 9 (FD), 12 (DBE) and 13
(WA): it reads `$00003313` after all ones were written. The kept data cache bits change nothing in the core
or the adapter (the caches stay physical and coherent, O-40). Two more one-clock pulses go to the adapter, in
the clock of the write like `cache_clr` and `cache_clre`:

| Port | Written bit | Meaning |
|---|---|---|
| `cache_dclr` | 11 (CD) | clear the data cache |
| `cache_dclre` | 10 (CED) | clear the data cache entry CAAR names |

And two levels (session C1): `cache_den` is bit 8 (ED) and `cache_dfrz` bit 9 (FD), 0 after `rst`, changing at
the edge that starts `cache_wr`. Since that session the adapter switches its caches with CACR's enable and
freeze bits (`ADAPTER_SPEC.md` 13.5); the sentence above about bits that change nothing holds for IBE, DBE and
WA.

**The MMU control port.** The core decodes PMOVE, PFLUSH, PLOAD and PTEST, reads and writes their memory
operands itself, and hands the MMU block one command at a time. In a build with `CR68030_STUB` as well (the
core alone on a bench) the stub `rtl/cr_mmu_stub.v` is inside the core and the port is not in the port list.

| Port | Dir | Meaning |
|---|---|---|
| `mmu_go` | out | one clock: do the command the other outputs describe. They hold until `mmu_done` |
| `mmu_op[1:0]` | out | 0 PMOVE to a register, 1 PFLUSH, 2 PLOAD, 3 PTEST |
| `mmu_reg[2:0]` | out | the register: 0 TC, 1 TT0, 2 TT1, 3 MMUSR, 4 SRP, 5 CRP. It also selects `mmu_rdata` at any time |
| `mmu_fd` | out | PMOVE with FD: load without flushing the translation cache |
| `mmu_wdata[63:0]` | out | the value for PMOVE to a register, right-justified (32 bits for TC, TT0, TT1; 16 for MMUSR) |
| `mmu_mode[2:0]` | out | PFLUSH: the mode field of the command word; PTEST: the level |
| `mmu_mask[2:0]` | out | PFLUSH: the function code mask. The block uses it in the form with an address (an entry of the page is removed if its function code equals `mmu_fc` in every bit whose mask bit is 1, `MMU_SPEC.md` section 7); the form without an address removes every entry |
| `mmu_fc[2:0]` | out | the function code of the command, already taken from the word, from a data register, SFC or DFC |
| `mmu_rw` | out | PLOAD and PTEST: 1 for a read |
| `d_addr` | out | the command's address (PFLUSH with an address, PLOAD, PTEST): the data port's address, no request with it |
| `mmu_rdata[63:0]` | in | the register `mmu_reg` names, right-justified, combinational |
| `mmu_done` | in | one clock, at least one clock after `mmu_go`: the command is finished |
| `mmu_cfg` | in | with and after `mmu_done`, until the next `mmu_go`: the value was refused. The core then takes the configuration exception (vector 56, frame format `$2`) after the register was loaded |
| `mmu_daddr[31:0]` | in | after `mmu_done` of PTEST: the address of the last descriptor fetched, for the form with an address register |

The core does not begin a bus cycle between `mmu_go` and `mmu_done`, and it refills its instruction stream
after PMOVE to a register, PFLUSH and PLOAD, so that words fetched before the command are not used after it.
PTEST and PMOVE from a register do not refill (PMOVE to MMUSR does, by the path of the other registers). The stub keeps the registers with the chip's kept bits and
makes the check of `MMU_SPEC.md` 4.2; it translates nothing (PFLUSH and PLOAD do nothing, PTEST answers
MMUSR = `$0400`). It answers two clocks after `mmu_go`.

### The ports beside the MMU block (session S5)

Only with `CR68030`. With `CR68030_STUB` as well the three inputs marked * are constants inside the core
(`mmu_aw` 1, `i_ok` 1, `i_flt` 0) and are not in the port list. `rtl/mmu/cr030_mmu.v` joins these ports and
the control port above to the block (`rtl/mmu/cr_mmu.v`); `rtl/mmu/cr68030.v` is core and block with the
core's own ports, for benches.

| Port | Dir | Meaning |
|---|---|---|
| `i_spec` | out | with `i_req`: the fetch is a guess of the branch predictor, not yet the program's path. The block does not search the tables for a guess; it answers a guess without a translation as a bus error, which the core drops with the guess. If the guess turns out right the core asks for the same address again with `i_spec` low |
| `d_part[1:0]` | in | with `d_berr`: the number of bytes of this access that were already done (an access over the end of a page whose second part faults, `MMU_SPEC.md` 9.5). The fault address in the frame is advanced by it and the size is what is left. 0 for every bus error of the adapter |
| `d_pdata[31:8]` | in | (the 68030 build; session S6) with `d_berr` and `d_part` not 0: the bytes of a read that were already done, each in its place in the whole value (the first byte read in bits 31 to 24). The core puts them into the frame's data input buffer (`MMU_SPEC.md` 9.5). Not looked at otherwise. In the 68020 build the port does not exist |
| `mmu_aw` * | in | with `mmu_done` of a PTEST: the address register of the instruction is written with `mmu_daddr`. Low for level 0 and for a root pointer of type 0 (`MMU_SPEC.md` 8.3) |
| `i_ok` * | in | the adapter's `i_ack` or `i_berr` in this clock is the answer to the fetch the core shows. The block holds it low while a translated fetch is on its way and for an answer that belongs to an address the core has left |
| `i_flt` * | in | one clock: a bus error of the MMU for the fetch the core shows (no translation, or a page it may not fetch from). The core takes it as `i_ack` with `i_berr` |

Inside the core the fetch's answer is `(i_ack & i_ok) | i_flt` and its error `(i_berr & i_ok) | i_flt`; the
adapter's `i_ack` and `i_berr` go to the core directly and not through the block (timing).

## Settled, and left to the adapter

Settled in S-final:

- A held level 7 with the mask lowered gives a second interrupt (see
  "Interrupts").
- There is no "last access of the instruction" output. The adapter
  treats every access on its own; `d_rmw` marks the only sequences that
  must stay together.
- There is no "stopped" output and no function-code output for the
  instruction port beyond `i_super`.

Left to the adapter, with what the core needs:

- **Input timing.** `i_rdata` goes straight into registers. `d_rdata`
  passes one multiplexer level (size and sign extension) before its
  register. `i_ack`, `d_ack`, `d_berr`, `i_berr` and `d_avec` pass 2 to
  3 LUT levels and fan out widely before registers. The size and timing
  figures of this project are measured with all inputs driven from
  registers next to the core (`syn/pnr_top.v`). The adapter should
  drive the acknowledge and error inputs from registers, or from at
  most one LUT level after a register; a cache hit signal that comes
  out of a tag compare in the same clock will not meet 11.75 ns.
- **Output timing.** All outputs are register outputs.
- **Stretching `reset_out`** (see "Reset").
- **Bus error policy**: which addresses and conditions give `d_berr`
  or `i_berr` at all. An Amiga 500 has no bus error line in normal
  use; an adapter that never raises them loses nothing.
- The reset vectors cannot be made to fault in the test bench, so that
  path to `halted` is untested.

## Checklist for the adapter

1. Instruction port: answer `i_addr` with `i_ack` and `i_rdata` one
   clock after the request at the earliest; after `i_addr` changes,
   never acknowledge the old address.
2. Data port: `d_ack` or `d_berr` from the second clock of `d_req` on;
   hold nothing after the acknowledge; expect `d_req` low for one clock
   between accesses.
3. Split accesses that cross a long-word boundary; steer byte lanes;
   handle `d_size` = 3.
4. Keep the bus locked while `d_rmw` is high, whatever number of reads
   and writes happens.
5. Decode `d_fc` = 7 with `d_we` = 0 at `$FFFFFFF1` + 2 x level as the
   interrupt acknowledge and answer it with a vector, `d_avec`, or
   `d_berr`. On an Amiga every interrupt is autovectored: `d_ack` with
   `d_avec`.
6. Give `ipl` synchronous to `clk`, active high, and hold a request
   until it is acknowledged.
7. Accept the two reset reads with `d_fc` = 5.
8. Stretch `reset_out`.
9. Drive `i_berr` and `d_berr` low when unused.
10. Use `cache_en`, `cache_frz`, `cache_clr`, `cache_clre` and
    `cache_caar` for the instruction cache, or leave them open; clear
    the cache from `rst` as well.
