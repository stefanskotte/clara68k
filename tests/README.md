# Tests: the oracle, the generator and the reference results

This directory and `tools/` are the product of session S2. They give
later sessions a way to check a 68020 core one instruction at a time.

## What is here

| path | what it is |
| --- | --- |
| `tools/oracle/musashi_run.c` | Reference runner. It wraps the Musashi emulator (built from `~/Devel/m68k-ref/Musashi`, MIT licence, not copied into this repository) as a 68020 and runs test records one instruction at a time. |
| `tools/testgen/gen.py` | Generator of randomised single-instruction test records. |
| `tools/testgen/m68k_model.py` | An executable model of the 68020 integer instruction set, written for this project from the Motorola manuals. It is a second opinion on Musashi, and it says which condition-code bits the manual leaves undefined. |
| `tools/testgen/compare.py`, `known.py` | Compare Musashi with the model, record by record, and write the reference file. |
| `tools/testgen/opmap.py` | Classifies all 65,536 operation words (runs, illegal, privileged, A-line, F-line) and compares the classes with Musashi's. |
| `tools/testgen/disasm_check.py` | Checks the generator's encodings against GNU objdump's mnemonics. |
| `tests/FORMAT.md` | The record format, and what a test bench must do with a record. |
| `tests/ref/random-1.t68.gz` | Reference results: 19,929 records (seed 1), 636 of them corrected from the manual (`K` lines). |
| `tests/ref/random-2.t68.gz` | Reference results, added in S4c: 7,979 records (seed 2), every one with a full-format extension word (`gen.py --modes`), all instructions. |
| `tests/ref/opmap.txt` | The class of every operation word, as ranges. |
| `tests/ref/opmap-vs-musashi.txt` | Where Musashi's classes differ from the model's. |
| `tests/WINUAE_CPUTEST_PLAN.md` | The plan for using WinUAE's cputest as the final check. |

## How to run it

```sh
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
make -C tools oracle                 # build/oracle/musashi_run
make -C tools ref                    # rebuilds tests/ref/random-1.t68.gz
make -C tools ref SEED=3 N=50000     # another reference file
make -C tools ref SEED=2 N=8000 GENARGS="--modes ixf,ixpre,ixpost,ixind,pcixf,pcixpre,pcixpost,pcixind"
                                     # tests/ref/random-2.t68.gz: full-format addressing modes only
make -C tools ref SEED=3 N=6000 GENARGS="--extra --only cas,bf,chk2,cmp2,muls.l_64,mulu.l_64,divs.l,divu.l"
                                     # tests/ref/random-3.t68.gz: the S4d instructions, with corner cases
make -C tools soak SEED=9 N=200000   # compare only, writes nothing in tests/
make -C tools opmap                  # rebuilds the two opmap files
```

`make ref` runs four steps: generate, run Musashi, check the encodings
with objdump, then compare with the model and write the reference. The
generator is deterministic for a given seed (Python 3.15 here).

The pieces can be run by hand, from `tools/testgen/`:

```sh
python3 gen.py --seed 5 --count 2000 --only divs > ../../build/x.in
../../build/oracle/musashi_run ../../build/x.in ../../build/x.out
python3 compare.py ../../build/x.out --show 3
```

## What the generator covers

Every instruction of the 68020 integer set, in user and supervisor
state, with every addressing mode the instruction allows, including the
brief and full extension words with base and outer displacements and
memory indirection before and after indexing:

- moves, arithmetic, logic, compares, shifts and rotates (register and
  memory), bit operations, the eight bit-field instructions with
  immediate and register offsets and widths;
- MULU/MULS and DIVU/DIVS in all word and long forms, with operands
  chosen to hit exact, overflowing and zero-divisor cases;
- ABCD, SBCD, NBCD, PACK, UNPK; CAS and CAS2; CHK, CHK2, CMP2 with
  bounds placed around the register value;
- MOVEM, MOVEP, MOVES, MOVEC (valid and invalid register codes), MOVE to
  and from SR, CCR and USP, the immediate-to-SR/CCR forms;
- branches, DBcc, Scc, TRAPcc, TRAP, TRAPV, JMP, JSR, RTS, RTD, RTR,
  LINK, UNLK, LEA, PEA;
