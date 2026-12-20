# What a real MC68882 answered

The probe `tools/fpu/probe/` (disk `fpuprobe 3`) ran twice on the owner's A1200 with a 68030 and a real
MC68882 on 18 December 2026. This directory keeps what came back and the test vectors made from it.
The machine, as the owner said on 20 December 2026 (O-47): the accelerator is a Blizzard 1230 MkIV, its
processor is marked MC68030RC50C, and the disk was WebFloppy, the owner's wifi floppy emulator in DF0, not a
real drive. What is printed on the 68882 was not given.
`docs/spec/fpu-chip.md` says what the answers mean.

| File | What |
|---|---|
| `run1/fpuprobe.txt`, `run2/fpuprobe.txt` | The two result files, **unchanged**, as they were on the disk. Never edit them. |
| `unit.vec` | 1,261 vectors for the FPU unit's bench: one command each, with the chip's result |
| `pred.txt` | The 32 predicates for the 16 sets of condition codes: `cc true bsun` (bit n: predicate n) |
| `const.txt` | FMOVECR: `offset FPCR FP0 FPSR`, or `linef` |

The last three are written by `tools/fpu/probe/chipvec.py` from the two files and the probe's table, and are
kept here so that the benches need neither mpmath nor the probe.

**Run 1's file has 170 zero bytes** on line 1,045 (a hole from the middle of G142 to the start of G144; G143 is
lost). `grep` and `diff` call the file binary because of it: use `grep -a` and `diff -a`. The tools skip that line
and take G142 to G144 from run 2. The MMU probe's second file of 20 December 2026 came back from the same
floppy emulator with seven sectors of zeros (`tests/mmu/chip/README.md`); both losses point at the emulator,
which is not proven.

## A line of `unit.vec`

    id decision kind  cmd fpcr fpsr FP0 FP1 n w0 w1 w2 FP0-after FPSR-after  [exact value(s)]

From `cmd` on it is a vector of `tb/fpu/gen_vec.py`. Kinds:

| Kind | Compared how | Number |
|---|---|---|
| X | bit for bit: register or stored words, and FPSR | 686 |
| T | a transcendental result: FPSR equal; the unit's result within 2,048 units of the last place of extended from the exact value at the end of the line (the owner's rule: the documented error, not the chip's bits). The chip's and the unit's distance are both printed | 512 |
| N | packed decimal inwards: within one unit of the exact value; FPSR equal | 35 |
| I | information, not compared: the chip itself is outside the documented error (large arguments of the trigonometric functions) or does something this FPU does not follow (H071) | 28 |

## To make them again, and to run them

    PY=~/Devel/cleanroom-68020/build/mpv/bin/python      # a Python with mpmath
    $PY tools/fpu/probe/chipvec.py tests/fpu/chip/run1/fpuprobe.txt tests/fpu/chip/run2/fpuprobe.txt tests/fpu/chip
    tb/fpu/chip.sh

`chip.sh` builds the unit's bench and the core with the FPU, runs every vector on the unit (`tb/fpu/chip.py`) and
a program of 73 values on the core with 0 and with 3 wait states (`tb/fpu/chip_core.py`: the predicates, FMOVECR's
line F, who reports a pending exception, the handler's frame, the trace, FSAVE, FPIAR, the odd FMOVEM). It ends
with an error if anything differs.

**On the RTL of 18 December 2026 it fails, and should:** 158 of 1,233 vectors on the unit and 21 of 73 values on the
core. That RTL was built to the specification before the chip had answered. `docs/LOG.md` of that day lists the
changes; this bench is done when it passes.
