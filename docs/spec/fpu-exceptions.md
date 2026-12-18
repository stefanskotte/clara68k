# FPU exceptions, state frames and concurrency

Part of the clean-room 68020/68882 specification (`docs/SPEC.md`). File
tag for marks: `FX` (`U-FX-n` undefined, `E-FX-n` manual error or
contradiction).

Sources: MC68881/MC68882 User's Manual, first edition ("FPUM") section
5, section 6, 7.5.3 and 7.5.4, and the pages of sections 2, 4, 7, 8 and
10 that touch exceptions; MC68020 User's Manual ("UM") sections 6 and 7;
Programmer's Reference Manual ("PRM") FSAVE, FRESTORE, FMOVEM and
appendix B pages; MC68882 Technical Summary ("BR509"). Page references
are to printed pages. FPUM figures 5-6 to 5-9 and 6-1 to 6-7 and tables
5-8, 6-1 to 6-6 and 7-7 were checked on the page images.

Marks: `[UNDEF]` the manuals leave it open; `[ERRATUM?]` they contradict
each other or misprint; `[GK]` general knowledge; "derived" means it
follows from stated rules but is not said in so many words.

Conventions: vector numbers are decimal, addresses and offsets `$` hex.
The MC68882 is the specification; the MC68881 is mentioned only where
software can tell the two apart. Owned by other parts and only referred
to here: registers, formats, rounding, NaN rules, condition codes and
predicates (`fpu-model.md`, FM); per-instruction operation and the list
of OPERR causes (`fpu-instr.md`, FI); encodings, illegal command words,
interface registers and primitives (`fpu-encoding.md`, FE).

Terms used throughout:

| term | meaning here |
| --- | --- |
| arithmetic instruction | command word class 000, 010 or 011: FPm or `<ea>` to FPn (including FMOVECR), and FMOVE FPm to `<ea>`. Only these can raise the seven conditions other than BSUN. |
| conditional | FBcc, FDBcc, FScc, FTRAPcc, and FNOP (an FBF.W with displacement 0) |
| move-control group | FMOVEM of data registers, FMOVE/FMOVEM of FPCR, FPSR, FPIAR |
| EXC, AEXC, ENABLE | FPSR bits 15-8, FPSR bits 7-3, FPCR bits 15-8 |
| PEND | "exception pending": one flag of hidden state, visible as bit 27 (active low) of the BIU flags in a state frame |
| culprit | the instruction whose operation raised the exception |
| reporting instruction | the instruction at which the 68020 takes the exception |
| pre-instruction, mid-instruction | taken before the reporting instruction has done anything (frame `$0`), or after it has begun (frame `$9`) |

---

## 1. Vectors

(FPUM 6-4, 7-18; UM 6-3)

| vector | offset | cause | class |
| --- | --- | --- | --- |
| 7 | `$01C` | FTRAPcc with the condition true | CPU |
| 8 | `$020` | FSAVE or FRESTORE in user state | CPU |
| 9 | `$024` | trace | CPU |
| 11 | `$02C` | F-line: no coprocessor, bad first word, illegal command word | CPU / FPU |
| 13 | `$034` | coprocessor protocol violation | FPU / CPU |
| 14 | `$038` | format error in FRESTORE | CPU |
| 48 | `$0C0` | BSUN | FPCR-enabled |
| 49 | `$0C4` | inexact: INEX2 and INEX1 share it | FPCR-enabled |
| 50 | `$0C8` | DZ | FPCR-enabled |
| 51 | `$0CC` | UNFL | FPCR-enabled |
| 52 | `$0D0` | OPERR | FPCR-enabled |
| 53 | `$0D4` | OVFL | FPCR-enabled |
| 54 | `$0D8` | SNAN | FPCR-enabled |

Eight conditions, seven vectors. Vector order is not priority order.

## 2. Status and enable bits

### 2.1 Positions (FPUM 6-4, image)

| bit in FPSR (EXC) and in FPCR (ENABLE) | 15 | 14 | 13 | 12 | 11 | 10 | 9 | 8 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| condition | BSUN | SNAN | OPERR | OVFL | UNFL | DZ | INEX2 | INEX1 |
| trap priority (1 = highest) | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 7 |

### 2.2 How they change

| byte | rule |
| --- | --- |
| EXC | Cleared at the start of every arithmetic instruction, then set from its own conditions. A conditional changes only BSUN, and only to 1 (FPUM 4-92). The move-control group, FSAVE and an idle-frame FRESTORE leave it alone, except that writing FPSR writes it. |
| AEXC | Sticky. ORed at the end of the instruction (2.3). Cleared only by writing FPSR, by reset and by a null-frame FRESTORE. |
| both | Set in the same way whether or not the trap is enabled. |
| ENABLE | Changed only by writing FPCR, reset and null restore. |

Writing FPSR or FPCR never raises an exception, even if it leaves an EXC
bit and its enable both 1 (FPUM 2-2, 2-6, 4-68).

### 2.3 Derived bits (FPUM 2-7, 6-19)

| result | equation |
| --- | --- |
| AEXC.IOP (bit 7) | IOP or BSUN or SNAN or OPERR |
| AEXC.OVFL (bit 6) | OVFL(aexc) or OVFL |
| AEXC.UNFL (bit 5) | UNFL(aexc) or (UNFL and INEX2) |
| AEXC.DZ (bit 4) | DZ(aexc) or DZ |
| AEXC.INEX (bit 3) | INEX(aexc) or INEX1 or INEX2 or OVFL |
| inexact trap | (EN.INEX2 and (INEX2 or OVFL)) or (EN.INEX1 and INEX1) |

The last line has a consequence that is easy to miss: an overflow with
the OVFL trap disabled and INEX2 enabled takes vector 49, even if
EXC.INEX2 is 0.

## 3. The eight conditions

### 3.1 Condition and status

