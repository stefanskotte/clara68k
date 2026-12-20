# What a real MC68030 answered about its MMU

The probe `tools/mmu/probe/` (disk `mmuprobe 1`, the image of 20 December 2026) ran twice on the owner's A1200
with its 68030 accelerator on 20 December 2026, started from the floppy alone (exec version 39, AttnFlags
`$8037`). The accelerator is a Blizzard 1230 MkIV and its processor is marked MC68030RC50C (the owner, 20
December 2026, O-47; the mask and the date code were not given). The floppy was WebFloppy, the owner's wifi
floppy emulator in DF0, not a real drive. This directory keeps what came back. `docs/spec/mmu-chip.md` says what the answers mean.

| File | What |
|---|---|
| `run1/mmuprobe.txt`, `run2/mmuprobe.txt` | The two result files, **unchanged**, as they were on the disk. Never edit them. |

    MD5 (run1/mmuprobe.txt) = e54e1b9699d9250f2c1f4ff373fb3a58      90,154 bytes, 694 lines
    MD5 (run2/mmuprobe.txt) = d1c4b560c197c39ed0e18e3d06c18de5      90,154 bytes, 671 lines

The returned disk image is not kept here; the owner's copy is
`~/Devel/cleanroom-68020-bitstreams/a15_probe/results/mmuprobe_returned.adf`.

**Run 2's file has two holes of zero bytes**: `$AC00` to `$B1FF` and `$D800` to `$DFFF`, seven 512-byte blocks
of the disk that were not written (the first three sectors of track 133 and the first four of track 135).
21 lines are gone and 4 are cut: from the end of S055b to the start of S058b, and from the end of S074d to the
start of S077c. `grep` and `diff` call the file binary because of it: use `grep -a` and `diff -a`. Take those
lines from run 1. With no real drive in the run, the holes point at the floppy emulator; that is not proven
(`docs/spec/mmu-chip.md` section 1). Run 2's summary line, which the program counts in memory, is the same as run 1's, so the
verdicts of the lost lines were the same.

Apart from the holes, the two files differ only in the times of group Z and in one long word of the stack
frame printed under F42 (an internal field of the frame, which the chip does not define).

No test vectors have been made from these files yet: that is the reference model's work (the study's 7.3).
