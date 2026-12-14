# Plan: sessions and status

Each session does one row, marks it done here, and logs it in `LOG.md`.
The spec (S1) is written before any design. Designers work from the spec
and the manuals.

| # | session | ends with | status |
| --- | --- | --- | --- |
| S1 | **Specification**, from the manuals only: `docs/SPEC.md`. It covers the programmer's model, every instruction (operation, flags, sizes, addressing modes allowed, encodings as tables in your own words), the addressing modes and extension words, exception processing (causes, priorities, vectors, the stack frame formats a 68020 uses, RTE), interrupts, reset, privilege, trace, MOVEC registers, and what is out of scope. It also lists every point the manual leaves undefined. | A spec a hardware designer can build from without the manuals open. | done (14 December 2026): `docs/SPEC.md` and `docs/spec/*.md`. 34 decisions on undefined points in SPEC.md section 5; the provisional ones are for S2 to confirm against the oracles. |
| S2 | **Test oracle and harness:** build Musashi as a 68020 reference runner, plus a generator of randomised single-instruction test programs (registers, flags and memory before and after; exceptions recorded). Compare Musashi against the spec on a sample and log where Musashi disagrees with the manual. Investigate WinUAE cputest: can its test data be generated on this Mac and run against a Verilator model? Plan that, but don't build it yet. | A test generator, and a reference results file from Musashi. | todo |
| S3 | **Architecture:** from SPEC.md and the requirements, choose the CPU's organisation, and prove the size and clock early. Write `docs/ARCH.md`, build the datapath and control skeleton in RTL, and synthesize and place-and-route it on the LFE5U-25F (4 seeds) for LUT4 and the worst path. Estimate clocks per instruction on bench c. | A design that fits the budget and closes at 85.13 MHz, measured. | todo |
| S4… | **Implementation**, in testable steps: the base integer set and the 68000 addressing modes; exceptions, privilege and interrupts; the 68020 modes; bitfields, CAS/CAS2, CHK2/CMP2 and the rest. Each step ends with the generator's tests equal to the oracle (or the spec, where the oracle is wrong), and with size and timing re-measured. | 0 differences on the full instruction set; bench c clocks per instruction measured. | todo |
| S-final | WinUAE cputest run as the independent final check; the interface document; a report. | **Stop point:** the core passes, fits under 5,700 LUT4, closes at 85.13 MHz, and beats 7.0 clocks per instruction on bench c. | todo |