| name | raised when | AEXC | FPUM |
| --- | --- | --- | --- |
| BSUN | A conditional uses one of the 16 predicates with bit 4 = 1 (the IEEE non-aware ones: SF, SEQ, GT, GE, LT, LE, GL, GLE and their negations NGLE, NGL, NLE, NLT, NGE, NGT, SNE, ST) and the FPSR NAN condition bit is 1. Includes FScc (E-FX-2). | IOP | 6-5, 4-92 |
| SNAN | An arithmetic instruction has a signalling NaN as an operand. FMOVEM, control moves and FSAVE never look. Only FMOVEM can put a signalling NaN in FPn. | IOP | 6-6 |
| OPERR | The operation has no meaningful result for its operands. Causes into FPn: list in FI. Causes on FMOVE out: 3.4. | IOP | 6-7, 6-8 |
| OVFL | The rounded result's exponent is at or above the maximum of the selected precision (FPn destination) or of the destination format (S, D, X). FSGLMUL and FSGLDIV use the extended range. | OVFL, INEX | 6-9 |
| UNFL | A non-zero result is tiny: exponent at or below the minimum for S and D, below the minimum for X. Set for every tiny result, exact or not. Destination FPn, or memory in S, D or X. Never for B, W, L (the result is just 0) or P. | UNFL only if INEX2 also | 6-10 to 6-13 |
| DZ | FDIV, FSGLDIV: divisor 0 and FPn not NaN, infinity or 0. FLOG10, FLOG2, FLOGN: source 0. FLOGNP1: source -1. FATANH: source +1 or -1. | DZ | 6-13 |
| INEX2 | The infinitely precise result does not fit the selected precision or destination format (any of guard, round, sticky is 1). | INEX | 6-14 to 6-16 |
| INEX1 | A packed decimal source cannot be converted to extended exactly. The conversion is to extended whatever the selected precision, in the current rounding mode. | INEX | 6-17 |

### 3.2 What is delivered: the rule

| condition enabled? | destination FPn | destination memory or Dn |
| --- | --- | --- |
| none enabled | default result (3.3) | default result (3.4) |
| SNAN, OPERR, DZ enabled | **FPn not modified** | default result written, then mid-instruction exception |
| OVFL, UNFL, INEX2, INEX1 enabled | default result **written**, then exception | default result written, then mid-instruction exception |
| BSUN enabled | not applicable; the conditional does nothing at all (section 5.4) | same |

`[UNDEF]` (U-FX-4) The FPCC byte and the quotient byte after a
suppressed result (SNAN, OPERR or DZ enabled) are not specified.

### 3.3 Default results in FPn

| condition | result |
| --- | --- |
| SNAN | the same NaN with the quiet bit set (NaN selection: FM) |
| OPERR | quiet NaN, fraction all ones |
| DZ, FDIV and FSGLDIV | infinity, sign = exclusive OR of the operand signs |
| DZ, FLOG10, FLOG2, FLOGN, FLOGNP1 | minus infinity |
| DZ, FATANH | infinity: + for +1, - for -1. `[ERRATUM?]` (E-FX-1) The manuals print the opposite signs |
| INEX2, INEX1 | the rounded result |

| OVFL, rounding mode | positive | negative |
| --- | --- | --- |
| RN | +infinity | -infinity |
| RZ | largest finite | largest finite, negative |
| RM | largest finite | -infinity |
| RP | +infinity | largest finite, negative |

UNFL: the denormalised result, rounded in the selected precision. If
every significant bit is shifted out:

| UNFL, rounding mode | positive | negative |
| --- | --- | --- |
| RN, RZ | +0 | -0 |
| RM | +0 | smallest denormalised, negative |
| RP | smallest denormalised | -0 |

"Largest" and "smallest" are of the selected precision (FPn) or the
destination format (memory).

### 3.4 Default results of FMOVE FPm,`<ea>`

| destination | situation | flag | value written |
| --- | --- | --- | --- |
| B, W, L | out of range or infinity | OPERR | largest positive or most negative integer |
| B, W, L | quiet NaN | OPERR | top 8, 16 or 32 bits of the 64-bit significand |
| B, W, L | signalling NaN | SNAN | the same, with the quiet bit set first |
| B, W, L | has a fraction | INEX2 | rounded integer |
| S, D, X, P | signalling NaN | SNAN | the NaN with the quiet bit set, cut to the format |
| S, D, X | too large, too small | OVFL, UNFL | 3.3 |
| P | k-factor above +17 | OPERR | the string for k = 17 |
| P | decimal exponent beyond 999 | OPERR | low three digits in EXP2-EXP0, the fourth in EXP3 (the top four bits of the third byte) |
| P | rounded | INEX2 | the string |

(FPUM 6-6 to 6-8.) OPERR never arises for S, D or X. The memory or Dn
write happens before the exception in every case, so a handler can
simply overwrite it.

### 3.5 Combinations and priority (FPUM 6-18, 6-19)

Conditions that can occur together in one instruction:

| pair or set |
| --- |
| SNAN + INEX1 |
| OPERR + INEX1, OPERR + INEX2 |
| OVFL + INEX2 and/or INEX1 |
| UNFL + INEX2 and/or INEX1 |
| INEX2 + INEX1 |

- One exception is taken: the enabled condition with the highest
  priority in 2.1. The vector is made from EXC and ENABLE when the
  exception is reported, not when it arises.
- The lower ones are never taken later. The handler must read EXC to see
  them.
- A disabled condition of higher priority does not hide an enabled one
  of lower priority (example: OVFL disabled, INEX2 enabled).
- What the handler sees: EXC with all the culprit's conditions (a later
  arithmetic instruction cannot have cleared it, since it is the one
  preempted), AEXC already updated, FPIAR = the culprit, FPCR unchanged.
- FPIAR is loaded only if at least one exception **other than BSUN** is
  enabled when the culprit starts, and by a BSUN exception itself (FPUM
  2-7, 4-123, 7-13, 8-36). With only BSUN enabled, arithmetic
  instructions leave FPIAR as it was.

## 4. Exceptional operand

A 12-byte extended value (memory layout as in FM) that the handler
reads from the state frame (section 8.3).

