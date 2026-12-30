# Clara68k 030: the MC68030 and its MMU: specification (MS)

Session of 22 December 2026 (row A20 of `docs/PLAN.md`, step 4 of `docs/STUDY_68030.md` 8.2), on the branch
`a20-spec`. Asked for by the owner on 22 December 2026: "can you start work on making the full 030+mmu to
replace the 020 ?"

This document says what a 68030 is to software in this project, completely enough to build and to test from.
It adds to `docs/SPEC.md` (the 68020, which stays as it is) and to `docs/FPU_SPEC.md`; where it says nothing,
those two hold. **No RTL exists for any of it.** A paragraph marked **[trial]** describes microarchitecture
that depends on the timing trial (step 3, branch `a20-trial`) and may change with its result; everything else
is behaviour and does not.

**Sources.** The MC68030 User's Manual, third edition (sections 6, 8, 9 and 11.7; the pages are in the log), the
M68000 Family Programmer's Reference Manual (the 68030's PFLUSH, PLOAD, PMOVE and PTEST), and the owner's chip:
`docs/spec/mmu-chip.md` and the result files of its two probes in `tests/mmu/chip/`. Nothing of the manuals' text or figures
is copied. No other implementation and no emulator's source was read.

**Where the manual and the chip differ, the chip is the specification** (the owner, 20 December 2026, O-49).
Such places are marked "(chip)" with the case names of the result files. Where neither the manual nor the chip
says anything, the choice made here is marked "(choice)" and listed in section 14. What was assumed until the
second probe had run (22 December 2026) is answered in section 15; the places are now marked "(chip)" with the
second probe's case names (`Q05.1`).

**The executable form of sections 3 to 8 is the reference model**, `tools/mmu/mmu_model.py`. It is tested
against every recorded case of the chip (`tools/mmu/test_chip.py`); if this text and the model disagree, that
is a fault of one of them and is settled against the chip's files.

Contents: 1 scope and builds; 2 the registers; 3 what a 68030 does not have, and line F; 4 the four
instructions; 5 translation; 6 the table search; 7 the translation cache; 8 PTEST, PLOAD and PFLUSH in full;
9 bus errors and their frames; 10 the continuation after a fault; 11 how the rest of the design meets the MMU;
12 the MMU block; 13 verification and the acceptance list; 14 choices and differences from the chip; 15 what
the second probe answered; 16 the build in sessions; 17 questions for the owner.

## 1. Scope and builds

| | |
|---|---|
| The goal | A full MC68030 to software: the 68020 of `docs/SPEC.md`, the caches' register bits of a 68030, the paged MMU complete, CALLM and RTM gone, and the bus error model of a 68030 as far as a handler can see it (sections 9 and 10) |
| The build option | `CR68030`, chosen when the bitstream is built (O-42). Without it the design is the 68020 of today, unchanged in behaviour and in timing. With it the personality is a 68030. **The 68020 stays the default until the 68030 has passed the simulation acceptance of section 13.5** (the owner, 22 December 2026). **It passed on 26 December 2026 (13.5): since then the build scripts build the 68030 with its MMU, and the 68020 is the build option, built with `CPU=020` (`syn/cpu.sh`, `README.md`).** The define in the source is still `CR68030`: without it the source is the 68020 |
| With it | The 68882 (`CR68020_FPU`) and the IDE disk (`B64_IDE`) stay in the full build. The caches do not grow |
| The translation cache | 512 entries in two block RAMs (O-39) |
| The caches | physical and always coherent; every cache inhibit bit is stored and reported and changes nothing (O-40). CACR's enable and freeze bits switch the caches since session C1 (27 December 2026; 2.2, `docs/ADAPTER_SPEC.md` 13.5); its other data cache bits change nothing |
| The form of translation | first the simple form, a clock of its own in front of the caches when translation is on (O-41, step 5); measured; then translations beside the caches' recent lines (step 6) |
| Not in the first target | `memory.library` (O-44): the repair-and-return holes of `docs/ARCH.md` section 15 that need a faulting supervisor stack stay (section 10.8) |
| Out of scope | the chip's pins (MMUDIS, CIOUT, CBREQ, STATUS, REFILL), burst fills, cycle-exact timing, a 68EC030 |
| The rule for size and timing | unchanged: 12x (11.75 ns) on all 8 seeds with about 0.5 ns of margin, with the FPU and without; cells reported against 24,288 |

## 2. The registers

### 2.1 The MMU's six registers

Reached only in supervisor state, only with PMOVE (section 4.2).

| Register | Bits | Kept when written | Layout |
|---|---|---|---|
| TC | 32 | `$83FFFFFF` (chip: R01 to R04) | 31 E; 25 SRE; 24 FCL; 23 to 20 PS; 19 to 16 IS; 15 to 12 TIA; 11 to 8 TIB; 7 to 4 TIC; 3 to 0 TID. Bits 30 to 26 read as 0 |
| CRP, SRP | 64 each | **all 64** (chip: R20, R21, R24; O-49) | first long word: 31 L/U; 30 to 16 limit; 1 and 0 DT (the type). Second long word: 31 to 4 the table address, or the offset when DT is 1. The other bits are kept and returned and mean nothing |
| TT0, TT1 | 32 each | `$FFFF8777` (chip: R10 to R13) | 31 to 24 address base; 23 to 16 address mask; 15 E; 10 CI; 9 R/W; 8 RWM; 6 to 4 function code base; 2 to 0 function code mask |
| MMUSR | 16 | `$EE47` (chip: R30) | 15 B; 14 L; 13 S; 11 W; 10 I; 9 M; 6 T; 2 to 0 N |

- **PS** is the page size as a number of address bits: 8 (256 bytes) to 15 (32 KB). The codes 0 to 7 are
  reserved.
- **A reset** (the core's `rst`) clears E in TC, in TT0 and in TT1 and changes no other bit of any of the six.
  The RESET instruction changes nothing. After the FPGA is configured every bit of the six is 0. (The chip
  powers up with arbitrary values and E clear: R00.)
- The registers hold what was written also when the write takes the configuration exception (4.2).

### 2.2 CACR and CAAR

| Bit | Name | Kept | What this design does with it |
|---|---|---|---|
| 0 | EI | yes | `cache_en`. From CACR's first write after a reset the instruction cache is on only with it; and the data cache too, until a write has set ED (`docs/ADAPTER_SPEC.md` 13.5; session C1) |
| 1 | FI | yes | `cache_frz`: the instruction cache is frozen (hits, no fills); the data cache too, until a write has set ED |
| 2 | CEI | reads 0 | as today: the pulse `cache_clre` |
| 3 | CI | reads 0 | as today: the pulse `cache_clr` |
| 4 | IBE | yes | nothing |
| 8 | ED | yes | `cache_den`. From the first write that sets it, the data cache is on only with it (session C1, the owner's wish of 27 December 2026, which replaces O-40's answer for this bit and the next) |
| 9 | FD | yes | `cache_dfrz`: from the first write that sets ED, the data cache is frozen with it |
| 10 | CED | reads 0 | a pulse `cache_dclre`, which the adapter may ignore (its data cache is never stale) |
| 11 | CD | reads 0 | a pulse `cache_dclr`, the same |
| 12 | DBE | yes | nothing |
| 13 | WA | yes | nothing |

All other bits read as 0: all ones written reads back `$00003313`, and `$0808` reads back 0 (chip: R50). A
reset clears the register. CAAR keeps all 32 bits (chip: R51), as today. In a build without `CR68030` CACR is
the 68020's (bits 1 and 0 kept).

What exec does with these bits (how it finds a 68030, `CacheControl()`) is not specified by any allowed
document; it is settled by a boot in simulation (section 13.4).

### 2.3 Everything else

The integer registers, SR, VBR, SFC, DFC, USP, MSP and ISP are the 68020's. MOVEC knows the same eight
registers; any other code takes the illegal instruction trap as today.

## 3. What a 68030 does not have, and line F

- **CALLM and RTM** take the illegal instruction trap, vector 4, in both states (chip: X74 to X77). This core
  does that already.
- **Line F with coprocessor number 0** (the first word is `$F000` to `$F1FF`). The checks are made in this
  order (chip: X00 to X83; O-49):

| Bits 8 to 6 of the first word | Form | In user state | In supervisor state |
|---|---|---|---|
| 000 | general: a command word follows | **privilege violation, vector 8**, whatever the command word and the addressing mode are | the command word is decoded (section 4); anything that is not a valid form of the four instructions takes the line-F trap, vector 11 |
| 001 | PDBcc, PScc, PTRAPcc | **line-F trap, vector 11** | line-F trap |
| 010, 011 | PBcc | **line-F trap** | line-F trap |
| 100, 101 | PSAVE, PRESTORE | privilege violation if the addressing mode is valid for the form (save: control alterable and -(An); restore: control and (An)+); else the line-F trap | line-F trap |
| 110, 111 | (none) | line-F trap (chip: Q07.2, Q07.4, Q07.6, Q07.8) | line-F trap (chip: Q07.1, Q07.3, Q07.5, Q07.7) |

- **Other coprocessor numbers.** Number 1 is the FPU when it is built (`docs/FPU_SPEC.md`). For every number
  that has no coprocessor: the save and restore forms (bits 8 to 6 = 100, 101) take the privilege violation in
  user state **if their addressing mode is valid for the form** (chip: X69, a restore form with (d16,An)), and
  the line-F trap if it is not (chip: X65 with An, X67 with (An)+, both save forms); everything else takes
  the line-F trap in both states (chip: X64 to X73). The session that builds it (S3) checks what the core
  does today (`docs/ARCH.md` section 16) against this rule.
- The frame of the privilege violation and of the line-F trap is format `$0` with the instruction's own
  address, as for every other such trap.

## 4. The four instructions

All are two words: the first word `$F000` + an effective address field, then a command word. **Only control
alterable addressing modes are valid**: (An), (d16,An), (d8,An,Xn) and the full formats with a base register,
(xxx).W, (xxx).L. Dn, An, (An)+, -(An), the PC-relative modes and immediate take the line-F trap (chip: X48
to X59). The order of events in supervisor state: the command word is checked (invalid: line-F trap, nothing
else happens); the effective address is calculated; the instruction acts. None of the four changes the
condition codes.

**The function code field** (five bits, in PFLUSH, PLOAD and PTEST):

| Field | The function code is |
|---|---|
| 1 0 x x x | the three bits x x x |
| 0 1 r r r | bits 2 to 0 of data register r r r |
| 0 0 0 0 0 | SFC |
| 0 0 0 0 1 | DFC |
| anything else | invalid: line-F trap (chip: Q16.1 to Q16.16, eight such words in both states) |

### 4.1 Command words

| Instruction | Command word | Fields |
|---|---|---|
| PMOVE to or from TC, SRP, CRP | `010 ppp w f 0000 0000` | ppp: 000 TC, 010 SRP, 011 CRP. w = 1: register to memory. f: FD, 1 = no flush |
| PMOVE to or from TT0, TT1 | `000 ppp w f 0000 0000` | ppp: 010 TT0, 011 TT1 |
| PMOVE to or from MMUSR | `011 000 w 0 0000 0000` | |
| PLOAD | `0010 00 r 0 000 fffff` | r = 1: PLOADR, 0: PLOADW. fffff: the function code field |
| PFLUSHA | `0010 01 00 000 00000` | (mode 001; mask and function code field zero) |
| PFLUSH by function code | `0011 00 00 mmm fffff` | (mode 100) mmm: the mask. The first word's address field is not used |
| PFLUSH by function code and address | `0011 10 00 mmm fffff` | (mode 110) |
| PTEST | `100 lll r a rrr fffff` | lll: the level, 0 to 7. r = 1: PTESTR. a = 1: the address register rrr gets the last descriptor's address |

**Invalid, and so the line-F trap in supervisor state** (chip: the cases named, and Q16.1 to Q16.16; the rest by the
same rule): any other value of ppp in the three PMOVE groups (X20 to X35); FD set in a move from a register
to memory or in a move to or from MMUSR (X60 to X63); a PMOVE command word with any of bits 7 to 0 set; PLOAD
with any of bits 8 to 5 set (X42); PFLUSH with a mode other than 001, 100 and 110 (X18, X44, X46), or mode 001
with a mask or a function code field that is not zero; PTEST of level 0 with a = 1 (X40); PTEST with a = 0 and
rrr not zero; command words that begin `101`, `110` and `111` and `000 000`, `000 001`, `000 1xx`, `011 001`
and up (X16, X36, X38).

### 4.2 PMOVE

- **Sizes:** 8 bytes for CRP and SRP (the first long word at the lower address), 4 for TC, TT0 and TT1, 2 for
  MMUSR.
- **To memory:** the register's value as section 2.1 keeps it. Nothing else happens.
- **To a register:** the operand is read (all of it; a bus error in the read leaves the register and the
  translation cache as they were), the register is loaded with the kept bits, and then:
  1. **The flush.** A write to TC, CRP, SRP, TT0 or TT1 with FD clear empties the translation cache; with FD
     set it does not; a write to MMUSR never does (chip: A20 to A2B).
  2. **The check.** A write to **TC with E set** in the value: the value is valid if PS is 8 to 15 and
     PS + IS + TIA + TIB + TIC + TID is 32, where the sum of the four index fields stops at the first one
     that is zero (so `7, 0, 6` counts 7). An invalid value is loaded **with E cleared** and takes the
     configuration exception (chip: R41 to R48). With E clear in the value nothing is checked (R05, R06, R4A).
     SRE and FCL are not part of the check (R49). A write to **CRP or SRP with DT = 0**: the register is
     loaded and the configuration exception is taken (R23, R25). TT0, TT1 and MMUSR are never checked.
  3. The flush of step 1 is made also when step 2 takes the exception (chip: Q12.1 to Q12.4).
- **The MMU configuration exception:** vector 56, a frame of format `$2` (`$20E0` in the format word), the
  stacked PC is the next instruction's address and the frame's address field is the PMOVE's own (chip: R23,
  R41). It is taken after the instruction, before a trace exception of the same instruction and before an
  interrupt (choice: the order of `docs/SPEC.md` for instruction-caused exceptions).
- A new value with E set may be written while E is set. All four instructions work whatever E says.
- **After every PMOVE to a register, PFLUSH and PLOAD the instruction stream is fetched again** (as after
  MOVE to SR), so that no instruction word fetched under the old mapping is executed after the instruction
  that changed it (section 11.3). This costs about 5 clocks and is not visible otherwise.

### 4.3 PLOAD, PFLUSH, PTEST

Section 8, after the search and the translation cache that they act on.

## 5. Translation

### 5.1 Which accesses are translated

Every access of the core has a logical address, a function code (1, 2, 5, 6, or 7; MOVES can give any of 0 to
7), a direction, and the mark of a read-modify-write (TAS, CAS, CAS2: both the read and the write carry it).

1. **Function code 7 (CPU space) is never translated and never checked.** That is the interrupt acknowledge,
   and a MOVES with SFC or DFC of 7.
