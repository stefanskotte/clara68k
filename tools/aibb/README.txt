AIBB 6.5 for the board and for the A1200 (clean-room 68020 project, step 4 of A7; O-55, O-56)
21 December 2026.  aibb65.adf, an 880 KB floppy image.  Kickstart 2.04 or later (tried: 2.04 and 3.1).

WHAT IT IS
AIBB 6.5 (Amiga Intuition Based Benchmarks, by LaMonte Koop, 1993) exactly as Aminet has it
(util/moni/AIBB_65.lha, 200,907 bytes, SHA-256 f5d3a37b...b5527c5): the program, its manual, its guide
and its notes, all 14 files unchanged. Added by us: S/startup-sequence, two empty drawers (Libs, Results)
and this text as README.cleanroom. Nothing of Commodore's is on the disk: no Workbench file, no library.
The disk is called AIBB, so the name AIBB: (where AIBB keeps its settings) is the disk itself.

It is for two machines, with the same steps on both:
  1. the A1200 with the Blizzard 1230 IV (68030 and 68882 at 50 MHz): the reference;
  2. the A500 with the Base64 and a bitstream that has the FPU (a10_1_fpu_* or a16_1_fpu_*), after
     step 3 has passed.  Later again after the FPU's overlap is built (row A18): same steps.

TWO WAYS TO START IT
A. From your own Workbench (do this if you can: only this way AIBB can save files).
   Boot your Workbench 2.04 or later as usual (with SetPatch), with nothing else running. Put this disk
   in a drive, open a Shell and type
        AIBB:AIBB
   (or double-click the AIBB icon on the disk). AIBB needs a file requester library in LIBS: to save
   anything; your Workbench's asl.library is one, so its menu items "Start Log File" and
   "All Tests | Make Module" work. A notice that the preferences cannot be read is normal: click OK.
B. From this disk alone (Kickstart 2.04 or later; with 1.3 AIBB goes back to the prompt without a word
   in the emulator: its notes ask for Commodore's SetPatch there, which is not on this disk).
   Boot from it. AIBB starts by itself and shows two notices (no preferences; no requester library):
   click OK on both. Every test can be run by hand, but the log file and module items are switched off
   (grey), so the results are photographs. Use this if A is not possible on the A500.
   To make B as good as A, copy your own asl.library onto the disk once, from your Workbench's Shell:
        copy LIBS:asl.library AIBB:Libs/
   (not tried here: we have no Workbench files).

If AIBB takes no notice of the mouse after the first click: it plays a click sound through the Amiga's
audio hardware on every press and waits for it to end. Reboot and start it as  AIBB:AIBB -b  (no click),
and tell us: on the board that would be a finding about the audio interrupt.
If AIBB stops, crashes or shows nonsense while it examines the machine at the start (it tries FPU and
MMU instructions and expects the right traps): photograph it and tell us. To get past it, the types can
be given by hand:   AIBB:AIBB -c2 -f2 -m0   on the board (68020, 68882, no MMU),
                    AIBB:AIBB -c4 -f2 -m4   on the A1200 (68030, 68882, its MMU).

WHAT AIBB HAS (as the program shows it)
- 12 general tests, in white: EmuTest, EllipseTest, LineTest, InstTest, WritePixel, Matrix, Sieve, IMath,
  Dhrystone, MemTest, Sort, TGTest.
- 8 floating-point tests, in yellow: FMath, Savage, FMatrix, Flops, TranTest, BeachBall, FTrace, CplxTest.
- Two settings per machine, in the table at the right ("Test Code Type"); each click steps to the next:
    processor code:  68000  /  68020            mathematics:  SC Math (software)  /  CP Math (FPU code)
  Only "CP Math" uses the FPU. "SC Math" is AIBB's own software arithmetic: no FPU instruction, so it
  measures the processor, not the FPU.
  EVERY ROW HAS ITS OWN SETTING. The four built-in machines start at 68000 and SC Math, also the
  A3000-25, which has an FPU. A ratio only means something when both rows are set alike.
- The column "KoopRate" is each machine's speed against the base machine (1.00). The base is chosen in
  the menu Test Parameters / Set Comparison Base.
- "Disable Multitasking" and "Screen Overlay" (menu Test Parameters) are on from the start: leave them on.

WHAT TO DO (way A)
 1. Main screen, before any test: photograph it. We want the line "CPU Type / FPU Type / MMU Type", the
    two clock figures (AIBB's own estimates) and the cache indicators. Expected on the board: 68020,
    68882, NONE.  On the A1200: 68030, 68882, 68030.
 2. Click the button "You" in the table: the System Information Display. Photograph it; press "Next"
    through the memory nodes and photograph each (we want to see that AIBB's code and data are in
    fast RAM: "Code Loc" and "Data Loc" on the main screen name the node). Menu: Return to Main.
 3. Menu Special / Start Log File.  Name:  AIBB:Results/board.log   (on the A1200:  a1200.log).
 4. Menu Special / All Tests | Make Module, and confirm. It runs all 20 tests in every combination of
    the two settings, with multitasking off, and cannot be interrupted. How long it takes on real
    hardware we do not know: the software-mathematics runs are slow. Leave it alone.
    When it asks, save the module:  AIBB:Results/BOARD   (on the A1200:  AIBB:Results/A1200), and give
    it the same short name (8 letters at most) for the graph.
    Then it shows averages for integer, graphics and floating point: photograph that.
 5. Menu Special, the log file item again, to stop the log.
 6. Do steps 3 to 5 a second time with other names (board2.log, BOARD2), to see how far two runs differ.
 7. On the board, after the A1200 has been done: click the button of a built-in machine you do not need
    (A600-NF), then menu Load New / From File and pick AIBB:Results/A1200. Back on the main screen set
    the A1200 row and the "You" row both to 68020 and CP Math, choose A1200 as the comparison base, then
    menu Special / Enter Review Mode and click each yellow test: photograph each. The KoopRate of "You"
    is then the board against your real 68882 directly.
 8. BeachBall draws a shaded ball: say whether the picture looks right on both machines.

WITHOUT FILES (way B)
 Set the "You" row to 68020 and CP Math and the A3000-25 row the same. Run each of the 8 yellow tests
 twice and photograph the screen after each (result, unit and the KoopRate column). Then the 12 white
 tests once each. If there is time: the 8 yellow tests once with SC Math in the "You" row.

WHAT TO SEND BACK
- The files in AIBB:Results (the .log files are text; the modules are AIBB's own format), or the .adf.
- The photographs of steps 1, 2, 4 and 7.
- Which bitstream was loaded and the debug line (id, b) on the board; the Kickstart version; which way
  (A or B) and what was running besides AIBB.
- Anything that is not a number: a test that stops, a requester, a guru, a wrong picture.

WHAT WAS TRIED HERE, AND WHAT IT IS WORTH
The disk was booted in an emulator (WinUAE, Kickstart 3.1 and 2.04) as a 68020 with a 68882, and AIBB
was run there with Kickstart 3.1 as a 68020 with a 68882 and as a 68030 with a 68882 and MMU. AIBB starts from the bare disk, names the processor, FPU and MMU correctly, and all 20
tests run with 68020 code and CP Math; the 8 floating-point tests also run with SC Math. Saving a log or
a module was not tried (no requester library here). The emulator's figures say nothing about any real
machine and are not kept as a reference for anything.
AIBB's licence allows free distribution of the unchanged archive with added notices; it is not public
domain. Do not pass this disk on with a commercial product.