| condition | contents |
| --- | --- |
| SNAN, OPERR, DZ | the source operand converted to extended. `[ERRATUM?]` (E-FX-8), `[UNDEF]` (U-FX-2) |
| OVFL, UNFL into memory | intermediate result: significand rounded to the destination precision, exponent with the normal bias `$3FFF`, low 15 bits |
| OVFL into FPn | intermediate result rounded to extended, exponent bias `$3FFF - $6000` |
| UNFL into FPn | the same, exponent bias `$3FFF + $6000` |
| OVFL, UNFL into FPn, far out | exponent field `$0000` if the true exponent is above `$A000`, or at or below -`$9FFF` |
| INEX2 or INEX1 only | `[UNDEF]` (U-FX-3) |

With E the true (unbiased) exponent, the field is the low 15 bits of
E + bias:

| case, extended precision | E | field | recover E |
| --- | --- | --- | --- |
| overflow | `$4000` to `$A000` | `$1FFF` to `$7FFF` | field + `$2001`, field taken as unsigned |
| underflow | -`$4000` down to -`$9FFE` | `$5FFF` down to `$0001` | field - `$9FFF`, unsigned |

`[ERRATUM?]` (E-FX-7) The manual tells handlers to sign-extend the field
first; that gives a wrong answer for part of these ranges. `[UNDEF]`
(U-FX-5) With single or double precision selected, an overflow with E
below `$2001` makes E + bias negative; its low 15 bits are stored.

Far-out results come from the exponential functions and FSCALE (FPUM
6-10, 6-12); the handler can then only return infinity or zero.
`[ERRATUM?]` (E-FX-20) The source values that the manual gives as
examples do not fit its own limits.

The field holds the operand of the last exception and keeps it until the
next one (FPUM 4-88). FSAVE writes it, FRESTORE of an idle frame loads
it.

## 5. When an exception is taken

### 5.1 Rule

An arithmetic instruction that ends with an enabled condition sets PEND.
Nothing is ever taken after the culprit as such ("post-instruction" does
not exist for the enabled conditions). It is taken:

| culprit | reported at | form |
| --- | --- | --- |
| class 000 or 010 (result in FPn) | the start of the next arithmetic instruction or conditional | pre-instruction, frame `$0`. A concurrent design may also report it mid-instruction in that next instruction, frame `$9` (U-FX-14) |
| class 011 (FMOVE out) | the end of the same instruction, after the store | mid-instruction, frame `$9` |
| conditional (BSUN) | the conditional itself, before it evaluates anything | pre-instruction, frame `$0` |

(FPUM 5-9, 6-2, 6-33, 7-16.) The exception may therefore come any number
of integer instructions after the culprit, or never.

### 5.2 Which instructions report

| instruction | reports PEND? |
| --- | --- |
| any arithmetic instruction, including FMOVECR, FTST, FCMP | yes, before anything else |
| FBcc, FDBcc, FScc, FTRAPcc, FNOP | yes, before BSUN is considered |
| FMOVEM data registers | no. `[ERRATUM?]` (E-FX-4) |
| FMOVE, FMOVEM of FPCR, FPSR, FPIAR | no, also when the write changes EXC or ENABLE (E-FX-4) |
| FSAVE | no: saves PEND in the frame and clears it |
| FRESTORE | no: replaces PEND |
| arithmetic instruction whose command word is illegal, or whose EA mode is not allowed | yes first; F-line when it is run again (FPUM 6-19; the EA case is derived) |
| first word that the CPU itself rejects (bits 8-6 = 110 or 111, bad EA for a conditional, FSAVE, FRESTORE) | no: F-line at once, the FPU is not contacted |
| integer instructions, RTE of a frame other than `$9` | no |

### 5.3 What clears PEND (FPUM 5-10, 5-11, 6-33)

