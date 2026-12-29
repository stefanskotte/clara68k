# The cache switch: how to use it, what to expect, what is open

Session C1, 27 December 2026 (branch `a23-cachesw`, row A23 of
`docs/PLAN.md`). The owner's wish: "run the cache on/off". The rules are
in `docs/ADAPTER_SPEC.md` 13.5, the tests in `tb/adapter/README.md`
("The cache switch"). **Nothing of this has run on a board.**

## 1. For the owner: switching the caches

**Nothing has to be set first.** After power-up and after every reset
both caches are on, as in every file before this one. The caches obey
CACR, the processor's own cache register, **from the first time a
program writes it**. Kickstart 2.04 and later write it early in their
start, with the cache enabled, so on those systems the standard tools
work from the first prompt. Kickstart 1.3 never writes it and runs with
the caches on, as before.

### 1.1 From the Shell (Workbench 2.04 and later)

The command is `CPU`, in `C:` of every Workbench from 2.04 on. (Its
options are given here from general knowledge of AmigaDOS; the board is
the first place where they meet this design.)

| Type | What happens in a Carol68k 020 | In a Carol68k 030 |
|---|---|---|
| `CPU` | prints the processor and the state of CACR, for example `(INST: Cache)` | the same, with a part for the data cache |
| `CPU NOCACHE` | **both caches off**: the 68020 has one switch, and it takes the data cache of the board with it | both caches off |
| `CPU CACHE` | both caches on | both on |
| `CPU NOINSTCACHE`, `CPU INSTCACHE` | as `NOCACHE` and `CACHE` | the instruction cache alone |
| `CPU NODATACACHE`, `CPU DATACACHE` | nothing (a 68020 has no such bit) | the data cache alone, **once the data cache has been switched on by its own bit**: see below |
| `CPU NOBURST`, `CPU BURST` | nothing | nothing here: the board's caches fill a line in one burst always |

**The 68030's data cache and SetPatch.** Kickstart 3.1 and 3.2 switch on
the instruction cache only. The data cache's own bit is set later, by
`SetPatch` in the startup-sequence, or by `CPU DATACACHE`. Until a
program has set that bit once, the board's data cache goes with the
instruction cache's switch, so that a disk that starts without SetPatch
is not slower than it was. In practice:

- with SetPatch run (a normal Workbench): `CPU NODATACACHE` and
  `CPU DATACACHE` switch the data cache alone, `CPU NOINSTCACHE` the
  instruction cache alone;
- without SetPatch: `CPU NOCACHE` and `CPU NOINSTCACHE` switch both off.
  `CPU NODATACACHE` alone does nothing then (the bit is already clear);
  type `CPU DATACACHE` once first.

**After a reset the caches are on again**, whatever was typed before.
So is the state after the RESET instruction, which programs such as
`maprom` use.

### 1.2 Kickstart 1.3

