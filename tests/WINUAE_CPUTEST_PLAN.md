# Plan: WinUAE cputest as the final check

**Status (15 December 2026): done in session S-final.** The owner
generated the data on this Mac outside the repository and chose the
host-side reader. What was built, how the data is read, and the results
are in `tests/WINUAE.md`; this file is kept as the plan it was.

Session S2 studied WinUAE's cputest (`~/Devel/m68k-ref/WinUAE`, GPL) by
reading its documentation and source. Nothing was built and no WinUAE
code is in this repository. This is the plan for the final session.

## The short answer

- **Can the test data be generated on this Mac?** Not from the checkout
  as it stands, and not without porting work. The local clone is a
  sparse checkout: only the root files and `cputest/` are on disk, and
  the generator needs `include/`, `od-win32/cputester/`, `softfloat/`
  and more. The only build definition for the generator is a Visual
  Studio project. A port to clang looks like one to three days of work.
- **Can the data be run against a Verilator model?** Yes. The best way
  is a host-side reader that drives the simulated core, with only a
  very small launcher running on the core itself.

## How cputest works

There are two programs.

**The generator** (`cputest.cpp` in the WinUAE root) runs WinUAE's own
CPU emulation with memory access hooked, and writes test data:

- a directory per CPU and test set (for a 68020, `data/2_BASIC/` and so
  on), holding the starting images of the test memory regions
  (`tmem.dat`, `lmem.dat`, optionally `hmem.dat`);
- inside it a sub-directory per instruction and size, with a header file
  `0000.dat` and data files `0001.dat` onwards.

The header gives the data version, the addresses and sizes of the test
memory and of the "opcode memory", the CPU level, flags, the stack
addresses and the instruction's name.

The data files are a stream of tagged items. Each test has an "init"
block (the opcode bytes, memory to set up, the PC, the end PC and the
operand addresses) and then results for several rounds: up to 16
combinations of the S, M, T1 and T0 bits, each with either 2 or 32
starting CCR values. A result holds only the registers that changed, as
differences from the previous result, then the SR, the PC, the memory
writes (address, old value, new value), an end code with the exception
number, and, for an exception, the stack frame contents. The stream is
stateful: it must be decoded in order from the start of a file.

Undefined flags are handled in the generator: with
`feature_undefined_ccr=0` it stores a mask of CCR bits to ignore along
with the SR.

**The runner** (`cputest/main.c`, `asm.S`, `amiga.S`) is a 68k program
for a real machine. For a 68020 it loads the data files, sets up test
memory at fixed addresses, points VBR at its own table, and for each
test builds an exception frame and uses RTE to enter the instruction
under test. The instruction is followed by an ILLEGAL word, so every
test comes back through an exception; the handler saves the registers
and the frame, and C code compares them with the data.

The runner needs RAM at $0000–$7FFF and at the test memory address,
working RTE, MOVEC, MOVE to SR and exception handling before anything
can be tested, some Amiga hardware addresses, and a C library with file
access.

## What cputest adds to the S2 tests

- Results from a different emulator, one that was itself checked against
  real processors. It is the independent check of the `K` records and
  of the open points in `tests/README.md`:
  trace after an instruction trap, which instructions T0 traces, and the
  byte order of PACK/UNPK.
- Address errors from an odd PC, which Musashi does not model for a
  68020 and S2 left out.
- Every operation word, with the starting CCR varied systematically.
- The old and the new value of every memory write.

Not useful for this project: cycle counts and prefetch tests (68000 and
68010 only), the bus-error test sets (68000 and 68010 only), the FPU
test sets.

## Configuration for a plain 68020

In `cputestgen.ini`: `cpu=68020`, `cpu_address_space=68020`, no FPU,
`feature_gzip=0`, `feature_undefined_ccr=0`, `feature_flags_mode=1` (two
CCR values, to keep the data small; 0 for the full run), low test memory
$0000–$8000, test memory of 2 MB at a free address. The test sets that
apply to a 68020 are BASIC, EXTSRC and EXTDST (full-format addressing),
AE (odd PC), ODDSTK and ODDEXC, and IRQ and ODDIRQ if the harness drives
the IPL input.

The documentation gives no sizes. Expect hundreds of megabytes for a
full run; reduce `test_rounds` or the SR mask to cut it.

## Step 1: generate the data

Needs the owner's decision first, because it changes the reference
clone or needs another machine:

1. Either complete the sparse checkout
   (`git sparse-checkout add include od-win32/cputester od-unix softfloat`)
   or make a full clone elsewhere under `~/Devel/m68k-ref/`.
2. Read the Visual Studio project for the generator's source list.
3. Build WinUAE's `gencpu` with its CPU-tester switch to produce the
   test variants of the CPU emulation files, which are not in the tree.
4. Write a small shim header (wide-character printing and file calls,
   `__cdecl`, `_wmkdir`) and a makefile. Keep both outside this
   repository, with the WinUAE tree.
5. Fix what clang and a 64-bit host turn up.

The fallback is to build and run the generator on Windows, or under
Wine, and copy only the data files here. The data is test vectors, not
WinUAE code.

## Step 2: run the data against the core

Two ways were considered.

**(a) Run WinUAE's own 68k runner inside the simulation.** It would need
a C library with file access through the test bench, a replacement for
the Amiga start-up code, and dummy hardware registers. It is circular
(the checker runs on the CPU under test), slow in Verilator, and links
GPL code into a test program. Not recommended.

**(b) A host-side reader.** Recommended, in this form:

- A C++ reader, written from scratch for this project from the format
  description above, decodes the data files and holds the expected
  results. It must reproduce the stream's state exactly (differences
  from the previous result, repeated frames, the rounds).
- The simulated core runs a launcher of a few dozen instructions,
  written from scratch: it loads the registers from a block the host
  fills in, enters the test instruction with RTE, and has an exception
  table whose handlers save the registers and write to a "done"
  address the test bench watches.
- The test bench compares registers, SR, PC, memory writes and the
  exception frame with the decoded results.

This uses the core's own RTE and exception entry to start and end each
test, as on a real machine, but keeps the comparison on the host. A
variant that loads and reads registers through the test bench (as the
S2 record format assumes) is possible too and needs no launcher.

**A question for the owner:** `CLAUDE.md` says WinUAE code must never
enter this repository's core or tools. A reader written from scratch
from the data format satisfies that. If instead a patched copy of
WinUAE's `main.c` is wanted as the reader, it has to live outside the
repository.

## Order of work for the final session

1. Get the owner's decision on step 1 and on the reader.
2. Generate BASIC for the 68020 with a small `test_rounds`, and check
   the reader by decoding one instruction's data by hand.
3. Run BASIC, then EXTSRC, EXTDST, ODDSTK, AE and IRQ.
4. Settle the open points in `tests/README.md` from the results, and
   correct `tools/testgen/known.py` and the reference files where
   WinUAE and the manual-derived model differ.
