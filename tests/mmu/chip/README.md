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

The model is compared with every line of these files by `tools/mmu/test_chip.py`, and `tests/mmu/vec/chip.vec`
is made from the cases.

## The second probe (`probe2/`, 22 December 2026)

The probe `tools/mmu/probe2/` (disk `mmuprobe 2`) ran twice on the same machine on 22 December 2026: the
owner's A1200, Blizzard 1230 MkIV, MC68030RC50C, booted from a floppy emulator. The files say of the machine:
AttnFlags `$8037`, exec version 39, memory `$78000020` to `$7A000000` and `$00000420` to `$00200000`, VBR 0,
CACR `$00002001` as found, the MMU's registers as found the same as in the first probe (R00). Both runs reached
their END line: 659 cases as the probe expected, 1 different (R50, which is the probe's own doing:
`docs/spec/mmu-chip.md` section 11), 59 lines of information, none not run.

| File | What |
|---|---|
| `probe2/run1/mmuprobe2.txt`, `probe2/run2/mmuprobe2.txt` | The two good result files, **unchanged** from the owner's folder of repaired files. Never edit them. |

    SHA-256 (probe2/run1/mmuprobe2.txt) = 7fb600032e30e390369ba48d1046de24d0eca2a68f19f257143a39e47c41127f    131,549 bytes, 940 lines
    SHA-256 (probe2/run2/mmuprobe2.txt) = f9be59bb61ba22d7964a2021adbe5567e9a802442ce7e9e96d35e14f8b54b5d5    131,549 bytes, 940 lines

**Sectors were lost on the way back, and how the two files were put together.** The second probe writes each
run's file twice (a `.txt` and a `.bak` copy), every line ends in a checksum of its own (` ~XXXX`) and the END
line has the number of lines and a sum over all of them; `tools/mmu/probe2/check.py` checks them. Of the four
files on the returned disk three were damaged, each in other 512-byte sectors:

| File on the disk | State | SHA-256 (first 8 digits) |
|---|---|---|
| run 1, `.txt` | damaged: file sectors 3 to 5, 104 to 108, 110 to 114, 234 to 244 | `23125066` |
| run 1, `.bak` | **good**: every checksum holds | `7fb60003` |
| run 2, `.txt` | damaged: file sectors 173 to 178, 182 and 183 | `34a6c179` |
| run 2, `.bak` | damaged: file sectors 154 to 164 | `50e101b6` |

- **Run 1** here is the good `.bak` copy, byte for byte.
- **Run 2** here is the `.txt` copy with its file sectors 173 to 178, 182 and 183 taken whole from the `.bak`
  copy (the two copies are damaged in different places, so every sector is good in one of them). It was put
  together in the owner's folder, not by this repository; this session checked it with `cmp`: it differs from
  the `.txt` copy only in those sectors and from the `.bak` copy only in sectors 154 to 164.
- Both files pass `check.py` in every line's checksum, in the number of lines and in the END sum
  (`python3 tools/mmu/probe2/check.py tests/mmu/chip/probe2/run1/mmuprobe2.txt tests/mmu/chip/probe2/run2/mmuprobe2.txt`;
  given the folder it complains only that the second copies are not kept here).

The returned disk image and the four files as they were are not kept here; the owner's copies are under
`~/Devel/cleanroom-68020-bitstreams/a20_probe2/results/` (the image `mmuprobe2_a1200_2026-12-22.adf`, SHA-256
`a6881e016b186a4e28a4db9a9606c1142de4005151cb065b92d49f961b293177`; `unpacked/`; `repaired/`; its `README.txt`).

The two runs differ only in the times of group Z, in one internal long word of the frame printed under F18 and
under Q01.1 (a field the chip does not define), and so in the END sum. Every case's answer is the same in both.
