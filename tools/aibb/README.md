# AIBB 6.5: the run in an emulator and the disk for the owner

Session of 21 December 2026 (step 4 of A7 in `docs/PLAN.md`; O-55 and O-56). AIBB 6.5 is the owner's
floating-point benchmark. It is not ours and **not in this repository**: its archive from Aminet is under
`~/Devel/m68k-docs/aibb65/` (the file, its size and SHA-256: `CLAUDE.md`). It is used as a black box; nothing
here reads or changes its files. What it is and how it is run: `docs/STUDY_FPU_PIPE.md` section 10.

    make            build/aibb/mouse           an AmigaOS program that plays mouse and key events (mouse.c)
    make adf        build/aibb/aibb65.adf      the disk for the owner, copied with README.txt to
                                               ~/Devel/cleanroom-68020-bitstreams/aibb65/; needs xdftool
    ./steps.py cpu math wait [test ...]        the list of steps that runs AIBB's tests one after the other
    ./uae.sh name kickstart frames 'steps' [key=value ...]
                                               a run in the owner's WinUAE port; pictures every 250 frames
                                               (EVERY=n) in build/aibb/uae/name/shots/

For example, all 20 tests with 68020 code and coprocessor mathematics on Kickstart 3.1:

    EVERY=100 ./uae.sh a020cp ~/Documents/FS-UAE/Kickstarts/amiga-os-310.rom 9700 "$(./steps.py 1 1 400)"

The result of test n (from 0) is then on the picture of frame 1800 + 400 n. A test that draws (LineTest,
TGTest) can still be running there.

- `mouse.c`, `start.s`: AIBB is worked with the mouse only, and the emulator cannot move the mouse from
  outside. `mouse` runs beside AIBB and writes events into input.device: pointer positions in pixels of the
  front screen, button presses, keys. It is for the emulator only and is **not on the owner's disk**.
- `steps.py`: the positions of AIBB's gadgets, read off its screen (640 by 200), and the order of the tests.
- `uae.sh`: makes a floppy with AIBB, `mouse` and the steps, runs it, keeps the pictures. `ADF=file` runs a
  given floppy instead (the owner's disk, to see that it boots).
- `startup-sequence`, `README.txt`: what goes on the owner's disk beside AIBB's own 14 files.

**The emulator must have its audio interrupts on** (`sound_output=interrupts`, which `uae.sh` sets): AIBB
plays a click at every press and waits for it to end. With `sound_output=none` it takes no input after its
first notice.

**An emulator's figures are not a reference for anything.** These runs show that AIBB starts, what it says
the machine is, which tests it offers and that they run.

The image handed over on 21 December 2026 has SHA-256
`040dac5d81ceb7bf3c2477e1cbc8b2db76e620e6fd51bee87f58a262f3c7cab8`. `make adf` writes the day and time into
the disk, so a new build has another sum.
