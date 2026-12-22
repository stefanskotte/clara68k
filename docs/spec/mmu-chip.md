# The MMU: what a real MC68030 answered (MC)

20 December 2026. The probe `tools/mmu/probe/` (disk `mmuprobe 1`, the image of 20 December 2026, md5
`5a5ed75f955ff17fd31da794fc1feaf2`) ran twice on the owner's A1200 with its 68030 accelerator (a Blizzard 1230
MkIV, the processor marked MC68030RC50C), booted from the floppy alone (WebFloppy, a floppy emulator, not a
drive), Kickstart 3.x (exec version 39, AttnFlags `$8037`). This part says what the chip did, case by
case where it matters, and what follows for a 68030 in this project. `docs/STUDY_68030.md` has the answers in
short in the places they belong to (2.4.1, 4.6.1 and others).

**Decided by the owner on 20 December 2026** ("I will go with your suggestions"; O-46, O-48 and O-49, section
10): where this chip differs from the manual, in the four places of section 3, **the core follows the chip**;
the second probe is not built now but together with the MMU specification; before it, the target programs are
run on this machine by the owner.

**Sections 11 and 12 are of 22 December 2026**: the second probe (`tools/mmu/probe2/`) on the same machine,
its two result files in `tests/mmu/chip/probe2/`.

Sources: the two result files, kept unchanged in `tests/mmu/chip/run1/mmuprobe.txt` and
`tests/mmu/chip/run2/mmuprobe.txt`; the returned disk image (read only, not in the repository); the probe's
sources; the MC68030 User's Manual, third edition, for the places named below (the pages are in the log). A case
is named as in the files (`S050b`). No emulator's source and no 68k HDL was read.

**The machine**, as the files and the owner say: exec's memory lists give 32 MB at `$78000020` to `$7A000000`
and 2 MB of Chip RAM; VBR 0; CACR as found `$00002001` (instruction cache on, write allocate set, data cache
off). The processor clock is 50 MHz (the owner, 18 December 2026, O-33). Each run took about 3.5 minutes.

**What the machine is** (the owner's answer to O-47, 20 December 2026, in these words: "It's a Blizzard 1230
MkIV, CPU says MC68030RC50C"):

| | | From |
|---|---|---|
| The accelerator | a Blizzard 1230 MkIV, in the A1200 | the owner |
| The processor's marking | MC68030RC50C: a full MC68030 (not an MC68EC030), the 50 MHz grade | the owner; it agrees with O-37 and with the probe, whose MMU cases ran |
| The mask and the date code | **not given, not known** | |
| The card's memory | **not given by the owner.** The probe's own memory list, above, has one fast memory region of 32 MB, `$78000020` to `$7A000000`, and that is what this document goes by; whether all of it is the card's, and what is fitted, was not said | the result files |
| The floppy | **WebFloppy**, the owner's wifi floppy emulator as DF0, **not a real drive**; the same for the 68882 probe of 16 to 18 December 2026 | the owner |

The manual says that times, and possibly details, differ between masks; with the mask not known, the answers
here are those of one chip of the 50 MHz grade and no more exact than that.

## 1. The two runs, and the holes in run 2's file

| | Run 1 | Run 2 |
|---|---|---|
| Bytes | 90,154 | 90,154 |
| Lines | 694 | 671 as the file is (694 as it was written) |
| Ends with `END` | yes | yes |
| Summary line in the file | ok 543, diff 17, info 11, not run 0, lost lists 0 | the same |
| Summary on the screen (the owner) | 543, 17, 11, 0; differ: R21 X01 X03 X05 X07 S050 x3 S052 x3 S055 x3 S058 x3 | the same |

No list was given up, no case was skipped, nothing crashed.

**Run 2's file has two holes of zero bytes**: `$AC00` to `$B1FF` (1,536 bytes) and `$D800` to `$DFFF` (2,048
bytes). They take 21 lines away whole and cut 4 more: the end of S055b to the start of S058b, and the end of S074d
to the start of S077c (25 lines in all; the file has 23 line ends fewer). Everything else in the file is there, at the right
byte offsets.

**What the holes are** (found in the returned image, `mmuprobe_returned.adf`):

- The disk is FFS: a data block is 512 bytes of the file. The first hole is the file's blocks 86 to 88, which
  are disk blocks 1463 to 1465: **sectors 0, 1 and 2 of track 133** (cylinder 66, the upper side). The second
  is the file's blocks 108 to 111, disk blocks 1485 to 1488: **sectors 0 to 3 of track 135**. In the image they
  hold zeros, which is what those blocks held on the blank disk. The file's header and its block lists are
  right, and the size is right.
- So **the probe's text was right in memory and the file system took all of it** (`Write` returned the full
  count each time, or the screen would have said WRITE ERROR; the size, and every byte before, between and
  after the holes, agree with run 1). The holes are whole disk sectors. They do not start or end where the
  probe's writes do: the probe wrote `$A897` to `$B52C` in one call and `$D10A` to `$E020` in another, each
  followed by ACTION_FLUSH.
- Both holes are **the first sectors of a new track, inside one write that began on the track before it**.
  The file crosses a track boundary 16 times in run 2 and about as often in run 1; two of run 2's crossings
  lost their first sectors, none of run 1's did.
- The same probe on the same Kickstart family in the owner's WinUAE port wrote complete files in 16 runs of
  16 (the two runs of a boot equal in every line but the times), with the same file system and the same
  `trackdisk.device` code. What differs on the real machine is the drive side.
- **It has happened before on this machine with another program:** run 1 of the 68882 probe (18 December
  2026) came back with 170 zero bytes that start on a block boundary of the file (`tests/fpu/chip/README.md`).
  That probe never touches the MMU.

**Conclusion.** Not the probe's buffer and not its writing: the data was lost below the file system's
interface, between `trackdisk.device` and the medium. **The medium was not a disk:** both probes ran from
WebFloppy, the owner's wifi floppy emulator, in DF0 (the owner, 20 December 2026, O-47), so there was no real
drive and no magnetic disk in either run, and the holes point at the floppy emulator. **That is still not
proven:** nothing was measured on the emulator, and no run from a real drive exists to compare with. The pattern (the first sectors of a track written for
the first time, in a write that crosses onto it; twice in about 32 crossings of the two runs; a different loss two days
earlier) fits **a track write that the floppy emulation (WebFloppy) did not keep in full**, with the sectors
read back as they were before. It cannot be proven from the image, and the file system or the track buffer
cannot be excluded by it; what the image excludes is the probe's own text. One thing in the probe may make
such a loss more likely and is worth changing whatever the cause: it masks every interrupt for the length of a
list a few milliseconds after ACTION_FLUSH returns, and trusts that the drive is at rest by then. The second
probe's list (section 10) has the remedy: every file written twice, and a checksum on each line.

**Can run 2's lost lines be taken from run 1? Yes, with one limit.**

- The verdicts are certain: run 2's summary is counted in memory and is the same as run 1's, on the screen
  and in the file, and the screen names the same cases as different. Four of the 17 DIFF lines lie in the
  first hole (S055b, S055c, S058a, S058b), and the screen of run 2 lists S055 three times and S058 three
  times.
- The values of the 25 lines rest on run 1 alone. Outside the holes the two files agree in every byte of the
  660 lines that are not times, but for **one long word of one stack frame**: the frame of F42, the words at
  +`$3C`, are `$780307EE` in run 1 and `$78018918` in run 2. That is one of the frame's internal fields, which
  the manual leaves undefined; in run 1 the frame of F41, the case before, has `$78018918` there. Nothing a
  program may read differs between the runs.
- So every statement below holds for both runs, except where it names a value from S055b to S058b or from
  S074d to S077c: those were seen once.

## 2. The verdicts in short

543 cases as the probe's model expected, 17 different, 11 for information (12 lines say INFO: the line R00 is
written outside the count). The 17 are four things:

