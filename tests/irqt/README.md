# Interrupts that arrive at any clock

Session A7-guru (26 December 2026) looked for a fault that shows only while an Amiga loads from floppy, when
interrupts are frequent and arrive at any moment. The reference records (`tests/ref`) present an interrupt only
before an instruction starts, and the directed tests raise theirs by a write of the program itself, so the
request is always there at an instruction's first clock. Two tests close that gap. Neither found a fault.

## `make -C tb late`: a request at a random clock of one instruction

`tb_ref -L N [-X] [-s SALT]` runs the reference records again. A request (level 7 in a quarter of the records,
otherwise a random level above the mask before and after the instruction) is raised 0 to N clocks after the
record's registers are loaded and stays until it is acknowledged. The bench answers the acknowledge with the
autovector and gives a fixed handler address for the vector. When the handler's first instruction starts the
bench looks at the frame on the interrupt stack:

- frame PC is the record's PC and no instruction had started: the request was taken **before** the instruction.
  Every register and the frame's SR must be the record's initial ones, and no memory may have changed.
- otherwise the request was taken **after** it: registers, memory and the frame's SR must be the record's
  result, and the frame's PC the record's next PC.
- in both cases: the format word is the vector's offset with format 0, the SR in the handler is the frame's
  condition codes with S set, trace clear and the mask at the level, there was one acknowledge cycle at the
  right address, and the handler starts at the address given.

A request that arrives after the instruction has ended, so that the next (random) instruction ran, compares
nothing and is counted as "came too late". With `-X` the records that end in an exception of their own, or have
a trace bit, are used too (the request is taken before the instruction or after the exception's frame), and
the records whose own interrupt is accepted get a second request of a higher level while the first is
processed. Records with the M bit are left out. `make late` runs four ranges of N, with and without waits,
with several salts.

## `make -C tb irqt`: programs under random requests

`tb_core` with `TB_IRQT=N` raises requests of random levels 1 to 7 at random clocks while a program runs with
the mask at 0, in supervisor or (`TB_IRQT_USER=1`) user state. Every level's vector leads to a handler that
adds one to a counter and returns. The program's result (D0 of its second pass) must be the one it has without
interrupts, and the handler must have counted every acknowledge. The programs are `mix.c` here (bit fields,
32-bit multiplies and 64/32 divides, MOVEM, a jump table, byte and word loops, recursion, calls through
pointers, list handling), bench c and the loads `cc`, `copy` and `os` of `bench/loads`.

The mean gap between requests is 50, 61, 97, 150 or 333 clocks, times (1 + wait clocks): a handler with its
entry and RTE takes about 85 clocks, so with a gap of 40 every request arrives inside the one before and the
program never moves on. That is starvation, as on a real processor, and not a fault.

What neither test covers: the adapter (bus cycles, caches, the Chip RAM write queue), which `tb/boot`'s
`rom/irqs.s` exercises with random requests on the complete design; and sequences in which an exception
handler does more than return.