- RTE with frames of format $0, $1 (chains of throwaway frames) and $2,
  and the invalid formats that give a format error;
- STOP, RESET, NOP, BKPT, ILLEGAL, A-line and F-line words;
- privilege violations, trace with T1 and with T0, and interrupts at
  levels 1–7 asserted before the instruction (about 3% of records).

Register values are a mix of edge values (0, 1, $7F, $80, $FFFF,
$80000000 …), small numbers and random numbers. Addresses are random
over the whole 32-bit space, sometimes odd, and stack pointers are
sometimes not long-aligned.

What a record cannot check: bus cycle order, function codes, the
read-modify-write indication, and timing. Address errors and bus errors
are not generated; see the WinUAE plan for those.

## Scopes of the regression, and the full-format modes (S4c)

`make -C tb ref` runs every `tests/ref/random-*.t68.gz` through
`tb/select.py`. The scopes are nested: `s4a` (68000 user-mode
instructions, 68000 modes), `s4b` (plus exceptions, privilege, trace,
interrupts), `s4c` (the same instructions with every addressing mode),
`s4d` (every instruction; the default since S4d). `s4d` is the whole
reference apart from 63 records that need the address error of S4e: a
traced JMP or JSR whose indexed or indirect target is odd (33 JMP, 30
JSR; 23 in `random-1`, 40 in `random-2`). Since S-polish `SCOPE=all`
leaves them out as well (33,936 records run): the reference has the
trace exception with the odd address in its frame, and the core now
takes the 68020's address error inside the JMP or JSR, with no trace
exception (see below).

## The S4d instructions and `random-3`

`random-1` and `random-2` hold 1,905 long multiplies and divides, 2,094
bit-field records, 549 CAS and CAS2, 524 CHK2 and CMP2 and 290 PACK and
UNPK. The generator plants equal operands for CAS and CAS2 and mixes
exact, overflowing and zero divisors, so the outcomes are covered, but
three things were thin or missing:

- CAS2 never had the same compare register twice, nor a compare
  register that is also the second address;
- a bit field of five bytes needs a width above 24, about one memory
  record in ten;
- 64-bit multiplies and divides were about 930 records.

`random-3` (5,892 records, S4d instructions only) was generated for
that with the generator's new option `--extra`, which adds the two CAS2
cases (a quarter and a seventh of the CAS2 records) and picks a width of
0, 1 or 25 to 31 for half of the bit fields. Without `--extra` the
generator's output is what it was, byte for byte. `--only` now takes
several prefixes. The file holds 2,551 bit-field records, 854 CAS and
CAS2, 544 CHK2 and CMP2 and 1,943 long multiplies and divides.

The model's emulation of one Musashi deviation (`cas2-word-extends-dc`)
was put in Musashi's order for the case of one compare register used
twice; before that, two such records came out as unexplained. The
model's own result did not change.

For the S4d instructions the runner also checks:

- CAS and CAS2: `d_rmw` is high on the operand read (both reads of
  CAS2) and on the write or writes that follow, low on a pointer read
  before and on everything after, and low again when the instruction
  has ended;
- bit fields: the instruction reads, and writes if it changes the
  field, exactly the bytes that hold a part of the field: one access of
  1 to 4 bytes and, for five bytes, one more of a single byte at the
  address + 4; nothing at all for a field in a data register.

The full-format extension word has 132 defined combinations of PC or An
base, base suppress, index suppress, base displacement size (none, word,
long) and index/indirect selection (no indirection; pre-indexed,
post-indexed or unindexed indirection, each with no, a word or a long
outer displacement). `random-1` holds 2,449 full-format records in the
S4c scope and reaches all 132, but eleven of them with fewer than five
records (counted on the records whose first operand is the full-format
one). `random-2` was generated for that reason: 6,061 of its records
are in the S4c scope, all full-format, 613 of them MOVEs with a
full-format destination.

Besides the comparison of `tests/FORMAT.md`, the runner checks on every
record what the record itself cannot hold (`docs/INTERFACE.md`): no
write and no read in program space unless the first operand's mode is
PC-relative; for a PC-relative operand without an exception, every read
is a program-space read except the pointer of MOVE's memory indirect
destination; the supervisor bit of the function code; and `d_rmw` on
the byte read of TAS and nowhere else (CAS and CAS2: see below). MOVES records are exempt (their
function code is whatever SFC or DFC holds).