| Cases | What | Whose |
|---|---|---|
| R21 | the root pointers keep the bits the manual calls not alterable | the chip's answer; the model followed the manual |
| X01, X03, X05, X07 | PBcc, PDBcc, PScc and PTRAPcc in user state take the line-F trap, not the privilege violation | **the model's mistake**: it read the manual's rule more widely than it is written; the chip then gives the answer |
| S050b, c, d and S052b, c, d | a long table descriptor whose limit refuses the address does not get its used bit | the chip's answer; the model followed the manual's flowchart |
| S055a, b, c and S058a, b, c | a root pointer of type "page" reports M set | the chip's answer; **the model had guessed** where the manual says nothing, and should have marked the bit as not promised |

## 3. The 17 different cases, one by one

### 3.1 R21: the root pointers keep every bit

CRP written as `$8000FFFE_12345670` reads back the same, where the model expected `$80000002_12345670`. R20
and R24 (every bit set, CRP and SRP) read back as written too. The manual's 9.5.1.1 says of the bits 15 to 2
of a root pointer's first long word that they are "not alterable", and 9.7.1 says the unused bits must be
zeros and that the low four bits of the address are ignored when written. **On this chip CRP and SRP are plain
64-bit registers: all 64 bits are kept and read back.** The registers as found at power-on agree
(`$2B00BC2A_4FDFFFFF`: ones in the "not alterable" field). Only the type field is looked at when the register
is written (R23, R25: type 0 takes the configuration exception and the register is loaded all the same).

An answer of the chip. The model's expectation was the manual's sentence; the manual is wrong for this chip, or
describes a later intention. (The emulator keeps every bit too: one of its 170 "differences" was right.)

**Decided (O-49, 20 December 2026): the core follows the chip.** CRP and SRP are 64-bit registers that keep
and return every bit; only the type field is checked on a write.

### 3.2 X01, X03, X05, X07: which line-F words are privileged

In **supervisor** state every line-F word that is not one of the four instructions takes the line-F trap
(vector 11), as expected: 37 words, X00 to X72 even. In **user** state the chip does this:

| First word, coprocessor number 0 | Examples in the probe | User state |
|---|---|---|
| bits 8 to 6 = 000 (the general form: PMOVE, PFLUSH, PLOAD, PTEST and every other command word) | `$F010` with a command word of the 68851's registers, of zero, of `$E000`; PVALID; PFLUSHR; PFLUSHS; the invalid forms of the four instructions; the four instructions themselves | **privilege violation** (vector 8), whatever the command word is |
| bits 8 to 6 = 001 (PDBcc, PScc, PTRAPcc) | `$F048`, `$F050`, `$F07C` | **line-F trap** (vector 11) |
| bits 8 to 6 = 010, 011 (PBcc) | `$F080` | **line-F trap** |
| bits 8 to 6 = 100, 101 (PSAVE, PRESTORE) | `$F110`, `$F150` | **privilege violation** |

And for other coprocessor numbers, with no coprocessor there: `$F508`, `$F518`, `$F4D8` (number 2) and `$F620`
(number 3) take the line-F trap in user state, and **`$F568` takes the privilege violation** (X69, an INFO
line). `$F568` has bits 8 to 6 = 101: it is the restore form of coprocessor 2, and the save and restore forms
are privileged for every coprocessor number (the manual's 8.1.6 lists cpSAVE and cpRESTORE). This core does
the same already (`docs/ARCH.md` section 16).

**The model's mistake.** The manual's 8.1.5 gives the privilege violation to a word with bits 11 to 9 zero
"and undefined patterns in subsequent words". The study (2.4, 4.1) and the probe turned that into "every
line-F word with coprocessor number 0 that the 68030 does not have". PBcc, PDBcc, PScc and PTRAPcc are not
command words behind a general first word: they are other first words, and the manual's sentence does not
cover them. The chip's rule is the table above: **the privilege check belongs to the first word's form (the
general form, save, restore), and is made before the command word is looked at.** The four conditional forms
are not privileged anywhere, so they trap as line F in both states. (The emulator does this too: 4 more of its
170 were right.)

**Decided (O-49, 20 December 2026): the core follows the chip as recorded in the table above**: vector 11 for
PBcc, PDBcc, PScc and PTRAPcc in user state as in supervisor state, vector 8 in user state for the general
form and the save and restore forms.

Not asked: bits 8 to 6 = 110 and 111 with coprocessor number 0. Section 10.

### 3.3 S050 and S052: a limit that refuses leaves the used bit alone

The tree has long descriptors; table A's descriptor for the address carries a limit that the next index (5)
violates: an upper limit of 4 (S050) or a lower limit of 6 (S052). PTEST level 7 (step a) reports L and I with
one table read and the address of A's descriptor, as expected. PLOADR, PLOADW and a read (steps b, c, d) end
as expected too: the entry has B set, the read takes the bus error. **But the tables are unchanged, where the
model had A's descriptor marked used.**

The manual's flowcharts fetch a descriptor and write its used bit (figure 9-29), and only then, on the way to
the next table, make the limit check (figures 9-25 and 9-28). The model was written that way. **The chip
checks a long descriptor's limit against the next index before it writes that descriptor's used bit, and
writes nothing when the limit refuses.** The long early termination descriptor behaves the same (S054: limit
violated, tables unchanged; here the model already expected it). F49's frame is the bus error of such an
address.

An answer of the chip; the manual's flowchart has the two steps in the other order. Not asked: a limit in
table B's descriptor (does table A's descriptor, one level up, keep the used bit it has just got? By S005 and
S008, where an invalid descriptor in B leaves A's descriptor marked, probably yes). Section 10.

**Decided (O-49, 20 December 2026): the core follows the chip.** The limit is checked before the used bit is
written, and a long descriptor whose limit refuses the address is left unchanged.

### 3.4 S055 and S058: a root pointer of type "page" reports M

With a root pointer of type 1 there is no table and no descriptor: the physical address is the logical one
plus the root's address field. PTEST level 7 gives `$0200` (M set, no table read, A1 = 0), and PTEST level 0
after PLOADR gives `$0200` too, after PLOADR as after PLOADW. The model expected `$0000`. The read (S055d,
S058d) arrives at the right place.

The manual's table 9-3 defines M as the page descriptor's modified bit; for a root of type "page" there is no
descriptor and it says nothing. **The chip makes the entry with M set**, which is what makes it work: a write
through an entry whose M is clear starts a search to set M in memory, and here there is nowhere to set it. The
model's zero was a guess that the line presented as an expectation ("chk" in these lines refers to the limit,
which came out as expected). An answer of the chip on a point the manual leaves open.

**Decided (O-49, 20 December 2026): the core follows the chip.** The entry made for a root pointer of type
"page" has M set, and PTEST reports M for it.

## 4. The information lines

