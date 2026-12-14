# Log (newest first)

## 14 December 2026: S1, specification

**Goal:** write the specification of the MC68020 integer architecture from the Motorola manuals only (`docs/PLAN.md` row S1).

**What was read:** only the two manuals. Their text was extracted with `pdftotext` into a scratch folder outside the repository (`/tmp/s1spec`), and some pages were also viewed in the PDFs for figures. Page numbers below are PDF page indices, with the printed numbers in brackets.

- MC68020 User's Manual:
  - 17-35 (1-1 to 2-6): overview, processing states.
  - 38, 40, 42, 43 (section 3): interrupt and bus-exception signals.
  - 44-47 (4-1 to 4-4): cache control registers.
  - Section 5, selected: 54, 61-69 (5-14 to 5-22), 86-109 (5-39 to 5-62), 123-125 (5-76 to 5-78), and single sentences on 50, 111, 117.
  - 126-153 (6-1 to 6-28): all of exception processing.
  - Section 7, single facts only, about F-line words when no coprocessor answers: 156-157, 176, 178, 208.
- M68000 Family Programmer's Reference Manual:
  - 12-14, 19-25, 36-40 (section 1, integer parts).
  - 42-71 (2-1 to 2-30): addressing.
  - 72-92 (3-1 to 3-21): instruction summary, condition codes.
  - 105-302 (4-1 to 4-198): every integer instruction page.
  - Section 6: 455-456, 459-461, 464, 471-481, 537-540 in full; the other pages of 457-536 for instruction formats only, to classify instructions of other family members.
  - 557-596 (8-1 to 8-40) and 597-627 (A-1 to A-31): format summary and processor summary.
  - 628-640 (B-1 to B-13): exception reference.
- Not read or run: Musashi, WinUAE, any HDL core, anything under `~/Devel/base64_gateware020/`, any web page. No text about that project appeared in the session's context.

**How it was done:** the session wrote a shared conventions sheet (notation, the clean-room rules, the marks `[UNDEF]`, `[ERRATUM?]`, `[GK]`) and split the work over six parallel workers of the same session, each restricted to the two manuals and to its own file. The session then compared the files, read every list of undefined points and selected sections (vector table, stack frames, line F, bit fields, CAS, reset, STOP), and wrote `docs/SPEC.md`. It did not re-read every line of every part against the manual.

**Produced:**

- `docs/SPEC.md`: sources, index, notation, scope and what the core does for out-of-scope items, and 34 decisions (D-1 to D-34) that settle the points the manuals leave undefined, each marked fixed, provisional (for S2 to confirm) or design (for S3).
- `docs/spec/model.md`, `addressing.md`, `instr-1.md`, `instr-2.md`, `instr-3.md`, `exceptions.md`, `opmap.md`: about 337 kB in all. Each ends with its numbered list of undefined points and misprints (about 105 numbered points in total).

**Results and checks:**

- The instruction entries and the opcode map were derived independently (PRM sections 4 and 6 against section 8 and appendix A). A script compared them: all 117 first-word patterns in the instruction files outside line `$F` agree with a row of the opcode map; the 9 line-`$F` patterns are covered by the map's line-`$F` rule.
- The opcode-map worker enumerated all 65,536 first words against its tables: no word is claimed twice; lines `$0`-`$9` and `$B`-`$E` hold 47,420 legal first words (47,376 without CALLM/RTM) and 9,924 illegal ones.
- All `ENC:` lines are well-formed 16-bit patterns.
- Several dozen manual misprints were found and resolved from the other manual or from the same manual's other pages; the main ones are listed in SPEC.md section 5.6.

**Known limits:**

- Nothing was checked against an oracle; that is S2. SPEC.md section 6 lists which provisional decisions matter most.
- A few statements rest on general knowledge and are marked `[GK]` (about a dozen marks), notably the CHK2/CMP2 comparison rule and the PACK byte order.
- The manual does not define address-error frames in detail, nor the internal fields of the bus fault frames; SPEC.md D-28 and D-29 say what is left to S2 and S3.
- The scratch scripts (text extraction, the cross-check, the opcode enumerator) are in `/tmp/s1spec` and were not committed, because this session was limited to the spec, its plan row and this entry. S2 or S3 may want to rewrite the enumerator as a repository tool.

## 14 December 2026: repository set up (by the owner's coordinator)

- Created the repository, `CLAUDE.md` (the rules and requirements) and `docs/PLAN.md`.
- `bench/bench_c.c` and `bench/bench_c.ld` were copied in as test material. They are a plain C benchmark and linker script, with no CPU-core code.
- The coordinator that set this up has read a third-party 68k HDL core while working in another project. For that reason it writes no specification or design here: it only starts sessions, passes on the owner's requirements, and checks results.