Reserved full-format encodings are in no record (the oracle's behaviour
on them is not a reference). The core decodes them leniently, as SPEC
D-6 says; that is untested.

## Directed tests (since S4b)

What one-instruction records cannot show is tested by three directed
tests, run on the core from `tb/`:

| Command | What it checks | Reference |
|---|---|---|
| `make -C tb opmap` | The class (runs, illegal, privileged, A-line, F-line) of all 65,536 operation words, in supervisor and in user state, each followed by zero extension words. `tb/opmap_check.py` makes the records and compares; `tb_ref -c` runs them. Instructions of later plan steps are listed in `NOT_YET` in that script. | `tests/ref/opmap.txt` |
| `make -C tb directed` (first part) | `tests/directed/exc.s`: a TRAP, autovectored interrupts at levels 1 to 6 taken when MOVE to SR, ANDI to SR, RTE or STOP lowers the mask, a level equal to the mask, a vector number from the device, a bus error on the acknowledge (spurious), STOP woken by an interrupt, level 7 once per edge, the throwaway frame with M = 1, trace with T1 and with T0, an interrupt pending at the start of traced code, user state with privilege violations, ILLEGAL, A-line, F-line, BKPT, CHK, zero divide, TRAPV, TRAPcc, then RESET and MOVEC. Handlers log their SR and the frame. | The same binary on Musashi (`tools/oracle/musashi_prog.c`); the logs must be equal. |
| `make -C tb directed` (second part) | `tests/directed/exc2.s`: the cases where Musashi departs from the manual or from the 68020: a TRAP under T1 (trap, then trace at once), the stacked PC of a format error, trace and interrupt at the same boundary (trace first), NOP not traced and ORI to CCR traced under T0 (changed in S-final), STOP under T1, and (new in S-final) a level 7 request that stays while its handler lowers the mask: a second level 7 interrupt (UM 6.1.9). | `tests/directed/exc2.exp`, written by hand from `docs/spec/exceptions.md` 3.9 and 3.10. |
| `make -C tb wuae SET=BASIC` (also IRQ, EXTSRC, EXTDST, AE, ODDSTK, ODDEXC, ODDIRQ; `WAITS=3` for random wait states) | WinUAE's cputest data for the 68020, read by `tb/tb_wuae.cpp`: every round of every instruction directory of the set, on the core. The data is not in the repository. | The data itself: registers, SR, PC, memory writes, the exception taken and its frame, trace. See `tests/WINUAE.md`. |

Both programs run with no wait states and with 0 to 3 random wait
states on both ports. The test devices they use (an interrupt level
register, the acknowledge mode, a level raised when the processor has
stopped) are described at the top of `tools/oracle/musashi_prog.c`; the
programs raise a level only while the mask blocks it, so the instruction
boundary of every interrupt is the same on Musashi and on the core.

The scope selector `tb/select.py` leaves a few records out of the
scopes `s4b` to `s4d` (9 of `random-1` in scope `s4b`; 23 of `random-1`
and 40 of `random-2` in scope `s4c`): a traced JMP or JSR whose index or
memory indirection makes the target odd. The reference stacks the odd
address in the trace frame. Since S4e the core does the same (the
address error comes after the trace exception, when an instruction would
be fetched from the odd address), the 63 records pass, and the default
scope of `make -C tb ref` is `all`: 33,800 records.

**S-polish:** the core takes the address error as the 68020 does, inside
the transferring instruction and without a trace exception (SPEC D-28).
The 63 records describe the earlier behaviour (Musashi has no address
error at all), so every scope leaves them out; WinUAE's sets AE, ODDSTK,
ODDEXC and ODDIRQ are the check of the new behaviour.

### Bus error and address error (S4e)

`make -C tb directed` also runs `tests/directed/berr.s` on the core, with
no wait states and with 0 to 3, and compares its log with
`tests/directed/berr.exp` (165 lines). The expected log was checked
value by value against `docs/spec/exceptions.md` 3.2, 3.3, 5.5, 6.3 and
7.6 and the choices in `docs/ARCH.md` section 15; it is not an oracle's
output. The program's header describes the handler's log record.

