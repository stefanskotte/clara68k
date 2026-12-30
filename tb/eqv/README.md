# tb/eqv: revision 11 beside revision 10, clock by clock (session T2)

Revision 11 moves no clock and changes no behaviour (`docs/MMU_SPEC.md` 12.8, `docs/ADAPTER_SPEC.md` 13.7,
`docs/IDE_SPEC.md` 11). This bench is the proof by simulation: the modules as they were in revision 10 run beside
the new ones on the same inputs, and the simulation stops at the first clock in which an output differs.

## How

`gen.py` takes the text of `cr_mmu.v`, `b64_icache.v` and `b64_ide.v` from the commit of revision 10 (`02254b5`),
renames each module to `NAME_old`, and writes it to `build/eqv/` with an include file `NAME_eqv.vh`. With the define
`TB_EQV` (`EQV=1` in the makefiles) each new module holds an instance of its old self, fed by the same inputs, and
compares every output in every clock: `$stop` with a line "side by side" that names the output and the clock.
Outputs that revision 10 does not have (`ai_xa`, `ai_xs`) are compared with what they must equal instead.

Four more checks are in the RTL itself and are active in every simulation of every bench, not only here:

| Where | What must hold in every clock |
|---|---|
| `cr68020.v` | the fetch port's copy of the supervisor bit is SR's bit inverted |
| `cr_mmu.v` | the page mask's flip-flops are the function of TC; the fetch bits of TT0 and TT1 are those of the registers |
| `b64_icache.v` | the address the cache is given is the one its select input says (`i_xs ? i_xa : i_ca`) |
| `b64_ide.v` | the registered "more than one block left" is the compare it replaces, whenever a command runs |

The shadow instance sees the same inputs as the new module, so it cannot see a wrong wire between modules. That is
what the fourth column of the table is for (the cache's address check), and the whole-design lists.

## What is run (`tb/eqv/run.sh [mmu core top ide mutants]`)

| Part | Bench | Runs |
|---|---|---|
| `mmu` | `tb/mmu` (the block alone against the reference model) | the vectors with 0 to 3 waits, and random traffic: 49 runs with table changes, flushes, faults, PLOAD and PTEST, function code changes |
| `core` | `tb/mmu30` (`tb_p30`: the core with its block) | the directed programs `c1 fl gw fr rc ir us` with 0 and with random waits, and `sx` |
| `top` | `tb/adapter` with `MMU=1` (the whole design) | the translation ROM in four settings (waits, bus requests, SDRAM delay), the test ROM's phases 0, 3, 7, 11 with and without waits, interrupts behind a write (`irqoff`), and the random cache test `tb_cache_rt` with three seeds (clears, a second master, writes into lines being fetched) |
| `ide` | `tb/ide` (`make rtl`) | the disk board's whole list, both card kinds |

`sx.s` (`tb/mmu30`) is new: a bus error inside the stacking of an exception taken from user state, the one place
where the core restores SR and no older program reached it. Its expected end is the processor's halt.

Random traffic seed 43 with `-p -u` is left out of `mmu`: revision 10's block alone fails it in the same clock with
the same text (a PTEST of level 0 that the bench's model expects to find an entry). It is not a difference between
the revisions; it is an open question of its own (O-502 in `docs/LOG.md`).

## Planted faults (`tb/eqv/mutants.py [name ...]`)

Each is one changed line of the new RTL, built into its own directory, and must be found:

| Name | The fault | Found by |
|---|---|---|
| `mmu_search_addr` | the address register is not loaded when a search begins | `mmu` |
| `mmu_mask_late` | the page mask's flip-flops are written a clock late | `mmu` |
| `mmu_tt_user` | a fetch bit of a transparent register ignores the function code | `mmu` |
| `core_s_write` | the supervisor copy is not written with SR | `core` (`us`) |
| `core_s_restore` | the supervisor copy is not restored with SR after an abandoned exception | `core` (`sx`) |
| `ic_hit_swapped` | the hit of the wrong address is taken | `top` |
| `ic_next_core_only` | the next line is always compared with the core's address | `top` |
| `ic_line_core_only` | the line of the fetch in work is always compared with the core's address | `top` |
| `ide_count_plain` | the count register is not stepped with the block | `ide` |
| `ide_count_blk` | the count register takes the wrong block size | `ide` |

A fault that was tried and is no fault: not loading the address register in the idle state's direct path
(`mmu_idle_addr`); the line below it loads the same value.
A second one: taking the long word inside the line (bits 3 and 2) always from the core's address. Six runs of the
translation ROM with waits, bus requests and interrupts show no difference, because the two registers hold the
page offset of the same request whenever one stands. The split of the low bits is kept all the same: that is an
observation of these lists, not a proof for every clock (O-503 in `docs/LOG.md`).