Kickstart 1.3 and its Workbench know nothing of CACR: there is no `CPU`
command, and nothing switches the caches, so they stay on. A program
that writes CACR itself (a cache tool for accelerator boards, a
"degrader") switches them, with its first write. One thing to know: such
a tool may read CACR first, find "off" there (the register reads 0
after a reset, although the board's caches are on) and decide there is
nothing to do. If a tool says the caches are off and the machine is
still fast, switch on and then off.

### 1.3 From a program

`exec.library`'s `CacheControl()` from Kickstart 2.0 on; or MOVEC to
CACR in supervisor mode: bit 0 (EI) the instruction cache, bit 1 (FI)
freeze, and on the 68030 bit 8 (ED) and bit 9 (FD) for the data cache.
Frozen means: what the cache holds still answers, nothing new is
loaded.

## 2. What a benchmark should show

Simulation, `tb/adapter/speed.py --cacr` (the profiler's loads from
fast RAM, the timed second pass; clocks of 85.13 MHz). "Never written"
is the state after a reset.

Clocks of the timed pass; in brackets the factor against the caches on.

| Load | 68020: never written, and CACR `$0001` | 68020: CACR 0 (both off) | 68030: never written, `$0001`, `$0101` | 68030: CACR 0 (both off) | 68030: data cache off (`$0101`, then `$0001`) | 68030: instruction cache off (`$0100`) |
|---|---|---|---|---|---|---|
| `bench_c` | 32,659 | 74,918 (2.29) | 32,659 | 74,918 (2.29) | 49,053 (1.50) | 59,067 (1.81) |
| `cc` | 86,708 | 187,530 (2.16) | 86,708 | 187,530 (2.16) | 122,604 (1.41) | 147,593 (1.70) |
| `dhry` | 182,032 | 405,930 (2.23) | 182,032 | 405,930 (2.23) | 276,435 (1.52) | 312,344 (1.72) |
| `os` | 129,940 | 290,416 (2.24) | 129,940 | 290,416 (2.24) | 214,091 (1.65) | 198,743 (1.53) |
| `copy` | 33,851 | 81,678 (2.41) | 33,851 | 81,678 (2.41) | 54,427 (1.61) | 58,029 (1.71) |
| `mem` | 247,311 | 519,945 (2.10) | 247,311 | 519,945 (2.10) | 372,017 (1.50) | 341,072 (1.38) |

The 68030 with translation on (the identity mapping of `tb/adapter/rom/ident.s`):

| Load | Never written | CACR 0 (both off) | Data cache off | Instruction cache off |
|---|---|---|---|---|
| `bench_c` | 33,624 | 77,665 (2.31) | 50,032 (1.49) | 64,176 (1.91) |
| `cc` | 88,820 | 197,878 (2.23) | 125,493 (1.41) | 159,163 (1.79) |
| `dhry` | 189,299 | 422,362 (2.23) | 283,087 (1.50) | 333,125 (1.76) |
| `os` | 130,616 | 300,440 (2.30) | 214,780 (1.64) | 214,818 (1.64) |
| `copy` | 34,708 | 85,243 (2.46) | 55,252 (1.59) | 62,324 (1.80) |
| `mem` | 261,089 | 529,112 (2.03) | 387,989 (1.49) | 340,991 (1.31) |

With the caches on, a ROM that writes CACR gives the clocks of one that never writes it, on five of the six
loads exactly; on `mem` (and on `bench_c` under translation) it differs by 2 to 7 clocks of 250,000, more or
fewer, because the two instructions that write CACR move the program against the SDRAM's refresh. Against
main (commit `dbf59ca`) the clocks with CACR never written are the same number in all 24 rows of
`tb/adapter/speed.py` (both processors, translation off and on).

In words:

- **Both caches off:** a program in fast RAM needs 2.0 to 2.5 times the clocks, so it runs at 40 to 49 % of its
  speed. A Dhrystone-type test (`dhry`) falls to 45 %. On the 68020 build this is the only "off" there is.
- **The 68030's data cache off alone:** 1.4 to 1.65 times the clocks (61 to 71 % of the speed; `dhry` 66 %).
- **The 68030's instruction cache off alone:** 1.3 to 1.9 times the clocks (52 to 76 %; `dhry` 57 %).
- **Why "off" is this slow and no slower:** every fetch and every data read is then one read of the SDRAM
  (about 6 clocks more than a hit); the processor, the writes and the Amiga's own bus are as fast as before.
  The board with its caches off is still several times faster than a 68000.

What stays fast with the caches off: writes (the write buffer takes a
write in 2 clocks as before), everything in Chip RAM and on the Amiga's
bus (never cached), and the processor itself.

## 3. Steps for the board

1. **As before.** Start Workbench 3.1 (or 2.04, 3.2) from the new file,
   open a Shell, type `CPU`. It should name the processor and show the
   instruction cache on. Run a benchmark (SysInfo's speed test, or AIBB):
   the numbers should be those of the file before this one.
2. **Off.** Type `CPU NOCACHE`, then `CPU` (it should show no cache),
   and run the benchmark again: it should fall to a little under half (simulation: 2.0 to 2.5 times the clocks, 45 % of the speed in a Dhrystone-type test).
3. **On again.** Type `CPU CACHE` and run it again: the numbers of
   step 1. Do it a few times, and once while something runs (a module
   player, a disk copy): nothing may crash or show wrong data.
4. **Reset.** With the caches off, press Ctrl-Amiga-Amiga. Workbench
   must come up at the speed of step 1, not of step 2.
5. **The 68030 only.** After a normal start (SetPatch has run):
   `CPU NODATACACHE`, benchmark (about two thirds of step 1), `CPU DATACACHE`,
   `CPU NOINSTCACHE`, benchmark, `CPU INSTCACHE`.

If there is a Kickstart 1.3 at hand (MapROM or the real ROM): it should
start and run at the speed it had before.

**What to report:** the benchmark's numbers of each step, what `CPU`
printed, and anything that hung, crashed or showed wrong data, with the
step it happened in.

### 3.1 If the MMU probes are run again on the board

Both probes (`mmuprobe`, `mmuprobe2`) write CACR `$0808` at their start: both caches off. Until this build
that changed nothing; now the caches really are off while a probe runs. Two things follow, both measured on
the whole design in simulation (`tb/mmu30/whole.sh`, 5,587 and 7,415 million clocks):

- A probe takes about 2.3 times as long as on 26 December 2026.
- Every case is still the chip's or explained (539 and 233 cases, none differs). The frames that had a rerun
  bit on the board on 26 December (eight cases of the first probe, three of the second: D-24 of
  `docs/MMU_SPEC.md`) now are the chip's; the bit shows in F35 (first probe) and in F35, Q18.1 and Q18.2
  (second) instead. A text from the board is checked with
  `python3 tools/mmu/board_compare.py FILE --rerun-list tb/mmu30/rerun1.off.txt` (`rerun2.off.txt` for the
  second probe; without `--rerun-list` if the image lies elsewhere than on 26 December).

## 4. Questions for the owner (O-400 to O-409)

| # | Question | Recommendation |
|---|---|---|
| O-400 | **When CACR starts to rule.** Built: from its first write after power-up, a reset or a RESET instruction; before that both caches are on. The other choice is the chip's (the caches are off from every reset until software enables them): then Kickstart 1.3 would run without caches for ever. | Keep it. The chip's behaviour is there as strict mode (`$F00A` bit 0) for whoever needs it. |
| O-401 | **The 68030's data cache goes with EI until a write has set ED once.** Kickstart 3.1 and 3.2 never set ED themselves (28 writes of CACR in their start, measured: EI in every one, ED in none); SetPatch does. If ED ruled from the first write, a start without SetPatch would run 41 to 65 % slower than today. The price: without SetPatch, `CPU NODATACACHE` alone does nothing (`CPU DATACACHE` once first, or `CPU NOCACHE`). | Keep it. |
| O-402 | **What stays on when the caches are off: the 68030's translation short cuts (the last pages, `docs/MMU_SPEC.md` 12.5.3) and the core's branch predictor.** Neither holds memory contents: with a cache off every access they let through is a read of the SDRAM. Switching them off too would make "off" slower still and needs two more switches in paths that were hard to close. | Leave them on. If "off" should be slower than 40 to 49 %, say by how much: that is a different feature (a brake), and cheaper to build as one. |
| O-403 | **The write buffer stays on.** A write to fast RAM is taken in 2 clocks with the caches off as with them on. It is no cache (nothing is read from it), and a write without it would be a new path. | Leave it. |
| O-404 | **Freeze is obeyed** (FI, and FD on the 68030, once CACR rules): what the cache holds answers, nothing new is loaded. Until this session it was obeyed in strict mode only. Kickstart 3.x sets FD for 9 instructions in its start, with ED clear: no effect. | Keep it: it is the chip's behaviour and costs two registers. |
| O-405 | **The cache inhibit bits of the 68030's MMU** (in a page descriptor, TT0 and TT1) are stored and reported and still change nothing (O-40). What obeying them would cost is in `docs/ADAPTER_SPEC.md` 13.5: about 40 to 60 cells and a timing round of its own in the fetch's and the data port's paths. | Not now. The path they need (an access past a cache) exists since this session, so it is cheaper than it was. |
| O-406 | **No Kickstart 1.3 image is at hand** (`~/Devel/m68k-docs/rom/` has 3.1, 3.2.2 and DiagROM), so 1.3 itself was not run. What stands in for it: the test ROM's first case (nothing has written CACR: both caches on, on both processors), the random test with CACR never written, and that every bench of the project that never writes CACR runs to the clock as before. That 1.3 never writes CACR is general knowledge, not a measurement. | If the owner has a 1.3 image, its path is enough: `make -C tb kick` prints every write of CACR, and `tb/boot` runs it on the whole design. Otherwise the board shows it (section 3). |
| O-407 | **Strict mode has a new meaning:** CACR rules from every reset on, and the 68030's data cache has its own bits from the start. (Before: the instruction cache alone obeyed EI and FI.) Nothing but the tests uses it. | Keep the bit with this meaning; it is the chip's behaviour for a measuring program. |
| O-408 | **CACR can read "off" while the caches are on:** after a reset under Kickstart 1.3, and after a RESET instruction (CACR keeps its value, the caches come back until the next write). CACR's read-back must stay the chip's, so this cannot be hidden. A tool that reads first and does nothing when the bit already has the wanted value does not switch the caches off there. | Accept it; section 1.2 says what to do (on, then off). It concerns hand-written tools under 1.3, not `CPU` under 2.04 and later, where the Kickstart has written CACR long before. |
| O-409 | **Timing margin of the 68030 build.** All eight placements meet 11.75 ns, but three have less than the 0.5 ns the rule asks for: 10.90, 10.87, 10.62, 10.82, **11.54**, **11.31**, 11.09 and **11.46** ns (0.21, 0.44 and 0.29 ns of margin on the three). Main had 0.79 ns on its slowest. No worst path of the eight starts or ends at a register of the switch. Three end in the instruction cache's state and come from the core's fetch address through the tag compare (seeds 2, 3 and 5), where the switch's two levels are side inputs as CACR's bit and the strict bit were before; one goes from the block's "translation on" to the instruction cache's look-up ahead (seed 8), two from the supervisor bit and the block's own registers into the block (seeds 6 and 7), two are inside the core (seeds 1 and 4). All of it is logic of earlier sessions. The change itself is small: 84 gates before mapping, 45 lookup tables, 62 cells placed (23,482; 806 left). What moved is the mapper's result for the rest of the adapter, as with every change of the netlist (section 5 of the log entry has the numbers, and a first form of the change that cost 310 cells and missed on one seed). The 68020 build is at 19,003 cells with 0.87 ns on its slowest. | Accept it for this branch and judge the margin again on the merge with the sessions that run beside this one (F1, Q1): each merge is a new netlist. A file packed from this branch alone would be seed 3 with 1.13 ns. If the margin stays under 0.5 ns after the merge, the places to look are the fetch address's way through the instruction cache's tag compare into its state, and the supervisor bit's net into the block's fetch-page compare (4.5 ns of wire on seed 6). |