| Test | Case |
|---|---|
| 1, 2 | Read of a long word with (An)+, and of a byte in user state: long frame, status word, fault address, An put back, the instruction runs again |
| 3, 4 | Write of a word: run again by RTE; completed by the handler with DF cleared (RTE must not write) |
| 5, 21 | Read-modify-write: TAS faulting on its read, CAS on its write (RM in the status word) |
| 6, 7 | MOVEM: from memory faulting on the second long word, to memory with -(An) on the first |
| 8, 18 | Exception-frame writes: a TRAP in user state and an interrupt, each faulting on the first write of its frame (the SR in the bus fault frame is the one before the exception) |
| 9, 10, 11 | Instruction fetch: the opcode (short frame), an extension word (long frame), and a faulting prefetch that is never used (no exception) |
| 12 | Address error: JMP and RTS to an odd address (long frame inside the instruction; stacked PC = the JMP's address + 2, the RTS's own address); a branch to an odd address that is not taken (nothing) |
| 23 | Instruction fetch: the opcode is there, the extension word its indexed mode needs is in the pair that faults (short frame, PC = the opcode; S-polish) |
| 13 | RTE with a wrong version number: format error, frame intact, then repaired and returned through |
| 14, 17 | A region that always faults: the handler gives the access up; the handler supplies the data input buffer and the instruction completes without a read |
| 19 | A traced instruction with a read fault: bus error first, trace after the rerun |
| 20 | A write fault with only register instructions behind it: the frame and PC depend on timing, the result must not |
| 15, 16, 22 | Halted: the supervisor stack always faults; the bus error vector is odd; a bus error while RTE loads a bus fault frame (22 makes its short frame with a late write fault since S-polish) |

The bench's devices (`tb/tb_core.cpp`): accesses to `$08038000`-`$0803FFFF`
end with a bus error while `$08000304` (data) or `$08000305` (fetches)
is not zero; when the core halts and `$08000306` is set, the bench
checks that both ports stay quiet for 100 clocks, counts the halt in
`$08000307`, resets the core, and the program continues at its next
phase.

**Musashi and these cases.** `tools/oracle/musashi_prog.c` has the data
device too and the same binary was run on it. As a black box Musashi
models this much of a 68020 bus error: vector 2 is taken, and the SR and
the PC (the faulted instruction) that it stacks; the directed target
compares exactly those four log values of the first fault with the core.
Its frame is not a 68020 frame (format word `$8008`, no status word) and
its own RTE rejects it with a format error, so everything else in
`berr.s` (frames, status word, RTE of them, the undo of An, fetch
faults, address error, halted) is compared with the spec only.

## How Musashi was compared with the manuals

`docs/SPEC.md` was not ready during S2, so the comparison was made
against the manuals directly, through the model. The model was written
first; then every difference between it and Musashi was settled by
reading the manual's text for that instruction. Either the model was
wrong and was fixed, or Musashi disagrees with the manual and the
disagreement was given a name.