2. **Transparent translation.** If TT0 or TT1 matches, the physical address is the logical address and nothing
   is checked: no protection, no table, no entry. A register matches when all four hold:
   - its E is set;
   - address bits 31 to 24 equal its base in every bit whose mask bit is 0;
   - the function code equals its function code base in every bit whose mask bit is 0;
   - the direction: with RWM set, any access; with RWM clear, a read when R/W is 1 or a write when R/W is 0,
     **and never an access of a read-modify-write** (chip: T00 to T16 by PTEST; the read-modify-write rule is
     the manual's, 9.7.3).
   This works whatever TC's E says.
3. **TC's E clear:** the physical address is the logical address.
4. **Otherwise** the access is translated by the translation cache (section 7), which is filled by the table
   search (section 6).

The reset vectors' two reads and everything else until software sets an E bit are untranslated by rule 3.

### 5.2 An access through the translation cache

For an access that reaches rule 4, with its function code and its logical page (the address without its low
PS bits):

1. No entry for (function code, page): the tables are searched (section 6), as for a read or as for a write
   (a read-modify-write access counts as a write, also its read), an entry is made, and the access is looked
   at again. A miss is not an exception.
2. The entry has B set: **bus error**.
3. The access is a write (or part of a read-modify-write) and the entry has WP set: **bus error**. No search
   is made, even if the tables have changed since (chip: A62).
4. The access is a write (or part of a read-modify-write) and the entry has M clear: the tables are searched
   again as for a write, which sets M in memory; the new entry replaces the old one; the access is looked at
   again (chip: A64). If that search fails, the new entry has B set and rule 2 applies.
5. Otherwise the physical address is the entry's physical page with the low PS bits of the logical address.

**An access that crosses a page boundary** is translated page by page, in the order of its addresses, and
each part is done before the next is translated: when the second part faults, the first part has been done
(a write has reached memory, the first page's M is set), and the bus error names the first byte of the second
page and the number of bytes that are left (chip: F14 to F16; section 9.5).

### 5.3 What a bus error from the MMU is

An ordinary bus error, vector 2, with a frame of format `$A` or `$B`: sections 9 and 10. Its four causes are
those that give an entry its B bit (section 6.4), and a write through an entry with WP.

## 6. The table search

### 6.1 The descriptors

Bits 1 and 0 of a descriptor's first long word are its type DT: 0 invalid; 1 a page descriptor; 2 the next
table has short descriptors (4 bytes each); 3 the next table has long descriptors (8 bytes each). In a table
of the lowest level, 2 and 3 are an indirect descriptor: the address of a page descriptor of the short (2) or
long (3) format.

| Descriptor | Bytes | Fields used by the search |
|---|---|---|
| Root pointer (CRP, SRP) | 8 | first long word: 31 L/U, 30 to 16 limit, 1 and 0 DT. Second: 31 to 4 the table's address; with DT = 1 the offset (section 6.3, step 1) |
| Table, short | 4 | 31 to 4 the next table's address; 3 U; 2 WP; 1 and 0 DT |
| Table, long | 8 | first: 31 L/U; 30 to 16 limit; 8 S; 3 U; 2 WP; 1 and 0 DT. Second: 31 to 4 the next table's address |
| Page, short | 4 | 31 to 8 the page's address; 6 CI; 4 M; 3 U; 2 WP; 1 and 0 DT |
| Page, long | 8 | first: 31 L/U and 30 to 16 limit (looked at only in an early termination descriptor); 8 S; 6 CI; 4 M; 3 U; 2 WP; 1 and 0 DT. Second: 31 to 8 the page's address |
| Indirect, short | 4 | 31 to 2 the address of the page descriptor; 1 and 0 DT |
| Indirect, long | 8 | first: 1 and 0 DT. Second: 31 to 2 the address |
| Invalid | 4 or 8 | DT = 0; nothing else is looked at |

Every other bit of a descriptor in memory is neither looked at nor changed. A table's address is taken with
its low four bits as zeros (chip: Q14.2). A page's address is taken with its low PS bits as zeros (chip: Q15.1
to Q15.4).

### 6.2 What a search is given and what it gives

Given: a function code, a logical address, whether it is for a write, whether it may write the tables
(an access and PLOAD: yes; PTEST: no), and for PTEST the number of levels (1 to 7; 7 means to the end).

It gives: a status (the MMUSR bits B, L, S, W, I, M and the number N), the physical address of the last
descriptor fetched, and, when it has run to an end, what the entry will hold: the physical page, and B, WP,
M and CI.

### 6.3 The steps

The index fields: the logical address is used from bit 31 − IS downwards; TIA, TIB, TIC and TID up to the
first that is zero name the bits of each level's index; what is left below them is the page offset (PS bits).

1. **The root** is SRP if TC's SRE is set and bit 2 of the function code is set, otherwise CRP.
   - DT = 0 (it can be there: section 4.2): the search ends at once and fetches nothing. The entry it leaves has
     B, and M (below). **PTEST of levels 1 to 7 then sets MMUSR to 0 and does not write its address register**
     (chip: Q13.1; section 8.3).
   - **DT = 1** (a page): no table is read. The first index field (TIA's) is compared with the root's limit
     (rule L below), **also when FCL is set** (chip: S057). If it is refused: L and I, N = 0. Otherwise the
     physical address is the logical address plus the root's second long word with its low PS bits taken as
     zeros (the low bits: chip, Q14.1), N = 0, and **the entry has M set and the status has M** (chip: S055,
     S058; O-49). The last descriptor's address is 0.
   - DT = 2 or 3: the first table is at the root's address and has that format.
2. **With FCL set** the first table is indexed by the function code (eight entries), and the root's limit is
   not used (chip: S069, S071). Then the index levels follow. Without FCL the root's limit applies to the
   first index (TIA's).
3. **At each table:** the descriptor at the table's address + index × 4 or × 8 is fetched (a long descriptor
   is two long words). N goes up by one and this is now the last descriptor's address. Then by its type:
4. **DT = 0:** the search ends as invalid: I. Descriptors above it that were marked used stay so (chip: S005,
   S006).
5. **A table descriptor** (DT = 2 or 3 with an index level left):
   - its WP is collected into the status (W);
   - if it is long and has S set and bit 2 of the function code is clear, the status gets S, and from here on
     nothing is written into this descriptor or any below it (chip: S062, S064);
   - **if it is long, its limit is compared with the next level's index (rule L). If it is refused the search
     ends: L and I, and this descriptor is not changed** (chip: S050, S052; O-49);
   - otherwise, if the search may write and no S was found so far and its U is clear, its first long word is
     written back with U set;
   - if PTEST's level is reached (N equals it), the search stops here with the status so far (no I);
   - otherwise the next table is at its address, in the format of its DT. The address is bits 31 to 4 of
     the descriptor: the used bit that the search has just written into its copy is not part of it (the
     trial's finding 5; a table of the trial's stand-in was once looked for 8 bytes too high).
6. **A page descriptor** (DT = 1) ends the search.
   - Its WP is collected. If it is long and has S set and bit 2 of the function code is clear: S.
   - If index levels are left it is an **early termination**. If it is long, its limit is compared with the
     next level's index (rule L); refused: L and I, the descriptor not changed (chip: S054). The physical
     address is the descriptor's page address **plus** the logical address's bits below this level's index
     (the unused indexes and the page offset): a true addition with its carries (chip: S034 to S037).
     Otherwise the physical address is the page address with the page offset.
   - If the status has S: the entry gets B; nothing is written.
   - Otherwise, if the search may write: U is set if clear; **M is set if the search is for a write, no WP
     was collected anywhere on the way, and M is clear**; both in one write of the first long word, and no
     write if nothing changes (chip: S010 to S029).
   - The status gets M if the descriptor's M is set (after that write).
7. **An indirect descriptor** (DT = 2 or 3 at the lowest level): if PTEST's level is reached the search stops
   here. Otherwise one more descriptor is fetched from its address, in the format of its DT (N goes up, and
   that is the last descriptor's address). It must be a page descriptor: then step 6. If it is invalid or
   another indirect descriptor the search ends as invalid: I (chip: S042, S043). **The indirect descriptor is
   never written** (chip: S038 to S044).
8. **A bus error on a descriptor fetch or write-back** ends the search: B and I.
9. **The search runs to its end under an S violation**, so N and the last descriptor are those of the page
   descriptor, and the status has S without I (chip: S060, S062, S064, F48).

**Rule L** (a limit): with L/U set the index must not be below the limit; with L/U clear it must not be above
it. A short descriptor has no limit.

The search never clears U or M, and writes a descriptor at most once. A search for a read never sets M.
PTEST's search writes nothing (chip: every step a of group S). The search runs the same with TC's E clear
(chip: S097 to S099): PLOAD and PTEST work with translation off.

### 6.4 The entry a search makes

Made by an access's miss and by PLOAD; never by PTEST.

| Field | Value |
|---|---|
| key | the function code and the logical page |
| B | the search ended with I, L or B, or the status has S |
| WP | W of the status |
| M | of a search that found a page: M of the status (so: set by a write that was allowed; set already in the descriptor; always for a root of type page). **Of a failed search (B set): bit 4 of the first long word of the last descriptor the search fetched, and 1 when it fetched none** (chip: `docs/spec/mmu-chip.md` 11.4; S043b, S046b, S056b, Q06.3, Q13.1 for 1 and every other failed search for 0). It has no effect on an access (B refuses first); PTEST level 0 shows it |
| CI | the page descriptor's CI, or 0 where there is none |
| physical page | of the physical address above (not meaningful with B) |

## 7. The translation cache, as software sees it

This design's cache has **512 entries** (O-39). **An entry's place is given by the 9 logical address bits just
above the page offset and by the function code: function code bit 2 flips the upper of the nine bits and
function code bit 0 the one below it** (O-180, the owner on 23 December 2026: "yes, before S6"; until then the
nine bits alone). So one page has four places, one each for user data (function code 1), user program (2),
supervisor data (5) and supervisor program (6), and code and data of one page, or supervisor and user accesses
to it, each keep their entry. The chip's cache has 22 entries that hold any pages. What software can see of
either, and what this design does:

| Property | The chip | This design |
|---|---|---|
| An entry is found by | function code and the 24 upper address bits, less the bits inside the page; the bits the initial shift skips are compared (A51) | the same compare, on the one entry that the 9 bits and the function code select |
| An entry of a failed search (B) stays until flushed, reloaded or replaced; so does WP | yes (A60 to A63, F25) | **the same** |
| A new entry replaces | an invalid one, or one chosen by a rule not defined (A40, A41) | the entry in its place. So these cannot both have an entry, and PTEST of level 0 may report "no entry" where the chip would still have one: two pages whose 9 bits are equal, under function codes with the same bits 2 and 0; one page under two function codes that differ only in bit 1 (1 and 3, 5 and 7, 0 and 2, 4 and 6: none of these pairs is two of the four codes a program's accesses have); and page X under one function code with page X + 128, X + 256 or X + 384 (counted in pages, within the 512) under a function code whose bits 2 and 0 differ in just that way |
| PLOAD | removes an entry for the address, then makes the new one | the same |
| PFLUSHA; PMOVE to TC, CRP, SRP, TT0, TT1 without FD | empty it | the same |
| PFLUSH by function code and mask | removes the entries of the selected function codes | **may remove more: all entries.** Removing more than asked is always allowed |
| PFLUSH by function code, mask and address | removes that page's entries in the selected function codes | **the same** (chip: A12, A13, A16 compare the same): it looks at the page's four places in turn, and at each removes the entry if it is of that page and its function code is one the mask selects; no entry of another page is removed |
| A reset | does not empty it | **empties it** (choice: section 14) |
| A block mapped by one early termination descriptor | one entry for each page used (A50) | the same |

**What software may rely on, here as on the chip:** after a flush that covers an entry, the next access
searches the tables; an access never uses a translation that a flush covering it has removed; without a flush
an old entry may or may not still be used. A handler that repairs a table must flush or reload the entry.

**Why the function code is in the index.** Until 23 December 2026 the place was the nine address bits alone
and the function code was only in the entry's tag. With the usual tables (no FCL, SRE clear) a page that is read
as data and fetched as program, or that supervisor and user code both touch, then had one entry, and the
entry was searched for again each time the function code changed. The timing trial saw it first
(`docs/TRIAL_68030.md` section 8, finding 4), and session S5 measured it in the design: 40 to 72 clocks per
instruction on the five profiler loads, because every turn was a search of the tables (question O-110, then
O-180). With the two flips the same loads cost what the look-up's three clocks cost (12.3). The index is one
function of the function code and the address in the block (`tlb_ix` in `rtl/mmu/cr_mmu.v`) and in the model
(`_ix`), and the vectors hold it.

**What the choice of bits 2 and 0 means.** Bit 2 tells supervisor from user and bit 0 data from program, for
the four function codes that the core's own accesses have. Function codes 0, 3, 4 and 7 can come only from
MOVES, PLOAD, PTEST and PFLUSH; each shares its place with the code that differs in bit 1, and the tag (which
holds all three bits) keeps them apart, so the only cost is that the two cannot have an entry for one page at
the same time.

**The rule for the unit bench** (section 13.2): the block's translation cache is the model's `idx512` exactly:
which entry a load replaces (the place is the model's `_ix`) and what each flush removes are as this section
says, so the vectors' answers are exact. The model's other two policies (`chip22`, `unbounded`) are for the comparison with the chip.

## 8. PTEST, PLOAD and PFLUSH in full

### 8.1 PLOAD

PLOADR and PLOADW search the tables for the effective address (the address itself, not what is stored there)
with the given function code, as a read's or a write's miss would: the used and modified bits are written by
the rules of section 6. First an entry for the address is removed, then the new entry is made (section 6.4),
also when the search failed. MMUSR is not changed (chip: A30). Transparent translation is not looked at: an
entry is made also for an address that a TT register covers (chip: Q20.1, Q20.2).

### 8.2 PFLUSH

| Form | Removes |
|---|---|
| PFLUSHA | every entry |
| by function code and mask | the entries whose function code equals the given one in every bit whose **mask bit is 1** (chip: A10, A11, A14, A15) |
| by function code, mask and address | of those, the entries for the page of the effective address (A12, A13, A16) |

MMUSR is not changed. Section 7 says what this design removes beyond that: the form without an address
removes every entry; the form with an address removes exactly what the table says.

### 8.3 PTEST

**Level 0** looks the address up and searches nothing. It changes neither the tables nor the translation
cache.

| MMUSR bit | Level 0 |
|---|---|
| T | set if TT0 or TT1 matches the address and function code, as a read for PTESTR and as a write for PTESTW (never as a read-modify-write) |
| I | set if there is no entry for (function code, page), or the entry has B |
| B | set if the entry has B |
| W | set if the entry has WP |
| W | set if the entry has WP and not B |
| M | set if the entry has M, also with B |
| L, S, N | 0 |

So a transparently translated address with no entry gives `$0440` (chip: T00; Q17.1), and `$0400` when the
register does not match the direction asked (Q17.2). With T set the manual calls the other bits undefined;
with I set it calls W and M undefined. The chip shows M of an entry of a failed search by the rule of 6.4
(`$8600` or `$8400`) and never W with B, and **this design does the same** (chip; until the second probe an
entry with B reported B and I alone). No entry reports I alone. The comparison with the chip's files looks at
all 16 bits.

**Levels 1 to 7** search the tables without writing them (section 6) and stop after that many descriptors.
MMUSR gets the status: B, L, S, W, I, M and N as section 6.3 sets them; T is 0 (the transparent registers are
not looked at; chip: Q17.1, Q17.2). M is shown only when the search found a page. N is the number of descriptors fetched (chip: open point 9): the level of an
early termination or of an invalid descriptor; one more for an indirection and for the function code table;
0 for a root of type page and for a limit that refuses at the root; never more than the level asked for
(chip: Q28.1a, 5 for a function code table, three levels and an indirection). **With a root pointer of type 0
MMUSR becomes 0**: no I, no N (chip: Q13.1).

**With an address register** (a = 1, levels 1 to 7 only): the register gets the physical address of the last
descriptor fetched (of a long one: its first long word). When no descriptor was fetched the manual gives 0
for a root of type page (chip: S055a, Q05.4 to Q05.6) and nothing for a limit that refuses at a root of type
table, where **the chip returns the function code asked with, and so does this design** (chip: Q05.1 to Q05.3
with function codes 1, 5 and 6; S046a, S048a). The same value is given when the first fetch of a search ends
in a bus error (choice: the chip was not asked). **With a root pointer of type 0 the register is not written**
(chip: Q13.1: it kept its `$A1A1A1A1`): the block says so with `k_aw` (12.2), and the core writes the register
only then.

## 9. Bus errors and their frames

### 9.1 The causes

| Cause | From |
|---|---|
| An access through an entry with B (an invalid descriptor, a limit, a supervisor-only page reached by a user access, a bus error in the search) | the MMU block |
| A write, or any access of a read-modify-write, through an entry with WP | the MMU block |
| The bus error input of the port (the Amiga's BERR, an access to CPU space that the adapter refuses) | the adapter, as today |

The core cannot tell them apart and need not: a handler asks PTEST. All arrive at the core's ports in place
of the acknowledge. **A fault of the MMU is decided before the access leaves the block:** nothing that faults
enters the SDRAM write buffer, the Chip RAM queue or a bus cycle.

### 9.2 The frames

The 68020's formats, as today (`docs/ARCH.md` section 15), with the fields a handler written for the chip
uses. Offsets from the stack pointer.

| Offset | Field | `$A` (32 bytes) | `$B` (92 bytes) |
|---|---|---|---|
| +`$00` | SR | yes | yes |
| +`$02` | PC | yes | yes |
| +`$06` | format and vector offset | `$A008` | `$B008` |
| +`$0A` | special status word | yes | yes |
| +`$0C` | image of stage C | yes | yes |
| +`$0E` | image of stage B | yes | yes |
| +`$10` | fault address (a data fault) | yes | yes |
| +`$18` | data output buffer | yes | yes |
| +`$24` | address of stage B | no: it is PC + 4 | yes |
| +`$2C` | data input buffer | no | yes |
| +`$36` | bits 15 to 12: the version | no | 2 for a frame of the 68030 build (1 in the 68020 build; the chip's own is `$F`) |
| the rest | internal | 4 words | 30 words: the record of section 10.4 |

**The special status word:**

| Bit | Name | Meaning |
|---|---|---|
| 15 | FC | the word of stage C was needed and its fetch faulted |
| 14 | FB | the same for stage B |
| 13 | RC | stage C's image in the frame is not to be used: RTE fetches the word again |
| 12 | RB | the same for stage B |
| 8 | DF | a data cycle faulted: RTE runs it again unless the handler clears the bit |
| 7 | RM | the data cycle belongs to a read-modify-write |
| 6 | RW | 1: the data cycle is a read |
| 5, 4 | SIZE | of the data cycle, what is left of it: 01 a byte, 10 a word, 11 three bytes, 00 a long word |
| 2 to 0 | | the function code of the data cycle |

Bits 11 to 9 and 3 are not defined by the manual; the chip sets them (`docs/spec/mmu-chip.md` 7.1). **Here
they are 0**, and a comparison with the chip's files masks them. For a fetch fault the low byte is not
defined either (the chip leaves an old value there); here it is 0.

**Stage C and stage B** are the two words of the instruction stream behind the last one the instruction has
taken: stage C at the stage B address − 2, stage B at the stage B address. In a data fault's frame of the
chip both images hold the words and RC and RB are clear (every data fault the probe took). **Here:** an image
is written with its word and its rerun bit is clear if the core holds that word when the fault is taken;
otherwise its rerun bit is set, which the manual allows at any time. The second probe found that RTE uses an
image whose rerun bit is clear (chip: Q01.7, Q01.8: a word the handler put into stage C's or stage B's image
was executed), and that the chip does set RC and RB in a data fault's frame, together with FC, when the words
behind the instruction could not be fetched (Q01.1; D-7).

**As built (session S6, 23 December 2026).** What the 68030 build writes into a frame, and reads back:

| Field | What it is here |
|---|---|
| +`$24`, the address of stage B (long frame) | the address of the next word the instruction has not taken, + 2 |
| +`$0C`, +`$0E`, the images (long frame) | the words at that address − 2 and at it, when the queue holds them. Stage B's is held only if stage C's is |
| +`$0C`, +`$0E` (short frame) | the words at the stacked PC and at PC + 2 (the chip's: at PC + 2 and PC + 4; D-18) |
| RC, RB | set for an image that is not held. Never RB clear with RC set |
| FC, FB (a fetch fault only) | FC is set with RC. FB is set when the fetch has faulted, stage B's word is not held, and stage C's word is held or is the first word of its long word (stage B's word is then in the long word that faulted) |
| +`$10`, the fault address of a fetch fault | the address of the first word that is missing: the stage B address − 2 with RC set, the stage B address otherwise |
| the special status word of a fetch fault | `$F000` (both words missing, in the long word that faulted), `$B000` (both missing, stage B's in the next long word), `$5000` (stage C's held, stage B's faulted) |
| +`$2C`, the data input buffer | the value last read; after a fault in the second part of a read, the bytes already read in their place and 0 in the lowest byte (9.5) |
| +`$36` | bits 15 to 12: 2. Bits 8, 7 (S7): in a register list, the reads of the register in progress that were done before the faulted one. Bit 6: bit 1 of the instruction's address (where its first word lies in the record's long words). Bits 5, 4: the bytes done of a page-crossing read. Bits 3 to 0: NW, the count of words the instruction has taken |
| +`$3C` to +`$53` | six long words of the record: the instruction's words as they were fetched, long word by long word; its first word is the upper or the lower word of the first by bit 6 above |
| +`$08` (S7) | a register list from memory: the registers still to be moved, the one in progress among them, as the instruction's mask has them |
| +`$1C`, +`$20`, +`$30`, +`$38`, +`$54`, +`$58` (S7) | the record's six values, in the order of the reads |
| +`$28` (S7) | the other address: the traced instruction's address when trace is pending, else the instruction's own |
| +`$34` (S7) | bits 15 to 10: NA. Bits 9 to 7: NV. Bit 6: the fault is a read of a register list. Bit 5: trace pending. Bits 4 to 0: the codes X, N, Z, V, C of the instruction's start. All of an instruction that has begun; in the frame of a fault between two instructions the counts are 0 and the codes are those of the stacked SR |

**NA as built counts the accesses the instruction has begun, the faulted one among them** (10.4 says "before
the faulted one"; the frame's word is one more than that for a data fault inside an instruction). RTE takes one
off again when the frame's cycle is a read that is to be made again. The layout is this core's and no software
reads it; `tb/mmu30/rc.s` and the restart sweep do.

**What a board showed first (session T1, 26 December 2026).** On the owner's board the two probes ran to END,
and ten of their cases were not the chip's and not the bench's. In six the frame of a read is `$B008` as on
the chip with the special status word `$1145` where the chip and the bench have `$0145` (S046d, S048d, S056d,
S057d and A60 of the first probe; F49 of both). In three the frame of a write is the long one of D-17 with
RB, or RC and RB (F13 of both probes: `$1122`; A62 of the first and Q06.3 of the second: `$3105`). The tenth
(Q02.3) was the comparison's own error with a data value and no difference of a frame.

**The cause is where the probe's slot lay.** The probes run each case from a slot in their own data. On the
board it lay at `$0803053C` (first probe) and `$0803047C` (second): the last long word of a line of 16 bytes of
the instruction cache. The words behind the slot's instruction are in the next line, which the SDRAM fills in
twelve clocks or more (the bench of core and block gives the board's frames from fills of 12 clocks on), and a data fault that the MMU decides at once (an entry of the translation cache that
refuses, or the root pointer's limit) is taken before that line has arrived. The words behind the instruction
are then not held, and the rule above sets their rerun bits. The bench of core and block answers every fetch
in the next clock (or after up to three), so it never showed this; the bench of the whole design had not run
the probes. Both do now (13.3, 13.4).

**It is not a fault.** By the manual (MC68030UM, section 8.2.1, pages 8-28 and 8-29, and the table of 8.4,
pages 8-33 and 8-34) a rerun bit that is set without its fault bit says that the word was not fetched and that
RTE fetches it; a handler is to take any combination of the two rerun bits with DF; and software is not to
expect a certain frame format for a certain fault. A handler that repairs and returns, and one that completes
the cycle (the data input buffer, DF cleared) and returns, both continue: RTE fetches the words whose rerun
bit is set. Never RC without RB, never a rerun bit for a word that is held, never FC or FB in these frames.
`tb/mmu30/lf.s` proves the continuation in exactly this state, on core and block and on the whole design:
a read repaired, a read completed, a read beyond the root's limit, a write, a read-modify-write of a
write-protected page, MOVES, and a long write over a page's end, each at all eight word places of a line,
with an empty translation cache and with the entry loaded, and behind each the following instructions run
once and only once. On the whole design a read in a line's last long word gives `$1145` and in its last word
`$3145`, as the board's frames. The chip differs only in when it takes the fault: it has the two words
before it stacks the frame (every data fault of the probes). Section 14, D-24.

The data output buffer of a read's frame is the value last written by anything (the chip has 1 there: F23).

### 9.3 Which frame, and which PC

| Fault | Format | Stacked PC | The chip | Chip's cases |
|---|---|---|---|---|
| A read, or a write that is not the instruction's last access, or any cycle of TAS, CAS, CAS2 | `$B` | the instruction | the same | F00 to F02, F09 to F12, F33 to F38 |
| A write that is the instruction's last access (the instruction is over) | `$A` | the next instruction to run | the same for MOVE, ADDQ, ADDX and MOVES; **`$B` at the instruction for the last write of MOVEM** | F03 to F08, F13, F35, F36, F39; F37 |
| The same while a trace exception of that instruction is pending | `$B` | the next instruction | **`$B` at the instruction** | F46 |
| A fetch fault on a word the running instruction needs | `$B` | the instruction | the same | (F18) |
| A fetch fault on the first word of the next instruction (the one before it is over) | `$B` | **that next instruction** (the address that faulted) | `$B` at the instruction before, or `$A` at it when that instruction is one word long | F18, F22, F41 |
| An address error | `$B` | as `docs/SPEC.md` D-28 | | |

The three places in bold are differences from the chip (section 14, D-3 to D-5). In each the handler's two
ways out (repair, or complete) end with the same result as on the chip.

**As built (S6): the second row is `$A` only when the fault is taken between two instructions.** The core does
not wait for a last write, and with a memory that answers in two clocks or more the next instruction has
started by the time the fault arrives. The frame is then `$B`, with that next instruction's address as its PC
(the same PC as the chip's `$A` frame has), that instruction's record and stream, and the write's own status
word, address and data output buffer. RTE runs the write again (or not, if DF was cleared) and the instruction
that had started is continued from the record. Every last write of the two probes is such a frame here
(F03 to F08, F13, F15, F26, F32, the second frames of F36 and F39; Q02.1 to Q02.5, Q06.3, Q18.1): D-17 and
question O-190.

A write is "the instruction's last access" when the core has nothing more to do for the instruction but wait
for that write. As today the core does not wait for it, so instructions that touch no memory may have run by
the time the fault arrives; the stacked PC is where execution stands. **With trace on (T1, or T0 at a change
of flow) the core waits for an instruction's last write before the instruction ends**, so the fault belongs
to that instruction and its trace exception is taken after it (10.6). That wait is the only clock cost of
this section, and only under trace.

### 9.4 The order of exceptions

A bus error is taken before a trace exception and before an interrupt that wait at the same place (chip:
F45 to F47, the bus error first). The pending trace is kept through the bus error (section 10.6).

**A double bus fault** (the core halts, `halted`): a bus error or an address error from the moment a bus
error, an address error or a reset is taken until its frame is written, its vector read and the first word of
its handler fetched; and a bus error or address error on one of RTE's own reads of a bus fault frame. **A
fault on the fetch of the instruction that RTE returns to is not a double fault** (today it is, and halts at
379 of 670 points of the restart sweep's row e).

### 9.5 A fault in the second part of an access that crosses a page boundary

(Section 5.2.) The block ends the access with the bus error and tells the core how many bytes were done
(1 to 3). The frame's fault address is the access's address plus that number, its SIZE is what is left, its
data output buffer is the whole value of a write as the instruction gave it (chip: F15), and for a read the
bytes already read are kept in the frame's record. Then:

- **DF left set, a write:** RTE runs the rest again, the bytes that are left at the frame's address. The first
  part is not written a second time.
- **DF left set, a read:** the instruction is run again and makes the whole read again.
- **DF cleared, a write:** nothing more is written (chip: Q02.1 to Q02.3). With the page repaired and DF left
  set, the rest alone is written at the frame's address (Q02.4, Q02.5).
- **DF cleared, a read:** **the whole operand is taken from the frame's data input buffer** (chip: Q02.6 to
  Q02.8: a long word read at +`$FFE`, +`$FFD` and +`$FFF` completed with `$C0DE0011` in the buffer gives
  `$C0DE0011` each time; Q02.9: a word gives the buffer's low word). When the frame is written, the buffer
  holds the bytes already read in their place in the operand (chip: F14, F16), so a handler that fills in only
  the bytes that are missing gets the right value too. Until the second probe this was assumed otherwise (the
  bytes already read, then the buffer's low bytes): that split is not built.

**As built (S6, C-2):** the block gives the bytes already read with the bus error (`cd_pdata`, the core's
`d_pdata`), and the core puts them into the data input buffer when it takes the fault; the count of bytes done
is in the version word (9.2). RTE of such a frame with DF cleared gives the instruction's read, when it comes
again, the whole buffer: the read is known by the operand's own address, which RTE forms from the frame's fault
address and the count (the address of the page's first byte, less the bytes done).

## 10. The continuation after a fault

### 10.1 What must work

The eight rows of `docs/STUDY_68030.md` 4.6.1, each seen on the chip (`docs/spec/mmu-chip.md` 7.3). For this
core as it is, the restart sweep (`tb/restart`) shows a and b working and c, d and e never ending or halting.

| Row | Case | What the core must do |
|---|---|---|
| a | one faulted read; the handler puts the value in the data input buffer and clears DF | the instruction goes on with the value: a byte or a word from the buffer's low end |
| b | one faulted write; the handler clears DF | the write is not made; the program goes on |
| c | several faulted reads in one instruction, each completed, the page left invalid | one bus error for each, each with the instruction's PC; the instruction ends with all the values |
| d | a faulted write with more accesses behind it, each completed | one bus error for each write, in the order of the writes; nothing is written twice |
| e | a faulted instruction fetch; the handler puts the word into the image of the stage whose fault bit is set and clears its rerun bit | the word from the frame is used; the next word that faults is a new bus error; code in an invalid page runs to its end |
| f | RC and RB in a data fault's frame | clear when the images hold the words (9.2) |
| g | TAS, CAS or CAS2 with DF cleared | the instruction is taken as done: nothing more is read or written, the stacked condition codes are left as they are (chip: Q03.1 to Q03.5 and Q03.7, with the codes preset to `$1F` and to `$00`; CAS2 makes no second fault), execution goes on behind it |
| h | a traced instruction with a fault | the bus error, and after RTE the trace exception with the next instruction's address and the traced instruction's own in its frame |

And the handler's other way, **repair and return** (DF and the rerun bits left as they are): the faulted
cycle is made again. That works today at 1,590 of 1,662 points; what the continuation changes in it is said
in 10.8.

### 10.2 The two ways, and the choice

The study named two ways to close rows c, d and e:

1. **Continue as the chip does:** the fault saves the place in the instruction and the working registers
   into the long frame's internal words, and RTE takes them back.
2. **Per instruction:** each instruction with several accesses counts the accesses done and skips them on
   the second run.

**Chosen: the first way's contract, built on this core's restart: the instruction is run again from its
start, and what it had already done is replayed from a record in the frame.** The frame's internal words
carry, for the instruction in progress, how many data accesses it has done, the values it has read, and the
instruction words it has taken. RTE loads that record; the instruction starts again as any instruction
starts; its first accesses are answered from the record and not made; from the first access that is not in
the record it runs as always. The second way is kept for one thing only: the instructions that move a list
of registers and could outgrow the record (10.5).

Why not the second way alone. The restart sweep showed that two of the causes are not instructions: a memory
indirect address whose pointer and operand both fault, and the instruction stream, which is every
instruction (the study's 4.6.2). A count per instruction also does not keep values: CMPM and ADDX with both
operands faulting need the first operand's value at the second fault. 70 of the 248 forms of the sweep, in 15
of its 29 classes, would each need microcode of their own (the first flow ROM bank has 28 words free, so all of it would go to
the second).

Why not the first way as the chip builds it (the sequencer's place and registers saved, and a jump back into
the middle of the instruction). In this core the first step of an instruction is not a word of the flow ROM:
it is made from the entry ROM, the early decode and the built-in address steps (`docs/ARCH.md` 3.2), and the
successor of every word is read while the word runs. A way back into the middle would be a second entry into
the paths that three timing rounds have restructured (`docs/ARCH.md` sections 12, 13, 18, 19), would have to
carry every temporary of the core and of the FPU (its operand registers and its own sequencer), and would
make every waiting word of 996 flow words a place to resume, each to be tested. The replay needs none of
that: the instruction's own flow is not changed, nothing enters it in the middle, and the one new mechanism
sits at two narrow places, the data port's unit and the instruction stream. It is also what the core does
today for one read (the data input buffer taken once by the instruction run again), made general.

What the replay rests on: **an instruction run again with the same inputs makes the same accesses in the
same order.** Its inputs are the registers, the condition codes, the instruction words and the values read.
The registers are as at the start because an instruction changes none before its last access, except the
address registers of (An)+ and -(An), which the undo log puts back (as today), and the register lists of
10.5. The condition codes are put back from the record. The words and the values come from the record.

### 10.3 The rules

**While an instruction runs** the core counts its data accesses (NA), keeps the values of its reads (up to
six long words) and keeps the words it has taken from the stream (up to eleven). All three start empty at
every instruction's start. The condition codes at the instruction's start are kept (five flip-flops).

**When a bus error is taken inside an instruction** (frame `$B`), the record is written into the frame's
internal words: NA, the values, the words, the condition codes of the start, and for a page-crossing read
the bytes already read. NA counts the accesses before the faulted one. The stacked SR is the SR at the
fault, as today.

**RTE of a frame `$B` of version 2** reads the special status word and the record, and then:

| The frame says | RTE does |
|---|---|
| DF = 1, a write (RW = 0), RM = 0 | runs the write again from the frame (address, size, function code, data output buffer); a fault on it is a new bus error with the same record. Then the write counts as done: NA + 1 |
| DF = 1, a read, RM = 0 | nothing: the instruction will make the read |
| DF = 0, a write, RM = 0 | the write counts as done: NA + 1 |
| DF = 0, a read, RM = 0 | the value (the data input buffer; for a page-crossing read the whole operand is the buffer's, 9.5) becomes the next value of the record; the read counts as done: NA + 1 |
| RM = 1, DF = 1 | the record is dropped: the whole instruction runs again from nothing (chip: F27) |
| RM = 1, DF = 0 | **the instruction is taken as done**: execution goes on behind it, at the continuation address of the record; the record is dropped (chip: F40) |
| RC = 0 | stage C's image is the stream word at the stage B address − 2 |
| RB = 0 | stage B's image is the stream word at the stage B address |
| a rerun bit set | that word is fetched (again) |

Then the SR and the PC are loaded from the frame and the instruction at the PC starts **with the record
armed**: its condition codes are those of the record; the stream gives it the record's words and then the
stage images before anything is fetched; its first NA data accesses are not made: a read is answered with
the record's next value, a write is dropped. After that everything is as always, and the record goes on
growing in case the instruction faults again.

**No interrupt is taken between RTE of a bus fault frame and the instruction that RTE returns to** (session
X1, 28 December 2026; 10.13). From the moment RTE has read the frame's status word the core does not look at
the interrupt lines; it looks again when that instruction has been dispatched, so an interrupt that waits is
taken where that instruction ends, or one instruction later if it is a short one. The hold also ends when a
bus error or address error is taken in the instruction's place (the fetch of its first word faults), and
when the pending trace exception of 10.6 is taken there. This is what the chip does: RTE of a long frame
continues the instruction that was suspended, and interrupts are looked at where an instruction ends
(MC68030UM, sections 8.1.7, 8.1.9 and 8.2). Until session X1 an interrupt that waited at RTE's end was taken
first and the record was dropped, so the completed accesses faulted again; a handler that asks for an
interrupt before every return (MuForce does) then never got past one fault.

A trace exception that is taken before that instruction starts (10.6: the frame's trace pending) leaves the
rest of the frame's work undone: the record is dropped and the instruction, when it runs, starts from
nothing. By then RTE has run the frame's write again or dropped it, and a frame with the trace pending has
no completed read.

**A frame `$A`** carries no record: the instruction before it is over. RTE runs its write again if DF is set
and takes the stage images by their rerun bits; execution goes on at the stacked PC.

**A fetch fault on the first word of the next instruction** is a frame `$B` with an empty record, the PC of
that instruction, the stage B address = PC + 2 and FC set; FB is set too when stage B's word lies in the
same long word (it has faulted with it). **A fetch fault on a later word of an instruction** is the same
with the record's words in front: the stage B address is the address of the missing word + 2.

### 10.4 The record

Thirty internal words of the long frame hold it. Software must not read it; the layout is this core's and is
fixed by the session that builds it. Its contents:

| Item | Size | What |
|---|---|---|
| NA | 6 bits | data accesses of the instruction that are done |
| NV, values | 3 bits, 6 long words | the values of the reads among them, in order |
| NW, words | 4 bits, 11 words | the instruction's words taken so far, from the PC upwards |
| condition codes | 5 bits | X, N, Z, V, C at the instruction's start |
| bytes done, partial value | 2 bits, 1 long word | of a page-crossing access (9.5) |
| trace pending | 1 bit | 10.6 |
| the other address | 1 long word | the continuation address for row g; the traced instruction's address for 10.6 |
| list position | 5 bits | 10.5 |

That is 12 + 11 + 2 + 2 + 2 words and 26 bits: 30 words with the bits in two of them. The version number 2
in the word at +`$36` says that the record is there; RTE of a long frame with another version takes the
format error as today.

**Six values and eleven words are enough** for every instruction but those of 10.5: the longest instruction
is eleven words (a MOVE with two memory indirect operands), and the most reads before the last access are
four (MOVEP.L from memory; three for a MOVE between two memory indirect operands, for FMOVE of an extended
value, two for CAS2, CMP2, CMPM, ADDX and a five-byte bit field). **To be counted, not trusted:** the session
that builds it lists the reads of every flow from the microcode source and fails its build if one exceeds the
record. **Counted in S8** (10.12): with a memory indirect address in front the numbers are one higher, FRESTORE
with such an address stands exactly at six, and nothing exceeds it.

### 10.5 The register lists

MOVEM from memory, FMOVEM from memory and FRESTORE read more long words than the record holds and put each
into its place at once (MOVEM: up to 16 registers; FMOVEM: up to 8 registers of three long words). For them
the record holds a **list position** instead of the values: how many whole registers are done. Run again
with the record armed, the instruction skips that many registers without reading or loading them and goes on
with the next, **at the address the frame's fault address gives** (so a base register that the list has
already loaded is not used again: the hole of `docs/ARCH.md` section 15 closes). The values of a register
that was only partly read (FMOVEM: one or two of three long words) are in the record as ordinary values.
MOVEM to memory, FMOVEM to memory, FSAVE and the pushes of an exception frame are writes: NA alone says how
many are done.

### 10.6 Trace

- A bus error inside a traced instruction: the instruction is run again by the rules above and its trace
  exception is taken when it ends, as for any instruction (chip: F45, F47).
- A fault of a traced instruction's last write (9.3): the instruction is over. The frame is `$B` with the
  next instruction's PC, **trace pending** set and the traced instruction's address in the record. After RTE
  (the write run again, or dropped) the trace exception is taken before the next instruction, with that PC
  and that instruction address (chip: F46, where the chip's frame has the instruction's PC: D-4).
- A handler that clears T1 and T0 in the stacked SR switches the pending trace off: RTE looks at the trace
  bits of the SR it loads.

### 10.7 What a handler sees differently from today's core

| | Today (`docs/ARCH.md` section 15) | With the continuation |
|---|---|---|
| RC, RB in a data fault | always set | clear with the images written, or set for a word the core does not hold |
| Stage images | not written, not read | written; taken by RTE when the rerun bit is clear |
| Version | 1 | 2 |
| A completed read | taken once by the instruction run again, lost if an interrupt comes first | kept in the record for the rest of the instruction |
| TAS, CAS, CAS2 with DF cleared | run again | taken as done |
| A write fault under trace | the trace is lost | both exceptions |
| The fetch of RTE's target faults | halt | a bus error |
| The special status word's bits 13, 12 of an address error | set | as before (an address error's frame is not for returning) |

### 10.8 What stays as it is

- **The supervisor stack must be valid.** A bus error in the pushes of an exception frame, in RTE's own
  reads, or in RTS, RTD or RTR of a faulting supervisor stack is handled as today, with the holes of
  `docs/ARCH.md` section 15 (the stack pointer 2 to 6 bytes low, RTD's displacement, RTE under the new SR).
  Both target programs require a valid supervisor stack; the holes belong to step 7 (O-44).
- LINK.L whose second displacement word faults, and UNLK: as today (the record does not hold register A5 or
  A7).
- Devices: an instruction run again does not repeat reads or writes that are in the record. That is better
  than today, where it repeats them all.
- STOP, RESET, the interrupt acknowledge and the reset vectors: as today.

### 10.9 Its test

`tb/restart`, as it is, is the regression: with the continuation its columns "never ends" and "halt" are
empty in the rows of the completing handler, and its "wrong end" points are those of 10.8 and no others. It
gets three additions: the frames are checked against section 9 (the stage images, RC, RB, the version); a
handler in the chip's manner (it fills only the stage whose fault bit is set, as the probe's `h_compl` does);
and the chip's cases F29 to F47 as programs, compared with the chip's lines in every field that section 9
defines.

**As built (S7).** The sweep's rows are those of `tb/restart/README.md`. The frames are checked against section
9 by the bench (S6). The handler in the chip's manner and the chip's cases F29 to F47 are the first probe's
group F itself, built for the bench and run on core and block (`make -C tb mmu30`): its handler is the probe's,
and its lines are compared with the chip's in every field. `tb/mmu30/rc.s` asks the same of the record's own
fields.

### 10.10 What session S6 built of this, and how

The stream's half of the record; NA, the values, the codes, the register lists and trace are session S7's.
Until S7 a read that the handler completes is given to the instruction as today's core does it (one read, known
by its address), so an instruction with one access is completed and one with several is not (the chip's F33
to F38, Q18.2, Q19, Q23 to Q25 wait for S7).

- **The words.** A ring of sixteen words (two memories of eight words, the even and the odd places) takes every
  word the core takes from its queue. An instruction's first word goes to a place of the kind of its address
  (bit 1), so a long word of the ring is a long word of the stream. When a fault is taken inside an instruction,
  the six long words from the instruction's first are written into the frame, and the two words the queue still
  holds as the stage images. Twelve words are enough: eleven for the longest instruction and one for the place
  before an instruction that starts in the lower half of a long word.
- **RTE** of a long frame reads the six long words back into the ring and counts what the record holds: NW
  words, and then stage C's image if RC is clear, and then stage B's if RB is clear too. With RC set no image is
  used. The first fetches behind RTE are answered from the ring, pair by pair, while the count lasts; the
  fetches themselves are made as always (the address goes to the MMU and the memory) and their answers, a bus
  error included, are dropped. A record that ends with the first word of a long word gives that word and the
  second is fetched again. From the first of RTE's reads of the record a bus error halts the core (it is a
  fault of RTE's own reads, 9.4).
- **The replay goes by position, not by address.** The words are given in their order to whatever runs behind
  RTE. A handler that changes the PC of a long frame of version 2 therefore gets the old instruction's words at
  the new address, as on the chip, whose images are used the same way (Q01.7, Q01.8). A handler that wants to
  go somewhere else must put a frame of format `$0` in the long frame's place (as `tests/directed/berr.s` does
  when it is built for the 68030). Anything that empties the queue before the record is used up (an interrupt, a
  trace exception, a jump) ends the replay.
- **A fetch fault at the target of RTE** is a new bus error and no double fault: the window closes when RTE
  has loaded the PC.
- **A short frame** has no record: its two images are the stream's first two words at its PC, by the rerun
  bits.
- **RM = 1, DF = 0** ends the instruction only when the frame's cycle is the read (RW = 1) of a long frame:
  execution goes on at the stage B address − 2, the first word the instruction had not taken. TAS and CAS have
  taken all their words by their read. **CAS2 as a 68030 takes both extension words before its first read**
  (two micro-words and two clocks more than the 68020 build's flow), so that address is behind it too (chip:
  Q03.7). A frame of the write of such an instruction with DF cleared counts the write as done and nothing else:
  that write is a last write, and its frame may be the next instruction's (9.3).
- **The cost in the 68020 build: nothing.** Everything is inside `CR68030`; the 68020 build's source as the
  preprocessor gives it, and its ROM images, are the same bytes as before.

### 10.11 What session S7 built of this, and how

The record's other half: the count of accesses, the values, the replay, the codes, the register lists and the
pending trace (24 December 2026). With it an instruction with several accesses is continued where it stopped,
by running it again from its start with its finished accesses answered from the record.

- **The count.** `na` counts every data access an instruction begins (not those of an exception's own flow, not
  RTE's). At an instruction's start it is 0.
- **The values.** A memory of eight long words (distributed RAM) takes the value of every read one clock after
  it has arrived; `nv` is the next place. The frame has the first six.
- **The frame** has the count as it stands plus what was still to be answered from an older record (a fault
  inside an instruction that was itself being run again keeps what was done before), the values, the codes of
  the instruction's start, and the bits of 9.2. A fetch fault between two instructions, and a last write's fault
  that is taken there, have counts of 0.
- **RTE** of a long frame loads the six values back, and then by the special status word: a read with DF clear
  puts the data input buffer behind the frame's values as one more value; a read with DF set takes one off the
  count; a write is made by RTE itself when DF is set (as before) and counts as done either way; RM set drops
  the record (10.10). An interrupt or a trace exception taken before the instruction starts drops it too.
- **The replay.** While the count lasts, a read is answered with the record's next value two clocks after it
  was asked for and a write is not made: neither goes to the MMU block, the caches or the bus. An instruction
  run again therefore repeats nothing a device could see, and reads nothing twice.
- **The codes.** RTE of a long frame sets the condition codes from the record after it has loaded the SR (not
  when RM ended the instruction). So a handler that changes the condition codes in the stacked SR of a long
  frame does not get them: the record's are used. The trace bits, the S bit and the interrupt mask of the
  stacked SR are taken as always.
- **The register lists** (10.5). MOVEM from memory and FMOVEM of data registers from memory mark themselves as
  lists when they begin. When a register of the list is complete, the counts go back to what they were at the
  list's start, so the record never holds more than the register in progress (FMOVEM: up to two long words of
  three). A fault of a list's read has bit 6 of the flags set, the registers that are left in the word at
  +`$08` and the reads done of the register in progress in the version word. RTE loads that mask; the
  instruction run again leaves its own mask alone, skips nothing but takes its address from the frame (the
  fault address less the bytes of the register in progress that are done) and goes on with the first register
  of the mask. A base register that the list has loaded is not used again. In the 68030 build MOVEM from memory
  keeps its address in the address register of the data port from one register to the next; the number of its
  micro-words is the 68020's. **FRESTORE is not a list here**: this FPU's frames are read with six reads at
  most, which the record holds. MOVEM and FMOVEM to memory and FSAVE are writes: the count alone says how many
  are done.
- **Trace** (10.6). When a fault is taken for an instruction that is over and whose trace exception was due
  (a traced instruction's last write), the frame has the next instruction's address as its PC, bit 5 of the
  flags and the traced instruction's address at +`$28`. RTE, if the SR it loads still has T1 or T0 set, takes the
  trace exception before the next instruction, with that PC and that instruction address. A bus error inside a
  traced instruction leaves the instruction to be run again and traced as any other.
- **The record's size is checked where it is used**: in simulation every bench stops if an instruction that is
  no list begins an access behind seven recorded reads (the frame holds six, and the last access needs none).
  The restart sweep, the reference records and both probes run with that check. The list of the reads of every
  flow from the micro-code source, which 10.4 asks for, was not made in S7 (question O-203); S8 made it (10.12).
- **What a completed write on a supervisor stack costs.** MOVEM to −(A7) and FSAVE to −(A7) in supervisor state
  write below the stack pointer and move it at their end. A bus error on one of those writes puts its frame
  over the writes already made, and the instruction run again does not make them again (they are in the
  record). Until S7 it repeated every write, so these 18 points of the restart sweep were right and are now
  wrong ends under the repairing handler. It is the rule of 10.8 (the supervisor stack must be valid) met at one
  more place; question O-201.
- **LINK.L** whose second displacement word faults (hole R6 of `tb/restart/README.md`) is closed: the push is in
  the record and is not made again with the new A5.
- **An address error in the clock of a flush.** A jump to an odd address stops the instruction's bus cycles
  with a flag; the fault that follows clears it. When the jump went past a remembered entry of its own in the
  jump memory and the guess was wrong, the queue's flush and the fault fall in one clock, and the flag stayed up
  to the vector's jump: the frame's writes and the vector's read were not made. S6's flow of a fixed length hid
  it; S7's loop over the frame did not end, which is how it was found (`make -C tb CPU=030 opmap`, 2,018 words
  from `$4EFB` on). In the 68030 build the fault clears the flag in the flush's clock too. **The 68020 build has
  the same fault and is not changed here** (its source must not move in this session): question O-205. **Repaired
  for the 68020 on 26 December 2026** (S8, second part) with the same line; `tests/directed/aej.s` holds it for
  both processors.
- **A read through −(A7) in supervisor state that faults** (found with the FPU's fault programs run as a 68030).
  The frame is stacked from the address register as it was before the instruction, so its last three long words
  lie where the operand is. The 68020 build's frame flow does not write those long words, and such a read of up
  to twelve bytes is right there; this frame has two of the record's values in them (+`$54`, +`$58`), so the
  operand is overwritten and the instruction run again reads the frame's words. The chip stacks below the
  decremented register. It is the rule of 10.8 at one more place (D-22, question O-206).
- **The address a completed read is found by.** Since S7 a read the handler completed is found by its place
  in the record, not by its address (S6's way, which is still the 68020 build's): the address RTE keeps for
  it, and the form of it for a read over a page's end, change nothing in the 68030 build. S6's must-fail build
  for that address (`sub_plain`) is retired for it; `lst_part` breaks the same sum where the lists use it.
- **The cost in the 68020 build: nothing**, as in S6 (`tb/pp020.sh` compares its source as preprocessed and its
  four ROM files with the commit before the session).

### 10.12 What session S8 added (24 December 2026)

- **NOP waits for the writes still on their way** (O-200; D-20 is closed). In the 68030's micro-code NOP's one
  word asks for the data port's address register without using it, which is the sequencer's existing way of
  holding a word until the port is free: the word waits while a write's bus cycle is not over, and a bus error
  of that write is taken with NOP not yet run. The chip's F08 (a write to an invalid page with two NOPs behind
  it) now stacks the first NOP's address, as the chip does; what is left of that case is the frame's format
  (the long one, D-17). It costs no logic: one bit of one word in the two 68030 ROM images. It holds with
  translation off too (it is the 68030 set's micro-code), where it costs clocks only if a NOP comes directly
  behind a store: the five loads' clocks are unchanged. Test: `tb/mmu30/rc.s` part 11; its must-fail copy is
  `nop_runs` (`tb/mmu30/mutants_s8.sh`).
- **The fetch request** (O-204): 12.7.
- **The reads of every flow, counted from the micro-code source** (O-203): `tools/ucode/reads.py` takes the
  ROM images as `tools/ucode/ucode.py` makes them and walks every flow from each of the 1,024 entry rows as a
  graph of micro-words, with the sequencer's dispatches, the built-in first steps, the address routines and
  the second bank as `rtl/cr68020.v` has them (the script states its model, with the places it was taken
  from). For each row it gives the most reads on any path and the most reads done when a later access of the
  same path begins, which is what the record must hold. It fails when that is more than six in a 68030 set,
  when a loop with a read is neither behind a register list's mark nor declared with a bound, and when a
  list's mark can come behind more accesses than its base holds. Results: without the FPU the largest is 5
  (RTE, below), with the FPU 6 (FRESTORE with a memory indirect address: the pointer, then the frame's first
  six long words; its seventh read is its last access); MOVEP.L from memory 3, a MOVE between two memory
  indirect operands 3, a bit field or CMP2 with a memory indirect address 3 and 2. `make -C tb ucode-reads`
  runs it with five cases, three of which must fail (four more reads in a flow; a read that repeats without a
  bound; one more read in FRESTORE's flow) and one that must still pass (three more reads: the limit is where
  it is said to be). What it cannot show is that the core's sequencer does what the script's model says: the
  check in simulation (10.11) stays the proof of that side.
- **One bound is an assumption, not a count: RTE through throwaway frames.** RTE reads two words of a
  throwaway frame, loads SR from it and starts again on the other stack, and the counts go on. With the one
  throwaway frame the processor itself makes, an access begins behind at most five reads. A stack that software
  has built with two throwaway frames in a row, in front of a frame with one more read, would begin an access
  behind seven: the check in simulation stops on it, and on the part a fault in that last access would not
  be continued rightly. The script prints the assumption on every run (question O-212).

### 10.13 What session X1 changed (28 December 2026): no interrupt in front of the continued instruction

**What a board showed.** With MuForce of the MMULib package 47.12 running, a program that reads from address 0
got the right report and then the same report again without end; writes to illegal addresses were reported
once and the program went on. Both of the project's probes passed on the same file.

**The cause.** MuForce's handler completes a read: it puts a value into the frame's data input buffer, clears
DF and returns (row a of 10.1). Just before it returns it asks for a software interrupt, which wakes the task
that prints the report (its own guide prints that part of the handler: the section on writing debuggers). The
request is made with the interrupt mask raised, so it is still pending when RTE lowers the mask to the
program's (seen in simulation: the interrupt comes in the clocks behind RTE's last read of the frame). Until this session the core
looked at the interrupt lines there, took the interrupt before the instruction that RTE returns to, and dropped
what RTE had taken from the frame (10.3 said so, and said that the completed accesses would "fault again"). The
read then faulted again, the handler reported it again and asked for the interrupt again. A write that is an
instruction's last access was not caught by this, because RTE itself finishes with the write (10.3's table)
and nothing is left in the record: that is why the writes on the board were reported once.

**What the chip does** (from the manual; the probes ran with interrupts masked and do not show it). A bus error
inside an instruction gives the long frame, RTE of it loads the processor's state back and the suspended
instruction goes on (MC68030UM, 8.2 and 8.1.7; a trace exception likewise waits until the instruction that was
suspended has been resumed and has ended, 8.1.7). Interrupts are looked at once an instruction, where it ends
(8.1.9). So nothing can come between RTE of a long frame and the rest of its instruction.

**The repair** is the rule now in 10.3: one flip-flop in `rtl/cr68020.v` (`rhold`, only in the 68030 build). It
is set when RTE reads the status word of a bus fault frame (short or long) and cleared when the next
instruction is dispatched, when a bus or address error is taken, and when a trace exception is taken; while it
is set the core's "interrupt pending" stays low. It adds no path to the sequencer: it is one more input of the
term that already feeds that flip-flop.

**What it does not change.** An interrupt that waits while an instruction faults a second time is taken in
front of that bus error's handler, as after any exception, unless the handler's first instruction is reached
with the mask raised. A short frame (the instruction before is over) gets the hold too, for one instruction:
the chip may take the interrupt at once there; nothing depends on it. The 68020 build is as it was: an
interrupt at that place drops the one read it can take from a frame (`docs/ARCH.md` section 15; question
O-471).

**Its tests.**

- The restart sweep's run `-q` (`tb/restart/README.md`): a level 7 interrupt pending at every RTE of the bus
  error handler, at every point of the 248 forms. Before: 1,306 points of the completing handler never end
  (398 with one access's bytes left faulting, 238 with a page, 670 with a long word of the instruction stream;
  the same with trace on). Now: the verdict of every point is the one without the interrupt, and of 7,412
  interrupts none is taken in front of the instruction.
- `tb/mmu30/ir.s` on the core with its MMU block, translating: a completed read, CMPM with two completed reads,
  MOVEM with four completed writes, a completed fetch, a last write, a repaired read; each with the count of
  bus errors, the count of interrupts and the last interrupt's stacked PC. Waits 0, 1 and 3.
- Must-fail builds: the hold taken out (`q_first` of `tb/restart/mutants030.sh`, `first` of
  `tb/mmu30/mutants_x1.sh`: the sweep differs in 514 lines of verdicts, `ir.s` ends with more than eight bus
  errors in part 1), and a hold that never ends (`q_never`, `never`: no interrupt is taken any more).
- MuForce itself under Kickstart 3.1 on the whole design (`tb/mu`, a card made from the MMULib package by
  path): the core as it was reports the read of address 0 without end, as the board did, and the bench's log
  shows the interrupt in front of the instruction each time; the repaired core gives one report for each of
  the seven test programs (reads of a long word, a word and a byte in the first page and of a long word at
  $40000000; writes to address 0, to the ROM and to $40000000) and four for the program with four accesses,
  and the start-up script ends. The same with MuFastRom's protected ROM under it, and with MuGuardianAngel
  started behind MuForce.

## 11. How the rest of the design meets the MMU

### 11.1 MOVES

MOVES makes its access with SFC or DFC as the function code. That code selects the transparent register
match, the root (bit 2 with SRE), the function code table and the entry, and it is the code in the special
status word (chip: F12, F13, F48). A function code of 7 is CPU space and is not translated. Function codes
0, 3 and 4 are translated like any other (the chip does not treat them specially in any case recorded).

### 11.2 TAS, CAS, CAS2

Their cycles carry `d_rmw`. For the MMU the read counts as a write: a write-protected page faults at the
read (chip: F10), an entry with M clear is searched again before the read, and a transparent register with
RWM clear does not match. In the frame RM is set and RW says which cycle faulted. RTE: section 10.3.

### 11.3 The prefetch and the branch predictor

- **The sequential prefetch** may run into a page that is not mapped. The block answers such a fetch with the
  port's bus error, and the core takes it only if execution arrives there (chip: F19 to F21).
- **A search made for a prefetch sets used bits** for a page the program may never execute. The chip's
  prefetch does the same. Allowed.
- **A fetch for a guessed jump target whose page has no entry is not searched for** [trial]: the core marks a
  guess on the instruction port (a new output, `i_spec`), the block answers a guessed fetch that misses the
  translation cache as a miss of the guess (the core fetches again when the jump is real). So a wrong guess
  sets no used bit and costs no search. If the trial shows that the mark costs time on the port, the fallback
  is to search for guesses too, which software can see only in used bits.
  **As built in S5:** the block decides the refusal a clock before it answers, and the guess can come true in
  between. Three cases (the first and the last have a must-fail run): the guess came true before the block's answer was decided
  (the block searches for the page instead: `x_spec_came_true` of `tb/mmu/mutants.py`); it came true a clock
  before the answer (the core does not take the answer and keeps its request up); it comes true in the very
  clock of the answer (the core does not record a bad word behind the jump, lets its request fall for a
  clock and asks again as a fetch that is no guess: `core_guess_refused` of `tb/mmu30/mutants_top.sh`). The
  last case was missing at first: the core then fetched nothing more until an interrupt came, and the IDE
  board's program under an identity mapping stood still.
- **Guesses and the queue end when the mapping changes:** PMOVE to a register, PFLUSH and PLOAD end with a
  refill of the stream (4.2), which also ends every guess. A handler's RTE is a change of flow already.
- **The predictor's rule that ROM space is never guessed** is a rule on the address the core fetches, the
  logical one. It stays so. With a ROM remapped to RAM (MuFastRom) the rule costs guesses in that range and
  nothing else; with RAM mapped into the ROM's logical range it is as safe as before, because a guess that is
  wrong is always found out when the jump executes.
- The supervisor bit is part of every fetch already; with the MMU it is function code 6 or 2 for the
  translation.

### 11.4 The FPU

Every operand of the FPU goes over the core's data port and is translated like any other access. Rule 2 of
the FPU's overlap (`docs/STUDY_FPU_PIPE.md` 4.1, when A18 is built) and the record meet in one place: an FPU
instruction run again with the record armed gets its operand words from the record, so the FPU must not have
kept words of the first run: the fault entry resets the FPU's operand state, as the restart does today
(`docs/FPU_ARCH.md` 10.3). FMOVEM and FRESTORE: section 10.5. FSAVE: NA. The coprocessor number of the MMU is
0 and of the FPU 1; they share the line-F dispatch and nothing else.

### 11.5 Interrupts

The interrupt acknowledge is a CPU space cycle and is not translated. Interrupts are taken between
instructions as today; the vector and the frame's pushes are translated accesses with function code 5.
Section 10.3 says what an interrupt does to an armed record.

**The level while an access is inside the block (found and built in S5).** The adapter shows the core no
interrupt level from the first clock of an access that can take a request away (a write to INTENA or INTREQ,
any access to a CIA) to its acknowledge (`docs/ADAPTER_SPEC.md`, the hiding), because the core runs on while a
write waits and can lower its mask before the request is gone. With the block between them the adapter sees
such an access only after the look-up, or after a search of the tables, and in those clocks the level was
shown: a handler that cleared its request and lowered the mask in its next instruction was entered a second
time (the adapter's test ROM under an identity mapping, with the translation cache emptied inside the
handler). The top level therefore hides the level (level 7 excepted, as before) from the clock in which the
core asks for any data access to the clock in which the block shows that access to the adapter; a search's
own accesses do not count as shown. From there the adapter's own hiding goes on. With TC's E clear the block
passes the request in the same clock and nothing is added. It is in `rtl/adapter/b64_top.v`, inside
`CR68030`.

### 11.6 Reset

`rst` clears the E bits (2.1), CACR, empties the translation cache, and leaves the other MMU bits. The RESET
instruction changes nothing in the MMU. The two reads of the reset vectors and all fetches after them are
untranslated until software sets an E bit. The Amiga's reset reaches the core as `rst` (through the adapter),
so a reset of the machine always ends translation, **also with MapROM kept across it**.

### 11.7 The adapter: MapROM, the overlay, autoconfig, the boards

Everything behind the block is physical and does not change: the address decoder, the overlay, MapROM
(`docs/ADAPTER_SPEC.md` section 11), autoconfig, the control board, the boot ROM, the 16 MB at `$08000000`,
the IDE board and its ROM in the SDRAM. A logical address reaches them only after translation. The Zorro II
boards are in exec's lists and get identity mappings from the target programs.

- **The control board's registers and the IDE board's registers must never be cached**, and are not: the
  adapter caches the SDRAM only. A cache inhibit bit changes nothing.
- **The Chip RAM write queue** holds physical addresses. A write enters it only after it is translated and
  allowed.
- **The debug channel** is not translated and not affected.

### 11.8 The caches

Physical, always coherent, never larger (O-40, and the owner on 22 December 2026). So:

- The CI bits of the descriptors and of TT0 and TT1 are kept and reported and change nothing; so are CACR's IBE, DBE and WA, and its CD and CED. **CACR's EI, FI, ED and FD switch and freeze the two caches** (2.2; `docs/ADAPTER_SPEC.md` 13.5, session C1): a cache that is off answers nothing, the marks of 12.5.2 included, and coherence does not depend on the switch.
- **Every access is checked by the MMU**, also one that the chip would have served from its data cache
  without a check (chip: F50). Stricter than the chip, on purpose.
- **A remapped page never returns the old page's data** (chip: F51 shows that the chip does until its cache
  is cleared).
- The table search reads and writes the tables through the data path, so tables that a program has just
  written are read correctly and a used bit that the search sets is seen by the program's next read.

## 12. The MMU block

A new module between the core's two ports and the adapter's decoder and caches. The core's addresses are
logical; everything behind the block is physical.

### 12.1 What it holds

The six registers; the two transparent compares for each port; the translation cache (two block RAMs); the
table search; the choice between the core's data access and the search's own accesses; the fault answers.

### 12.2 Its ports

| Side | Signals | |
|---|---|---|
| Core, instruction | the instruction port of `docs/INTERFACE.md`, and `i_spec` (a guessed fetch) | [trial] for `i_spec` |
| Core, data | the data port of `docs/INTERFACE.md`, and `d_part` (2 bits, with `d_berr`: bytes of the access already done) | |
| Core, control | a register port: a strobe with a register number, a direction, 64 bits each way, an "invalid value" answer (for the configuration exception); a command port for PFLUSH (kind, function code, mask, address), PLOAD (function code, address, write) and PTEST (function code, address, write, level), with a "done" answer and for PTEST the descriptor's address; MMUSR is the block's | the core waits for "done"; a search takes as long as it takes |
| Adapter | both ports again, with physical addresses | unchanged for the adapter |

The core's part is microcode for the four instructions in the second flow ROM bank (which must then exist
also in a build without the FPU), the decode of section 3, the configuration exception, and the refill.

**As built in S4** (`rtl/mmu/cr_mmu.v`; the names are the module's):

| Side | Signals | Rules |
|---|---|---|
| Core, instruction | `ci_req`, `ci_addr` (30 bits), `ci_super`, `ci_spec`; `ci_ack`, `ci_berr` | the instruction port's own rules. With TC's E set an answer is passed only for the address the core showed in the clock before. A bus error of the MMU is `ci_ack` with `ci_berr` and no answer from the adapter. A guessed fetch (`ci_spec`) that has no entry is answered as a bus error and not searched for (parameter `SPEC_NOSEARCH`, 11.3) |
| Core, data | the data port, with `cd_fc` and `cd_rmw`; `cd_part` (2 bits) and `cd_pdata` (bits 31 to 8) | with `cd_berr`, `cd_part` is the count of bytes already done (9.5) and `cd_pdata` holds the bytes already read, in their place in the whole value. A read-modify-write is checked as a write |
| Core, control | `k_req` (a level, held with its operands until `k_done`, then low for a clock), `k_op` (0 PMOVE to a register, 1 PFLUSHA, 2 PFLUSH by function code, 3 PFLUSH by function code and address, 4 PLOAD, 5 PTEST), `k_reg` (0 TC, 1 MMUSR, 2 SRP, 3 CRP, 4 TT0, 5 TT1), `k_fd`, `k_wr`, `k_fc` (the function code as a value: the core has already taken it from SFC, DFC or a register), `k_mask` (used by PFLUSH with an address; held like the other operands), `k_level`, `k_addr`, `k_wdata` (64 bits); `k_done` (one clock), `k_inv` (with `k_done` of a PMOVE: the configuration exception), `k_rdata` (the register `k_reg`, at any time), `k_a` (with `k_done` of a PTEST: the value for the address register, 8.3), `k_aw` (with `k_done` of a PTEST: the address register is written; low at level 0 and with a root pointer of type 0) | a command is taken in the third clock of `k_req` (the check of a TC value has two clocks of its own), and only when no access and no search is on its way; the core starts no access while a command waits. PMOVE from a register is a read of `k_rdata` and needs no command |
| Adapter | `ai_*` and `ad_*`: both ports with physical addresses; `ad_walk` (the access is a search's own: function code 5, an aligned long word, `ad_rmw` low) | every output is a register, or one choice between the block's register and the core's with registered selects, or (the two requests) an AND and OR of registers |
| For S5 and S9 | `x_own`, `x_low` (bits 31 to 8, bits 7 to 0 of `ad_addr` are the block's register), `x_adr` (that register), `x_chg` (one clock: the translation has changed), `tr_on` (TC's E) | 12.7 |

`rst` clears E of TC, TT0 and TT1 and empties the translation cache (512 clocks), as 11.6 says.

**As built in S5** (the block in the design):

| Where | What |
|---|---|
| `rtl/mmu/cr030_mmu.v` | the glue: the core's MMU control port (`mmu_*`, as the stub had it) onto the block's `k_*` port, with the request held until `k_done` and low for a clock, the operation and register numbers mapped, the value through a register; all other ports pass through |
| `rtl/mmu/cr68030.v` | core and block as one module with the core's ports, for the core's benches (`tb/mmu30`, `make -C tb mmu-ref`, the Kickstart boot) |
| `rtl/adapter/b64_top.v`, with `CR68030` | the block between the core and the adapter's ports; the hiding of the interrupt level of 11.5 |
| The block, new | `ci_ok` (the adapter's answer in this clock is for the address the core shows) and `ci_flt` (a bus error of the MMU for the fetch); the core forms its `i_ack` and `i_berr` from the adapter's and these two. `ci_ack` and `ci_berr` remain for the unit bench |
| The core, new ports (only with `CR68030`) | `i_spec` (out: the fetch is a guess of the branch predictor), `d_part` (in, with `d_berr`: bytes already done), `mmu_aw` (in, with the command's done: PTEST writes its address register, C-1 of section 15), `i_ok` and `i_flt` (in). With the stub inside (`CR68030_STUB`) they are constants |
| Not connected yet | `cd_pdata` (the bytes already read of an access in two parts, C-2: S6) |

A guess that is refused (no entry: answered as a bus error and not searched for) and then turns out to be the
program's path is asked for again by the core as an ordinary fetch, and the block searches for it then.

### 12.3 The simple form (step 5) [trial]

With every E bit clear the block is a wire: both ports pass in the request's own clock as today, and no clock
is lost (case 1 of the study's 6.3; the trial is the proof). With an E bit set every request is held for one
clock while the transparent compares and the translation cache answer; a hit passes with the physical
address in the next clock, a miss starts the search. So with translation on every fetch after a change of
flow, every data read and every write costs one clock more (estimated 3 % to 13 % of the clocks per
instruction; to be measured on the five profiler loads, O-41).

**As built in S4, and where it differs from the paragraph above.** With TC's E clear the block is a wire as
said (one choice per signal, the selects are registers; an E bit in TT0 or TT1 alone costs nothing, because
they act only with TC's E set, 5.1). With TC's E set:

| Access | Clocks more than the wire | Why |
|---|---|---|
| Data, function code 7 or a transparent match | 1 | the compare is on flip-flops and opens the gate for the next clock |
| Data, through the translation cache, an entry there | **2** | the block RAM is read in the request's first clock; its answer comes late in the second (5.6 ns of the 11.75 are the memory's own), so in the second clock it only goes into registers (the address as for a hit, and the compare in parts); the request leaves in the third clock |
| Instruction, transparent | 1 | |
| Instruction, an entry there | 2, and the answer is passed in the clock after the adapter's | as the data port |
| No entry | 3, then the search (12.4) | |
| An access over a page's end | each part as above, the second after the first is done | 5.2 |
| A command | 2, and for PTEST of level 0 and PFLUSH with an address 3 more | the check of TC; the look and the compare |

**So a hit costs two clocks, not the one of the paragraph above.** The trial (S2) placed a stand-in that
compared in the same clock as the memory answered; built in full that path was 15.10 ns (first placement of
this session) and was restructured twice (the compare in registered parts; the check of TC in two clocks).
One clock is possible only with the translation of the last page of each port in flip-flops beside the
memory, which is the idea of the faster form (12.5); it is not built here (question O-150).

**As built in S5: a hit costs three clocks, and two rules were added.** Placed in the whole design
(68030, block, IDE board, no FPU) the S4 form missed 11.75 ns on one seed of eight (11.91 ns), on the path from
the translation cache's memory (its clock-to-output is 5.6 ns) into the compare's registers. The memory's
output now has a register of its own (question O-151, settled by this measurement), so every look-up is one
clock longer than the table above says:

| Access, with TC's E set | Clocks more than the wire |
|---|---|
| Data or instruction, function code 7 or a transparent match | 1 (unchanged) |
| Data, an entry in the translation cache | **3** |
| Instruction, an entry there | 3, and the answer is passed in the clock after the adapter's |
| No entry | 4, then the search |
| A command | 3, and for PTEST of level 0 3 more; PFLUSH with an address looks at the page's four places (section 7), 4 clocks each: 16 in all (S5b; 4 in S5) |

Two more changes for timing, neither seen by software: a command's 64-bit value goes through a register in the
glue (`rtl/mmu/cr030_mmu.v`), and the block's two words about a fetch's answer ("this answer is the core's",
`i_ok`, and "a bus error of the MMU", `i_flt`) go to the core beside the adapter's own `i_ack` and `i_berr` and
are joined inside the core, so that the adapter's answer does not pass through the block on its way.

*The order of a write and a later fetch.* The core runs on while a write waits for its acknowledge, and the
adapter's caches give a fetch that is asked for after a write the new word (code that changes itself and runs
on without a cache clear works on this design, and the adapter's test ROM checks it). Inside the block a write
can wait for its look-up, or for a search, while a fetch finds its translation at once: the fetch then reached
the adapter first and read the old word (the test ROM under an identity mapping failed there). **A fetch does
not start in the block while a write of the core is in the block and has not been shown to the adapter.** A
fetch that was asked for before the write goes on (without the block it could see either word too).

*The interrupt level* while an access is inside the block: section 11.5.

**What it costs, measured (O-41, O-150)**: the five profiler loads in the whole design, clocks per instruction
of the timed pass.

| Load | 68020 | 68030, MMU present, E clear | 68030, translating, as S5 built it (one entry for a page's code and data) | 68030, translating, with the function code in the index (S5b: the design) |
|---|---|---|---|---|
| bench c | 4.425 | 4.425 (32,659 clocks: the same to the clock) | 50.8 | 5.891 (43,479 clocks; +33 %) |
| cc | 5.157 | 5.157 (86,708) | 40.1 | 6.846 (115,116; +33 %) |
| copy | 6.812 | 6.812 (33,851) | 45.4 | 9.301 (46,215; +37 %) |
| os | 5.639 | 5.639 (129,940) | 72.3 | 7.421 (170,984; +32 %) |
| fp (with the FPU) | 11.989 | 11.989 (60,413) | 43.8 | 13.223 (66,629; +10 %) |

"Translating" is an identity mapping (one table of 256 early-termination descriptors in Chip RAM, pages of
4 KB; `tb/adapter/rom/ident.s`). **As S5 built it the simple form was not usable for a program whose code and
data share a page**: the page had one entry in the translation cache, instruction and data accesses took turns
in it, and every turn was a search of the tables (here two reads of Chip RAM, about 150 clocks). **Since S5b
(O-180, the owner: "yes, before S6") the function code is in the index** (section 7), and the cost is what the
three clocks of a look-up cost: 32 % to 37 % on the integer loads and 10 % on the floating-point load, against
the 3 % to 13 % estimated for one clock. The numbers are those of S5's trial to the clock. With the E bit clear
and in the 68020 build nothing moved. The faster form (12.5) is what takes the three clocks away again.

**The chip's times (C-6), measured in S5.** Group Z of the second probe on core and block alone (memory that
answers in the next clock, no adapter; `tb/mmu30/build.sh` makes the probe with only that group, because the
groups in front of it need the frames of S6; `tb/mmu30/ztimes.py` prints the table). One turn of each loop with
the loop itself taken off, ours in clocks of 11.75 ns, the chip's (the owner's 68030 at 50 MHz, caches off) in
its own clocks of 20 ns:

| Line | What one turn does | Ours: clocks (ns) | The chip: clocks (ns) |
|---|---|---|---|
| Z01 | PTESTR of level 7, three short levels | 50.0 (588) | 61.9 (1,238) |
| Z02 | PFLUSHA (and the search for the loop's own page that follows it) | 64.4 (757) | 21.2 (424) |
| Z03 | PFLUSHA, PLOADR, three short levels | 112.5 (1,321) | 80.8 (1,615) |
| Z04 | the same with three long levels | 121.5 (1,427) | 96.1 (1,923) |
| Z05 | the same with four short levels, pages of 256 bytes | 115.5 (1,356) | 89.3 (1,786) |
| Z06 | MOVE.L (A0),D0 with its entry in the translation cache | 9.0 (106) | 9.3 (186) |
| Z07 | PFLUSHA, then that MOVE.L | 91.4 (1,074) | 76.1 (1,521) |
| Z08 | PMOVE to TC with the flush | 72.4 (851) | 48.7 (974) |
| Z30, Z31 | three writes, PFLUSHA, PLOADR; used bits set, clear | 145.5, 151.5 (1,709, 1,780) | 113.3, 131.5 (2,265, 2,629) |
| Z32, Z33 | three writes, PFLUSHA, the MOVE.L; used bits set, clear | 122.5, 128.5 (1,439, 1,510) | 110.0, 128.7 (2,201, 2,574) |

In time every line but PFLUSHA alone is shorter than the chip's. In clocks the search is shorter too (PLOADR
of three short levels, Z03 less Z02: 48 against the chip's 60), a hit is the same (9), and PFLUSHA with what
follows it is three times the chip's (64 against 21; why the chip's is so short is not known: its loop's page
has to be found again too). Run again in S5b: every line is the same to the tenth of a clock (none of them is a PFLUSH with an
address). These are times of the bench:
in the design a search's reads are the adapter's (2 clocks on a hit of the data cache, a bus cycle of the Amiga
for Chip RAM). Nothing is checked against them.

### 12.4 The search over the data path

The search holds the access that missed, takes the data path when the core's data port is idle, and makes
its own reads and writes with physical addresses and function code 5 through the data cache, the write
buffer and the Chip RAM queue (11.8). It is not locked against the Amiga's DMA: no other bus master writes
page tables. A search for the instruction port waits for the data port. Estimated 20 to 45 clocks for three
levels with the tables in the data cache (the chip: about 45 of its clocks).

### 12.5 The faster form (step 6)

Translations beside the caches' recent lines (the study's 4.2). It changes no behaviour of this document, only
clocks. Session S9 (24 December 2026) estimated it before building anything that lasts; the estimate is 12.5.1,
and what was then built is 12.5.2.

#### 12.5.1 The estimate (session S9, before any lasting RTL)

Where the simple form's clocks go (the five loads under the identity mapping, `make -C tb MMU=1 IDENT=1 prof`;
per instruction of bench c: 0.223 data reads, 0.153 writes, 0.134 changes of flow): every fetch, read and write
that is translated waits 3 clocks for the translation cache. The prefetch hides most of the fetches' 3 clocks
in straight code, so the cost is, in this order: data reads, the fetches behind a change of flow, writes.

Three forms were looked at. Cells are those of the whole design with the FPU and the IDE board (24,288 in the
chip; 23,642 before S9, 646 left); none needs a block RAM (6 are left) or a multiplier.

| Form | What it is | Cells | Paths that become critical | Clocks expected with translation on |
|---|---|---|---|---|
| **F: the study's 4.2 in full** | The recent lines of both caches get the core's (logical) address as their key, with "the index bits are the same before and after translation" as the condition of a fast hit | 250 to 350 (estimate, not placed) | Both fast-hit compares: the data cache's grows from the SDRAM's 21 line bits to 28 address bits and must start for an address whose place (SDRAM or bus) is not known before translation; the instruction cache's look-ahead needs the translated line of a fetch that the cache answered by itself (60 flip-flops and a choice in front of its tag compare) | As M below for pages mapped onto themselves; pages mapped elsewhere with the same index bits get the fast hits too |
| **M: marks (the part of F that can stand alone)** | The keys stay as they are, physical. A recent line gets a **mark** when the block itself has brought an access to it and its page is mapped onto itself; a read or a fetch that is not translated yet is answered from a marked line of its own address space as in the 68020 build, and the block's look-up, which starts beside it, is dropped. Step A: data reads. Step B: fetches | A: about 120 (placed: 23,763). A and B: about 150 to 200 (placed: 23,177 and 23,299; the mapper's own spread is larger than the difference) | The fetch's acknowledge (the core's address, the five compares, the acknowledge): the marks must stand beside the compares, and nothing of the mark's own bookkeeping may hang on the compare | Reads and fetches of marked lines: the 68020's clocks. Everything else (writes, lines that are not recent, pages mapped elsewhere): the simple form's 3 clocks more |
| **L: last pages (beside M)** | The block keeps the last pages it has translated in flip-flops (two for data, mapped onto themselves, with "may be written"): an access to one of them goes to the adapter after 1 clock, not 3 | 80 to 120 (estimate) | The block's data side (O-187): a compare of the core's address into the block's own registers, nothing in front of the adapter | Writes and the reads that M does not answer: 1 clock more than the 68020, not 3 |

**Measured for the estimate** (throw-away builds of the whole design; the loads' clocks in simulation, and
placements at 12x with the FPU and the IDE board, seeds 1 to 8, limit 11.75 ns):

| | bench c | cc | copy | os | fp | Cells | Seeds 1 to 8, ns | Worst |
|---|---|---|---|---|---|---|---|---|
| The 68020, and the 68030 with E clear | 32,659 | 86,708 | 33,851 | 129,940 | 60,413 | | | |
| The simple form (S8) | 43,479 | 115,116 | 46,215 | 170,984 | 66,629 | 23,642 | 10.99 10.42 10.89 10.81 10.53 10.58 10.56 11.12 | 11.12 |
| M, step A alone | 39,771 | 106,404 | 41,843 | 147,994 | | 23,763 | 11.03 11.19 11.13 10.50 10.70 11.01 10.33 11.27 | 11.27 |
| M, step B alone | 41,620 | 105,652 | 44,324 | 161,953 | | | | |
| M, steps A and B, first try | 37,913 | 96,743 | 39,952 | 138,850 | 61,214 | 23,177 | 11.40 **11.89** 11.71 11.40 11.30 11.73 11.09 11.09 | **11.89: misses** |
| M, steps A and B, the fetch side restructured | the same | | | | | 23,299 | 10.61 11.06 10.98 10.59 10.85 10.72 11.41 10.69 | 11.41 |

Over the 68020's clocks that is 33, 33, 37 and 32 % in the simple form and **16, 12, 18 and 7 %** with both
steps (fp: 10 % and 1.3 %).

**What the first try showed.** With the marks written the plain way, one placement of eight missed and three
more had less than 0.1 ns. Three paths, all from the core's fetch address: (1) into the marks themselves (a
mark was set in the clock of the hit, behind the compare); (2) into the acknowledge, through the choice
between "a request of the block's own" and "a request that is not translated, and a marked line"; (3) into the
block's own state. The cure is structure, not seeds: a mark is set a clock later from registers (the compare
ends in four flip-flops); which lines count in a clock is decided from registers alone (a request of the
block's own and an untranslated one never stand in the same clock, and the block says which clock it is
before the address is there), so the marks are beside the compares and the two requests join last, as the
core's request does in the 68020 build; the mark of the line that is looked up ahead is taken from the clock
before the acknowledge, as that line's address is.

With the fetch side restructured no placement's worst path is in the new logic: seed 7's 11.41 ns runs from
the core's access size through the write data's alignment to the Zorro board's configuration bits (the path
that S7's log names at 11.07 ns; 9.8 ns of it is wire), seeds 2 and 3 end in the block's table search.

**The judgement.** M fits and holds the timing rule on the trial placements; it is built first, step A before
step B (A has the larger gain on three of the four integer loads and touches no path that was tight). L is the
next step by gain per cell and is built only if A and B hold. F is not built: it costs most, its gain over M
is only for pages that are mapped elsewhere and keep their index bits, and it rebuilds the two tightest
paths of the adapter with 646 cells left. A page that is not mapped onto itself keeps the simple form's
clocks in every form built here; that is question O-240 (accepted for the first board test: the owner's answer, as the task of session S9b gives it on 25 December 2026).

#### 12.5.2 What was built (session S9): marks for pages mapped onto themselves

Form M of the estimate, both steps. The parameter `FAST` of `rtl/mmu/cr_mmu.v` (and of the glue) switches the
steps: bit 0 the data reads (step A), bit 1 the fetches (step B); 3 is the default, and 0 is the simple form to
the clock (checked on the four integer loads). Nothing is built without `CR68030`: the 68020's source as the
preprocessor gives it is unchanged, the two caches' files included (`tb/pp020.sh` now compares them too).

**The idea.** The caches' keys stay physical; nothing behind the block ever holds a logical address. What is
new is one bit beside each recent line, the **mark**: "the block itself has brought an access to this line,
the page of that access is mapped onto itself (logical address = physical address in all 32 bits), and this
address space was the one that asked". For such a line the core's address *is* the physical address, so the
cache can answer a request that has not been translated yet exactly as it answers the 68020, and be right.
Everything else goes the simple form's way and costs what it cost.

**The signals** (block to adapter, all in `CR68030` only):

| Signal | From | Meaning |
|---|---|---|
| `pd_req` | the block, in the first clock of a read of the core | "this read is not translated yet; the address at the data port is the core's own". Reads only (no write, no read-modify-write), function codes 1, 2, 5 and 6, never in the clock of `x_chg` |
| `pd_fl` | the block, a register | the access now at the adapter's data port is the block's own request for a core access, in one part, not a search's, and its page is mapped onto itself: the line it is answered from may get a mark |
| `pi_en` | the block, from registers only | in this clock a fetch request of the core is shown untranslated (`pi_req` = `pi_en` and the core's request). True when translation is on, the block's fetch side is idle, no write of the core stood at the data port in the clock before, no command is being carried out and it is not the clock of `x_chg` |
| `pi_fl` | the block | the fetch at the adapter's port is of a page mapped onto itself (always true while `pi_en` can be: an untranslated fetch only meets marked lines) |
| `x_chg` | the block, one clock | the translation has changed: a write of TC, CRP, SRP, TT0 or TT1, every PFLUSH and PLOAD, a reset. The top level joins `map_chg` to it and gives the result to both caches as `pk_clr`: **every mark goes** |

**The data cache** (`b64_dcache.v`). A mark for each of the 16 recent lines (flip-flops, since all go at once),
and the address space (function code bits 2 and 0) in the recent-line table beside the line's bits (two bits
more in a table that is distributed RAM). A read shown with `pd_req` starts the recent-line look-up as a read
of the 68020 does; it is acknowledged only if the line is there, **marked, for the same space, and the read
lies in one long word** (a read over two long words, and so every read over two lines or two pages, is never
answered this way: the block brings its parts). If not, the cache goes back to idle without having asked the
SDRAM or the tag memory for anything, and the block's own request arrives two clocks later as in the simple
form. A mark is set when a read that the block brings with `pd_fl` hits or fills a line of the table.

**The instruction cache** (`b64_icache.v`). A mark and a space bit (supervisor or user) for each of the four
recent lines and for the line that is looked up ahead. An untranslated fetch is answered **only** as the
2-clock hit of a marked line of its space; the cache's state machine never starts for it, so the tag memory
and the SDRAM are asked only by requests of the block's own. The line looked up ahead takes the mark of the
line it follows when both lie in the same 256 bytes (the smallest page), and no mark otherwise: code that
runs over the end of a page takes the block's way for the first fetch of the next page.

**The block** starts its own look-up in the same clock, beside the cache, and drops it when the adapter's
acknowledge comes (the fetch side: states `I_RD`, `I_LOOK`; the data side: `S_DLOOK`). The fetch side's states
were renumbered so that one state bit says "the address at the adapter's fetch port is the block's own"
(else it is the core's, also with translation off).

**The rules that keep it right**, each with a test and a must-fail copy (13.4):

1. **The physical index** (finding 1 of 12.7). A line is marked only for a page mapped onto itself, by a
   compare of all 24 page bits in the block. So the logical address at the cache's memories is the physical
   one whenever a mark answers. A page mapped elsewhere, also one that keeps its index bits, is never marked.
2. **The marks go when the translation changes** (finding 2). `x_chg`, and `map_chg` with it (the adapter's
   own map: a mark says something about the SDRAM line behind an address).
3. **An access over two lines** (finding 3): not answered from a mark at all (data), or only inside the same
   256 bytes (the line ahead).
4. **Two askers of one tag memory** (finding 6): cannot meet in this form. An untranslated request never asks
   the tag memory, and the block's own request comes at least two clocks after the acknowledge that could
   have started a look-up ahead. (With translation off the 68020's rule stands as it is.)
5. **The address space.** A mark holds for the space that made it. Data: function code bits 2 and 0, and the
   block shows and marks only function codes 1, 2, 5 and 6, so program space and data space, which can have
   different tables (or one of them transparent translation), never share a mark. Fetches: the supervisor
   bit.
   **The block keeps this rule on the instruction port by a term of its own (session S9f, 25 December 2026;
   O-280).** The block's own request on the instruction port (its states `I_CHK` and `I_OWN`) stands at the
   adapter beside the core's supervisor bit of that clock, and the bit can change under it (MOVE to SR and the
   like, RTE, an exception, with a fetch ahead still being looked up; the block drops the request in the next
   clock). Until S9f the leave to mark (`pi_fl`) did not look at that: the cache made a mark for the new state
   from the old state's translation, and the new state's fetches of that page were answered from the old
   state's physical page, where one state's tables map a page onto itself and the other's do not (found by
   S9e with `tb/mmu30/us.s` on the whole design). Now a request of the block's own gives the leave only in a
   clock in which the core's bit is the bit the address was looked up with (`ci_super == il_super`). The
   cache takes a mark's space and the leave in one and the same clock in each of its four places (the recent
   lines, the line it adds, the line ahead, the line it fills), so no mark can be made for a space that is
   not its translation's. The port's supervisor bit is still the core's (the other repair, the block's own
   request carrying the bit it was looked up with, was tried beside this one and taken back: S9f's log
   entry). The data side needs no such term: the core's function code is a register loaded with the
   request, so the space the data cache takes is the one the block translated with (13.4 has the check).
6. **A write and the fetch behind it** (12.3). A write of the core is inside the block for some clocks, where
   the instruction cache's own order rule (ADAPTER_SPEC 13.4) cannot see it. No fetch is shown untranslated
   from the second clock of a write's request until the write has left the core's port.
7. **A command and the fetches beside it.** From the clock after a command is taken until `x_chg`, no fetch
   is shown untranslated (the registers may already have their new values).

**What it does not do.**

- **A page that is not mapped onto itself keeps the simple form's clocks** (3 more for every access). O-240: accepted for the first board test (the owner's answer, as the task of session S9b gives it on 25 December 2026).
- **Writes** keep the simple form's 3 clocks (the write buffer hides them from the core unless writes follow
  closely). Form L of the estimate (the last pages in the block) is what would shorten them; it was **not
  built** in this session, and was not built for the first board test (O-244, the owner's answer, as the task of session S9b gives it on 25 December 2026).
  **Session P1 built it on 27 December 2026: 12.5.3.**
- An access that a transparent translation register lets through sets no data mark (it does not pass the
  block's own request path); it costs what it cost before S9. A fetch through such a register does.
- **A mark can outlive the translation cache's entry** it came from: when another page replaces that entry
  (no `x_chg`), reads and fetches of the marked lines go on being answered without a new search. The chip
  would search again once its own 22 entries had dropped the page. What a program can see of it: a used bit
  that software cleared in the tables **without a PFLUSH** is not set again by those accesses. The chip gives
  no promise there either (an entry may stay as long as it likes), and D-11 already says every flush is
  honoured. Recorded as D-23 (section 14).
- Write protection, the modified bit and limits are not touched: a mark answers reads and fetches only, of a
  page whose search has ended well, and every change of a descriptor that software wants to take effect
  needs a flush on the chip too.

**The numbers** (the committed source; the loads by `make -C tb MMU=1 IDENT=1 prof`, the placements at 12x with
the IDE board, seeds 1 to 8, limit 11.75 ns):

| Clocks of the timed pass | bench c | cc | copy | os | fp |
|---|---|---|---|---|---|
| The 68020, and the 68030 with E clear (unchanged by S9) | 32,659 | 86,708 | 33,851 | 129,940 | 60,413 |
| Translation on, the simple form (S8, and `FAST` 0) | 43,479 | 115,116 | 46,215 | 170,984 | 66,629 |
| Translation on, step A (`FAST` 1) | 39,771 | 106,404 | 41,843 | 147,994 | |
| Translation on, steps A and B (`FAST` 3, as built) | 37,913 | 96,743 | 39,952 | 138,850 | 61,214 |
| The last row over the first | 16 % | 12 % | 18 % | 7 % | 1.3 % |

Per instruction with both steps: 5.137 (bench c), 5.753 (cc), 8.040 (copy), 6.026 (os), 12.148 (fp). These are
for a mapping in which every page is mapped onto itself.

| Placed | Cells (left of 24,288) | Flip-flops | Block RAMs | Seeds 1 to 8, ns | Worst | Margin |
|---|---|---|---|---|---|---|
| With the FPU, before S9 (S8) | 23,642 (646) | | 50 | 10.99 10.42 10.89 10.81 10.53 10.58 10.56 11.12 | 11.12 | 0.63 |
| With the FPU, step A | 23,389 (899) | 9,334 | 50 | 10.57 10.91 10.99 11.26 11.35 10.89 10.73 10.68 | 11.35 | 0.40 |
| **With the FPU, steps A and B (as built)** | **23,261 (1,027)** | 9,360 | 50 (6 left) | 10.92 10.75 11.52 10.64 11.00 11.15 11.25 11.49 | **11.52** | **0.23** |
| Without the FPU, before S9 (S8) | 17,653 | | 39 | 10.80 11.31 10.51 11.15 10.59 10.70 10.71 11.47 | 11.47 | 0.28 |
| Without the FPU, `FAST` 0 (S9's source, the faster form off) | 17,710 | 7,205 | 39 | 10.67 **12.54** 10.72 **11.96** 10.82 11.42 10.47 10.73 | **12.54: two miss** | |
| Without the FPU, step A | 17,883 | 7,228 | 39 | 11.23 10.73 10.66 10.72 10.62 11.11 10.67 10.84 | 11.23 | 0.52 |
| **Without the FPU, steps A and B (as built)** | **17,926** | 7,254 | 39 | 11.29 11.17 11.36 11.13 **11.76** 10.74 11.38 **11.98** | **11.98: two miss** | |

(The mapper's choices move the cell count by more than the new logic: the build has fewer cells than S8's with
more flip-flops. The new logic is 23 flip-flops for step A and 26 more for step B, as the builds without the FPU count them.)

**With the FPU all eight placements meet 11.75 ns, with 0.23 ns of margin where S8 had 0.63.** The three
slowest are seed 3 (11.52 ns) and seed 7 (11.25 ns), from the core's fetch address, and from TC's E, through the
instruction cache's compares and its acknowledge into the start of the look-up ahead (the path step B works
on; ten levels of logic), and seed 8 (11.49 ns), a path inside the core that no session of the 68030 has
touched (six levels, 9.1 ns of wire). With step A alone the same fetch path is at 10.89 ns. So step B costs
about 0.2 ns of the rule's margin. Question O-241: both steps stay (the owner's answer, as the task of session S9b gives it on 25 December 2026); session S9b won the margin back elsewhere (12.7's last point: 0.72 ns).

**Before that, the first placements of the committed steps missed on four of eight seeds** (12.07 to 12.62 ns)
in the block's table search, S4's logic, not the new logic: the limit compare of a long descriptor went through
the verdict into the enables of the address register, the write-back value and the index shifter. They are
now loaded whatever the verdict is (`docs/ARCH.md` 28.3); the block's vectors, traffic test and all its
must-fail copies pass unchanged, and the table above is with that change.

**Without the FPU two of eight placements miss** (11.76 and 11.98 ns), and two of eight miss with the faster
form switched off as well (`FAST` 0: 12.54 and 11.96 ns), while step A alone meets on all eight. All of these
are one path, which is not the faster form's: the data port's bus error, or the block's own fault or search
flag, through the core's "this access has ended" into the enable of the core's data input register (six
levels, 9.1 to 10.2 ns of wire). It is S5's and S6's logic (the block's gate on the adapter's answers, and
the 68030's extra loads of that register). Which of the three builds misses is the placer's choice, not the
logic's. A throw-away trial of the obvious remedy (the ports keep registers of their own for the answers the
core may see, so the block's gate is in front of a register, not behind one) placed at 10.64 to 11.65 ns
without the FPU (17,872 cells): all eight meet, four of them still end in that path from the block's own
fault flag, and the margin is 0.10 ns. So the cure has to shorten the core's side too. That is a change of
structure this document does not name; by the session's rule it was not built. Question O-242: the owner accepted the remedy with both halves (the owner's answer, as the task of session S9b gives it on 25 December 2026), and session S9b built it (12.7's last point).

#### 12.5.3 The last pages (session P1, 27 December 2026): form L of the estimate

Built on top of 12.5.2, by the owner's task of 27 December 2026 (more speed at 12x, first for the 68030 build;
the answer to O-244 was for the first board test). It changes clocks only.

**What was still slow.** With the marks, a read or a fetch of a recent, marked line costs what it costs the
68020. Everything else that is translated still waited 3 clocks for the translation cache: every write, every
read of a line that has no mark yet, and every fetch of such a line (mostly the first fetch behind a change of
flow). On the six integer loads that was 7 to 25 % of all clocks (the table below).

**The idea.** The block keeps, in flip-flops, the **last pages** whose translation it has found in the
translation cache and that are **mapped onto themselves**: two for the data port and two for the instruction
port (`LDN`, `LIN`). An entry is the page (address bits 31 to 8, compared as far as TC's page size says), and
- for the data port the function code that asked, and one bit "a write has passed" (so the page is not write
  protected for it and its M bit is set in the tables);
- for the instruction port the supervisor bit.

An access of the core to one of these pages is **let through as it is**, exactly as an access that a
transparent translation register lets through (the same path in the block: the gate of the data port, the
state `I_OWN` of the instruction port). That costs one clock where the look-up's way costs three. A **read**
does better: the data cache was shown it in its first clock already (`pd_req`), and the block says in the
second clock that it may go on with it (`pd_go`), so the read costs **no clock more than on the 68020**,
whether its line is a recent one or not; its line gets a mark as a line does that the block itself has brought.

| Access to a page mapped onto itself | Simple form | Marks (12.5.2) | With the last pages |
|---|---|---|---|
| Read, recent marked line | +3 | 0 | 0 |
| Read, any other line of one of the last pages | +3 | +3 | 0 |
| Write to one of the last pages that a write has passed | +3 | +3 | +1 |
| Fetch, recent marked line | +3 | 0 | 0 |
| Fetch, any other line of one of the last pages | +3 | +3 | +1 |
| Anything on a page that is not among them, or not mapped onto itself | +3 | +3 | +3 |

**When a page gets among them.** In the clock in which the block finds the access's entry in the translation
cache and lets it through (`S_DCHK`, `I_CHK`; not at the end of a search of the tables: the next access finds
the entry). Data: only an access in one part, of function code 1, 2, 5 or 6, whose translated address is the
logical one in all of bits 31 to 8. If the page is one of them already (the access went the long way because
it was a write and no write had passed), the entry's write bit is set. A new page takes the places in turn.

**The rules that keep it right**, each with a check in group 8 of `tb/adapter/rom/xlat.s` and a must-fail copy
in `tb/mmu30/mutants_p1.sh`:

1. **Only a page mapped onto itself**, by the compare of all 24 page bits that the marks use. For such a page
   the core's address is the physical one.
2. **They go when the translation changes**: in the clock in which `x_chg` is made (every load of TC, CRP, SRP,
   TT0 or TT1, every PFLUSH and PLOAD) and with a reset. The instruction port uses none while a command is
   being carried out (rule 7 of 12.5.2).
3. **A write only where a write has passed.** A page that only reads have passed sends its first write the
   long way: the translation cache's entry then refuses it (write protected: the bus error of 5.2) or sends
   it to a search (M not set: the search sets it), as without this form.
4. **The function code, and the supervisor bit**, are part of the key: a page of the supervisor's is not the
   user's, and program space is not data space.
5. **The page's size**: the address bits 14 to 8 are compared as TC's page size says, so the page next to one
   of them is not one of them.
6. **An access over the end of its page** is never let through: the block brings its two parts.
7. A transparent translation register is looked at first, as before.

**What a program can see of it: nothing new.** As with the marks (D-23), an access to one of the last pages
does not look at the translation cache again, so a used or modified bit that software clears in the tables
**without a flush** is not set again by such accesses, and a page that software write protects in the tables
without a flush stays writable for them. The chip promises nothing else: its own 22 entries hold a page as
long as they like. Every flush, load and register write is honoured in the clock it takes effect.

**The numbers** (clocks of the timed pass, `tb/adapter/speed.py`; the 68020, and the 68030 with E clear, are
unchanged by this form; the two mappings, the bench's one table and the library-shaped three levels of 4 KB
pages, differ by at most 7 clocks):

| | bench c | cc | dhry | os | copy | mem |
|---|---|---|---|---|---|---|
| The 68020, and the 68030 with E clear | 32,659 | 86,708 | 182,032 | 129,940 | 33,851 | 247,311 |
| Translation on, marks (12.5.2) | 37,913 | 96,743 | 209,768 | 138,850 | 39,952 | 307,973 |
| ... over the first row | 16.1 % | 11.6 % | 15.2 % | 6.9 % | 18.0 % | 24.5 % |
| Translation on, with the last pages | 33,624 | 88,820 | 189,299 | 130,616 | 34,708 | 261,089 |
| ... over the first row | 3.0 % | 2.4 % | 4.0 % | 0.5 % | 2.5 % | 5.6 % |

What is left is the one clock of a write (the write buffer hides part of it) and of the first fetch behind a
change of flow.

**Size and timing.** About 110 flip-flops (two entries of 29 bits, two of 26, the bits around them). The
whole design with the FPU and the IDE board, `carol68k_030_fpu_rise`: 23,420 cells where the commit before
had 23,433 (the mapper's own spread is larger than the new logic), 50 block RAMs. Placed at 12x, seeds 1 to
4: 10.32, 10.27, 10.96 and 10.70 ns of 11.75; no placement's worst path is in the new logic (the table search,
the block's address register, the instruction cache's memory, the core).

**Tests.** The block's own bench (`make -C tb mmu`): its traffic test lets 400 to 1,100 accesses through as of
one of the last pages in each run with the caches' answers, holds every one to the model, and checks that
`pd_go` stands only beside the core's own access as it is. The whole design: `xlat.s` group 8 (46 checks), and
the 11 must-fail copies, each noticed by the check written for it.

**An older test that the last pages made weaker, and its repair.** Group `48x` of `xlat.s` (a write into code
and a jump to that word at once) is the test of the rule that a fetch is not shown to the instruction cache
while a write of the core is inside the block (12.5.2). With the last pages its write passed in one clock and
the must-fail copy of that rule (`blk_peek_beside_write`) was no longer noticed. The rule stands as it was: a
write to a page that is not among the last pages is inside the block for the whole look-up. The group now
writes to a third page before each call, which takes the code page's place among the last pages, and the copy
is noticed again (check `$483`). Whoever changes the number of last pages (`LDN`) has to keep this group
reaching the full look-up.

### 12.6 Size

**The block alone, as built in S4** (`syn/mmu/run.sh`, the mapper settings of the adapter's builds, placed
alone on the LFE5U-25F behind a wrapper that is not counted): 2,627 LUT4 with 546 PFUMX, 164 L6MUX21 and 137
carry cells as Yosys counts the module (nextpnr, with the wrapper: 3,142 logic cells), 843
flip-flops, **2 block RAMs**, no multiplier, no LUT RAM. At 12x on 8 seeds: worst 11.24 ns (margin 0.51),
mean 10.77 ns; every worst path starts at the translation cache's memory. That is more than the study's
1,100 to 2,100 cells: the search with long descriptors, limits and the write-back is the larger part.

**After the second probe's answers** (22 December 2026: `fm`, `r0`, `k_aw`, the function code in `last`):
2,725 LUT4 with 605 PFUMX, 200 L6MUX21 and 137 carry cells (nextpnr, with the wrapper: 3,235 logic cells), 850
flip-flops, 2 block RAMs. At 12x on 8 seeds: 9.99 to 11.03 ns, **worst 11.03 ns (margin 0.72)**, mean
10.60 ns. Seven flip-flops more; the 98 LUT4 more are mostly the mapper's other choice of cells for the same
logic (the three changes are a constant, two flags and a one-bit choice).

**After S5b** (the function code in the index, the mask and the four places of PFLUSH with an address): one
exclusive-or of two bits in the index, a counter of two bits (`fx`), one compare of three bits under the mask
and its register (`gM`): 3 flip-flops more in the whole design. In cells the whole design moved by the
mapper's and the placer's choices more than by the logic: 16,537 cells without the FPU (S5: 16,795) and 22,498
with it (S5: 22,336; 1,790 left of 24,288). The block alone was not placed again.

Counted in the study, not synthesised: about 1,500 cells (1,100 to 2,100) and 2 block RAMs for the MMU, on
18,940 to 19,120 cells of today's full build with the FPU and the IDE disk (5,168 left of 24,288). **The
continuation is not in that count.** Estimated here, from its parts and not from a design: the record's
stores (16 words and 8 long words of LUT RAM), three counters, the compare and the choice at the data port's
input and at the stream, about 250 to 450 cells and 40 to 70 flow words in the second bank. Every session
reports what it took.

### 12.7 What the timing trial found, and where each finding belongs

The eight findings of `docs/TRIAL_68030.md` section 8, and the three remedies of its section 5. The trial's
RTL is thrown away; this is what lasts of it for the sessions that build.

| # | Finding | Belongs to | State |
|---|---|---|---|
| 1 | An ordinary hit of the instruction cache needs the **physical** index at its memories: the logical address at the address pins is right only for a page whose index bits (13 to 8, with pages below 16 KB) are the same in both addresses | the faster form (12.5, S9) | In the simple form everything behind the block has physical addresses only, so it does not arise. **As built in S9 (12.5.2): it still does not arise.** The caches' keys stay physical; a request that is not translated is answered only from a line marked "its page is mapped onto itself" (all 24 page bits compared in the block), so no choice on the index bits is needed. A page mapped elsewhere that keeps its index bits is not answered early (O-240) |
| 2 | The data cache's recent lines have logical keys in the faster form and **must be emptied when the translation changes**: valid bits in flip-flops, not in the table | 12.5, S9 | The block gives one pulse for "the translation has changed" (every write of TC, CRP, SRP, TT0, TT1, every PFLUSH and PLOAD, a reset): `x_chg`. **As built in S9:** the keys are not logical, but the marks say something about the translation, so the rule is the same: the marks are flip-flops (16 for the data cache, 5 for the instruction cache), and `x_chg` or `map_chg` clears them all |
| 3 | An access over two lines: the recent-line entry of the second line has the first line's logical address plus one line | 12.5, S9 | **As built in S9:** a read over two long words is never answered from a mark (the block brings its parts, and the second part's page is translated on its own); the instruction cache's line ahead inherits a mark only inside the same 256 bytes |
| 4 | The translation cache's index should take in the function code | section 7, O-110, O-180 | **Decided and built** (the owner, 23 December 2026): function code bits 2 and 0 flip the two upper index bits, in the block's one function (`tlb_ix` in `rtl/mmu/cr_mmu.v`), the model's `_ix` and the vectors |
| 5 | A table address is a descriptor's bits 31 to 4 | 6.3 step 5 | In the specification (6.1) and now said in 6.3; the block takes the address from the descriptor as fetched |
| 6 | The instruction cache's tag memory has two askers in the faster form (the look-ahead, and the translated fetch that comes back): the second waits | 12.5, S9 | **As built in S9: they cannot meet.** An untranslated fetch never asks the tag memory (it is answered from the five lines or not at all), and the block's own fetch comes at least two clocks after the acknowledge that starts a look-up ahead. The 68020's own wait stays for translation off |
| 7 | Descriptors are not read from the adapter's own boards (they read as zero there) | 12.4, O-102 | **Not decided.** The block marks its own accesses on the adapter's side (`ad_walk`), so that either answer can be built in S5 |
| 8 | **The last address byte is never translated** (the smallest page is 256 bytes), so what needs only address bits 7 to 0 can take them from the core without waiting | 12.2, 12.3 | As built: the block's address register (`x_adr`) is 32 bits, and two registered selects say which part of the adapter's address is its own: bits 31 to 8 (`x_own`: every translated access and every access of a search) and bits 7 to 0 (`x_low`: only a search's accesses and the second part of an access that crosses a page). In every other case bits 7 to 0 are the core's own |

Besides the eight, the trial's section 8 says why its stand-in was slow: a translated write did not note its
line in the data cache's recent lines. That is for 12.5 (S9). As built in S9: a write neither notes nor marks a line (as in the
68020 build); a read that the block brings notes its line as before and marks it if the page is mapped onto
itself, and the reads behind it are then the 68020's.

**The remedies** (the trial's section 5), for S5, which puts the block into the design:

- **Remedy 1** (the instruction cache: the address space beside the compare, the look-ahead given up a clock
  later) belongs to the faster form. **As built in S9:** the space and the mark stand beside the compares (which
  lines count in a clock comes from registers, `pi_en`); the look-ahead is not given up later, because an
  untranslated fetch never starts one that is wrong: the line ahead is looked up with the address of a fetch
  that was answered, and its mark is the answered line's.
- **Remedy 2** (the data port's choice behind two decoders, not in front of one): the block therefore gives the
  parts of the choice as outputs of their own, all from registers: its address register, "the address is the
  block's" (`x_own`), "the access is the search's own" (`ad_walk`), beside the chosen signals. S5 may decode the
  core's address and the block's separately and choose behind the decoders. The adapter's own boards may take
  the core's size, write flag, write data and last address byte without a choice only if O-102 is answered
  yes; until then the chosen signals are used.
- **Remedy 3** (the IDE board behind registers) is O-100, with the owner; nothing of it is built.
- **The command to the block goes through a register** (O-183, the owner's answer of 23 December 2026; built in
  S6, `rtl/mmu/cr030_mmu.v`): operation, register, function code, mask, level and the two flags. The core holds
  these from `mmu_go` until `mmu_done`, and the block's request has always come two clocks after `mmu_go`, so
  the registered fields are the command's when the request comes: **the register costs no clock**, and group
  Z's times are S5b's.
- **The ring's pair is read into a register** (O-192, built first in S7): the ring's read is no part of the
  fetch path. Placed on 8 seeds before S7's own logic: with the FPU 23,049 cells, 10.16 to 11.65 ns; without,
  17,194 cells, 10.52 to 11.02 ns. The path of O-187 (the block's search state to the data input buffer) was
  then the worst of the build with the FPU.
- **With S7's record in** (24 December 2026, the committed source): with the FPU 23,563 cells (725 left),
  10.39 to 11.12 ns on the 8 seeds: all meet 11.75 ns, the margin is 0.63 ns. **Without the FPU, 17,523 cells:
  seven seeds at 10.41 to 11.37 ns and one, seed 8, at 11.94 ns: it misses by 0.19 ns.** The path is S5's and
  S6's, not the record's: the block's fetch answer (its registered "ok") through the core's fetch-accept logic
  into the fetch request, six levels and 9.8 ns of wire. (A source two lines earlier, without the flag's clearing
  of 10.11 and the trace flag's reset, placed at 10.66 to 11.34 ns without the FPU and 10.25 to 11.52 ns with it:
  the same paths, moved by the placement.) By the session's rule a placement that misses stops the work: the log
  entry has every seed, the worst paths and the remedies with their costs (O-204).
- **The fetch request with the port's answer last** (O-204's first remedy as built, session S8, 24 December
  2026). The request's next value depends on the port's answer in three ways only: no answer in this clock,
  an answer that is taken, an answer that is a bus error. In the 68030 build the core works out the request's
  next value for each of the three from its own flip-flops (the queue's places as they will be with and
  without the long word on its way, the stream's state, the replay's), and the port's four signals (the
  adapter's acknowledge and bus error, the block's "ok" and its fault) only choose between the three in the
  last two levels of logic. **The value is the 68020's equation's in every clock**: the build has a check in
  simulation that stops the run in the clock where the two differ. Seven must-fail copies, each with one
  term of the three values wrong (`tb/mmu30/mutants_s8.sh`, and `fq_half` in `tb/restart/mutants030.sh`), show
  that the tests bring the core into every state where a term counts: with each copy the check stops a
  directed program or the restart sweep. (One of them, an answer that is dropped and is a bus error, was
  reached by no test that existed: `tb/mmu30/rc.s` part 12 was written for it.) No clock count changes, with
  translation off or on. The form the S7 log entry sketched
  (ask always, take the request back a clock later) was **not** built: the instruction cache takes a request as
  new in the first clock it sees one, so a request shown for one clock and withdrawn would start a look-up, or
  a cycle of the Amiga's bus, that nobody waits for. That happens in the commonest case of all (the long word
  arrives and the queue has no room for the next), also with translation off, where the 68030 build must
  equal the 68020's to the clock (13.5, point 3). Placed on 8 seeds with this alone (commit `dd46b11`): with
  the FPU 23,642 cells (646 left), 10.42 to 11.12 ns, margin 0.63 ns; **without the FPU 17,653 cells, 10.51 to
  11.47 ns: all eight meet 11.75 ns** (seed 8, which missed at 11.94 ns, is at 11.47 ns; two of the eight,
  seeds 2 and 8 at 11.31 and 11.47 ns, have less than 0.5 ns of margin). Cost: 79 cells with the FPU, 130
  without. The final source's placements are in 13.5's results below.
- **The data port's answers from registers of the ports' own, and the core's late load** (O-242, recommendation
  (b), accepted by the owner; session S9b, 25 December 2026; `docs/ARCH.md` section 29). Two halves, each
  placed on its own:
  1. *The gate in front of the register.* In the 68030 build `b64_ports.v` keeps two registers for the core,
     loaded with its own next-clock acknowledge and bus error and the block's gate: `c_ack <= d_ack_nx &&
     !cd_nak`, `c_berr <= (d_berr_nx && !ad_walk) || cd_fnx`. `cd_nak` is the block's "this acknowledge is not
     the core's" and `cd_fnx` its own bus error a clock ahead, both from its state and registers. **The answers
     the core sees are the same in every clock**: the block's gate (`cd_ack`, `cd_berr`) stays, and the build
     has a check in simulation that stops the run in the clock where the two pairs differ. No clock moves.
  2. *The late load.* After a bus error on the second part of a read over a page's end the core loads the
     bytes already read into its data input register **one clock later** than before, from a flip-flop of that
     load's own. This is the one clock that moves. It is allowed because nothing can see the register in that
     clock: this document says what the frame's data input buffer holds (9.5), not in which clock the
     register is loaded; the fault is taken two clocks after the bus error at the earliest, the read's data
     is not valid, the port is closed. The build checks this in simulation too: a copy of the register
     loaded the old way must equal it in every clock but that one, and in that one nothing may act. **It
     costs no clock on any load**, with translation off or on (13.5's results).
  Then, for the margin (O-241), two paths that showed once the first was gone, both without a clock moved and
  each with a check in simulation: the table search takes "this is the last level" and a long descriptor's
  limit compare from registers in the state that judges a descriptor (their operands stand a clock earlier),
  and the 68030 build's flash loader compares 31 of the 32 bits of its two words a clock ahead. The
  placements, with the IDE board, 12x, seeds 1 to 8:

  | Build | Cells (left) | Flip-flops | Seeds 1 to 8 (ns) | Worst | Margin | The worst path |
  |---|---|---|---|---|---|---|
  | With the FPU, S9's source (reproduced) | 23,261 (1,027) | 9,360 | 10.92 10.75 11.52 10.64 11.00 11.15 11.25 11.49 | 11.52 | 0.23 | the fetch address into the look-up ahead; O-242's path is the worst of seed 6 |
  | With the FPU, first half | 22,771 | 9,361 | 11.05 11.57 10.71 11.02 11.13 10.83 10.99 11.15 | 11.57 | 0.18 | the flash loader's compare (seed 2) |
  | With the FPU, both halves | 22,736 | 9,362 | 11.64 10.75 10.92 10.82 10.46 11.08 10.78 10.72 | 11.64 | 0.11 | the flash loader's compare (seed 1) |
  | **With the FPU, final** | **23,247 (1,041)** | 9,366 | 10.82 10.97 10.90 10.61 10.52 11.03 10.54 10.83 | **11.03** | **0.72** | the data port's address into the block's write data (seed 6); the fetch address into the instruction cache's acknowledge (seeds 2, 3, 5) |
  | Without the FPU, S9's source (reproduced) | 17,926 | 7,254 | 11.29 11.17 11.36 11.13 **11.76** 10.74 11.38 **11.98** | two miss | | O-242's path (seeds 4 to 8) |
  | Without the FPU, first half | 17,660 | 7,255 | **12.08** 10.42 10.99 11.05 11.17 11.23 11.42 11.65 | one misses | | the table search's verdict (seeds 1, 5, 6, 7, 8) |
  | Without the FPU, both halves | 17,624 | 7,256 | 10.75 10.53 10.75 11.28 10.60 11.26 11.64 10.65 | 11.64 | 0.11 | the table search's verdict (seeds 4, 6, 7) |
  | **Without the FPU, final** | **17,667 (6,621)** | 7,260 | 10.57 10.45 10.63 11.41 11.05 10.44 10.77 10.72 | **11.41** | **0.34** | the block's fetch "ok" into the core (seed 4: five levels, 9.7 ns of wire) |

  Block RAMs 50 with the FPU and 39 without, multipliers 8 and 4, as before. O-242's path is the worst path
  of no placement after the first half. **Both builds meet 11.75 ns on all eight placements; the full build
  has the margin the rule asks for (0.72 ns), the build without the FPU has 0.34 ns**, on one placement, in
  the path that S8 worked on from the core's side: the block's registered "ok" for the fetch answer, through
  the core's fetch logic, with nearly all of its time in wires. The same remedy as the first half (the gate
  in front of the instruction cache's acknowledge register) would need the block's "ok" a clock ahead, which
  depends on the adapter's acknowledge itself; it was not built (the log's question O-250).
  **`FAST` 1 on the final source, as a number only:** without the FPU 17,644 cells, 10.16 to 11.47 ns, all
  meet; with the FPU 22,936 cells, 10.81 **12.01 11.88 12.35** 11.42 11.67 **12.00 11.85**: five of eight
  miss. Seven of those eight worst paths are one path that has nothing to do with the faster form: the root
  pointer's limit compare in the search's `W_ROOT` state (the index and the root's limit through a 15-bit
  carry chain and the verdict into the search's flags and counters, 19 to 24 levels as the mapper built it in
  that netlist). In the netlists of `FAST` 3 it is the worst path of none of the 16 final placements, so how
  far below it lies there is not known. The same `FAST` 1 build from the source with both halves and without
  the search's two registers placed at 10.52 to 11.14 ns with the FPU (22,948 cells): **the registers took the
  search's verdict out of the build that is built and left the root's compare more exposed in this other
  one.** One remedy was tried and thrown away: the root's compare made a clock ahead, on the index on its way
  into its register. Its own path (the index shifter and then the compare, 19 to 23 levels) is no shorter:
  10.87 to 11.68 ns without the FPU, and 10.95 to **11.94** ns with it, two of eight missing. Question O-251.
- **The root pointer's limit from a register** (O-251, form (b); session S9c, 25 December 2026; `docs/ARCH.md`
  section 30). The search has three clocks before the state that judges the root (`W_ROOT`), and in them the
  logical address, TC and the root pointers stand still. The block makes the first index a second time, by a
  shifter of its own straight from the logical address, into a register; rule L is applied to that register and
  the root's first word a clock ahead, into a second register; `W_ROOT` takes its verdict from there. **No clock
  moves and no behaviour changes**: the build has two checks in simulation that stop the run, one in every
  clock of `W_ROOT` (the index's copy and the registered verdict are the shared index and the compare as it was
  made before) and one in every clock (the shifter gives what the two plain shifts of the search give), and the
  shifter was proved equal to the two shifts for every address, IS and TIA. Form (a) of O-251 (one more clock at
  the start of every search) was not built. It costs about 200 cells (the estimate was about a hundred; the
  shifter written as the two plain shifts cost about 480 and was replaced before anything was committed). The
  placements, with the IDE board, 12x, seeds 1 to 8:

  | Build | Cells (left) | Flip-flops | Seeds 1 to 8 (ns) | Worst | Margin |
  |---|---|---|---|---|---|
  | With the FPU, `FAST` 3, before (S9b's source, reproduced) | 23,247 (1,041) | 9,366 | 10.82 10.97 10.90 10.61 10.52 11.03 10.54 10.83 | 11.03 | 0.72 |
  | With the FPU, `FAST` 1, before (reproduced) | 22,936 | 9,340 | 10.81 **12.01 11.88 12.35** 11.42 11.67 **12.00 11.85** | five miss | |
  | **With the FPU, `FAST` 3, final** | **23,447 (841)** | 9,382 | 11.09 10.96 10.69 10.92 10.64 10.53 10.97 10.73 | **11.09** | **0.66** |
  | **With the FPU, `FAST` 1, final** | 23,802 (486) | 9,356 | 10.44 10.37 10.86 10.26 10.84 10.53 10.16 10.31 | **10.86** | **0.89** |
  | **Without the FPU, `FAST` 3, final** | **17,612 (6,676)** | 7,276 | 10.75 11.20 10.75 10.97 10.60 10.95 10.85 10.82 | **11.20** | **0.55** |
  | **Without the FPU, `FAST` 1, final** | 17,765 (6,523) | 7,250 | 10.54 10.40 10.88 10.99 10.73 10.60 10.49 10.63 | **10.99** | **0.76** |

  Block RAMs 50 with the FPU and 39 without, multipliers 8 and 4, as before. **All 32 final placements meet
  11.75 ns, and all four builds have the margin of the rule.** The root's compare is the worst path of none of
  them. `FAST` 1 is set for a build with `FAST=1 syn/a20/build.sh` (`chparam` on `cr030_mmu`); the same source
  with the parameter's default edited to 1 gives another netlist of the same logic (with the FPU 23,104 cells,
  10.25 to 11.07 ns on the eight seeds): the mapper's cell counts differ by several hundred between two such
  netlists, so a difference of that size between two rows of these tables says nothing by itself. The first form
  of the shifter (the two plain shifts) placed at 10.55 to 11.09 ns on seven seeds of the full `FAST` 3 build
  and at **11.91 ns** on one (a path inside the core with 10.2 ns of wire, not the new logic), at 23,358
  cells; it is not the committed form.
- **The data port's request and the data cache's leave from registers** (session S9g, 25 December 2026;
  `docs/ARCH.md` section 32). After S9f (the repair of O-280, 12.5.2 rule 5) both `FAST` 3 builds met 11.75 ns
  on 16 seeds each, but 7 of the 32 placements had less than 0.5 ns (the worst: 11.43 ns with the FPU, 11.62
  without). Over the 32 placements the late end points fall into four families: the data cache's state
  register from the core's data request through the block's leave (`pd_req`); the instruction cache's hit
  from the fetch address through the block's choice and five 28-bit compares; and two inside the core (the
  record's staging, and an enable from the sequencer's flags). The first was repaired: "the block is idle,
  its gate closed, E set, no change" is one register (`pd_a`), loaded from the sequencer's own rules for the
  next clock, and the verdict of a look-up at the data port is one register (`x_go`), loaded in the look-up's
  clock with the whole compare. **No clock moves**: a check in simulation compares both with the old
  expressions in every clock of every bench, and the five loads are the same to the clock, translation off
  and on. The placements, with the IDE board, 12x:

  | Build | Cells (left) | Flip-flops | Seeds (ns) | Worst | Margin |
  |---|---|---|---|---|---|
  | With the FPU, `FAST` 3, before (S9f's source), seeds 1 to 16 | 23,413 (875) | 9,382 | 10.54 10.52 10.73 10.69 10.40 11.12 11.43 10.31 11.21 11.38 10.77 10.48 11.16 11.09 10.60 10.86 | 11.43 | 0.32 |
  | Without the FPU, `FAST` 3, before, seeds 1 to 16 | 17,589 | 7,276 | 11.50 10.47 10.72 11.26 11.62 11.20 11.01 10.66 10.70 10.65 11.49 11.01 11.25 10.70 10.92 10.70 | 11.62 | 0.13 |
  | **With the FPU, `FAST` 3, final, seeds 1 to 16** | **23,331 (957)** | 9,383 | 11.02 10.93 10.81 11.05 10.19 10.57 10.58 10.90 10.52 10.69 10.61 10.94 10.03 10.33 11.07 11.04 | **11.07** | **0.68** |
  | **Without the FPU, `FAST` 3, final, seeds 1 to 16** | **17,910 (6,378)** | 7,277 | 10.44 10.82 10.93 10.49 10.77 10.84 11.04 10.62 11.06 10.59 10.55 10.70 10.62 10.94 10.71 10.51 | **11.06** | **0.69** |
  | With the FPU, `FAST` 1, final, seeds 1 to 8 | 23,560 (728) | 9,357 | 10.63 10.78 10.58 10.19 10.16 10.60 10.71 10.48 | 10.78 | 0.97 |
  | Without the FPU, `FAST` 1, final, seeds 1 to 8 | 17,916 (6,372) | 7,251 | 10.90 10.66 10.76 11.10 10.63 10.51 10.53 10.61 | 11.10 | 0.65 |
  | With the FPU, `FAST` 3, bus timing pair 1 and 3, seeds 1 to 8 | 23,728 (560) | 9,383 | 10.45 10.69 10.75 10.32 11.20 10.26 11.21 10.80 | 11.21 | 0.54 |
  | Without the FPU, `FAST` 3, pair 1 and 3 | 17,826 (6,462) | 7,277 | 10.67 10.62 10.83 11.03 10.67 10.79 10.91 10.68 | 11.03 | 0.72 |
  | With the FPU, `FAST` 3, pair 2 and 2 | 23,643 (645) | 9,379 | 10.57 10.29 10.72 10.66 11.21 10.67 10.53 10.89 | 11.21 | 0.54 |
  | Without the FPU, `FAST` 3, pair 2 and 2 | 17,927 (6,361) | 7,273 | 11.04 10.97 10.80 11.36 10.78 10.96 10.66 10.89 | 11.36 | 0.39 |

  Block RAMs 50 with the FPU and 39 without, multipliers 8 and 4, in every row. **All 80 placements of the
  final source meet 11.75 ns; the two builds that are built have 0.68 ns of margin or more on 16 seeds each.**
  The pairs are given to the synthesis as parameters (`TOPPAR` of `syn/a20/build.sh`); the source's default
  stays 3 and 3. The one placement under 0.5 ns (pair 2 and 2 without the FPU, seed 4) ends in the instruction
  cache's hit, the family that is left nearest the limit in every build: the fetch address, the block's choice
  between the core's and its own, the compares with the five recent lines and their marks. It has no repair
  that moves no clock (the block's own address compared a clock ahead would cost a clock on each fetch the
  block brings in the clock it loads the address; question O-301 of S9g's log entry). The cell counts of two
  netlists of the same logic differ by several hundred, as the point above says: the repair itself is two
  registers and a few tens of lookup tables.

### 12.8 The instruction side's registers from shorter cones (session T2, revision 11)

**Why.** At 22x (6.41 ns) one placement of revision 10 failed on the board with the instruction cache on and
another placement of the same netlist ran (29 December 2026). The four registers that `syn/fast/iside.py` shows
(the instruction cache's acknowledge, and the block's instruction request, address and state) arrived about 1 ns
later in the one that failed. This section takes logic out of the way to three of them. **Nothing in it changes
what the block, the core or the cache does in any clock**: each part below is a second way to make a value
that was made before, and for each the old expression is still in the source, compared in simulation in every
clock (`$stop` at the first difference). The parameter `ISIDE` of `cr_mmu.v` (default: the macro `CR_ISIDE`,
1) chooses; with `CR_ISIDE` defined as 0 the block is revision 10's.

**1. The block's address register (`x_iaddr`).** Rule until revision 10: the register is loaded in the idle
state only when the block decides to bring the fetch itself at once (the address is of a transparent range or of
one of the last pages), and at the end of a table search. That decision (two transparent compares and the
compares with the last pages) stood in front of the register's enable. Rule now, with the faster form of the fetch side built
(`FAST` bit 1):

| Clock | The state in it | What the register takes at the clock's end |
|---|---|---|
| any | idle | the core's address of this clock, and the mark "the page is mapped onto itself" is set, whatever the block decides |
| any | the look-up's answer (I_LOOK) | the physical address the entry gives, and the mark from the entry (as before) |
| any | a table search (I_WALKING) | the search's address as it stands in this clock; the last clock of the search is the one that counts |
| any | every other state | nothing: it holds |

Why this is the same: the adapter sees the register only in the two states "the request is with the adapter"
(I_CHK, I_OWN: `ai_xs`). The only way from idle to I_OWN is the decision above, taken in a clock in which the
register is loaded with the core's address anyway; the way from idle to the look-up passes I_LOOK, which loads
it; a search ends in I_OWN or in a fault, and in its last clock the register takes what the search's end loaded
before. In idle and in the look-up's first clock the value is not used by anything. Without `FAST` bit 1 the
register is at the adapter in every clock and the old rule stays.

**2. The page mask and the fetch side of the transparent registers.** The mask of the address bits inside a
page (`pgm`, seven bits, a function of TC's page size) and, for each of TT0 and TT1, the two bits "enabled and
matching a fetch's function code" for supervisor and for user (`ti0`, `ti1`) are flip-flops, written in the
clock in which the register they come from is written (PMOVE, reset) with the value the old expression gives
for the new register value. In every clock they equal the old expressions of the registers.

**3. The supervisor bit at the fetch port.** The core has a flip-flop of its own for it (`sr_u`, 1 for user: the
inverse of SR's S, written in the same four places with the inverse value; port `i_usr`). The block's
`ci_super` is its inverse, made outside the core. It is the inverse so that synthesis cannot merge it with
SR's bit, and it has a port of its own so that no lookup table stands at the boundary of the core, which is
synthesised as a unit. In every clock `i_usr` is the inverse of `i_super`.

**4. What was judged and not built.**
- *A registered "the core still shows the address the block took" flag in place of the 31-bit compare
  (`i_same`).* For the flag to say exactly what the compare says in the clock after the address changes, the
  new address must be compared in the clock in which the core makes it. After a jump that is the adder's
  output: a compare behind the adder, or a compare of the operands without the carry chain, for the address
  the core shows and for the one the block holds: about 200 cells, and a path into the flag that is as long as
  the one taken away. A flag that only says "changed" is not the same thing: a jump to the long word that is
  being fetched keeps the block's request today. Not built. Most of what it would give the state register came
  from part 3: the supervisor bit was the last signal into that compare.
- *The decision "transparent or one of the last pages" from a register.* It is made in the first clock in which
  the block sees an address; any register for it needs the address a clock earlier. Without a clock more it
  cannot be done; it stays in front of the request and the state.
- *The instruction cache's acknowledge* is the adapter's: `docs/ADAPTER_SPEC.md` 13.7.

**What it gave** (22x, eight placements, against revision 10's): `docs/LOG.md`, the entry of session T2, and
row A27 of `docs/PLAN.md`.

**Its tests.** The checks named above run in every bench that has the block. `tb/eqv` puts revision 10's block,
disk board and instruction cache beside the new ones inside any bench (`EQV=1`): every output of each pair is
compared in every clock, and deliberate faults in the new text must be found (`tb/eqv/README.md`).

## 13. Verification and the acceptance list

### 13.1 The reference model

`tools/mmu/mmu_model.py`: sections 2 and 4 to 8 as a program (the registers, the configuration exception, the
search, the entries, the access rule, the four instructions' effects), with the translation cache's policy as
a parameter (`chip22`, `unbounded`, `idx512`), and with the decode of section 3 and the frame fields of
section 9. `tools/mmu/test_chip.py` runs the recorded cases of the chip's groups R, X, S, A, T and F through
it and compares field by field, and the second probe's group Q with them (22 December 2026, after the second
probe's answers were followed. Probe 1, run 1's 581 lines: 555 the same, 1 explained, 16 not asked of the
model, 9 timings, 0 differ. Probe 2, each run's 745 lines: 699 the same, 1 explained, 20 not asked, 25
timings, 0 differ). Every difference and every case not asked is listed with its reason in
`tools/mmu/README.md`; none is hidden. The chip's files are never edited.

### 13.2 The unit bench of the block

The block alone in Verilator, driven from the vector files of `tests/mmu/vec/` (made by
`tools/mmu/gen_vectors.py`; 767 blocks, 43,072 steps since S5b (758 and 38,172 in S5): both probes' cases, directed cases, random trees
and operations): register writes, the memory's contents, searches, translations, accesses, flushes, loads and
tests, each with the model's answer (MMUSR, the descriptor's address, the physical address or the fault, the
value), and the memory at the end of each block. `tools/mmu/check_vectors.py` reads the files the same way
and is the bench's pattern. **Must-fail checks:** each of the model's 85 rules (82 before S5b) has a switch that breaks it
(`tools/mmu/mutants.py`); every switch fails at least one of the chip's cases or one block of the vectors
(80 are noticed by the chip's cases, 5 only by the vectors). The bench's own must-fail checks are fault bits
in the RTL, as in the other benches.

**As built in S4** (`tb/mmu`, `make -C tb mmu`, `make -C tb mmu-mutants`):

- `tb_mmu.cpp` replays every block of the three vector files on the block's ports, with a model of the
  adapter's two ports that waits a random number of clocks (`-w`), and with a share of the program-space
  translations made over the instruction port (`-i`). **758 blocks, 33,336 steps: all as the model**, at
  waits of 0, 1, 3, 7 and 12 clocks (638 blocks and 30,427 steps in S4, before the second probe's cases were
  added). **4,836 steps are not the block's** (`dec`, `frame`, `cacr`: the decode,
  the frames and CACR are the core's, S3 and S6) and are counted, not asked.
- The traffic test (`-x`): both ports and the control port busy at once under a fixed two-level mapping,
  with accesses over a page's end, pages mapped to a second place and then flushed or loaded, translation
  switched off and on, the generation number wrapping; every answer is checked against the mapping, and the
  memory at the end. Four runs of 500,000 clocks. It begins with directed checks of what random traffic does
  not reach (PFLUSH with an address beside another page's entry in the same place; a TC whose second index
  field is zero; a fetch beside a data access's search; no fetch outlives a PFLUSHA).
- The rules of the ports are checked in every clock (no answer without a request, a request does not change
  before its answer, a search's access is a long word with function code 5, MMUSR changes only by PTEST and
  PMOVE).
- **Must-fail:** `tb/mmu/mutants.py` makes 103 copies of the block (95 in S4; 8 more for the second probe's
  answers), each with one rule broken (a rule of the
  model, by its name there, or a rule of the ports and the sequencing, `x_...`), and runs the vectors and the
  traffic test on each; its result is in the log entry of S4. Two of the model's rules have no copy of their
  own: `pload_replaces` (an entry has one place, so a new one always replaces) and `pflush_mask_ones` (the
  mask is not used by a cache indexed this way, D-2).
- **S5b:** 767 blocks, 38,236 steps and 4,836 more that are not the block's, at six settings of the waits. The
  directed vectors hold the places: the four function codes of one page each with an entry of its own; the
  pairs of function codes that share a place; the pages 128, 256 and 384 further on that share a place under
  another function code; PTEST of level 0 for each function code, and levels 1 to 7 making no entry; PLOAD at
  its own function code's place; PFLUSH with an address for 15 combinations of function code and mask, alone
  and beside other pages' entries in the four places; PFLUSH by function code and PFLUSHA; accesses after each
  flush. The random part loads entries of a page under several function codes before a PFLUSH with an address
  and tests them after it. The traffic test's directed part adds: a flush under function code 5 with mask 7
  leaves the entry of function code 1, and mask 3 removes it; a supervisor fetch is answered from the entry of
  its own function code. Its random part flushes a changed page under every function code (mask 0). The
  must-fail copies are 121: `pflush_mask_ones` now has one, and there are copies for each bit of the index
  rule, for the index of each port and of the write, and for each way the four places can be walked wrongly.
  **A weakness that was there before, closed in S8 (O-188):** the random traffic did not notice an entry that
  should have been removed and was not (a flush that removes nothing passed it). The bench now keeps a model
  of the entries: for every page and function code, which translations an entry could still hold (set while
  a request that can make the entry is on a port or a PLOAD is on its way, cleared by every removal that
  covers it: PFLUSHA, PFLUSH by function code, PFLUSH with an address under its mask, a PMOVE without FD,
  PLOAD for all but the new translation) and whether an entry is certainly there. An answer by a page's
  older place is accepted only if the model allows it, and PTEST of level 0 must find no entry where the
  model has none and the entry where it is certain. The random part alone (`tb_mmu -r`) now notices 26 of
  the 34 must-fail copies that concern entries and their removal, against 3 before (`python3
  tb/mmu/mutants.py --random`; four of the copies are new: a flush of everything that removes nothing, a
  generation that wraps without the clear, a flush with an address that removes nothing, a PLOAD that
  keeps the old entry). The eight it does not notice are not removals in random traffic (the entry kept
  over a reset, MMUSR's write) or are faults of the key and of the index's bit 1 that the mapping of the
  traffic does not reach; the vectors and the directed part hold them, and the whole must-fail run has
  none unnoticed (125 copies). One more directed case came from the must-fail runs: indirect descriptors whose targets are 4, 8 and
  12 bytes above a multiple of 16 (the copy `indirect_low_bits` was noticed in S5 only by a chance of the
  random part, which the new random part no longer had).

- **S9d (25 December 2026, O-260): the model of the entries claimed too much in two places, and was put right.**
  The traffic test with the caches' answers (`-p`) failed on some seeds with "PTEST of level 0 does not find
  the entry that is there". The block was right both times, by sections 7 and 12.5.2 and by the port's rule of
  12.2; the bench was wrong:
  1. *An answer that the cache gives by itself from a mark proves no entry.* The block drops its look-up for such
     an access and makes no entry (12.5.2), and a mark outlives the entry it came from when another key has taken
     the entry's place since (a replacement is no `x_chg`; section 7 says which keys share a place). The model
     took every right answer as "an entry is certainly there". It now leaves "certain" and its time as they were
     when the answer was the cache's own: an entry that was certain before stays so, and none becomes so.
  2. *The supervisor bit is a part of a fetch's address.* An acknowledge in the clock after the bit alone has
     changed answers the fetch of the clock before, under the other function code. The bench took it as the
     answer to the new request (only a change of the address made a request new), held it to the new function
     code's mapping and made the new function code's entry "certain". It now treats a change of the bit as a
     change of the address.
  Three must-fail copies hold that the corrected model has not become blind: a block that removes the entry when
  the data cache answers a read by itself, one that empties the translation cache when the instruction cache
  answers a fetch by itself (both noticed by "PTEST of level 0 does not find the entry that is there"), and one
  whose "the same fetch" leaves out the supervisor bit. The last is not noticed by the random traffic (its
  mapping does not depend on the function code, so only an older entry tells the two apart), so the directed
  part has a new check: the user entry of a page is made, the descriptor is changed with no flush, and the
  supervisor bit alone changes in each of the first 15 clocks of a user fetch; the supervisor fetch must be
  answered by a search. The check takes no random number and leaves the generation number as it was, so every
  seed's random traffic is what it was before (compared on 248 runs). `tb/mmu/run.sh` runs four seeds kept for
  their traffic, two of them on a bench built with `FAST` 1. 152 must-fail copies, none unnoticed. 40,000 runs
  of the traffic test with the caches' answers (20,000 seeds each with `FAST` 3 and `FAST` 1) and 4,000 more on
  the final bench: no failure.

- **S9f (25 December 2026, O-283 and O-270): a mapping that depends on the supervisor bit, and the marks'
  address space.** Two things the traffic test could not see until then, and with them it finds the fault of
  O-280 in the block alone.
  1. *The option `-u`.* After the directed part the bench sets TC's SRE and gives the supervisor a tree of
     its own (SRP), in which other pages are mapped onto themselves, other pages are refused and other pages
     are write protected than in the user's; the fetch driver changes the supervisor bit under fetches that
     are on their way and in the clock after an answer. The model of the entries and the PTEST checks follow
     the function code. Without `-u` every seed's traffic is what it was.
  2. *A mark's space is the space of its translation* (in every run with `-p`). In every clock in which the
     block's own request stands on the instruction port with the leave to mark, the bench looks into the
     block (the port's supervisor bit must be the bit the address was looked up with) and asks its own model
     (is the address a page mapped onto itself for the port's space?); with `-u` it makes a mark in any such
     clock, which a cache is free to do. For reads the space the cache would take is compared with the
     block's function code in the same way. `-c N` switches the look into the block (1) and the model's
     verdict (2) off, to show what the answers alone find.
  **What it finds on the source before the repair** (100 seeds each, 500,000 clocks, waits seed mod 6): with
  `-p -u` and `FAST` 3 all 100 seeds fail, also with both checks switched off, by a fetch answered from the
  other state's page; the first failure comes after 8,063 to 28,596 clocks (median 10,641), 63 seeds first by
  a supervisor fetch answered with the user's translation and 37 the other way. So one seed of about 10,000
  clocks finds O-280. With the old mapping (`-p` alone) all 100 fail by the look into the block and none by
  an answer. With `FAST` 1 all 200 runs pass. No read's mark for another space in any of the 600 runs. On the
  repaired source all pass. `tb/mmu/run.sh` runs six seeds with `-p -u` and two on the `FAST` 1 bench;
  `tb/mmu/mutants.py` has four copies under this traffic (`pu_`: the repair taken out; "the same fetch"
  without the supervisor bit, which the random part alone now notices; SRE ignored; a look ahead not held at
  a change), 156 in all.

- **S9g (25 December 2026): the two registers on the data request's way.** `rtl/mmu/cr_mmu.v` stops every
  bench in the first clock in which `x_go` is not the look-up's verdict as it was made before or `pd_a` is not
  "idle, the gate closed, E set and no change" (12.7's last point). Nine must-fail copies break one term each
  (`p_go_`, `p_pda_` in `tb/mmu/mutants.py`); five earlier copies were brought to the new text, and a copy can
  now change several texts, for a rule that the source makes in two places (the M bit's verdict, the request
  without the verdict: both are noticed by the vectors as before). 164 copies, none unnoticed. A bench that
  writes the block's state from outside must write `pd_a` with it (`tb/tb_ref.cpp` does).

### 13.3 The core

- `make -C tb` as today for the 68020 build (nothing may change), and again for the 68030 build with every E
  bit clear: the same results but for CACR, CALLM and RTM, coprocessor number 0 and the frames' version.
- The MMU instructions' decode and exceptions against the chip's group X and R cases.
- `tb/restart` with section 10.9's additions. **Since S6** `RT_CPU=030 sh tb/restart/run.sh` runs the sweep on
  the core as a 68030 against `tb/restart/expect030.txt`, with the frame checks of section 9 (the version
  word, RC, RB, FC, FB, the images and the record against memory, the stage B address, a fetch fault's
  address), and `tb/restart/mutants030.sh` breaks the stream record in thirteen ways, each of which must change
  the sweep's results.
- **Since S6** `tb/mmu30/fr.s` on core and block (part of `make -C tb mmu30`): the frame's fields; a return
  through a frame whose memory has changed behind it, at both kinds of address; TAS, CAS and CAS2 marked as
  done; page-crossing reads completed; code on an invalid page completed in software. `tb/mmu30/mutants_s6.sh`
  (part of `make -C tb mmu-top-mutants`) breaks seven things that the sweep cannot see; each must fail it.
- **Since S7** the sweep's expectation has the record: its rows of the completing handler by 10.9, and
  `tb/restart/mutants030.sh` breaks the record in 23 ways (13 of S6, 10 of S7). `tb/mmu30/rc.s` on core and
  block (part of `make -C tb mmu30`): the record's fields in the frame; a read in the record is not made again;
  reads and writes completed by the handler with the pages left invalid; the codes of the record; MOVEM from
  memory as a list, repaired and completed; a traced last write, with the trace kept and switched off.
  A jump that the jump memory knows goes to an odd address (the address error in a flush's clock); a list
  whose register lies across a page's end. `tb/mmu30/mutants_s7.sh` (part of `make -C tb mmu-top-mutants`)
  breaks seventeen things; each must fail it. `make -C tb fpu30` runs the FPU's programs on the core as a
  68030 (plain, with bus errors on the first to the fourth access of an operand, with interrupts, in user
  state, traced), without operands under the supervisor stack pointer with predecrement (D-22).
- The chip's cases as programs on the whole core with the block: groups S, A, T and F, compared with the
  chip's lines field by field (the probe's own source built for the bench).
- Random programs under an identity mapping and under a scattered mapping, compared with the same programs
  untranslated: the same register and memory results.

**The faster form in the unit bench (S9).** `tb_mmu -p`: the bench answers as the caches do in the faster form.
It keeps the marks itself (set where the block says `pd_fl` or `pi_fl`, all dropped at `x_chg`), answers a read
two clocks after `pd_req` and a fetch one clock after `pi_req` when the line is marked, and leaves the request
alone otherwise. Every answer is checked against the bench's own translation of the address as before, so an
early answer for a page that is mapped elsewhere, or under a translation that has changed, is a wrong value or a
wrong address. Rule checks beside it: `pd_req` only for reads, none in the clock of `x_chg`; no `pi_req` while
a write of the core is inside the block, in the clock a command ends, or beside a request of the block's own;
`pd_fl` and `pi_fl` only for a page mapped onto itself; a mark's function code is the request's; and every
command but PTEST is followed by `x_chg`. The mapping of the traffic maps every third page onto itself; with
`-p` half the hot pages are such pages, two accesses in three go to one line of three of them, the function
code stays for a while and the codes 0, 3 and 4 occur (O-216), and commands come in bursts with quiet thirds
between (else the marks never live long enough to answer). `make -C tb mmu` runs six such runs after the four
without `-p` (630 to 1,553 reads and 1,630 to 2,729 fetches answered from a mark in each, the marks dropped
about 2,300 times). `tb/mmu/mutants.py` has twelve copies for the faster form (`p_*`: a mark for any page, on
either port, for an access in two parts, for any function code; a request shown for any function code, for a
write, in the clock of the change, during a command, beside a write; no `x_chg`; the fetch address with E
just cleared; a read answered twice); all twelve are noticed by these runs. **The traffic test found one fault
of the block** before it was committed: with E cleared by a command, the fetch address still chose the block's
register for one clock (12.5.2's state bit without TC's E).

- **S9e (25 December 2026, O-272): one page with different code for user and supervisor.** `tb/mmu30/us.s`
  sets SRE and gives two logical pages one pair of physical pages for the supervisor and another for the user.
  A stream of code is cut into supervisor parts and user parts, each copied into its own state's physical page
  at the stream's addresses, and every other word of the pages is TRAP #15: a word fetched under the wrong
  state is noticed. 30 kinds of stream cross between the states on the page (MOVE, ANDI and EORI to SR; the
  four with the bit left set; RTE with frames of format 0, 2 and a throwaway frame; STOP; interrupts in user
  state, also with M set; trace; the traps and faults of user state, and handlers that return), at every
  place of the stream over the page's end (steps of 2), in three mappings and with four states of the
  translation cache: 9,216 cases. `tb/mmu30/run.sh` runs it on core and block at waits 0, 0 to 1 and 0 to 3
  and compares its tables with the reference model (`us_model.py`). `tb/mmu30/mutants_us.sh` has six
  must-fail copies, all noticed, and names three that are not, with the reason (the supervisor bit one, three
  and six clocks late on the port: on core and block these only cost clocks).
  **On the whole design the same program failed with `FAST` 3 until S9f** (`tb/mmu30/us_whole.sh`): the fault
  of 12.5.2's rule 5, O-280. Since the repair it passes with `FAST` 3 and `FAST` 1 and is part of
  `make -C tb mmu30` (13.4).

- **(T1, 26 December 2026) Fetches that wait for a line** (`tb/mmu30/lf.s`, `lf.sh`; in `make -C tb mmu30`).
  `tb_p30 -l N` gives the instruction port the behaviour it has behind an instruction cache with lines of 16
  bytes: a fetch from a line that is not held waits N clocks, a data write drops the line. `lf.s` puts a
  faulting instruction at each of the eight word places of such a line (seven kinds of fault, the translation
  cache empty and loaded: 112 frames), checks every frame (format, the fault bits, DF, never RC without RB,
  the cycle, the fault address, each image whose rerun bit is clear) and that every instruction behind the
  fault runs once and only once. It passes with fills of 0, 4, 8, 12, 16 and 24 clocks and with fills of 12
  under random waits; with fills of 12 or more a read that the block refuses at once in the line's last long
  word has `$1145` and in its last word `$3145`. Three must-fail copies (`lf.sh mutants`: RB never set, RC
  never set, RTE keeping an image whose rerun bit is set) are all noticed, with fills and without (a write's
  frame has rerun bits without fills too; what the earlier benches did not have is a read's).

### 13.4 The whole design

- `make -C tb adapter`, `a7`, `ide` and the FPU's benches in the 68030 build, with translation off and under
  an identity mapping set up by a small program before the test.
- **A Kickstart boot in simulation** in the 68030 build (the owner's ROM image by path, never committed):
  exec must report a 68030 in `AttnFlags` and, with the FPU, the 68882; the boot must reach the same point
  as the 68020 build.
- Clocks per instruction on the five profiler loads: translation off (must equal the 68020 build), on with
  the simple form, and later with the faster form.

**The faster form on the whole design (S9).** `tb/adapter/rom/xlat.s`, run by `make -C tb MMU=1 adapter` and
`MMU=1 IDENT=1 adapter` in six settings (the program sets its own tables, so both give the same runs): the
cases of 12.5.2's rules on the real caches. Groups: `1xx` the physical index (the logical page M on the physical
page L, the logical L on P: a read or a fetch of L must not be answered from the line that M's access left);
`2xx` the translation changed behind a marked line in each way there is (PFLUSHA, PFLUSH with an address, a
load of TC, of CRP, translation off and on, TT0, TT1); `3xx` reads over two lines and two pages, and code that
runs over a page's end into a page mapped elsewhere; `4xx` writes beside marked lines, and a write into code
followed at once by a jump to it; `5xx` the supervisor's and the user's tables and MOVES; `58x` a table by
function code, where function code 3 differs from 1; `5Cx` a transparent translation register for function
code 1 only; `6xx` translation off. Fourteen must-fail copies, each a rule of 12.5.2 broken in the block, a
cache or the top level (`tb/mmu30/mutants_s9.sh`, part of `make -C tb mmu-top-mutants`): the program must
report a check's number or the bench a message for each. The same program passes with `FAST` 0.

**One page with two mappings on the whole design, and the marks' address space (S9f, O-280 and O-281).**
`tb/mmu30/us_whole.sh` builds the whole design's bench from `rtl/` and from a copy with `FAST` 1 and runs
`tb/mmu30/us.s` (13.3; 9,216 cases) three times on each: with the caches as the design starts them, in the
adapter's strict mode with the instruction cache off, and in strict mode with the cache on and emptied before
every case, each at another phase, wait count and seed. It is part of `make -C tb mmu30`. The bench of the
whole design (`tb/adapter/tb_adapter.cpp`, in every run of a 68030 build; `mkchk=0` switches it off, `mkchk=2`
prints the counts, `mkchk=3` every event and every change of the recent lines' marks) checks in every clock:
a request of the block's own with the leave to mark stands with the supervisor bit it was looked up with; the
space the data cache holds for a read's mark is function code bits 2 and 0 of the block's translation; and no
read's mark is written from a leave taken before the marks were last dropped. Four must-fail copies
(`us_whole.sh mutants`, part of `make -C tb mmu-top-mutants`): the repair taken out, noticed by the bench's
check; the same with the check off, where the program itself must fail by executing a word of the other
state's page; the core's supervisor bit six clocks late on the instruction port; and the instruction cache
answering from a marked line whatever space the mark is for. **One copy is not noticed and is named in the
script with its reason:** the supervisor bit three clocks late. Only clocks move: the words fetched while the
bit is late are the ones between the write of the status register and the redirect that follows it, which
the core throws away.

**As run in S5.** `make -C tb MMU=1 ...` builds the adapter's benches with `CR68030` and the block in
`build/adapter030`; with `IDENT=1` too the test ROMs are assembled with `tb/adapter/rom/ident.s` behind their
first instructions and run with translation on (in `build/adapter030id`). What the identity mapping changes
in the test ROM, and why:

- The table is in Chip RAM, and a reset of the Amiga puts the ROM over Chip RAM (the overlay). The RESET
  instruction leaves TC as it is (11.6), so the ROM switches translation off before each RESET and on again
  when the overlay is off, as an operating system does before it resets the machine.
- Three steps measure time (fast RAM goes on while another master has the bus; Chip RAM writes from fast RAM
  do not hold the core): there the translations the step needs are loaded first, because a search of the
  tables is an access to Chip RAM and waits for the bus.
- One step is added: the interrupt handler that empties the translation cache before its clearing write (11.5).

`make -C tb MMU=1 IDENT=1 ide` runs the IDE board's programs under the same mapping. Its comparisons of
clock counts between a run with the board and the reference without it are made on the instructions there,
not on the clocks (`tb/ide/top.sh`): with the table in Chip RAM the timed part has bus cycles of the Amiga,
and the two runs, which start at different moments, make the same accesses in the same order with a few of
them 2 clocks apart.

**S5b:** `tb/mmu30/fl.s` (run by `tb/mmu30/run.sh`, part of `make -C tb mmu30`) is a program of 71 table rows on
core and block with the instructions themselves: it loads entries of pages under the four function codes
with PLOAD, asks with PTEST of level 0 which are there, and runs every form of PFLUSH (with an address and
masks 7, 4, 1, 3 and 0; by function code alone; PFLUSHA) between them. It ends with status 0 or the number of
the first row that differed. Its must-fail builds are `tb/mmu30/mutants_fl.sh` (in `make -C tb
mmu-top-mutants`): the mask stuck in the glue, two mask bits swapped in the core, the block's index without the
function code, its flush looking at one place, its flush removing every function code.

`tb/mmu30/gw.s` (also in `make -C tb mmu30`) runs translating under an identity mapping and makes the two
orders of events that need a table search at the right moment: a word of code written to a page that has an
entry for fetches and none for data, and run at once (12.3: the fetch must not pass the write, 400 times with
another word each time); and a learned branch to a page whose entry for fetches has just been flushed, with
eight forms of what stands in front of the branch and with random waits (11.3: the guess that comes true
around the block's refusal, 4,000 jumps that must all arrive). In S5 the adapter's test ROM and the IDE
board's program reached these by themselves, because every change between code and data of a page was a
search; since S5b they do not, and the two must-fail builds for them (`blk_no_order`, `core_guess_refused` in
`tb/mmu30/mutants_top.sh`) are run with this program. For the same reason the adapter's must-fail run
"instruction-cache hits are not held during a write" is a must-fail run under the identity mapping again
(`tb/adapter/run.sh`): S5 had a run that had to pass in its place.

Without `IDENT` the ROM is byte for byte what it was. The designs of `make -C tb a7` are the first
bitstreams' own top levels and have no MMU block; with `MMU=1` they are built with the core as a 68030 with
the stub inside, so they run only without translation.

**(T1, 26 December 2026) The probes and `lf.s` on the whole design** (`tb/mmu30/whole.sh`). `shim.s` with
`WHOLE=1` starts from the ROM's place, copies the program to the fast RAM and sends the result file's text to
the serial port. `whole.sh lf` runs `lf.s` at three bus phases (in `make -C tb mmu30`). `whole.sh p1 p2` runs
both probes with their slot where the owner's board had it (`make -C tb mmu30-whole`: 2,383 and 3,277
million clocks, about two and two and a half hours, so not in `mmu30`; since session C1 of 28 December 2026 the probes' write of CACR `$0808` switches both caches off there, and the runs are 5,587 and 7,415 million clocks: see D-24), and compares each text with the chip's file and with the board's own file
(`tests/mmu/board/`). Both give the board's answers: the same eight and three cases with rerun bits, 539 of 539
and 232 of 233 cases the same as the board's file (the one is R00, the registers as the probe found them).

### 13.5 The acceptance list

**In simulation** (this is "the 68030 has passed its simulation acceptance", after which the owner may make
it the default build):

1. 13.1 to 13.4 all pass, with the must-fail checks.
2. Timing: 12x on all 8 seeds with about 0.5 ns of margin, with the FPU and without, with the IDE disk; cells
   reported against 24,288.
3. The clocks per instruction with translation off equal the 68020 build's on every load.
4. The second probe's program runs to its end on the core in simulation, and its answers equal the model's.

**Where the first list stands after S8's first part** (24 December 2026; the log entry has every number):

| Point | State |
|---|---|
| 1 | 13.1 to 13.4 pass with their must-fail checks on the final source, with the bus timing constants as they are in `rtl/adapter/b64_top.v` (3 and 3). **Open:** whatever the 68020's board test changes in those two constants must be run again for the 68030 build, and `make -C tb/boot check` fails on 3 and 3 for the 68030 as for the 68020 (it passes for the 68030 with 2 and 2 and with 1 and 3: `tb/boot/README.md`) |
| 2 | All 16 placements meet 11.75 ns (12.7). With the FPU: 23,642 cells, 646 left, 10.42 to 11.12 ns, margin 0.63 ns. Without: 17,653 cells, 10.51 to 11.47 ns; **two of its eight placements have less than 0.5 ns of margin** (0.44 and 0.28 ns), and their worst paths are not the fetch request's any more (the flash loader's own state; the block's data side, O-187). Question O-211 |
| 3 | Met: the five loads take 32,659, 86,708, 33,851, 129,940 and 60,413 clocks in both builds |
| 4 | Met: both probes run to END with status 0. Against the chip's files: the first probe's 539 cases, 505 the same and 34 explained; the second probe's 233 cases of Q, R and F, 182 the same and 51 explained (`tb/mmu30/explained_s8.txt`, `explained2_s8.txt`); none differs. Against the model (`tb/mmu30/cmp_model.py`, the model's own comparison with the core's text in the chip's place and the policy of 512 entries): of 1,326 lines of both probes 1,227 are the same in every field, 28 differ only in what D-4 and D-17 say (the long frame of a late write, and the address in a traced last write's frame), one is the second probe's own harness (R50), 36 the model does not answer and 34 are timings; with a rule of the model broken the comparison fails (81 of its 85 rules are noticed by these texts) |

**Where the first list stands after S9** (24 December 2026, run before the rest of S8; the log entry has every
number):

| Point | State |
|---|---|
| 1 | As after S8's first part, with S9's tests added (13.2, 13.4) and passing on the final source. The bus timing constants are untouched (3 and 3); the slot check passes for the 68030 build with 2/2 and 1/3 given as build settings and fails with 3/3, with S8's numbers |
| 2 | **After S9c (25 December 2026; 12.7's last point): met with the margin in both builds.** With the FPU 23,447 cells (841 left), all eight placements at 10.53 to 11.09 ns: margin 0.66 ns. Without the FPU 17,612 cells, 10.60 to 11.20 ns: margin 0.55 ns. With `FAST` 1 (step A alone, the way back from step B) both builds meet on all eight too: 10.16 to 10.86 ns with the FPU, 10.40 to 10.99 ns without. (After S9b: 23,247 cells and 0.72 ns with the FPU, 17,667 cells and 0.34 ns without it, and five of eight placements of `FAST` 1 with the FPU missed, O-251.) (After S9: 23,261 cells and 0.23 ns with the FPU; without it two of eight placements missed, O-242.) |
| 2 | **After S9g (25 December 2026; 12.7's last point), on 16 seeds a build: met with the margin in both builds.** With the FPU 23,331 cells (957 left), 10.03 to 11.07 ns: margin 0.68 ns. Without the FPU 17,910 cells, 10.44 to 11.06 ns: margin 0.69 ns. `FAST` 1 on 8 seeds: 10.16 to 10.78 ns with the FPU, 10.51 to 11.10 ns without. (After S9f, on 16 seeds: 0.32 and 0.13 ns.) The bus timing pairs 1 and 3 and 2 and 2, as build settings, meet on 8 seeds each with 0.39 ns or more |
| 3 | Met: 32,659, 86,708, 33,851, 129,940 and 60,413 clocks, as before |
| 4 | As after S8: both probes run to END and compare as before |

**The first list in full, on the final source: passed** (S8's second part, 26 December 2026; the log entry
of that day has every number and how each was run). The bus timing constants are the default of every 12x
build since this session, `PHASE_OFS` 1 and `DTACK_LAT` 3 (`docs/ADAPTER_SPEC.md` 4.4), so the 68030 build
runs with the pair the boards proved for the 68020, from the one shared place.

| Point | Result |
|---|---|
| 1, 13.1 | **Passed.** `make -C tools/mmu check`: the vectors' 767 blocks all as the model (chip 581, directed 26, random 160). The model against the chip's files as in 13.1 |
| 1, 13.2 | **Passed.** `make -C tb mmu`: every vector at its settings and the traffic runs, with the caches' answers and with a mapping that depends on the supervisor bit, `FAST` 3 and 1; no mark for another space. Must-fail: `python3 tb/mmu/mutants.py`, 164 copies, none unnoticed |
| 1, 13.3 | **Passed.** As a 68030 with the stub (`CPU=030`): `ref` 33,935 of 33,936 (the one is a line-F word that is privileged on a 68030), `opmap` 0 differences of 131,072, `directed` and `smoke` equal, `late` and `irqt` without a failure, `mmu-rx` with its must-fail checks, `ucode-reads`. With the block: `mmu-ref`, all nine runs 33,935 of 33,936; `mmu30`: the directed programs, `us.s` at three wait settings against its model, and `us_whole.sh` with `FAST` 3 and 1. The restart sweep equals `expect030.txt` (1,488 lines), its 27 must-fail builds all noticed; `fpu30`: 981,058 values, all as the model. Must-fail: `mutants_us.sh` 6 of 6, and `make -C tb mmu-top-mutants` (point 1, 13.4) |
| 1, 13.4 | **Passed.** `make -C tb MMU=1 adapter` 251 of 251 runs; `MMU=1 IDENT=1 adapter` 251 of 251 (after one must-fail run of the list got another phase: the log entry, section 6); `MMU=1 ide` and `MMU=1 IDENT=1 ide` 27 of 27 runs each with the block benches' checks; `MMU=1 a7` 15 of 15 and 76 of 76. **Kickstart 3.1 on the whole design** with the default pair: exec 40.10 at `$00200810`, `AttnFlags` `$0007`, 8 libraries, 7 devices, the same three tasks waiting, 6,955,137 cycles in 4 clocks of 7M and none longer, none of 35,553 chip bus reads taken after the slot, no checker message: **the same bus cycles, to the last, as the 68020 build** (`AttnFlags` `$0003` there). On the core: `$0007`, and `$8037` with the FPU, from clock 8,781,824 on. `make -C tb/boot MMU=1 check` passes on the default and its build with 3 and 3 fails as it must. Must-fail: `make -C tb mmu-top-mutants`, 73 copies, all noticed (the top level's 5, `mutants_fl.sh` 5, `mutants_s6.sh` 6, `mutants_s7.sh` 17, `mutants_s8.sh` 7, `mutants_s9.sh` 17, `mutants_s9b.sh` 12, `us_whole.sh mutants` 4) |
| 2 | **Met: no placement misses.** 16 seeds a build, the IDE board, `FAST` 3. With the FPU 23,722 cells (566 left of 24,288), 10.29 to 11.14 ns: margin 0.61 ns. Without the FPU 17,840 cells, 10.39 to 11.63 ns: on seeds 1 to 8, the list's eight, the margin is 0.56 ns; **on the sixteen, two placements have less than 0.5 ns** (seed 11: 0.12 ns, a path inside the IDE board that the 68020 build has too; seed 14: 0.48 ns, the instruction cache's hit, 12.7). Reported as question O-321 of the log entry; a placement that goes to a board is chosen among those with the margin (`CLAUDE.md`, O-81) |
| 3 | **Met.** The five loads take 32,659, 86,708, 33,851, 129,940 and 60,413 clocks in the 68030 build with translation off and in the 68020 build, measured in both on this source. (Under the identity mapping: 37,913, 96,743, 39,952, 138,850 and 61,214, as since S9) |
| 4 | **Met.** Both probes run to END with status 0. Against the chip's files: 539 cases, 505 the same and 34 explained; 233 cases of Q, R and F, 182 the same and 51 explained; none differs. Against the model: 1,227 lines the same, 28 explained here (D-4, D-17), 1 by the model's own list, 36 not asked, 34 timings, none differs; the comparison fails when a rule of the model is broken |

**So the 68030 with its MMU has passed its simulation acceptance, and it is the default build since 26
December 2026** (the owner's decision of 23 December 2026, as the task of the session gives it): the build
scripts build it unless `CPU=020` is given (`syn/cpu.sh`, `README.md`). The second list is the board's.

**On the board, by the owner** (the target set of `docs/STUDY_68030.md` 2.7; each is a black box):

| # | Program | Passed when |
|---|---|---|
| 1 | Kickstart 3.1 and 3.2 | boot to Workbench; `ShowConfig` or SysInfo names a 68030 with an MMU (and the 68882) |
| 2 | The first and the second MMU probe | run to END; the answers equal the owner's A1200 in every field that sections 14 and 15 do not list |
| 3 | `mmu.library` 47.x with `68030.library` | `MuScan` prints the memory map; no enforcer hit, no crash |
| 4 | MuForce | starts; a deliberate read of address 0 is reported and the program goes on |
| 5 | MuGuardianAngel | starts; a deliberate write past an allocation is reported |
| 6 | MuFastZero, MuFastRom, MuMove4K | each starts and the system stays up; `MuScan` shows the change |
| 7 | MuProtectModules, MuRedox, MuOmniSCSIPatch, MuLockLib | each starts and the system stays up |
| 8 | WHDLoad with its MMU use on (the default on a 68030) | three installed games of the owner's choice start, play and quit back to Workbench; one of them with a snapshot or a resident debugger key if the owner uses one |
| 9 | AIBB 6.5 and SysInfo | run to the end; the numbers recorded beside the 68020 build's |
| 10 | The IDE disk (row A12) under `mmu.library` | a file copy with a checksum |

Not in the list: `memory.library` (O-44), HyperCache (O-43), Enforcer and CyberGuard (other authors' MMU
tools: they may be tried, their failure is recorded and does not fail the acceptance).

## 14. Choices, and differences from the owner's chip

Every place where this design, by decision, does not do what the owner's MC68030RC50C does. None is known to
matter to the target set; each is checked against it on the board.

| # | Subject | The chip | Here | Why |
|---|---|---|---|---|
| D-1 | The translation cache | 22 entries, any pages | 512 by index (section 7) | O-39 |
| D-2 | PFLUSH by function code and mask, without an address | exactly the selected entries (A10, A11, A14, A15) | removes all entries | removing more is always allowed; no search of 512 entries. The form with an address removes exactly the selected entries of the page since 23 December 2026 (section 7), as the chip does |
| D-3 | A fetch fault on the next instruction's first word | `$B` (or `$A`) with the PC of the instruction before, which has not run yet when the fault is taken (Q01.5: FB and RB, the frame at the two-word instruction, its register still unchanged) | `$B` with the PC of the instruction that could not be fetched; the one before it has run. FB is set with FC when stage B's word is in the long word that faulted (`$F000` where the chip has `$B000`). A handler that fills both images gets one exception where the chip takes a second for the word behind them (F41, F42) | this core has no pipeline whose state would be the previous instruction's; both return correctly by RTE, and PC = the faulted address is what a handler expects to print |
| D-4 | A traced instruction's last write faults | `$B` at the instruction, the instruction continued after RTE | `$B` at the next instruction with the trace pending in the record | the instruction is over in this core; the write and the trace both happen, in the same order |
| D-5 | MOVEM's last write faults | `$B` at the instruction (F37, F38; Q19.2, Q23.1) | a frame at the next instruction, like any last write (`$A`, or `$B` by D-17). The end state is the chip's (S7) | one rule for every instruction |
| D-6 | Undefined bits of the special status word (11 to 9, 3; the low byte of a fetch fault) | set by rules not documented | 0 | not defined by the manual |
| D-7 | RC, RB in a data fault; a data fault while the words behind the instruction cannot be fetched | clear when the words were fetched; when they could not be, FC, RC and RB are set in the data fault's own frame and one exception serves both (Q01.1, Q01.2) | clear when the word is held, else set (never FC or FB in a data fault's frame); the fetch fault is a second exception after RTE | the manual allows a rerun bit at any time; a handler that completes or repairs ends the same on both. S6's test expects two exceptions here. Following the chip would need the pipeline's fault bits in a data fault's frame, which is structure: asked as O-171 |
| D-8 | The frame's version nibble and internal words | `$F`, the chip's own | 2, this core's record | internal; a frame cannot be carried between the two anyway |
| D-9 | A reset | leaves the translation cache | empties it | a stale entry after a reset can only do harm |
| D-10 | After configuration | registers arbitrary, E clear | registers 0 | an FPGA starts from its bitstream |
| D-11 | The data cache and CI | a cache hit is not checked by the MMU; a remapped page can return old data; CI inhibits; after a reset both caches are off until CACR enables them | every access is checked; never old data; CI does nothing (what obeying it would cost: `docs/ADAPTER_SPEC.md` 13.5); both caches are on after a reset until CACR is first written, and the data cache follows EI until ED has been set once (session C1) | O-40; the owner, 27 December 2026 |
| D-12 | (closed, 22 December 2026) PTEST level 0 on an entry of a failed search | B, I, and M by the rule of 6.4 | the same | followed (O-49). The rule's "bit 4 of the last descriptor" rests on one case of the chip (S043): O-170 |
| D-13 | (closed, 22 December 2026) PTEST with an address register when no descriptor was fetched at a refusing root limit | the function code (Q05.1 to Q05.3) | the same | followed (O-49) |
| D-14 | Timing of a search, of a flush, of a PMOVE | the chip's | this design's | out of scope |
| D-15 | A used bit set for a prefetched page | the chip's prefetch depth (two words) | this core's queue depth | both prefetch; the depth is not specified |
| D-17 | A last write's fault when the next instruction has started (S6) | `$A` at the next instruction | `$B` at the next instruction, with that instruction's record (9.3). `$A` only between two instructions | the core does not wait for a last write; both frames have the same PC and both return the same way. O-190 |
| D-18 | The two images of a short frame (S6) | the words at PC + 2 and PC + 4 | the words at PC and PC + 2 | this core has not taken the word at PC when it stacks a short frame. No data fault needs a handler to write these images |
| D-19 | The data output buffer in a read's frame (S6) | 1 in every case of the probes | the value last written | not defined for a read |
| D-20 | NOP behind a write whose bus cycle is still pending (S7; the chip's F08) | the fault is taken before the first NOP runs (the frame's PC is the NOP's), as the manual says of NOP | **closed in S8 (O-200, 10.12): the same.** The 68030's NOP waits for the write. (In S7 the NOPs ran and the fault was taken two NOPs later) | no difference left but the frame's format (D-17) |
| D-22 | A bus error on a read through −(A7) in supervisor state (S7) | not asked of the chip; by the manual the frame lies below the decremented register | the frame's last three long words lie over the operand (10.11); the instruction run again reads them | 10.8: the supervisor stack must be valid. O-206 |
| D-21 | A bus error on a write of MOVEM or FSAVE to −(A7) in supervisor state (S7) | not asked of the chip | the frame lies over the writes already made, and they are not made again (10.11) | 10.8: the supervisor stack must be valid. O-201 |
| D-16 | The stacked SR's condition codes in a `$B` frame | the chip's internal state | the codes at the fault | not defined; after TAS, CAS and CAS2 taken as done both leave the codes as the handler leaves them (Q03.1 to Q03.7), and a last write's `$A` frame has the instruction's result on both (Q18.1, Q18.2) |
| D-23 | A used bit that software clears in the tables without a flush (S9) | set again when the chip next searches for the page, which is when the page has left its 22 entries: not at a time software can know | not set again by reads and fetches that a marked line of the caches answers (12.5.2), for as long as no register is written and nothing is flushed or loaded, even after another page has taken the translation cache's place of this one | a mark is made only behind a search that ended well; every flush, load and register write drops all marks. Software that samples used bits flushes, on the chip as here. O-243: accepted (the owner's answer, as the task of session S9b gives it on 25 December 2026). **Since session P1 (12.5.3) the same holds for every access to one of the block's last pages, and so also for the modified bit and for write protection: a page that a write has passed stays writable, and its M is not set again, until the next flush, load or register write** |
| D-24 | The rerun bits in a data fault's frame (T1, 26 December 2026; 9.2) | RC and RB clear in every data fault of the probes: the chip has the two words behind the instruction before it stacks the frame | RB, or RC and RB, set when those words have not arrived (a line of the instruction cache still being filled). With them a last write's frame is the long one of D-17. Never RC without RB, never with FC or FB | allowed by the manual (8.2.1, 8.4): RTE fetches a word whose rerun bit is set, and a handler is to take any combination. Waiting for the words before the exception would cost clocks in every fault and a state in the exception's entry for nothing a program can use. The comparison does not excuse these cases as a whole: it takes RB, or RC and RB, off this core's status word only when DF is set and FC and FB are clear, compares all else as before, and the cases must be the ones listed for the run (`tb/mmu30/cmp_chip.py -p -P`; `tests/mmu/board/`). **Which cases have the bits depends on the caches' state** (C1, 28 December 2026): the owner's board of 26 December ran the probes with its caches on (CACR did not switch them then) and had the bits in S046d, S048d, S056d, S057d, A60, A62, F13, F49 (first probe) and F13, F49, Q06.3 (second); with both caches off, as the probes ask and as it is since C1, the whole design has the chip's frames in all of those and the bits in F35 (first probe) and F35, Q18.1, Q18.2 (second; `tb/mmu30/rerun1.off.txt`, `rerun2.off.txt`), and F39's second frame, a late write's frame that is explained as D-17 anyway. Apart from these bits the two texts are the board's, case by case (`cmp_chip.py -b`). A board with a build from C1 on is expected to give the second set |

## 15. What the second probe answered

The second probe (`tools/mmu/probe2`, O-48) ran on the owner's chip on 22 December 2026
(`tests/mmu/chip/probe2/`; `docs/spec/mmu-chip.md` sections 11 and 12 read its lines). This table was the list
of what was assumed until then; it is now the list of answers. The case names are the result files'. "As
assumed" means the build already did it. Three answers were not as assumed and are followed (O-49); none
changed the structure of the block or of the continuation.

| Q | Question | Assumed | The chip's answer | Cases | What changed |
|---|---|---|---|---|---|
| Q1 | RC and RB in data fault frames; are the images used? | the manual's contract (9.2) | The images are used by RTE when their rerun bit is clear. RC and RB **are** set in a data fault's frame, with FC, when the words behind the instruction could not be fetched; one exception then serves both faults. A fetch fault with FB is stacked at the instruction before, which has not run | Q01.1 to Q01.8 | nothing built; D-7 and D-3 say how this design differs (two exceptions; the frame at the faulted word). The core's, S6 |
| Q2 | A page-crossing access completed by the handler | 9.5: a write: nothing more; a read: the bytes read, then the buffer's low bytes | A write: nothing more is written. **A read: the whole operand is the data input buffer's**, which holds the bytes already read in place | Q02.1 to Q02.9 | **9.5's rule for a read** (not as assumed). The core's, S6; the block already gives the bytes in place (`cd_pdata`) |
| Q3 | The condition codes after TAS, CAS, CAS2 taken as done | left as the handler leaves them | left as they were; the instruction is over at the first fault; no second fault for CAS2; CAS on a write-protected page faults at its read whatever the compare | Q03.1 to Q03.9 | as assumed |
| Q4 | More than two faults in one instruction; MOVEM from memory with the base in the list | 10.3, 10.5 | each access faults in turn and is completed (reads and MOVEM's writes: `$B` at the instruction; another instruction's last write: `$A`); the registers get the values | Q18.2 (two reads, then the write), Q19.1, Q23.1 (three writes), Q25.1 | as assumed (Q19.1 is a weak test: the base is last in its list) |
| Q5 | PTEST's address register when no descriptor was fetched | 0 | **the function code asked with**, at a root of type table whose limit refuses; 0 at a root of type page | Q05.1 to Q05.6 | **followed**: model rule `ptest_a_fc`, the block's `last`; D-13 closed |
| Q6 | M and W of PTEST level 0 with I set | not reported | **M is reported**: bit 4 of the last descriptor the failed search fetched, 1 if it fetched none. W is never reported with B | S043b, S046b, S048b, S056b, S057b, S099b, Q06.3, Q13.1 (`$8600`); every other failed search (`$8400`) | **followed**: model rules `fail_m_none`, `fail_m_bit4`, `pt0_m_with_b`; the block's `fm`; D-12 closed; O-170 |
| Q7 | Line F, number 0, bits 8 to 6 = 110, 111; PBcc long | the line-F trap in both states | the line-F trap in both states | Q07.1 to Q07.10 | as assumed |
| Q8 | Long descriptors' limits one level further down, in each direction | rule L; the level above is marked used, the refusing descriptor is not | so | Q04.1 to Q04.3 (a to d) | as assumed |
| Q9 | N with a function code table and indirection | the count of descriptors fetched | 5 for a function code table, three levels and an indirection | Q28.1a to Q28.1d | as assumed |
| Q10 | An entry made with E clear, after E is set | usable | usable: the page is read through it | Q26.1 | as assumed |
| Q11 | PLOAD of an address whose entry has B | removed and made again | made again | Q27.1 | as assumed |
| Q12 | Does a PMOVE that takes the configuration exception flush? | yes, unless FD | yes, unless FD | Q12.1 to Q12.4 | as assumed |
| Q13 | A root pointer of type 0, then a search | invalid: I, N = 0, the address register 0 | **PTEST levels 1 to 7: MMUSR 0, the address register not written.** PLOAD leaves an entry with B (level 0: `$8600`) | Q13.1 | **followed**: model rule `dt0_ptest_zero`; the block's `r0` and the new output `k_aw` (C-1 below) |
| Q14 | Low bits in a root of type page's offset and in a table address | taken as zeros | taken as zeros | Q14.1 (a to d), Q14.2 (a to d) | as assumed |
| Q15 | Low bits below the page size in a page descriptor's address | taken as zeros | taken as zeros, also in an early termination descriptor | Q15.1 to Q15.4 (a to d) | as assumed |
| Q16 | The rest of the command words | the line-F trap (supervisor), the privilege violation (user) | so, for all eight words tried | Q16.1 to Q16.16 | as assumed |
| Q17 | PTEST levels 1 to 7 and PLOAD on an address a TT register covers | the search is made; T is 0 | so; level 0 gives T by the direction asked | Q17.1, Q17.2, Q20.1, Q20.2 | as assumed |
| Q18 | The stacked condition codes in a last write's `$A` frame | the instruction's result | the instruction's result | Q18.1, Q18.2 | as assumed |
| Q19 | MOVEM to memory with the base in the list, completed write by write | 10.3 | every write, also the last, is `$B` at the instruction; the base's first value is written | Q19.2, Q23.1, Q24.1 | as recorded (D-5) |

Not a question of this table, and also answered: the S bit with early termination and under SRE (Q08.1 to
Q08.5: as the model had it); a write through a root pointer of type page (Q06.1 to Q06.3: it works without a
search); the function code of PLOAD and PTEST from D1, SFC and DFC (Q21, Q22). **R50**, the one case the probe
called different, is the second probe's own harness and not the chip (`docs/spec/mmu-chip.md` 11.1): CACR
keeps `$3313` as section 2.2 says.

**Where each answer is in the block** (`rtl/mmu/cr_mmu.v`). Q5: `last` is loaded with the function code in
state `W_ROOT` for a root of type table and with a descriptor's address at each fetch; `k_a <= last` at the
end of a search, `k_a <= 0` for level 0. Q6: `fm` (1 at `W_INIT`, bit 4 of the descriptor in `W_DESC`) is the
entry's M when the entry has B; the MMUSR of level 0 (state `S_K3`) shows the entry's M also with B. Q13:
`r0` (set in the first case of `W_ROOT`) makes MMUSR 0 and `k_aw` low. Q8: `lim_ref`. Q9: the counter `n`.
Q10, Q11: nothing (an entry is an entry and has one place). Q12: the flush in the PMOVE case is not
conditional on `k_inv`. Q14, Q15: the masks in `ea` and `phys`. Q17: the search is started without a look at
the transparent registers, and T is the constant 0 in that MMUSR.

**For the core's sessions** (nothing of the core or the adapter was changed by the session that wrote this
table):

| # | What | Session |
|---|---|---|
| C-1 | PTEST with an address register writes the register only when `k_aw` is high with `k_done` (Q13) | S5 |
| C-2 | A page-crossing read completed by the handler takes its whole operand from the frame's data input buffer; when the frame is written the buffer holds the bytes already read in their place (`cd_pdata`), the rest as the core has it (Q2; 9.5, 10.3) | S6 |
| C-3 | A data fault whose following words cannot be fetched is two exceptions here, one on the chip (Q1; D-7): the test of rows e and f expects two | S6 |
| C-4 | TAS, CAS, CAS2 with DF cleared: over at once, the codes untouched, no second fault for CAS2 (Q3): as row g already says | S6 |
| C-5 | Line F: the decode of sections 3 and 4.1 is confirmed word for word (Q7, Q16); nothing changes | S5 |
| C-6 | The times of the chip to compare with: `docs/spec/mmu-chip.md` section 12 | S5, S9 |

## 16. The build, in sessions

Each session ends with its test passing, the 68020 build unchanged (`make -C tb` and the timing of the
default build), a log entry and a commit. Sizes are estimates.

| # | Session | Builds | Ends when |
|---|---|---|---|
| S1 | (done here) | this document, the model, the vectors, the second probe | the model agrees with the chip's cases; the must-fail checks fail |
| S2 | The timing trial (branch `a20-trial`, step 3) | throw-away logic in the address paths | a number: the cost of the block as a wire, and of a compare of both ports' addresses, at 12x on 8 seeds. It settles the paragraphs marked [trial] |
| S3 | The 68030 personality | `CR68030`: CACR and CAAR, the decode of section 3, the MMU instructions' decode with a stub block (registers only), the configuration exception, the second flow bank without the FPU | 13.3's first two points; the chip's groups R and X as programs; a Kickstart boot in simulation reports a 68030 |
| S4 | **(done, 22 December 2026)** The block: registers, transparent translation, the translation cache, the search | `rtl/mmu/cr_mmu.v`, alone; `tb/mmu`, `syn/mmu` | 13.2 with all vectors and the must-fail runs; synthesised alone: cells and block RAMs. Results: 12.2, 12.3, 12.6, 13.2 |
| S5 | **(done, 22 December 2026; see its log entry for what is open)** The block in the design, the simple form | the block between core and adapter; PFLUSH, PLOAD, PTEST complete; `d_part`; faults of the MMU as today's restart takes them | the chip's groups S, A, T as programs; random programs under mappings; 13.4's adapter benches; timing on 8 seeds; clocks per instruction measured (O-41) |
| S5b | **(done, 23 December 2026)** The function code in the translation cache's index (O-180) | the index rule in the model, the vectors and the block; PFLUSH with an address at the page's four places, by its mask | the chip's cases as in S5 or better; every PFLUSH form, PLOAD and PTEST against entries at places that depend on the function code; clocks per instruction; 8 seeds with and without the FPU |
| S6 | **(done, 23 December 2026; see its log entry for what is open)** The continuation, part 1: frames and stream | the stage images, RC and RB, the version, fetch faults not a double fault, row e; C-2, C-3, C-4; the register on the command to the block (O-183) | the restart sweep's row e without a halt (669 points right, 285 prefetches that were not needed, 1 wrong: LINK.L, hole R6); the chip's F18 to F22 and F41 to F44 with D-3's differences and no others (9.2, 10.10, section 14) |
| S7 | **(done, 24 December 2026; see its log entry for what is open)** The continuation, part 2: the record | NA, the values, the replay, rows c, d, g, h, the register lists, trace; the register on the ring's output (O-192) | the restart sweep by 10.9: the completing handler's rows have no run that never ends and no halt, and their wrong ends are TAS, CAS, CAS2 (taken as done, which the sweep's handler does not emulate) and RTD (10.8); the chip's F29 to F47 end as on the chip, with the differences of `tb/mmu30/explained_s7.txt` (D-4, D-17, D-19) and no others; the FPU's fault tests: the sweep's FPU forms (10.11) and `make -C tb fpu30`, which passes with the one kind of operand of D-22 left out. **Open at its end: one placement of the build without the FPU misses 11.75 ns (12.7, O-204)** |
| S8, first part | **(done, 24 December 2026; see its log entry)** What of the acceptance does not depend on the 68000 bus timing | the fetch request with the port's answer last (O-204); NOP's wait (O-200); the count of every flow's reads (O-203); the traffic test's model of the entries (O-188); the probes against the model; the slot check for the 68030 build with two timing pairs | 13.5's first list as its table says: points 3 and 4 met, point 2 met but for the margin of two placements without the FPU, point 1 on today's bus timing constants |
| S8, the rest | **(done, 26 December 2026; see its log entry: the default pair is 1 and 3, 13.5's first list passed, the 68030 is the default build, O-205 repaired for the 68020)** Acceptance in simulation, once the bus timing is decided on the board (O-230 to O-239) | nothing new: the 68030 build with the constants that proved right for the 68020, from the one shared place | 13.5's first list in full, with `make -C tb/boot check` for `MMU=1`. Then the question to the owner: make the 68030 the default |
| S9 | **(done, 24 December 2026, before the rest of S8; see its log entry)** The faster form (step 6) | the estimate (12.5.1); marks on the caches' recent lines for pages mapped onto themselves, data reads and fetches (12.5.2); `tb/adapter/rom/xlat.s`, the traffic test with the caches' answers, the must-fail copies | the same tests; the clocks per instruction with translation off (unchanged) and on; 8 seeds with and without the FPU |
| S9b | **(done, 25 December 2026; see its log entry)** The timing path of O-242, and the margin (O-241) | the ports' own registers for the data port's answers with the block's gate taken in; the core's late load of the bytes already read; two verdicts of the table search and the flash loader's compares from registers; `tb/adapter/rom/xlat.s` group 7, `tb/mmu30/mutants_s9b.sh` | 8 seeds with and without the FPU: all meet; the answers the core sees the same in every clock (checks in simulation), the loads to the clock with translation off and on |
| S9c | **(done, 25 December 2026; see its log entry)** The root pointer's limit compare in the table search (O-251, form (b)) | the first index by a shifter of the block's own and the root's verdict from a register (`rtl/mmu/cr_mmu.v`; `docs/ARCH.md` section 30); ten must-fail copies in `tb/mmu/mutants.py`; `syn/a20/build.sh` takes `FAST` | 8 seeds of four builds (`FAST` 3 and 1, with and without the FPU): all 32 meet, each build with 0.55 ns of margin or more; no clock moves (checks in simulation in every clock; the loads to the clock) |
| S9d | **(done, 25 December 2026; see its log entry)** The cause of O-260 (the traffic test with the caches' answers failing on rare seeds) | nothing in `rtl/`: the bench's model of the entries corrected in two places (13.2), a directed check of the supervisor bit as a part of a fetch's address, three must-fail copies, four seeds in `tb/mmu/run.sh` | `make -C tb mmu`, `mmu-ref`, `mmu30`; `tb/mmu/mutants.py` (152 copies, none unnoticed); 44,000 runs of the traffic test with the caches' answers, `FAST` 3 and `FAST` 1: no failure |
| S9e | **(done, 25 December 2026; see its log entry)** O-272: a directed program for one page with different code for user and supervisor | nothing in `rtl/`: `tb/mmu30/us.s` with `us_model.py`, `mutants_us.sh` (6 of 6 noticed, three named as not noticed), `us_whole.sh`; an interrupt request device in `tb_p30` | core and block pass with `FAST` 3 and `FAST` 1 (9,216 cases at three wait settings) and are in `make -C tb mmu30`. **The whole design fails with `FAST` 3: a fault of the fetch marks (12.5.2 rule 5's note; O-280), not repaired**; it passes with `FAST` 1 and with either of two trial repairs of one line |
| S9f | **(done, 25 December 2026; see its log entry)** The repair of O-280: a mark of the instruction cache belongs to the address space of its translation | one line of `rtl/mmu/cr_mmu.v` (12.5.2 rule 5; `docs/ARCH.md` section 31): the block's own request gives the leave to mark only while the core's supervisor bit is the bit it was looked up with (repair (b); (a) was built beside it, placed and taken back by the timing rule). The unit bench's traffic with a mapping that depends on the supervisor bit and the check of a mark's space (13.2); the same check in every clock of the whole design's bench, and `us.s` on the whole design in `make -C tb mmu30` with four must-fail copies and one named as not noticed (13.4). The data cache has no such fault (read, and checked in every clock) | before the repair every one of 100 seeds of the unit bench finds the fault, in about 10,000 clocks, in both directions; after it all pass. All 32 placements of four builds meet 11.75 ns, **with less margin than S9c's** (`FAST` 3: 0.32 ns with the FPU, 0.13 without; `FAST` 1: 0.33 and 0.61; the repair is on no worst path; O-290). The five loads to the clock, translation off and on |
| S9g | **(done, 25 December 2026; see its log entry)** A timing round by structure, judged by 16 seeds a build (O-290) | two registers in `rtl/mmu/cr_mmu.v` for the data port's request and the data cache's leave (12.7's last point; `docs/ARCH.md` section 32), with a check in every clock and must-fail copies; `syn/a20/place.sh`, `fam.py`, `lev.py`; `syn/a20/build.sh` takes parameters of the top level | 16 seeds of both `FAST` 3 builds with 0.68 ns of margin or more; 8 seeds of `FAST` 1 and of the two bus timing pairs, all meeting; no clock moves (the check, the five loads to the clock) |
| S10 | **(the files and the folder: done, 26 December 2026; see its log entry and `docs/PLAN.md`, "A20, session S10". The board's runs are the owner's and have not begun)** The board | bitstreams and a complete hand-over folder: `syn/carol/build.sh` and `deliver.sh`; `carol68k_030_fpu_rise` and `_fall` (the 68030 with its MMU, the FPU, the IDE board; `b=53`), `carol68k_020_fpu_rise` and `_fall` as the comparison; `build/handover/carol68k_1/`; `tools/mmu/board_compare.py` for the probes' results from a board. No RTL | the owner's runs of 13.5's second list |
| T1 | **(done, 26 December 2026; see its log entry)** The ten frames a board gave differently | nothing in `rtl/`: `tb_p30 -l`, `tb/mmu30/lf.s` and `lf.sh` with three must-fail copies, `shim.s` with `WHOLE=1` and `whole.sh`, `cmp_chip.py -p -P`, `board_compare.py` (page patterns in data values, the rerun lists, `--strict`), `tests/mmu/board/` | the cause shown on core and block and on the whole design; the continuation proven in that state; the board's files compare with none differing and fail without the list; D-24 |
| P1 | **(done in simulation, 27 December 2026; see its log entry and `docs/SPEED12_STUDY.md`)** More speed at 12x for the 68030 build (row A22 of `docs/PLAN.md`) | form L of 12.5.3, the last pages (`FAST` bits 2 and 3, default 15; `pd_go`); group 8 of `xlat.s`, group `48x` extended; `tb/mmu30/mutants_p1.sh`; `us_whole.sh` with the way back | the whole regression of S8's second part for both processors; eight placements of each build |

S3 and S4 do not depend on each other and can run at once. S6 can run beside S5. The repair-and-return
holes (step 7) are a session after S10, if `memory.library` is ever wanted.

## 17. Questions for the owner

In the log entry of this session, with a recommendation each (O-110 and up). Session T1 (26 December 2026): O-340 to O-345, in its log entry. Session S10 (26 December 2026): O-330 to O-335, in its log entry; O-320 to O-326 were not answered and S10 went by their recommendations. Session S8's second part (26 December 2026): O-320 to O-326, in its log entry. Session S9g: O-300 to O-304, in its log entry (O-290's part about a timing session was answered by the owner on 25 December 2026; O-291, O-292, O-252, O-271 and O-282 wait). Session S5's questions are O-180 to O-184, in its log entry; O-180 and O-183 were answered on 23 December 2026. Session S5b's questions are O-185 to O-189, in its log entry. Session S6's questions are O-190 to O-194, in its log entry. Session S7's questions are O-200 to O-207, in its log entry. Session S8's first part: O-210 to O-216, in its log entry. Session S9: O-240 to O-245, in its log entry; all six were answered as recommended (the answers are under S9's table in the log). Session S9b: O-250 to O-252, in its log entry. Session S9c: O-260 to O-262, in its log entry; answered by the owner on 25 December 2026 (O-252 waits). Session S9d: O-270 to O-272, in its log entry. They wait (25 December 2026); S9e went on by their recommendations. Session S9e: O-280 to O-283, in its log entry; O-280, O-281 and O-283 (with it O-270) were answered by the owner on 25 December 2026 (repair (b), with (a) beside it if the placements allow; yes; yes), and O-271 and O-282 wait (S9f went on by their recommendations). Session S9f: O-290 to O-292, in its log entry. Session S4's questions are
O-150 to O-152, in its log entry. The session of the second probe's answers (22 December
2026): O-170 and O-171, in its log entry.
