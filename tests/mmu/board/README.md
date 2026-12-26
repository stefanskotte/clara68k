# Results of the MMU probes from a board

Texts that the two MMU probes (`tools/mmu/probe`) wrote on real hardware with a Carol68k bitstream. They are
measurements: **never edit them.** They are kept here because the comparison's test needs them
(`tb/mmu30/lf.sh`, `tools/mmu/board_compare.py --selftest`), and they are small.

## `owner_a500/`

Measured by the coordinator on the owner's Base64 Rev C in an A500 (PAL) with Kickstart 3.1, on 26 December
2026, with `carol68k_030_fpu_rise` (the 68030 with its MMU, the FPU and the IDE board; seed 7; built from
commit bd8fcaa). The first run of each probe; the second runs agree with them case for case. The originals are
under `~/Devel/cleanroom-68020-bitstreams/carol68k_1_results/`.

| File | What | Bytes | SHA-256 |
|---|---|---|---|
| `mmuprobe.txt` | the first probe's result file (`p1/back/run1/mmuprobe.txt`) | 91,678 | `aa9cdfe65e9df10dfda723e3aafc3f35303d66844beaa60c603eb9b841a2b70e` |
| `mmuprobe2.txt` | the second probe's result file (`p2/back/run1/mmuprobe2.bak`, the complete one) | 135,494 | `c67258af4bb558893b50dc077f9e3a62d90885cb9f73a0fc61f846d522319e59` |
| `rerun1.txt` | the cases of the first file whose frame has RB, or RC and RB, where the chip's has none | | written by session T1 |
| `rerun2.txt` | the same for the second file | | written by session T1 |

The fast RAM of this board is at `$08000000`; the chip's machine has it at `$78000000`. The probes' image and
tables lie elsewhere too. `tools/mmu/board_compare.py` carries all of that into the text before it compares.

## The two lists

`docs/MMU_SPEC.md` section 14, D-24: in the frame of a data fault this core sets RB, or RC and RB, when the
words behind the instruction have not arrived yet (on this board: the probe's slot lies in the last long word
of a line of the instruction cache). Which cases have them depends on where the program was loaded, so the
list belongs to a run. The comparison takes the bits off **only** in a frame whose fault is a data fault
without a fetch fault, compares everything else as before, and checks that the cases are exactly those of the
list:

    python3 tools/mmu/board_compare.py tests/mmu/board/owner_a500/mmuprobe.txt tests/mmu/chip/mmuprobe.txt \
        --rerun-list tests/mmu/board/owner_a500/rerun1.txt

With `--strict` nothing is taken off, and these files must then fail in exactly the listed cases.