After S1 committed `docs/SPEC.md`, its decisions on the same points
(D-2, D-27, D-30, D-31, and the PACK/UNPK default U-I2-19) were read and
agree with the model. One fix came from that reading: the PRM (3.3.5)
names NOP as a change-of-flow instruction for T0 tracing. (S-final took
that one back: the sentence describes the 68040, and WinUAE's cputest
data has no trace for NOP on a 68020. See "What WinUAE's cputest
settled" below.)

A difference only counts as explained when the model, with the named
Musashi deviations switched on, reproduces Musashi's result exactly
(`known.py`). On 260,000 random records (seeds 1, 9 and 11) and on all
131,072 opcode-map records there is no unexplained difference.

### Where Musashi disagrees with the manual

In these cases the reference file holds the model's result and the
record carries a `K` line with the tag.

| tag | Musashi does | the manual says |
| --- | --- | --- |
| `div-overflow-keeps-c` | Leaves C unchanged when DIVU/DIVS overflows. | C is always cleared (PRM, DIVS and DIVU condition codes). |
| `div-zero-keeps-c` | Leaves C unchanged when a divide traps on a zero divisor. | C is always cleared. |
| `divs-min-by-minus-one` | DIVS.W and DIVS.L (32-bit dividend) of $80000000 by –1 give a result (0 for the word form; quotient $80000000 and remainder 0 for the long form) with V clear. | The quotient does not fit, so it is an overflow: V set, operands unchanged. |
| `format-error-stacks-next-pc` | A format error in RTE stacks the address after the RTE. | The stacked PC is the address of the RTE instruction (UM table 6-5). |
| `no-trace-after-trap` | Takes no trace exception after an instruction that traps (TRAP, TRAPV, TRAPcc, CHK, CHK2, zero divide). | The trap is processed first and the trace exception right after it (UM 6.1.7 and 6.1.11). UM 6.1.4 words it differently; see the open points. |
| `pack-unpk-byte-order` | In the –(Ax),–(Ay) forms, treats the first byte fetched (the higher address) as the high byte, and writes the high byte of UNPK's result at the higher address. | The two bytes form a word in memory order, high byte at the lower address (PRM, PACK and UNPK figures). |
| `cas2-word-extends-dc` | CAS2.W, on a failed compare, loads the compare register sign-extended to 32 bits when the memory pointer is an address register. | Only the low word of Dc is replaced. |
| `chk2-signed-only` | CHK2/CMP2: compares as signed numbers only, so bounds meant as unsigned (lower below upper only when read unsigned) always give "out of bounds". With an address register and byte or word size it compares only the low part of the register. Byte bounds read through a PC-relative mode are not sign-extended. | Signed or unsigned bounds both work; an address register is compared in full against the sign-extended bounds (PRM, CHK2 and CMP2). |
| `movem-predec-base-initial` | MOVEM to –(An) with An in the list writes An's initial value. | The 68020 writes the initial value minus the operand size (PRM, MOVEM). |
| `cacr-keeps-clear-bits` | MOVEC to CACR stores bits 2 and 3. | The C and CE bits always read as zero (UM, cache control register). |
| `t0-misses-move-dn-to-sr` | With T0 set, MOVE Dn,SR is not traced (MOVE from memory to SR is). | SR manipulations are traced in T0 mode (UM 6.1.7). |
| `t0-traces-more` | With T0 set, traces CAS, CAS2, MOVEC, MOVES and MOVE An,USP. | The manual does not name them; WinUAE's cputest data has no trace (S-final). Until S-final these records were dropped; now they are kept with the model's result. |
| `t0-traces-nop` | With T0 set, traces NOP. | UM 6.1.7 does not list NOP; WinUAE's cputest data has no trace (S-final). |
| `t0-misses-ccr-immediates` | With T0 set, does not trace ORI, ANDI and EORI to CCR. | Not named by the manual; WinUAE's cputest data has the trace, as for the to-SR forms (S-final). |
| `link-a7-pushes-decremented` | LINK A7 stores A7 minus 4. | Not stated; WinUAE's cputest data has the A7 from before the instruction (S-final, SPEC D-16). |
| `bfffo-register-offset-mod-32` | BFFFO on a data register adds the offset modulo 32. | Not stated; WinUAE's cputest data adds the whole offset (S-final, SPEC D-18). |
| `pack-unpk-a7-steps-two` | PACK and UNPK move A7 by 2 for each of the two bytes of the unpacked side. | Not stated; WinUAE's cputest data moves it by 1 each, a word in all (S-final, SPEC D-26). |
| `fline-no-coprocessor` | Emulates a floating-point coprocessor and some 68040 instructions behind the F line. | With no coprocessor answering, every F-line word takes vector 11; this is also the project's requirement. |

Musashi also executes CALLM and RTM ($06C0–$06FB). This project treats
them as illegal instructions (vector 4), so the generator does not emit
them and the opcode map lists them as `illegal`.

### Points the manual does not settle

Records that depend on these were left out of the reference or marked.
S-final ran WinUAE's cputest data and settled most of them: the last
column of the table and the section after it say how.

| point | what was found |
| --- | --- |
| Which instructions count as a change of flow for T0 tracing | UM 6.1.7 lists branches, jumps, instruction traps, returns and SR manipulations. **Settled by WinUAE:** taken branches, jumps, returns, traps, the SR writers and ORI/ANDI/EORI to CCR are traced; NOP, MOVE to CCR, CAS, CAS2, MOVEC, MOVES and MOVE USP are not. STOP stays traced by this project's choice (the data has no round that shows it). |
| Trace after an instruction trap | UM 6.1.7 and 6.1.11 say the trace exception follows the trap at once. UM 6.1.4 says it is taken after the trap handler's RTE. **Settled by WinUAE:** at once, as the model has it (`K no-trace-after-trap`). |
| Trace after a format error in RTE | UM table 6-4 puts RTE in the group of the instruction traps. **Settled by WinUAE:** no trace exception follows a format error. The model and the core were changed; Musashi agrees here. |
| Format error stack frame | UM 6.1.8 says a short bus fault frame; UM table 6-5 says a four-word format $0 frame with the PC of the RTE. Model and Musashi both use format $0. |
| F-line words with coprocessor id 0 in user state | UM 6.1.5 says privilege violation (a PMMU rule). The model takes vector 11 in both states, as the requirements say, with one exception since S-final: cpSAVE and cpRESTORE words (any coprocessor number, an addressing mode the instruction allows) take the privilege violation in user state (UM 6.1.6 and 7.5.2.3; WinUAE's cputest data agrees). |
| MOVE An,–(An) and MOVE An,(An)+ with the same register | Not stated. Model and Musashi both store the value An had before the instruction. |
| BFFFO on a data register with the offset in a register | Not stated whether the result uses the offset modulo 32. **Settled by WinUAE:** the whole offset is added. |

### What WinUAE's cputest settled (S-final)

`tests/WINUAE.md` describes the run. Every difference between the core
and the data was judged against the manual and `docs/SPEC.md`:

| difference | judgement | what changed |
| --- | --- | --- |
| ABCD, SBCD, NBCD: V after the instruction; C and X of a subtraction with operands that are not decimal | the manual leaves both undefined; the data is the 68020 | core: V cleared; the borrow of the low-digit correction counts (SPEC D-22). The model still lists N and V as undefined. |
| NOP traced under T0 | spec and model were wrong (a 68040 sentence in the PRM) | core, model, `exceptions.md` 3.9, `exc2.s` case D |
| ORI, ANDI, EORI to CCR not traced under T0 | not in the manual; the data is the 68020 | core and model trace them |
| trace exception after a format error | spec reading was wrong | core and model: none |
| cpSAVE and cpRESTORE in user state took vector 11 | core bug against SPEC D-2 and the manual (the opcode map reference had it wrong too) | core, model, `tests/ref/opmap.txt`; `exc.s` uses `$F023` instead of `$F123` |
| LINK A7 | not in the manual; the data is the 68020 | core and model store the old A7 |
| MULU.L, MULS.L 64-bit with Dh = Dl | undefined in the manual | core and model: the high half stays |
| PACK, UNPK with -(A7) on the unpacked side | not in the manual | core and model: 1 per byte |
| BFFFO, data register, offset in a register above 31 | not in the manual | core and model add the whole offset |
| address error: frame, stacked PC, side effects | the manual allows the core's choice; the data is the 68020 | S-final: not changed, apart from the SR of an odd-vector address error. **S-polish: the core does what the data shows** (SPEC D-28); the bench's "address-error-model" class is gone. |
| DBcc to an odd address that falls through because the counter expired | the data has an address error, the manual only for an attempted prefetch | S-final: not changed (32,000 failing rounds). **S-polish: the core takes the address error** (Dn = `$FFFF`, stacked PC = the odd target); set AE has no failure. |

DIV, CHK and CHK2 leave flags undefined (table below). The data holds
the 68020's values for them with a mask; the bench counts rounds that
differ only there as "undefined-ccr" and they are not failures.

### Undefined condition codes (the `U` line)

| instruction | undefined bits |
| --- | --- |
| ABCD, SBCD, NBCD | N, V |
| CHK | Z, V, C always; N too unless the register is negative or above the bound |
| CHK2, CMP2 | N, V |
| DIVU, DIVS on overflow | N, Z |
| DIVU, DIVS with a zero divisor | N, Z, V |

When such an instruction is followed by an exception in the same record,
the stacked SR image holds the undefined bits too, and the `U` line
lists the address of its CCR byte.

## Using the reference with a core

A Verilator test bench needs a memory model with the default contents
function, a way to load and read the core's registers (hierarchical
references), and a signal from the core that marks an instruction
boundary. `tests/FORMAT.md` gives the procedure. Records with a `K` line
hold the manual's answer where Musashi's differs, so a core that copies
Musashi's behaviour would fail them.