| event | 68882 | 68881 |
| --- | --- | --- |
| the exception being taken (the CPU's acknowledge) | **no** | yes |
| FSAVE | yes, after saving it | yes |
| FRESTORE of a null frame, reset | yes | yes |
| FRESTORE of an idle frame | set to the inverse of bit 27 | same |
| writing FPSR or FPCR | no | no |
| BSUN, illegal command word | nothing is pending afterwards. `[ERRATUM?]` (E-FX-3) | same |

`[UNDEF]` (U-FX-1) PEND = 1 while EXC and ENABLE have no bit in common
(software rewrote FPCR or FPSR before the report, or built such a frame)
has no defined vector.

### 5.4 BSUN in detail

- Taken before evaluation: no branch, no Dn decrement, no byte written,
  no trap (derived from "pre-instruction").
- Earlier pending exceptions come first, each restarting the
  conditional; BSUN comes only when all are dealt with (FPUM 5-6).
- EXC.BSUN and AEXC.IOP are set, FPIAR = the conditional.
- RTE runs the conditional again, so the same exception returns unless
  the handler does one of these (FPUM 6-5, 6-6):

| remedy | note |
| --- | --- |
| move the stacked PC past the instruction | needs its length: 4 bytes (FBcc.W), 6 (FBcc.L, FDBcc), 4 plus extension words (FScc), 4, 6 or 8 (FTRAPcc) |
| clear the FPSR NAN bit | changes the condition the program sees |
| disable BSUN in FPCR | permanent unless undone |
| set the FPCC bits for the wanted outcome | predicate: low six bits of the first word for FBcc (bit 7 = 1), else of the second word |

- BSUN disabled: the flag is set, the predicate is evaluated by its
  equation in FM, and the result is used.

## 6. CPU stack frames

### 6.1 Which frame

| exception | frame | stacked PC | other |
| --- | --- | --- | --- |
| enabled condition, pre-instruction | `$0` | the reporting instruction (not the culprit); it runs again after RTE | culprit = FPIAR |
| BSUN | `$0` | the conditional | FPIAR = same |
| enabled condition of FMOVE out | `$9` | ScanPC: the instruction after the FMOVE | +`$08` = the FMOVE = FPIAR |
| F-line (all forms) | `$0` | the instruction | FPIAR unchanged (E-FX-6) |
| privilege violation | `$0` | the FSAVE or FRESTORE | |
| format error in FRESTORE | `$0` | the FRESTORE | |
| protocol violation | `$9` | ScanPC | +`$08` = the instruction. `[ERRATUM?]` (E-FX-5) |
| FTRAPcc taken | `$2` | the next instruction | +`$08` = the FTRAPcc |
| trace after an FPU instruction | `$2` | the next instruction | +`$08` = the traced instruction |
| interrupt between instructions | `$0` | the next instruction | with M = 1 plus the throwaway frame `$1` |
| interrupt inside an FPU instruction that waits | `$9` | ScanPC | vector offset of the interrupt; only if the design takes interrupts there (U-FX-13) |
| interrupt while FSAVE waits | `$0` | the FSAVE, which starts again | as above |

### 6.2 Frame `$9`, 20 bytes (FPUM 7-17; UM 7-48 figure 7-43; FPUM image)

| offset | size | contents |
| --- | --- | --- |
| +`$00` | word | SR |
| +`$02` | long | ScanPC: the address of the next instruction once all extension words are consumed |
| +`$06` | word | `$9` in bits 15-12, vector **offset** in bits 11-0 (E-FX-18) |
| +`$08` | long | address of the coprocessor instruction |
| +`$0C` | word | internal. `[UNDEF]` (U-FX-12) |
| +`$0E` | word | operation word (the first word of the instruction) |
| +`$10` | long | evaluated effective address of the operand; undefined when the destination is Dn or no EA was evaluated |

`(An)+` and `-(An)` have been applied to An when the frame is written
(derived). A handler that wants to replace the stored result uses
+`$10` for memory and the EA field of +`$0E` for Dn.

### 6.3 RTE of frame `$9`

1. Restore SR, PC, instruction address and internal word; release 20
   bytes.
2. Look at PEND. If it is still 1, take the same exception again with a
   new, equal frame.
3. Otherwise the instruction is complete: continue at ScanPC.

A frame `$9` is legal input to RTE even if no FPU instruction is in
progress (a context switch may have happened in between). This replaces
SPEC D-30 for format `$9`.

## 7. Handlers

### 7.1 What a handler for vectors 48 to 54 must do (FPUM 5-10, 5-11)

| step | action | without it |
| --- | --- | --- |
| 1 | FSAVE before any other FPU instruction | the first reporting instruction in the handler takes the exception again, without end; on the real chip possibly a protocol violation |
| 2 | do the work: FMOVEM for FPn, FMOVE for control registers; the exceptional operand is in the frame | |
| 3 | if the frame is not null: **set bit 27 of the BIU flags** (bit 3 of the byte at frame + size byte) | FRESTORE makes the exception pending again and the program loops |
| 4 | FRESTORE the frame | the real chip may lose a second, partly executed instruction |
| 5 | RTE | |

The shortest legal handler is steps 1, 3, 4 and 5, and it is needed
even if the handler has nothing to do. The address calculation in step 3
uses the size byte, so the same code serves both chips and both idle and
busy frames.

Why the 68882 needs this and the 68881 does not: the 68881 runs one
arithmetic instruction at a time and can drop the exception when the CPU
acknowledges it. The 68882 may already hold a second instruction in its
conversion unit when the first one's exception is reported. Only FSAVE
and FRESTORE can put that instruction aside and bring it back, so the
chip leaves PEND set and makes the software say, through bit 27, that
the exception is handled.

### 7.2 Other handlers

| handler | rule |
| --- | --- |
| interrupt, trace, F-line, FTRAPcc, privilege, and every other one that may use the FPU | start with FSAVE, end with FRESTORE, **never set bit 27**: an exception found pending belongs to the interrupted program |
| interrupt handler that uses no FPU instruction | needs nothing. `[ERRATUM?]` (E-FX-12) |
| any handler that computes with the FPU | after FSAVE save FPn and the control registers it changes, with FMOVEM; read FPIAR before it is overwritten |
| supervisor that wants to raise or cancel an FPU exception | edit bit 27 in the frame and EXC and ENABLE in the register images; the next reporting instruction then takes it, or does not (FPUM 6-33) |

## 8. State frames

### 8.1 Sizes and format word (FPUM 4-88, 6-29, 6-30, 6-33, images; PRM B-10, B-11)

The first long word holds the version (byte 0), the size (byte 1) and a
reserved word. The size byte does not count this first long word.

| frame | 68882 format word | total bytes | 68881 format word | total bytes |
| --- | --- | --- | --- | --- |
| null | `$00xx` | 4 | `$00xx` | 4 |
| idle | `$1F38` | 60 (`$3C`) | `$1F18`, `$3F18` | 28 (`$1C`) |
| busy | `$1FD4` | 216 (`$D8`) | `$1FB4`, `$3FB4` | 184 (`$B8`) |

`[ERRATUM?]` (E-FX-10) Some pages give size bytes for the null and idle
frames that are those of the 68881 only. The version number tells mask
revisions apart; the layout is documented for the values above.

Format words `$01xx` to `$0Fxx` never name a state frame (UM 7-18): the
interface uses some of them as codes.

### 8.2 Null frame

4 bytes. Version 0 is the wildcard: every chip accepts it and the size
byte is ignored on restore. FSAVE writes it when the FPU is in its reset
state: no instruction since reset or since a null restore.
`[UNDEF]` (U-FX-7, U-FX-8).

### 8.3 Idle frame of the 68882 (FPUM 6-30, 6-31, image)

| offset | from the end (S = size byte) | size | contents | for a handler |
| --- | --- | --- | --- | --- |
| +`$00` | | byte | version `$1F` | read |
| +`$01` | | byte | size `$38` | read |
| +`$02` | | word | reserved | - |
| +`$04` | | word | command/condition register: last command or condition word | read |
| +`$06` | | word | reserved (E-FX-19) | - |
| +`$08` to +`$27` | | 32 bytes | conversion unit's internal registers (E-FX-9) | do not change |
| +`$28` | S - 16 | 12 bytes | exceptional operand (section 4) | read |
| +`$34` | S - 4 | long | operand register: last operand part transferred | read |
| +`$38` | S + 0 | long | BIU flags (8.4) | bit 27 only |

The 68881's idle frame, for contrast: command register +`$04`,
exceptional operand +`$08`, operand register +`$14`, BIU flags +`$18`.
The distances from the end are the same, which is what common handler
code relies on.

### 8.4 BIU flags (FPUM 6-31 to 6-33, figure 6-6 image)

| bit | value | meaning |
| --- | --- | --- |
| 31 | 1 | protocol violation pending |
| 30 | 0 | a command or conditional has been received but not started |
| 29 | 1 / 0 | kind of the pending item: general instruction or read / conditional or write |
| 28 | 0 | an operand register access is expected |
| 27 | 0 | floating-point exception pending (PEND). The only bit software may change |
| 26 | 0 | a move of an operand to memory is pending |
| 25-24 | | conversion unit internal |
| 23 | 1 | operand register bits 7-0 valid |
| 22 | 1 | operand register bits 15-8 valid |
| 21 | 1 | operand register bits 23-16 valid |
| 20 | 1 | operand register bits 31-24 valid |
| 19-16 | | conversion unit internal |
| 15-0 | 1 | undefined, written as ones, ignored on restore |

Bits 30-28 together:

| bits 30-28 | state |
| --- | --- |
| 111 | nothing pending |
| 011 | general instruction pending |
| 001 | conditional pending |
| 110 | read of the operand register pending |
| 100 | write of the operand register pending |
| 000, 010, 101 | reserved |

### 8.5 Busy frame

+`$04` to +`$D7` are internal and undocumented. Software may only keep
the frame and restore it unchanged (FPUM 6-30), apart from setting bit
27 of the long word at +size in a handler (7.1), where both frame kinds
have the BIU flags.

## 9. FSAVE and FRESTORE

### 9.1 FSAVE

| property | value |
| --- | --- |
| privilege | supervisor only; user state takes vector 8 before the FPU is contacted |
| EA | control alterable modes and `-(An)` |
| programmer's registers | not changed and not in the frame |
| waits for | on the real chip, only a point where the state can be saved (below) |
| afterwards | FPU idle, PEND = 0 |
| write order | the format word first, at the lowest address; then the body from the highest address down. For `-(An)` the whole frame's room is taken first |
| interrupts | allowed while the FPU answers "not ready"; the FSAVE then starts again |

| phase the real 68882 is in (FPUM 6-34, image) | frame | when |
| --- | --- | --- |
| reset | null | at once |
| idle | idle | at once |
| initial: command accepted, operands not all in | busy | at once |
| middle: long calculations only (transcendentals, remainders, decimal conversion) | busy | at the next checkpoint |
| end: finishing | idle | when finished |

Most instructions go from the initial phase straight to the end phase,
so most frames are idle (FPUM 6-34).

### 9.2 FRESTORE

| property | value |
| --- | --- |
| privilege | supervisor only, as FSAVE |
| EA | control modes (including PC-relative) and `(An)+` |
| first action | abandon whatever the FPU is doing |
| read order | ascending; `(An)+` is updated after the whole frame has been read (FPUM 6-37) |
| interrupts | not taken during FRESTORE |

| format word | effect on a real 68882 |
| --- | --- |
| `$00xx` | null: the same as a hardware reset (below) |
| `$1F38` | idle: loads exceptional operand, operand register, internal state and PEND. FPn, FPCR, FPSR, FPIAR unchanged |
| `$1FD4` | busy: resumes the saved operation |
| anything else, including the 68881's sizes | format error, vector 14, frame `$0`, stacked PC = the FRESTORE; `(An)+` not updated; programmer's registers unchanged. Pending exception: `[UNDEF]` (U-FX-6) |

Null restore and hardware reset (FPUM 2-7, 4-86; E-FX-17):

| state | value |
| --- | --- |
| FP0 to FP7 | positive non-signalling NaN (bit pattern: FM) |
| FPCR, FPSR, FPIAR | 0 |
| PEND | 0 |
| next FSAVE | null frame |

The 68020's RESET instruction does not reset the FPU unless the board
wires it so (FPUM 10-5, UM 7-59); in this project it does not.

`[ERRATUM?]` (E-FX-11) PRM 6-12 and 6-15 describe an idle frame as one
without pending exceptions; FPUM is explicit that PEND travels in it.

### 9.3 Context switch (FPUM 6-37, 6-38, image)

| save | restore |
| --- | --- |
| 1. FSAVE to the task's area, predecrement | 1. look at the byte on top |
| 2. if the frame's first byte is 0: finished, the registers hold nothing | 2. if it is 0, go to step 6 |
| 3. FMOVEM FP0-FP7 | 3. drop the flag word |
| 4. FMOVEM FPCR, FPSR, FPIAR | 4. FMOVEM FPCR, FPSR, FPIAR |
| 5. push a non-zero flag long word | 5. FMOVEM FP0-FP7 |
| | 6. FRESTORE, postincrement |

What this needs from the FPU:

- FMOVEM and control moves after FSAVE never report and never disturb.
- After the null restore of step 6 the registers must be in the reset
  state: a task that never used the FPU must not see another's data.
- On restore the registers are loaded **before** PEND. The vector is
  therefore worked out from the restored EXC and ENABLE when the
  exception is reported. A design that stores the vector number or a
  decision made earlier fails here.
- Registers loaded while the state is null or idle must survive the
  FRESTORE of an idle frame.

## 10. The remaining exceptions

### 10.1 F-line, illegal command words, protocol violation

| case | result |
| --- | --- |
| no FPU present (other ID, or an access fault on the first interface access) | vector 11, frame `$0` |
| first word rejected by the CPU | vector 11; no FPU contact (5.2) |
| illegal or reserved command word (list: FE) | vector 11 after any pending exception. No register, flag or PEND changes |
| protocol violation | vector 13: an interface register is accessed out of turn. The FPU aborts everything; not recoverable. It has the highest priority of the FPU's reports. A one-chip core cannot produce it through normal instructions |

An F-line handler that emulates the instruction moves the stacked PC
past it and must not set bit 27.

### 10.2 FTRAPcc

Condition true: vector 7, frame `$2`, stacked PC = the next instruction
after the optional operand. The operand is skipped, never used. BSUN, if
enabled and raised, comes first, as a pre-instruction exception.
Condition false: continue after the operand.

### 10.3 Trace

(FPUM 6-24, 6-25; UM 7-56, 7-57)

| case | behaviour |
| --- | --- |
| T1 = 1 | The CPU waits until the FPU has finished the traced instruction, then takes the trace exception. A condition raised by it is **not** reported first: it stays pending until the next reporting instruction. |
| T0 = 1 | Arithmetic instructions, the move-control group, FSAVE, FRESTORE and FScc are not traced (the last three derived: they do not change the flow). FBcc and FDBcc are traced when they branch, FTRAPcc when it traps. |
| a pre-instruction exception preempts a traced instruction | No trace: the instruction has not run. It is traced when it runs after RTE. |
| FTRAPcc that traps, traced | As TRAPcc in SPEC D-27: the trap's exception processing, then the trace's. |
| FMOVE out that raises a mid-instruction exception, traced | `[UNDEF]` (U-FX-9) |
| trace handler | FSAVE, FRESTORE, do not set bit 27. With T1 = 1 the frame is null or idle, also on the real chip. |

### 10.4 Interrupts

- Taken between instructions as usual, whether or not an exception is
  pending. Nothing is lost: PEND waits.
- If an FPU exception and an interrupt come together, the FPU
  exception's processing is done first and the interrupt is taken before
  the first instruction of its handler (FPUM 5-13). The interrupt
  handler's FSAVE then finds PEND = 1 (68882) and its FRESTORE must put
  it back; the interrupted handler's own FSAVE sees it again.
- UM priority groups: protocol violation, mid-instruction reports and
  FTRAPcc are in group 2; pre-instruction reports, F-line and privilege
  violation in group 3.

### 10.5 Bus faults

On the real chip a faulted operand access suspends the instruction and
FSAVE in the bus error handler gives a busy frame. This core restarts
instructions instead (SPEC D-29), which needs (derived, U-FX-15):

| instruction | rule |
| --- | --- |
| arithmetic, `<ea>` to FPn | change FPn, FPSR, FPIAR and PEND only after the last operand read has succeeded |
| pending exception + operand fault | the pending exception is reported before any operand access |
| FMOVE out | a write fault is handled like any integer store; the store must be complete before the mid-instruction exception is taken |
| FMOVEM, control moves, to registers | a restart must give the same result; An changes last |
| FSAVE | clear PEND only after the last write |
| FRESTORE | change FPU state only after the last read |

### 10.6 Odd branch targets

FBcc and FDBcc with an odd target that is taken: address error as for
Bcc and DBcc (SPEC D-28).

## 11. Telling no FPU, 68881 and 68882 apart

| method | no FPU | 68881 | 68882 |
| --- | --- | --- | --- |
| FNOP | F-line, vector 11 | runs | runs |
| size byte of an FSAVE after an FPU instruction | - | `$18` | `$38` |

FPUM 5-14 and 5-15 (figure 5-9, image) use these two steps. The FNOP
before the FSAVE also makes sure that the frame is not null. Nothing in
user state distinguishes the two chips; user code can only find out
whether an FPU is there, with the system's help.

This project's own test, supervisor state, vector table writable, no
exception pending. Result in D0: 0 none, 1 68881, 2 68882, -1 something
else. Changes D1, A0, A1. Checked only by assembling it with
`m68k-elf-as -m68020 -m68881`.

```
fpu_type: movec   %vbr,%a0
          move.l  0x2c(%a0),-(%sp)     | keep the F-line vector
          lea     nofpu(%pc),%a1
          move.l  %a1,0x2c(%a0)
          move.l  %sp,%a1              | where to return to
          fnop
          fsave   -(%sp)
          move.b  1(%sp),%d1           | size byte
          moveq   #1,%d0
          cmp.b   #0x18,%d1
          beq.s   done
          moveq   #2,%d0
          cmp.b   #0x38,%d1
          beq.s   done
          moveq   #-1,%d0
done:     frestore (%sp)+
          bra.s   out
nofpu:    move.l  %a1,%sp              | drop the exception frame
          moveq   #0,%d0
out:      move.l  (%sp)+,0x2c(%a0)
          rts
```

## 12. Is a busy frame ever needed?

No, if the implementation never has to stop in the middle of an
instruction: every instruction either completes before FSAVE runs, or
has had no effect and is restarted.

| point | with no busy frame |
| --- | --- |
| what software sees | null and idle frames only. This is legal: no program can rely on a busy frame, because which one it gets depends on timing |
| buffers of 216 bytes | work, partly unused |
| handler code that uses the size byte | works unchanged |
| context switch (9.3) | works unchanged |
| FSAVE in a bus error handler | idle or null instead of busy; the faulted instruction restarts |
| FSAVE delay | up to the longest remaining operation instead of the next checkpoint. The real chip has the same in its end phase. Letting interrupts in while FSAVE waits keeps the interrupt latency down |
| interrupt latency | if the CPU cannot take an interrupt while an FPU instruction runs, the latency grows by the longest instruction (U-FX-13) |
| FRESTORE of `$1FD4` | such a frame can only come from another chip or be made up: format error (U-FX-10) |

## 13. Concurrency: what software is promised

(FPUM 5-1 to 5-8, 4-82, 7-10, 7-11, 8-5, 8-6; UM 7-47, 7-57)

| promise | consequence for a concurrent design |
| --- | --- |
| The result is as if all instructions ran one after another. | Interlock FPn, FPSR, FPCR and FPIAR. |
| The CPU goes on only when the FPU has taken its source operands (memory and Dn). | The next integer instruction may change Dn, An or the memory. |
| FMOVE FPm,`<ea>` holds the CPU until the value is stored and its exceptions are known. | The next instruction may read the value. |
| Conditionals and FNOP wait until all earlier FPU instructions have finished and their exceptions have been reported, one at a time, the conditional restarting after each. | They see the final FPCC. |
| FNOP is the synchronising instruction. | After FNOP nothing is running and nothing is pending. |
| The move-control group waits for earlier instructions but does not report. | Reading FPSR gives the final EXC and AEXC (derived). |
| Exceptions are imprecise with respect to integer code. | The stacked PC is not the culprit. FPIAR is: every instruction in flight carries its own address, and FPIAR must show the culprit's when its exception is reported. |
| At most one exception is reported at a time, in program order. | An instruction that has started after the culprit must be held or saved, and its own EXC must not mix with the culprit's. |
| Integer exceptions do not disturb the FPU. | FPU instructions continue during integer exception processing. |
| With T1 = 1 there is no overlap. | The CPU waits after each FPU instruction. |

Not promised: how much overlap there is, which instruction waits, or how
long an exception takes to appear. A fully sequential FPU is a legal
68882 to software; so is one that overlaps more. Nothing in this file
needs a busy frame or frame `$9` for anything but FMOVE out as long as a
design reports only at the start of an instruction.

## 14. What a new implementation must reproduce

| needed | because |
| --- | --- |
| PEND as separate state, not cleared by taking the exception | 7.1 handlers, 10.4 |
| vector from EXC and ENABLE at report time | 9.3, 7.2 |
| FSAVE saves and clears PEND; FRESTORE sets it from bit 27 | all 68882 handlers |
| idle frame of `$3C` bytes with format word `$1F38` | detection, handlers, buffers |
| exceptional operand at +`$28`, operand register at +`$34`, BIU flags at +`$38` | handlers that repair results |
| command register at +`$04` | handlers that decode the culprit |
| exceptional operand saved **and restored** | a nested FSAVE/FRESTORE before the handler's own FSAVE (10.4) |
| null frame after reset and null restore, and its reset effect | context switch |
| format error for foreign frames | 9.2 |
| FPn kept for SNAN, OPERR, DZ; written for the rest | 3.2 |
| FPIAR rules of 3.5 | finding the culprit |
| frame `$9` with +`$08`, +`$0E` and +`$10` for FMOVE out, and RTE of it | 6.2, 6.3 |
| FNOP reports | synchronisation |

Not needed: the 32 internal bytes, BIU bits other than 27, busy frames,
protocol violations, the interface registers (FE), checkpoints.

Frame contents suggested for a new core (design, U-FX-11): BIU flags
`$7F0FFFFF` with nothing pending and `$770FFFFF` with PEND = 1;
internal bytes and operand register 0; reserved words `$FFFF`.

## 15. Changes to the integer specification

For the owner of `docs/SPEC.md`; nothing has been edited there.

| item | change |
| --- | --- |
| D-2 | line-F words with coprocessor number 001 go to the FPU; other numbers stay as they are. The privilege rule for FSAVE and FRESTORE stays |
| D-30, U-X-24, `exceptions.md` 6.4 | RTE accepts format `$9` (6.3) |
| `exceptions.md` vector and frame tables | vectors 48 to 54; vector 7 from FTRAPcc, 14 from FRESTORE; frame `$9` |
| D-27 | FTRAPcc joins the traced traps |
| D-28 | FBcc and FDBcc join the odd-target rule; the stacked PC for them is open |
| D-29 | restart rules of 10.5 |
| D-31 | T0: FBcc and FDBcc when they branch, FTRAPcc when it traps |

---

## 16. Marks

Fixed = settled by the manuals' weight or by necessity; provisional = a
choice that tests or the owner may change; design = free choice of the
implementation.

### Undefined points

**Since 18 December 2026 a real MC68882 has answered most of these** (the probe, two runs). The entries below are kept as they were written, with their suggestions; what holds now is in `FPU_SPEC.md` section 4, which names the entries in its last column, and in [`fpu-chip.md`](fpu-chip.md), which names the cases. Where the text of this part says otherwise, those two win.

1. **U-FX-1** PEND = 1 with no bit common to EXC and ENABLE at report
   time. Suggest: drop PEND and run the instruction. Provisional.
2. **U-FX-2** Exceptional operand for SNAN when the signalling NaN is in
   FPn, not in the source. Suggest: always the source operand.
   Provisional.
3. **U-FX-3** Exceptional operand for an inexact exception, and when the
   field is updated at all. Suggest: update it only when PEND is set by
   SNAN, OPERR, DZ, OVFL or UNFL; leave it unchanged for inexact only.
   Design.
4. **U-FX-4** FPCC and quotient byte when an enabled SNAN, OPERR or DZ
   suppresses the result. Suggest: both unchanged, unless FM or FI
   decides otherwise. Provisional.
5. **U-FX-5** Exponent field for OVFL into FPn with single or double
   precision and a true exponent below `$2001`; `$0000` is then also a
   legal in-range value at E = `$2001`. Suggest: the low 15 bits of
   E + bias, no special case. Provisional.
6. **U-FX-6** Pending exception after a FRESTORE format error. Suggest:
   PEND = 0, as the current operation is abandoned. Provisional.
7. **U-FX-7** What ends the reset state for FSAVE. FNOP must (the
   detection code depends on it). Suggest: every instruction that
   reaches the FPU other than FSAVE, including the move-control group
   (the registers then hold data that a context switch must save) and an
   idle-frame FRESTORE; an illegal command word does not. Provisional.
8. **U-FX-8** Size byte of a null frame written by FSAVE. Suggest format
   word `$0038`, so that code that tests the size without a preceding
   FNOP still finds a 68882. Provisional.
9. **U-FX-9** Order of trace and mid-instruction exception for a traced
   FMOVE out. Suggest: as D-27, the FPU exception's processing and then
   the trace's at once; the frame `$9` then completes without another
   trace. Provisional.
10. **U-FX-10** FRESTORE of a busy frame in a design that never writes
    one. Suggest: format error. Design.
11. **U-FX-11** Internal, reserved and BIU bits on save, and which are
    honoured on restore. Suggest: the values in section 14; on restore
    only bit 27, the exceptional operand, the operand register and the
    command register are used, everything else is ignored. Design.
12. **U-FX-12** Frame `$9` +`$0C`, and +`$10` for a Dn destination.
    Suggest: 0 in both; ignored by RTE. Design.
13. **U-FX-13** Interrupts during a long FPU instruction. Suggest: start
    without them, measure the longest instruction, and if it matters
    abandon and restart the instruction (no frame `$9` needed) as long
    as nothing has been changed. Design.
14. **U-FX-14** Form of the report of an earlier culprit: pre- or
    mid-instruction. Suggest: always pre-instruction except FMOVE out's
    own exceptions; the manual allows both. Design.
15. **U-FX-15** Order of state changes around bus faults in a restart
    design. Suggest: the table in 10.5. Design.
16. **U-FX-16** Project decision: strict 68882 behaviour, where a
    handler that only does RTE loops for ever, or the 68881's, which
    clears PEND when the exception is taken. Suggest: strict. Clearing
    it would also break the interrupt case of 10.4, where the handler's
    own FSAVE must still find the exception. Provisional.
17. **U-FX-17** Command/condition register in the idle frame when the
    last FPU instruction is not the culprit. Suggest: while PEND = 1 it
    keeps the culprit's command word; otherwise the last command or
    condition word. Design.

### Manual errors and contradictions

1. **E-FX-1** FATANH of +1 and -1. FPUM 4-26 and 6-13 (image) and PRM
   5-20 all give minus infinity for +1 and plus infinity for -1. The
   function tends to plus infinity at +1. Three places agree, but the
   text is plainly one text reprinted. Adopted: + for +1, - for -1.
   Provisional: a run on a real chip would settle it. Must match FI.
2. **E-FX-2** FPUM 6-5 lists FBcc, FDBcc and FTRAPcc as BSUN sources and
   omits FScc; 4-92 and the FScc page include it. Adopted: FScc
   included. Fixed.
3. **E-FX-3** FPUM 6-3 says that the acknowledge clears BSUN and F-line
   reports on the 68882 too; FPUM 5-10 and 7-30 and BR509 11 want the
   full handler for BSUN as well. Adopted: BSUN and F-line leave PEND =
   0; a handler that follows either page works. Fixed.
4. **E-FX-4** FPUM 4-68, 4-72, 6-33 and 6-34 say that FMOVEM and control
   moves do not report. PRM 5-80, 5-85 and 5-91 say so for the 68881,
   and FPUM 7-30 says that on the 68882 any FPU instruction but FSAVE
   and a null FRESTORE reports again after an uncleared exception.
   Adopted: they never report. Correct handlers never notice. Fixed.
5. **E-FX-5** Protocol violation: pre-instruction in FPUM 7-16,
   mid-instruction in 6-3, 6-19 and table 7-7. Adopted: mid-instruction.
   Moot for a one-chip core. Fixed.
6. **E-FX-6** F-line report: FPUM 7-16's text has the PC passed (FPIAR
   would change), table 7-7's code has it not passed. The same table
   marks the BSUN code as not passing the PC although the bit is set.
   Adopted: F-line leaves FPIAR alone, BSUN loads it. Fixed.