| Case | What the chip gave | What it means here |
|---|---|---|
| R00 | The MMU registers as found, both runs: TC `$03FFFFFF`, TT0 `$00000003`, TT1 `$FFFF0777`, CRP `$2B00BC2A_4FDFFFFF`, SRP `$A460C110_F3B6F57B`, MMUSR `$EE47` | The values of a chip that nothing has written since power-on: every implemented bit of TC, TT1 and MMUSR set but the E bits (which a reset clears), and arbitrary root pointers, SRP with type 0. So **Kickstart 3.x and this accelerator's start-up had not written TC, TT1, MMUSR, CRP or SRP** before the probe ran (if exec cleared TC at a reset it would read 0). That is the first evidence for the question of the study's 2.5, "does exec switch the MMU off at a reset": on this machine, no. It also shows the probe's restore works: run 2 found what run 1 had found |
| R20, R24 | CRP and SRP written as all ones read back as all ones | 3.1 |
| R51 | CAAR as found 0; written as all ones it reads `$FFFFFFFF` | CAAR keeps all 32 bits (the manual uses bits 7 to 2). This core's CAAR has 32 bits already |
| X69 | `$F568` in user state: privilege violation | 3.2: the restore form of any coprocessor number is privileged |
| A40 | 23 pages loaded by PLOADR in turn: 22 have an entry, the first one loaded is gone | 22 entries, and with 23 loads the oldest goes |
| A41 | 40 pages loaded in turn; of the first 32, pages 17 to 31 still have an entry: 15 | Not strictly "the oldest goes": the last 22 loaded are pages 18 to 39, yet page 17 is still there, so one of pages 32 to 39 (not looked at) was replaced in its place. The manual's "pseudo least recently used". Of no consequence here: the translation cache of this design has 512 entries (O-39) |
| F41, F42, F43 | A faulted instruction fetch completed through the frame: the program goes on and gives the right result | Section 7, row e |
| F50 | The chip's data cache on: a page read twice, then made invalid and the translation cache emptied; the third read returns the old value and takes no exception | As the manual's 6.1 says: a hit in the data cache is not checked by the MMU. This design checks every access (the study's 2.6); stricter, on purpose |
| F51 | The same, the page mapped to another page instead: the third read returns the **old** page's value | A stale hit of a logical cache, the reason the manual tells software to clear the caches when the mapping changes. This design's caches are physical and cannot do this |

## 5. The nine open points of the study's 2.4.1

| # | Point | The chip | Cases |
|---|---|---|---|
| 1 | Is a used bit written into an indirect descriptor? | **No.** The indirect descriptor is not changed, in either format. The table descriptors above it get U, and the page descriptor it points to gets U (and M on a write). The flowchart of figure 9-29, which treats it like a table descriptor, is not what the chip does | S038 to S041, S044 |
| 2 | A root of type "page" with FCL set: is its limit checked? | **Yes**, against the first index field (TIA) of the address, as 9.7.1's text says and figure 9-28 does not. A root that points to a table has its limit ignored when FCL is set | S057; S069, S071 |
| 3 | Is M set on a write when an earlier level had WP? | **No.** With WP at any level, alone or in any combination, PLOADW sets U everywhere and M nowhere, and the entry has W set and M clear. The text of 9.5.1.1 | S010c to S023c |
| 4 | Which descriptors get U when a user access meets an S bit? | **Those above the descriptor that carries the S bit, and not that descriptor itself, nor any below it.** S in the page descriptor: both table descriptors marked, the page descriptor not. S in table A's descriptor: nothing marked. S in B's: A's marked only. The entry has B set; PTEST level 7 reports S without I and goes to the end of the tree (N = 3, the page descriptor's address) | S060, S062, S064; F48 |
| 5 | TC with TIA 0, or TIA 1 and TIB 0 | No question (the sum fails first). Both take the configuration exception; TIA 2 with TIB 0 is accepted and works | R45 to R47, S079 |
| 6 | A reserved page size written with E clear | **No exception.** With E clear nothing is checked: a reserved page size, or a sum that is not 32, is stored as written. With E set each takes the configuration exception | R05, R06, R4A; R41 to R44 |
| 7 | Early termination with ones in the page address under the unused index bits | **A true addition with carry**: page address `$7804B000` and the unused address bits `$3124` give `$7804E124` (the value read is that of +`$6124` in the probe's pages; an OR would have given +`$3124`), in both formats and at both levels | S034 to S037 |
| 8 | Does PTEST of levels 1 to 7 set U or M? | **No.** None of the 100 searches by PTEST in group S changed a descriptor | every step a; S083 to S096 |
| 9 | What N holds | **The number of descriptors fetched from memory**: 3 for three levels; 1 or 2 when a page descriptor ends the search early at that level; 4 with an indirection (three tables and the page descriptor behind the indirect one, whose address A1 gets); 4 for three levels under a function code table; 0 for a root of type "page" and for a limit that refuses at the root; the level at which an invalid descriptor was found; and never more than the level asked for (PTEST level 1 on a three-level tree: N = 1 and the address of table A's descriptor; levels 4 to 7: N = 3) | S000 to S009, S030 to S043, S046, S055, S065 to S071, S083 to S096 |

Open point 9 has a second part in the probe: searches asked **with TC's E bit clear** (S097 to S099). They
give the same MMUSR, the same address, the same used and modified bits and the same entry as with E set.

## 6. What the other 500 lines settle

Each of these was an expectation from the manual, and the chip agrees. They are listed because the emulator at
hand does not agree on many of them (section 9), so "as the manual says" is itself news.

- **Register bits.** TC keeps E, SRE, FCL and the six fields; bits 30 to 26 read 0 (R01 to R07). TT0 and TT1
  keep bits 31 to 16, E, CI, R/W, RWM and the two function code fields; the others read 0 (R10 to R13). MMUSR
  can be written and keeps B, L, S, W, I, M, T and N: `$EE47` (R30). CACR written as all ones reads `$3313`;
  the clear bits read 0 (R50).
- **The configuration exception** (R23, R25, R41 to R48): frame `$20E0` (format `$2`, vector 56), the next
  instruction's address as PC, the PMOVE's own address in the frame; the register is loaded; TC is left with E
  clear. Causes with E set: a sum that is not 32 (31 and 33), a reserved page size (codes 0 and 7), a zero
  field between two others (7, 0, 6: the sum stops at the zero and fails). SRE and FCL do not matter (R49).
- **The search** in all four mixes of short and long descriptors, with every descriptor type at every level,
  limits both ways at the root and in a table, function code lookup for four function codes, SRE with SRP,
  256-byte and 32 KB pages, four levels, an initial shift of 4, 9 and 15 bits: the physical address, MMUSR,
  PTEST's address register, and which descriptors get U and M are as the model has them, but for section 3.
  U is written into every table descriptor on the way and into the page descriptor; M only by a write
  (PLOADW) and together with U in one change; a descriptor that has its bits already is not written. An
  invalid descriptor leaves the descriptors above it marked (S005, S006). An indirection to an invalid
  descriptor or to another indirect descriptor ends as invalid (S042, S043).
- **PTEST level 0** reports what an entry holds: nothing set for a readable page, M after PLOADW, W for a
  write-protected one, B and I for an entry of a failed search, I alone when there is no entry. PTEST of level
  7 makes no entry; PLOAD makes one and leaves MMUSR alone; PLOADW after PLOADR replaces the entry (A01, A30).
- **The translation cache** (A10 to A64): PFLUSH by function code and mask, by address, with the function
  code from a data register, from SFC and from DFC, removes exactly the entries the manual says. PMOVE to TC,
  CRP, SRP, TT0 and TT1 empties it, each with the FD bit does not, PMOVE to MMUSR does not. An early
  termination block gets one entry for each page used. The address bits that the initial shift skips are
  compared. **An entry of a failed search stays** after the table is repaired, until it is flushed (A60, A61,
  F25: nine bus errors in a row and no search, the used bit never written); **an entry with WP stays** after
  WP is taken out of the descriptor (A62, A63). A read and then a write of a page: the write's second search
  sets M (A64).
- **Transparent translation** (T00 to T21): base and mask, the function code base and mask, E, R/W and RWM
  as the manual has them, seen through the T bit of PTEST level 0; a register for writes only lets a read go
  through the tables.
- **What a 68030 lacks** (X74 to X77): CALLM and RTM take the illegal instruction trap (vector 4) in both
  states, as on this core.

Three small things the manual does not define, for the reference model only:

- PTEST level 7 with an address register, when the search ends before any descriptor is fetched: A1 was
  `$00000005` after a limit that refuses at a root of type "table" (S046a, S048a, S099a; the function code
  asked with was 5) and `$00000000` at a root of type "page" (S055a to S058a). Section 10 asks it with another
  function code.
- MMUSR of level 0 for an entry of a failed search has M set in some cases (`$8600`: a limit at the root, an
  indirection to an indirect descriptor) and not in others (`$8400`). The manual says M is undefined when I is
  set.
- The special status word's bits 11 to 9 and 3, which the manual leaves undefined, are not zero (section 7).

## 7. Bus errors, frames, and going on after them

### 7.1 The frames

| Fault | Format | Stacked PC | Special status word | Cases |
|---|---|---|---|---|
| A read of a byte, word, long word from an invalid page | `$B` (92 bytes) | the instruction | `$0755`, `$076D`, `$074D`: DF, RW, the size, function code 5 | F00 to F02 |
| A write (MOVE of a byte, word, long word) to an invalid or a write-protected page | `$A` (32 bytes) | **the next instruction** | `$0715`, `$072D`, `$070D` | F03 to F06, F08 |
| TAS, CAS on an invalid page; TAS on a write-protected page | `$B` | the instruction | `$07D5`, `$07CD`: RM and RW set | F09 to F11 |
| MOVES with function code 1 (read) and 2 (a word written) | `$B`; `$A` with the PC behind the two-word instruction | | `$0749`; `$072A`: the function code of the access | F12, F13, F48 |
| A write inside a MOVEM to memory | `$B` | the instruction | `$070D` | F37, F38 |
| A write of a traced instruction | `$B` | the instruction | `$070D` | F46 |
| A fetch for the target of a JSR | `$B` | the JSR | `$B24D`: FC, RC, RB; DF clear | F18 |
| A fetch of the word behind the instruction that is about to run | `$A` | that instruction (not yet executed) | `$B60D`: FC, RC, RB | F22 |
| A user access to a supervisor-only page; an address beyond a limit | `$B` | the instruction | `$0749`, `$074D` | F48, F49 |

- The fault address is the logical address; the data output buffer holds the value of a write.
- **RC and RB are clear in every data fault frame seen** (row f of the study's 4.6.1). They are set, with FC
  or FB, only in the frames of fetch faults.
- The undefined bits: bits 10 and 9 are set in every data fault frame and bit 9 or both in the fetch fault
  frames; bit 3 is set for word and long word accesses and clear for bytes. A handler must not read them, and
  a model must not copy them without saying so.
- The long frame's word at +`$36`, whose top four bits are the version number that RTE checks: `$F487`,
  `$F1A9`, `$F1AF`, `$F73B`, `$F07C`, `$F485`, `$F353`. The version nibble is `$F` on this chip. (This core's
  own frames have version 1. A frame of one is never given to the other.)
- **A prefetch that is not used does not fault**: code that ends in the last word of a valid page with an
  invalid page behind it runs without an exception (F19 to F21).
- **An access that crosses from a valid page into an invalid one** (F14 to F16): the fault address is the
  first byte in the invalid page, and the size in the status word is what is left (a word for a long word at
  +`$FFE`, a byte for one at +`$FFD`). **For a write the part in the valid page has been written** (F15: two
  bytes stored, the page's M bit set), and the frame describes the rest.

### 7.2 RTE as the frame is, and after a repair

- RTE alone: the cycle is run again and faults again, each time (F23: nine in a row, then the probe gives up).
- Descriptor repaired, translation cache emptied, RTE: the read returns the page's value (F24); a write is
  done once (F26); TAS is run again whole (F27); a JSR into the page goes through (F28).
- Repaired **without** the flush: the entry with B set stays, and the access faults again without a search
  (F25).

### 7.3 The rows of the study's 4.6.1: the access completed by the handler, the page left invalid

| Row | Case | On the chip | Cases |
|---|---|---|---|
| a | one faulted read, completed (a value in the data input buffer, DF cleared) | the instruction goes on with the value; a byte and a word are taken from the low end of the buffer's long word | F29 to F31 |
| b | one faulted write, completed (DF cleared) | not written again, the program goes on | F32 |
| c | several faulted reads in one instruction | **one bus error for each access, each completed in turn, and the instruction ends with all the values**: MOVEM.L (A0),D0-D1/A1 three faults at +0, +4, +8, all with the instruction's PC; CMPM two | F33, F34 |
| c, d | reads and a write | ADDX.L -(A0),-(A1): two read faults and one write fault whose data output buffer holds the sum of the two completed values. MOVE.L (A0),(A1): a read fault, then a write fault with the completed value as data. ADDQ.L #1,(A0): the read completed with `$7FFFFFFF`, then a write fault with `$80000000`, and the flags N and V | F35, F36, F39 |
| d | a faulted write with more accesses behind it | MOVEM.L D0-D1,(A0) and with -(A0): one fault for each write, in the order of the writes, format `$B`, the instruction's PC each time | F37, F38 |
| e | a faulted instruction fetch, completed through the frame | **works as the manual says.** The handler puts the word into the frame's image of the stage whose fault bit (FC or FB) is set and clears that stage's rerun bit (RC or RB). A two-word routine in an invalid page takes two faults, one for each word, and returns the right result; clearing the fault bits as well makes no difference | F41 to F43 |
| f | RC and RB in a data fault's status word | clear in every case seen | 7.1 |
| g | TAS with DF cleared by the handler | **taken as done**: no second fault, nothing written, the flags left as they were. Left to RTE after a repair it is run again whole (F27) | F40 |
| h | a traced instruction with a fault | **both exceptions, the bus error first**: a read or a write completed, then the trace exception (frame `$2024`, the next instruction's address, the traced instruction's own in the frame). The traced write's fault is a long frame at the instruction, where the same write untraced is a short frame at the next | F44 to F47 |

So every row the study reasoned from the manual is confirmed on the chip, and rows c, d and e (which the
restart sweep showed never to end on this core, 4.6.2) are exactly what the chip does without trouble.

## 8. The times

E-clock ticks of 1/709,379 s (1.4097 µs: 70.5 processor clocks at 50 MHz) around 1,000 turns, the least of
five, the lower of the two runs; "net" has the loop alone taken off. Both caches off, so every instruction
word is a bus cycle of this board's memory (a Blizzard 1230 MkIV, O-47), whose length in clocks is not known.

| | Ticks | Net, in clocks a turn | The manual's table (11.7.2, two-clock bus cycles) |
|---|---|---|---|
| Z00 the loop alone | 343 | | |
| Z01 PTESTR level 7, three short levels | 1,221 | 62 | at most 88 for six levels of long descriptors |
| Z02 PFLUSHA | 650 | 22 | 14 |
| Z03 PFLUSHA, PLOADR, three short levels | 1,494 | 81; **PLOADR alone 59** | 10 and the search |
| Z04 the same, three long levels | 1,701 | PLOADR alone 74 | |
| Z05 the same, four short levels, 256-byte pages | 1,604 | PLOADR alone 67 | |
| Z06 MOVE.L (A0),D0 through the window, an entry there | 473 | 9 | |
| Z07 PFLUSHA, then the same MOVE | 1,416 | 76; **the search of a miss alone 45** | 36 to 46 for three short levels (the study's 4.4) |
| Z08 PMOVE to TC, E set, with the flush | 1,116 | 55 | 40 and the effective address |

- A miss in the translation cache with three levels of short descriptors, every used bit already set, costs
  this chip about **45 clocks, 0.90 µs**. A long descriptor costs about 5 clocks more than a short one (two
  reads for one), a fourth level about 8.
- The largest values of a line (up to 2,234 ticks where the least is 1,494) are single slow turns of five
  with interrupts masked; they were not looked into. The least values of the two runs agree within 7 ticks.
- For this design: the study's 4.4 counts 20 to 30 clocks of 11.75 ns for the same search with the tables in
  the data cache, which is 0.24 to 0.35 µs, and about 60 clocks (0.7 µs) when they are not cached. The chip's
  0.90 µs does not move that estimate; it says the estimate is not slower than the original.

## 9. What the emulator answers differently

The owner's WinUAE port with its 68030 MMU, run as a black box with the same disk image (the emulator's source
was not read). Its summary: 351 as the model, 170 different, 50 for information. The chip's: 543, 17, 11.

The emulator was run again for this comparison on 20 December 2026: the handed-over disk image itself, an A1200
with a 68030 and its MMU, Kickstart 3.1, 40,000 frames. Both runs reached END with 697 lines each, equal but
for seven time lines, and with the summary above. The files are in `build/mmuprobe/uae/a1200cmp/` (not kept in
the repository). The program was loaded at another address than on the chip (`$4003xxxx` against
`$7803xxxx`), so addresses in the lines differ everywhere and are not counted below.

**Case by case, 572 cases with a verdict on both sides** (R00 has none in the count of the summary but is one
of the 572):

| The chip | The emulator | Cases | Which |
|---|---|---|---|
| OK | OK | 347 | 200 lines equal to the letter; 81 differ in addresses only; 46 in the special status word only; 20 in a value the probe prints and does not compare (below) |
| OK | DIFF | 157 | the emulator's own differences from the manual: 13 register cases, X16 and X38, 133 steps of the search, 9 of the translation cache |
| OK | INFO | 39 | the same differences in cases the probe counts as information |
| DIFF | DIFF, the same line | 5 | R21, X01, X03, X05, X07 |
| DIFF | DIFF, another line | 8 | S050b/c, S052b/c, S055b/c, S058b/c |
| DIFF | OK | 4 | S050d, S052d, S055a, S058a |
| INFO | INFO | 12 | 6 equal (R20, R24, R51, X69, A40, A41), 6 not (R00, F41, F42, F43, F50, F51) |

By list, cases the model agrees with (the chip / the emulator): registers 28 / 13 of 33; what a 68030 lacks and
privilege 79 / 75 of 84; the search 343 / 180 of 355; the translation cache 27 / 18 of 29; transparent
translation 19 / 19; frames and restart 47 / 46 of 52.

**Where the emulator is right and the probe's model was wrong.** Three of the chip's four groups of DIFF:

| Case | The emulator | The chip |
|---|---|---|
| R21 | CRP keeps all 64 bits | the same |
| X01, X03, X05, X07 | vector 11 in user state for the conditional forms | the same. The emulator gave this answer before the chip did, and the probe's README listed it as a fault of the emulator. It was the model's mistake (section 3.2) |
| S055a, S058a | a root pointer of type page: PTEST level 7 answers `$0000` | `$0200`, M set. Here the emulator agrees with the model's guess and the chip with neither |
| S050d, S052d | a long table descriptor whose limit refuses the index gets U, as the manual's charts draw it | no U. The emulator follows the manual here and the chip does not |

So of the 17 cases where the chip differs from the model, the emulator agrees with the chip in 5 (R21 and the
four line-F words), with the model in 4, and with neither in 8 (these eight are steps b and c, where the
emulator's PTEST level 0 answers I in any case, see below).

**Where the emulator differs from the chip** (the chip's answer is the one that counts):

| What | The emulator | The chip |
|---|---|---|
| Register bits (R01, R02, R10 to R12, R30) | TC, TT0, TT1 and MMUSR keep every bit written | TC reads back `$03FFFFFF` of `$7FFFFFFF`, TT `$FFFF0777`, MMUSR `$EE47` |
| The configuration exception (R23, R25, R41 to R48) | frame format `$0`, four words; TC keeps E set | format `$2` with the instruction's address; TC is loaded with E clear |
| PFLUSHR, and a command word `$E000` (X16, X38) | no exception | vector 11 |
| PMOVE with FD to TT1 with a PC-relative operand in user state (X57, X59) | vector 11 | vector 8 |
| PTEST level 0 (140 of the 172 steps b and c, A10 to A16, A50, A51) | I set (`$0400`) whatever was loaded, except for function code 6 | the entry's state: `$0000`, `$0200` and so on. The emulator gives no evidence at all for steps b and c |
| A limit that refuses in an early termination descriptor (S054b, c, d) | U is written to that descriptor | tables unchanged |
| A root pointer of type page with a limit, FCL set (S057) | the limit is not checked: the read succeeds | limit violation, bus error (open point 2) |
| A1 of PTEST level 7 after the root's limit refused (S046a, S048a, S099a) | 0 | `$00000005` |
| PTEST of a transparently translated address (T00 and nine more) | MMUSR `$0040` | `$0440`: T and I both set |
| The special status word of data faults | bits 10 and 3 clear (`$0345` where the chip has `$074D`); a MOVES write gives `$5022` | bits 10, 9 and 3 as section 7 says; `$072A` |
| Fetch faults (F18, F22, F28, F41 to F43) | SSW `$5066`, stacked PC the target, always format `$B` | `$B24D`, `$B60D`, `$A60D` with the PC of section 7.1 |
| A write fault in TAS on a write-protected page (F10) | format `$A`, PC after the instruction | format `$B` at the instruction |
| The second write of MOVEM (F37) | format `$A` | format `$B` at the instruction |
| A traced fault (F45) | the trace frame's PC is not in the probe's slot, and its instruction address is the slot's second word | PC the next instruction, instruction address the traced one |
| Completion by the handler (F40, F42, F43) | the fault repeats until the probe's guard stops it (9 exceptions) | completes as rows e and g of the study's 4.6.1 say |
| The data cache and translation (F50, F51) | the access is translated again: a fault, or the new page's value | a hit returns the old value unchecked |
| The registers as found (R00) | all zero | the values of section 4 |

None of this is a judgement of the emulator beyond these cases: it is the black-box comparison the task asked
for, and it says that for this core's MMU the emulator can check the search's steps a and d, transparent
translation and most frames' outlines, and cannot check PTEST level 0, the register masks, the configuration
exception's frame, the special status word's upper bits or completion by a handler. Those rest on the chip's
files in `tests/mmu/chip/`.

## 10. What follows

**For the specification (step 4 of the study's 8.2).** These are settled by the chip and need no more
thought: the nine open points (section 5); the privilege rule by the first word's form (3.2); the configuration
exception's frame and causes; that entries of failed searches and write-protected entries stay; that PTEST
writes nothing; N as the number of descriptors fetched; the frame formats and the stacked PC of each kind of
fault (7.1); both exceptions for a traced fault, the bus error first.

**Where the chip and the manual differ, the core follows the chip** (the owner, 20 December 2026, O-49: "I
will go with your suggestions"; the suggestion was the chip in all four, as the FPU follows the chip, O-35).
Four places: the root pointers keep all 64 bits (3.1); a limit that refuses leaves the used bit alone (3.3); a
root of type "page" has M set (3.4); the four conditional forms trap as line F, vector 11, in user state (3.2,
where the manual is not contradicted, only read too widely). The specification (step 4) is written from these
sections in the four places. What it rests on: one chip, marked MC68030RC50C, of a mask that is not known.

**One thing for the design of the block** (the study's 4.6): the chip writes the first part of a write that
crosses into an invalid page and describes the rest in the frame (7.1). The study proposed to check both pages
before either half is done. That is allowed only if the frame then describes the **whole** access (its first
address, its full size), so that a handler that completes "the cycle" completes all of it; a frame with the
chip's second-page address and remaining size on top of a write that was not started would lose the first
part. To be decided in step 4; no cells either way.

**Estimates and recommendations: none moves.** Section 8 for the clocks. The root pointers' 28 more bits
and the rest of this section are a few flip-flops and some decoding inside the 1,500 cells' range. The
continuation (step 5a) is still not counted; what changes for it is that it now has vectors: the frames of
rows a to h as the chip stacks them, and what the chip does after each completion.

**The second probe** (built with the specification; **it ran on 22 December 2026: section 11 has its
answers to the questions below, section 12 its times**). **Decided by the owner on 20 December 2026 (O-48, "I will go with your
suggestions"): not now; it is built together with the MMU specification (step 4 of the study's 8.2).** Before
it, the target programs are run on this machine (the last paragraph of this section). Its questions, in the
order of what they would decide:

1. A data fault while a prefetch is pending: are RC or RB ever set in a data fault's frame (row f), and what
   must a handler do then? A fetch fault with FB set (both stages, a two-word instruction across the page
   end).
2. A write across a page boundary, completed by the handler: does the chip then leave the second part alone
   (as the size in the frame says)? The same for a read: which bytes of the data input buffer are used.
3. TAS, CAS and CAS2 completed by the handler, with the flags preset to ones, to tell "left as they were"
   from "cleared"; CAS2 on two invalid pages.
4. A limit in table B's long descriptor: does table A's descriptor keep its used bit? The same with a long
   early termination descriptor in B.
5. PTEST level 7 with a limit that refuses at the root, asked with function codes 1 and 6: is A1 the function
   code?
6. A write through a root pointer of type "page" (M is reported set: no search may follow); PTESTW of it.
7. Line-F words with coprocessor number 0 and bits 8 to 6 = 110 and 111 (`$F180`, `$F1C0`), and PBcc with a
   long displacement (`$F0C0`), in both states.
8. The used bit under a supervisor violation with an early termination descriptor; an S bit met under SRE.
9. The length of this board's bus cycle (the same loop with the caches on and off), so that section 8's
   clocks can be set beside the manual's table; the times again with the tables' used bits clear.
10. The translation cache's replacement rule over more pages than 32 (information only).
11. **The file:** each run's text kept whole in memory and written a second time at the end under another
    name; a checksum at the end of every line and a line count in the END line; a pause after ACTION_FLUSH
    before interrupts are masked.

Not a matter for a probe, and still owed by step 1 of the study's 8.2: the target programs run as black boxes
on that machine (MuScan's print of the tables, MuForce and WHDLoad with the MMU), which need the owner.
**Decided on 20 December 2026 (O-48): this run comes before the second probe**, as the real-program test, on
the owner's A1200 with the Blizzard 1230 MkIV; it is the owner's, on his time. Not run yet.

**The 68882 probe** (O-46, decided the same day): `tools/fpu/probe/main.c` gets the library-call fix of this
probe (`libcall()`, which saves A6) the next time it is touched or built; not now.

## 11. The second probe (22 December 2026)

The probe `tools/mmu/probe2/` (disk `mmuprobe 2`) ran twice on 22 December 2026 on the machine of the first
one (the A1200, Blizzard 1230 MkIV, MC68030RC50C), booted from a floppy emulator. Both runs reached their END
line with the same summary: **659 cases as the probe expected, 1 different (R50), 59 lines of information, none
not run.** The two good files are `tests/mmu/chip/probe2/run1/mmuprobe2.txt` and `run2/mmuprobe2.txt`
(`tests/mmu/chip/README.md` has their SHA-256 and how run 2 was put together: sectors were lost on the way
back, and question 11's second copy and checksums are what made the files whole again). The two runs give the
same answer in every case; they differ in the times (group Z) and in one undefined internal long word of the
frame printed under F18 and Q01.1. A case is named as in the files; `T+` is an offset in the tables' area,
`P+` in the pages' area, `W+` in the logical window at `$80000000`.

The reference model is compared with every line (`tools/mmu/test_chip.py`, `tools/mmu/README.md`): of 745
lines of cases a run, 699 are the same in every field compared, 1 is explained (R50), 20 are not asked of the
model, 25 are times, none differs. This section reads the lines the model does not: the information lines and
what follows the first frame of a continuation.

### 11.1 R50: the one different case is the probe's own doing

R50 writes CACR with all ones and reads it: the first probe read `$00003313`, the second `$00002100`. **The
chip did not change; the second probe's harness did.** Before every operation the second probe sets CACR to
(CACR AND `$2100`) OR `$0008` (`tools/mmu/probe2/harness.s`, new against the first probe: it keeps the two
write-allocate and enable-data bits it wants and clears the instruction cache). R50 writes in one operation and
reads in the next, so the harness's step runs between them: `$3313` AND `$2100` is `$2100`, and bit 3 (clear
the instruction cache) reads as 0. The second read of the line (`$0808` written, 0 read) is as expected for
the same reason. The first probe's `$00003313` stands (section 2.2 of the specification).

### 11.2 The eleven questions of section 10

| # | Question | The chip's answer | Cases |
|---|---|---|---|
| 1 | A data fault while a prefetch is pending; fetch faults with stage B | **RC and RB are set in a data fault's frame** when the words behind the instruction could not be fetched: `MOVE.L (A1),D0` in the last word of a valid page, its operand in an invalid page, the next page invalid too, gives one frame `$B008`, PC at the instruction, special status word `$B74D` (FC, RC and RB with DF), fault address the operand's. With every fault completed by the handler (DF cleared, the read given `$C0DE0011`; the stage bits left as they came) the instruction ends with D0 = `$C0DE0011` after **one** exception. A two-word instruction whose second word is in the invalid page: `$A008` at the instruction, status `$F60D` (FC, FB, RC, RB), fault address the page's first byte; completed through the frame's images, one exception, D0 ends in `$1234`. A two-word instruction that ends the page, the next instruction invalid: `$A008` **at the two-word instruction**, status `$560D` (FB and RB), and D0 is still unchanged in the frame: the instruction before has not run when the fault is taken; completed, it runs (D0 ends in `$1234`). **The stage images are used by RTE when their rerun bit is clear**: a handler that puts `MOVEQ #$5A,D1` into stage C's image, or into stage B's, of a data fault's frame gets D1 = `$5A` | Q01.1, Q01.2; Q01.3, Q01.4; Q01.5, Q01.6; Q01.7, Q01.8 |
| 2 | A page-crossing access completed by the handler | **A write: the second part is left alone**, as the frame's size says (long at +`$FFE`: `P+$02FFC` gets the first two bytes, status `$072D`, two bytes left; word at +`$FFF` and long at +`$FFD`: `$071D`, one byte left). With the page repaired instead (DF left set): the rest alone is written at the frame's address (`P+$03000` = `$3344....`, `$44......`), the first part not again. **A read: the whole operand is taken from the data input buffer.** Completed with `$C0DE0011` in the buffer, a long read at +`$FFE`, +`$FFD` and +`$FFF` gives D0 = `$C0DE0011` each time, whatever was already read; a word at +`$FFF` gives the buffer's low word (`$0011`). The frames show where the bytes already read are: in the buffer, in their place in the operand (first probe F14: two bytes read, the buffer's upper word; F16: three bytes, its upper three). So a handler that fills in only the missing bytes gets the right value, and one that writes the whole buffer gets what it wrote | Q02.1 to Q02.3; Q02.4, Q02.5; Q02.6 to Q02.9 |
| 3 | TAS, CAS, CAS2 taken as done | With DF cleared the instruction is **over at the first fault**: one exception, no compare, no load of the compare register, no second fault for CAS2's second operand, and **the condition codes are left as they were on entry** (`$1F` stays `$1F`, `$00` stays `$00`). CAS on a write-protected page faults at its read (status `$07CD`: read, read-modify-write), also when the compare would fail and nothing would be written | Q03.1 to Q03.5, Q03.7; Q03.6; Q03.8, Q03.9 |
| 4 | A limit in table B's long descriptor: table A's used bit | **A's descriptor is marked used** (`T+$0240: ...03 -> ...0B`), B's descriptor, whose limit refuses, is not; PTEST gives L, I and N = 2 with B's descriptor's address. The same in both directions of the limit and with a long early termination descriptor in B | Q04.1 to Q04.3 (a to d) |
| 5 | PTEST's address register when a root's limit refuses | **Yes, it is the function code**: a root of type table gives 1, 5 and 6 for function codes 1, 5 and 6 (the register was preset to `$12345678` or `$A1A1A1A1`, so it is written). A root of type page gives 0 | Q05.1 to Q05.3; Q05.4 to Q05.6 |
| 6 | A write through a root pointer of type page | **It works and no search is made**: the long word arrives, nothing in the tables changes, PTESTW level 7 gives `$0200` (M) with address 0 and level 0 gives `$0200`. With a limit that refuses: a bus error, nothing written, PTESTW 7 `$4400`, level 0 after PLOADW `$8600` | Q06.1, Q06.2; Q06.3 |
| 7 | Line-F words with bits 8 to 6 = 110, 111; PBcc long | **The line-F trap (vector 11) in both states** for `$F180`, `$F190`, `$F1C0`, `$F1D0` and for `$F0C0` with a long displacement | Q07.1 to Q07.10 |
| 8 | S with an early termination descriptor; S under SRE | The S bit of a long early termination descriptor refuses a user access (S, N as fetched; the access: a bus error); **the descriptor with S and what is below it are not written, the level above is marked used** (S in B: `T+$0240` marked; S in A: nothing marked). Asked as supervisor the same tree translates and is marked. Under SRE: the supervisor's tree with S passes for function code 5; the user's tree with S refuses function code 1, the two table descriptors above marked, the page descriptor not | Q08.1 to Q08.5 (a to d) |
| 9 | The bus cycle; the times again | section 12 | group Z |
| 10 | The replacement rule over more pages | Of 64 pages loaded in turn the last 22 have an entry (pages 42 to 63), also when pages 0 to 7 were read again in between. In this run A41 kept pages 18 to 31 of the first 32 (14), where the first probe's run kept 17 to 31 (15): the rule looks like "the oldest" with exceptions that differ from run to run. Information only (D-1) | Q10.1, Q10.2; A40, A41 |
| 11 | The file | Done by the probe: the second copy, the line checksums and the END line found and repaired every lost sector (`tests/mmu/chip/README.md`) | |

### 11.3 The specification's own questions

The numbers are those of `docs/MMU_SPEC.md` section 15, which has the table of answers.

- **A PMOVE that takes the configuration exception flushes** unless FD is given: level 0 afterwards `$0400`
  (no entry) without FD and `$0000` (the entry is there) with FD, for a refused TC and for a root pointer of
  type 0 (Q12.1 to Q12.4).
- **A root pointer of type 0** (it is loaded although its PMOVE takes the configuration exception), then
  PTESTR level 7 with an address register preset to `$A1A1A1A1` and MMUSR holding `$EE47`: **MMUSR reads
  `$0000` and the register still holds `$A1A1A1A1`**: no I, no N, and the register is not written. PLOADR and
  then level 0: `$8600`, an entry with B (and M shown) (Q13.1). This was assumed otherwise (I and 0).
- **Low bits**: a root of type page's offset has its bits below the page size dropped (the read arrives at
  `P+$08124` with `$124` in the offset's low bits: Q14.1d, an information line because the probe's own
  expectation was wrong, the specification's assumption right); a table address has its low four bits
  dropped (Q14.2); a page descriptor's and an early termination descriptor's address have the bits below the
  page size dropped (Q15.1 to Q15.4).
- **Command words with bits set that the manual has as zero**: all eight tried take the line-F trap in
  supervisor state and the privilege violation in user state (Q16.1 to Q16.16).
- **Transparent translation and the three instructions**: PTEST levels 1 to 7 search the tables whatever TT
  says and give T = 0 (`$0003` with the page descriptor's address, Q17.1, Q17.2); level 0 gives `$0440` when
  the register matches the direction asked and `$0400` when it does not (PTESTW with a register for reads
  only, Q17.2); PLOAD of a covered address searches, marks and makes its entry (Q20.1, Q20.2).
- **The condition codes in a last write's frame** are the instruction's result: after `ADDQ.L #1,(A0)` with
  the read completed with `$7FFFFFFF`, the `$A008` frame of the write has N and V in its SR (`$270A`) and
  `$80000000` in the data output buffer; `ADDX.L -(A0),-(A1)`: the sum 4 in the buffer (Q18.1, Q18.2).
- **MOVEM**: from memory with the base in the list, each read completed: the faults are at the two
  addresses in turn (+`$124`, +`$128`), both `$B008` at the instruction, and the registers get the two values
  (Q19.1; a weak test of "the base is not changed until the end", because A0 is the last register of the
  list). To memory: **every write faults with `$B008` at the instruction, also the last** (Q19.2, Q23.1: three
  frames for three registers), where any other instruction's last write is `$A` at the next. Traced: the bus
  errors first, then one trace exception `$2024` with the next PC and the instruction's address (Q24.1,
  Q25.1).
- **The function code of PLOAD and PTEST** comes from D1, SFC or DFC as the word says, and PTESTW is PTESTR at
  level 7 (Q21.1 to Q21.3, Q22.1 to Q22.3).
- **An entry made with E clear** answers after E is set by PMOVEFD: the page is read through it although its
  descriptor was made invalid meanwhile (Q26.1). **PLOAD of an address whose entry has B** makes the entry
  anew (`$8400`, then `$0000`: Q27.1). **N counts every descriptor fetched**: 5 for a function code table,
  three levels and an indirection, and the address is the page descriptor's behind the indirect one (Q28.1).

### 11.4 M of an entry of a failed search

Section 6 left open why level 0 gives `$8600` for some entries of failed searches and `$8400` for others.
With the second probe's lines one rule fits every case of both probes (the model now compares these values in
full, with no mask):

| Level 0 gives | Where | What the search fetched last |
|---|---|---|
| `$8600` (B, I, M) | a root of type table whose limit refuses (S046b, S046c, S048b, S048c, S099b, S099c); a root of type page whose limit refuses (S056b, S056c, S057b, S057c, Q06.3); a root pointer of type 0 (Q13.1) | nothing |
| `$8600` | an indirect descriptor that leads to another indirect one (S043b, S043c) | the second indirect descriptor, `$78040552`, whose bit 4 is set |
| `$8400` (B, I) | every other failed search: invalid descriptors, limits further down, S refusals (among them Q04.1b, Q08.1b, Q20.2, Q27.1) | a descriptor whose bit 4 is clear |

**The rule: M of such an entry is bit 4 of the first long word of the last descriptor the search fetched, and
1 when it fetched none.** "1 when none" rests on twelve lines; "bit 4" rests on S043 alone (it is the only failed
search of either probe whose last descriptor has that bit set), so it is the weaker half. W is never shown
with B in any line. PTEST of levels 1 to 7 does not show this M (`$4400`, `$0404` there).

### 11.5 Every information line

59 lines carry the verdict INFO, which the probe gives where it had no expectation. None hides a difference
from what the model or the specification says, except where this list says so.

| Lines | What they say | Against the specification |
|---|---|---|
| R00, R51 | the registers as found (as in the first probe); CAAR keeps 32 bits | as known |
| A40, A41, Q10.1, Q10.2 | which pages still have an entry | D-1 (11.2, question 10) |
| F41 to F43 | fetch faults completed through the frame, as in the first probe | the core's (section 7.3) |
| F50, F51 | the chip's data cache answers for a page made invalid or remapped | D-11 |
| Q05.1 to Q05.6 | the address register | **differs from what was assumed** (0): the function code. Followed |
| Q13.1 | a root pointer of type 0 | **differs from what was assumed.** Followed |
| Q14.1d | the offset's low bits | as assumed (the probe's expectation was wrong) |
| Q17.1, Q17.2, Q20.1, Q20.2 | transparent translation and PTEST, PLOAD | as assumed |
| Q12.1 to Q12.4 | the flush with the configuration exception | as assumed |
| Q01.1, Q01.2 | RC and RB in a data fault | **differs from D-7's "always clear"**: the chip sets them when the words could not be fetched. The core's: 11.6 |
| Q01.3 to Q01.6 | fetch faults with FB; the frame is at the instruction before | D-3 as recorded: the chip's frame is at the instruction that has not run yet, this design's at the faulted word |
| Q01.7, Q01.8 | RTE uses the stage images | as the manual's contract (9.2 of the specification) |
| Q02.1 to Q02.5 | a write across pages | as assumed |
| Q02.6 to Q02.9 | a read across pages, completed | **differs from what was assumed** (the bytes already read, then the buffer's low bytes): the whole operand is the buffer's. The core's: 11.6 |
| Q03.1 to Q03.9 | TAS, CAS, CAS2 | as assumed (the codes left as they were) |
| Q18.1, Q18.2 | the codes in the last write's frame | as assumed |
| Q19.1, Q19.2, Q23.1, Q24.1, Q25.1 | MOVEM | as recorded (D-5); the base in the list: no difference seen |

### 11.6 What the answers change, and where

**Followed in the model, the vectors and the MMU block** (O-49; none costs structure: a constant, a flag and
a one-bit port):

1. PTEST's address register holds the function code when the search of a root of type table fetched no
   descriptor (was: 0).
2. With a root pointer of type 0, PTEST of levels 1 to 7 sets MMUSR to 0 and does not write its address
   register (was: I, and 0 in the register). The block says so with a new output, `k_aw`.
3. M of the entry of a failed search by the rule of 11.4, and PTEST level 0 shows it with B and I (was: B and
   I alone).

**For the core's sessions (S5 to S7 of the specification's section 16); nothing of the core or the adapter was
changed here:**

| # | What | Where |
|---|---|---|
| C-1 | PTEST with an address register writes the register only when the block's `k_aw` is high with `k_done` | S5 |
| C-2 | A page-crossing read completed by the handler (DF cleared): the whole operand is taken from the frame's data input buffer; at the fault the buffer holds the bytes already read in their place (the block's `cd_pdata` gives them so). The split assumed before is not built | S6 (the specification's 9.5) |
| C-3 | A data fault while the words behind the instruction cannot be fetched: the chip reports both in one frame (FC, RC, RB with DF) and needs one exception; this design takes the data fault, and the fetch fault as a second exception after RTE. A handler that completes both ends the same. Recorded as a difference (D-7) | S6, for its test to expect two exceptions |
| C-4 | TAS, CAS and CAS2 with DF cleared: over at once, the codes untouched; CAS2 makes no second fault | S6: as already specified (row g) |
| C-5 | Line F: the decode table stays as specified (Q7 and Q16 confirmed) | S5: nothing changes |

## 12. The times of the second probe, as clocks (for S5 and S9)

Group Z of the second probe: E-clock ticks (709,379 Hz as the file says: one tick is 1.4097 µs, **70.48
processor clocks at 50 MHz**) around one call that runs 1,000 turns of `DBRA` with the instructions named in
front of it, in supervisor state with interrupts masked; the least of five, and of the two runs the lower.
One tick more or less is 0.07 clocks a turn. "Net" is the line less its own loop alone, a turn. The call
itself (the two timer calls, the entry to supervisor state) is in every line once and is not known; it goes
out with the loop. The largest values of a line (up to 3,520 ticks where the least is 2,171) are single slow
turns of five and were not looked into, as in the first probe.

**"This design's clocks"** is the same time in clocks of 11.75 ns (12x, 85.13 MHz): the chip's clocks times
1.702. A build that takes that many of its own clocks is as fast as the owner's A1200 in that operation.

| Line | What a turn does | Caches | Least ticks (run 1, run 2) | Net, chip clocks a turn | In µs | This design's clocks |
|---|---|---|---|---|---|---|
| Z00 | the loop alone | off | 346, 347 | | | |
| Z01 | PTESTR level 7, three short levels | off | 1,224, 1,222 | 61.7 | 1.23 | 105 |
| Z02 | PFLUSHA | off | 647, 647 | 21.2 | 0.42 | 36 |
| Z03 | PFLUSHA, PLOADR, three short levels | off | 1,492, 1,493 | 80.8; **PLOADR alone 59.6** | 1.19 | 101 |
| Z04 | the same, three long levels | off | 1,710, 1,710 | 96.1; PLOADR alone 74.9 | 1.50 | 127 |
| Z05 | the same, four short levels, 256-byte pages | off | 1,613, 1,614 | 89.3; PLOADR alone 68.1 | 1.36 | 116 |
| Z06 | MOVE.L (A0),D0 through the window, an entry there | off | 478, 482 | 9.3 | 0.19 | 16 |
| Z07 | PFLUSHA, then the same MOVE | off | 1,425, 1,425 | 76.1; **the search of a miss alone 45.5** | 0.91 | 77 |
| Z08 | PMOVE to TC, the same value, with the flush | off | 1,037, 1,036 | 48.6 | 0.97 | 83 |
| Z10 | the loop alone | both off | 355, 356 | | | |
| Z11 | PTESTR level 7 | both off | 1,227, 1,226 | 61.4 | 1.23 | 105 |
| Z12 | MOVE.L, an entry there | both off | 486, 485 | 9.2 | 0.18 | 16 |
| Z13 | PFLUSHA, MOVE.L | both off | 1,427, 1,425 | 75.4; the search alone 45.0 | 0.90 | 77 |
| Z14 | the loop alone | instruction cache on | 269, 269 | | | |
| Z15 | PTESTR level 7 | instruction cache on | 1,101, 1,099 | 58.5 | 1.17 | 100 |
| Z16 | MOVE.L, an entry there | instruction cache on | 385, 385 | 8.2 | 0.16 | 14 |
| Z17 | PFLUSHA, MOVE.L | instruction cache on | 1,249, 1,249 | 69.1 | 1.38 | 118 |
| Z18 | the loop alone | both on | 269, 270 | | | |
| Z19 | PTESTR level 7 | both on | 1,101, 1,102 | 58.6 | 1.17 | 100 |
| Z20 | MOVE.L, an entry there | both on | 320, 319 | **3.5** | 0.07 | 6 |
| Z21 | PFLUSHA, MOVE.L | both on | 520, 518 | **17.6** | 0.35 | 30 |
| Z30 | MOVEM.L D3-D5,(A1) (it writes three descriptors), PFLUSHA, PLOADR; the used bits set | off | 1,953, 1,953 | | | |
| Z31 | the same, the used bits clear | off | 2,211, 2,210 | **18.1 more** than Z30 | 0.36 | 31 |
| Z32 | MOVEM.L, PFLUSHA, MOVE.L; the used bits set | off | 1,907, 1,911 | | | |
| Z33 | the same, the used bits clear | off | 2,172, 2,171 | **18.6 more** than Z32 | 0.37 | 32 |

The µs and this design's clocks are of the figure in bold where a row has one, otherwise of the net. Z00 to
Z08 are the first probe's lines again (section 8) and agree with it within 0.4 clocks a turn but for Z08: the
first probe's PMOVE to TC took 55 clocks, this one 48.6 (the first wrote a value with E set from E clear, this
one writes the value that is there).

What they say:

- **A miss of the translation cache**, three levels of short descriptors, every used bit already set: **45
  clocks, 0.90 µs**, measured twice (Z07 and Z13) and the same as the first probe. A long descriptor costs
  about 5 clocks more than a short one, a fourth level about 8.5.
- **Writing the used bits costs about 6 clocks a descriptor**: a search that has to set three used bits takes
  18 clocks more (Z31 against Z30 for PLOAD, Z33 against Z32 for an access): 0.36 µs. So the first access to a
  page after its tables were made costs the chip about 63 clocks, 1.27 µs.
- **A hit**: `MOVE.L (A0),D0` through an entry costs 9.3 clocks with both caches off, 8.2 with the instruction
  cache on and **3.5 with both on**. The translation of a hit itself adds nothing that can be seen here; the
  probe has no line of the same MOVE with translation off to take away.
- **The chip's data cache hides the MMU**: with both caches on, PFLUSHA and the MOVE cost 17.6 clocks together,
  less than PFLUSHA alone with the caches off (21.2), so the MOVE made no search: a data cache hit is not
  checked against the tables (D-11 again, as F50 and F51).
- **This board's bus cycle** (question 9 of section 10): switching the instruction cache on saves 6.1 clocks a
  turn of the loop alone (355 to 269 ticks), which is the `DBRA`'s refill after its branch, and switching the
  data cache on saves 4.7 clocks for the one long word the MOVE reads (8.2 to 3.5). A read that hits the cache
  takes no bus cycle, so **a bus cycle of this board's memory is about 5 clocks (100 ns)** against the two
  clocks of the manual's table. That is an estimate from differences: what the processor does inside while a
  cycle runs is not seen. With it the manual's figures and the measured ones meet: a search of three short
  levels is three reads, 15 clocks of bus and about 30 of the processor's own.
- PTEST of level 7 (61.7 clocks) costs about 2 clocks more than PLOAD of the same three levels (59.6).
  PFLUSHA costs 21 clocks, a PMOVE to TC with its flush 49.

**What S5 and S9 compare with.** The times are the chip's with its own memory; this design's searches go
through its data cache (the specification's 12.4). The lines that matter to a program:

| | The chip, clocks | µs | As fast as the chip at 12x if at most |
|---|---|---|---|
| a miss, three short levels, used bits set | 45 | 0.90 | 77 clocks |
| the same, three used bits to write | 63 | 1.27 | 108 clocks |
| a miss, three long levels | 60 (45 and 15: PLOADR 74.9 against 59.6) | 1.21 | 103 clocks |
| a miss, four short levels | 54 (45 and 8.5) | 1.07 | 91 clocks |
| PLOADR, three short levels | 60 | 1.19 | 101 clocks |
| PTESTR level 7, three short levels | 62 | 1.23 | 105 clocks |
| PFLUSHA | 21 | 0.42 | 36 clocks |
| PMOVE to TC with the flush | 49 | 0.97 | 83 clocks |
| a long word read through an entry, the chip's caches on | 3.5 | 0.07 | 6 clocks |

The specification's estimates for this design's simple form (20 to 45 of its clocks for a three-level search
with the tables in the data cache, about 60 when they are not; a hit costs two clocks, O-150) are inside
these figures. A flush in the block is a change of its generation number, a few clocks, and one flush in
fifteen empties the 512 entries, which takes 512 clocks (6 µs): that one is slower than the chip's PFLUSHA
(0.42 µs), and the mean of fifteen flushes (about 0.45 µs each) is level with it. S5 measures these in the
whole design; nothing was measured here.