7. **E-FX-7** Recovering the exponent from the exceptional operand: the
   sign extension that the manual asks for gives a wrong exponent for
   overflow fields `$4000` and above and for underflow fields `$4000`
   and above (checked by calculation: E = `$A000` comes back as
   `$2000`). Below `$4000` it changes nothing, and it
   is right for single and double overflows with a negative E + bias.
   Adopted: the hardware stores the low 15 bits,
   which is the same under both readings. Fixed.
8. **E-FX-8** FPUM's OPERR text describes the exceptional operand with
   the word SNAN. Adopted: the source operand, as for SNAN and DZ.
   Fixed.
9. **E-FX-9** FPUM 6-31 gives the internal field as 32 words; the
   figure's offsets leave 32 bytes. Adopted: bytes. Fixed.
10. **E-FX-10** FPUM 4-88 and PRM 6-14 list format words with sizes
    `$18` and `$B4` without saying that they are the 68881's. Adopted:
    `$38` and `$D4` as in FPUM 6-29 to 6-33 and PRM B-10, B-11. Fixed.
11. **E-FX-11** PRM 6-12 and 6-15 against FPUM 4-86, 4-88 and 6-32 on
    pending exceptions in idle frames. Adopted: FPUM. Fixed.
12. **E-FX-12** FPUM 6-25 wants FSAVE and FRESTORE in every interrupt
    handler on a 68882; FPUM 5-11 and BR509 11 only in those that use
    the FPU. Adopted: the latter. Fixed.
13. **E-FX-13** The captions of FPUM figures 7-31 and 7-32 (image) look
    exchanged: the one for the 68881 shows the bit 27 handler. Adopted:
    bit 27 belongs to the 68882. Fixed.
14. **E-FX-14** FPUM 7-33 names the SNAN enable bit where BSUN's is
    meant. Fixed.
15. **E-FX-15** FPUM 5-13 and figure 5-8 (image) differ on one bit of a
    response in an interface dialogue. No effect on software. Fixed.
16. **E-FX-16** Wrong register names: the note to FPUM table 5-5 puts an
    enable bit in the EXC byte, 6-16 puts the rounding precision in
    FPSR (both are in FPCR), 4-86 has the response register where the
    restore register is meant. Fixed.
17. **E-FX-17** FPUM 10-5 does not list FPIAR among the registers that
    reset clears; 2-7 and 4-86 do. Adopted: cleared. Fixed.
18. **E-FX-18** UM's frame figures label the low 12 bits of +`$06`
    "vector number"; it is the offset (number times 4). Fixed.
19. **E-FX-19** FPUM 6-31 speaks of one reserved word, written as
    `$FFFF`, while the figure has two, at +`$02` and +`$06`. Adopted:
    `$FFFF` in both, both ignored. Design.
20. **E-FX-20** FPUM 6-10 and 6-12 name FETOX sources of about +18192
    and -8192 as causing far-out results. By calculation e^x passes the
    stated exponent limits only at about x = +28392 and x = -28391, and
    e^-8192 (about 2^-11819) does not even underflow in extended.
    Adopted: the exponent limits `$A000` and -`$9FFF`; the source values
    are ignored. Fixed.
