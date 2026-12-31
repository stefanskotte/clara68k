# tb/softice: the benches of the build for the SoftIce module

Session SI1 (row A31 of `docs/PLAN.md`); the design is described in `docs/SOFTICE.md`.

**No SoftIce board exists.** Everything here is simulation. The model of the memory is written from the
IS42S32160F's data sheet, and the delays of the board are estimates.

| File | What it is |
|---|---|
| `sdram32_model.h` | The model of the 32-bit SDRAM: 4 banks, 8,192 rows, 512 columns, four byte masks, bursts of one, CAS latency 2 or 3. It checks every time of the data sheet (the table in `docs/SOFTICE.md` 3.2), the power-up sequence, the refresh rate, and that data are taken while they are valid, with the loop delay as a parameter (`sdd=`). `pin_fault` plants a fault of a board (1 to 7) |
| `tb_sd32.cpp` | The controller alone against the model: the latency table, directed writes across refreshes, reads behind writes, random traffic against a reference memory, the longest gap between refreshes |
| `sd32.sh` | Builds that bench at every speed and read edge and runs its list: good runs inside each read window, runs outside the window that must fail, every planted fault of the controller (`fault[9:0]`) and of the board (`pin_fault`), each of which must fail |
| `whole.sh` | In the whole design: the test ROM at the two ends of the delay estimate, the board's faults and the controller's faults (must fail), and the flash with a wrong, damaged, misplaced or missing ROM (no disk board, the machine starts) |
| `forms.py` | The forms of the memory's read measured in clocks on the profiler's loads (`docs/SOFTICE.md` 3.5) |
| `loads/` | Four loads for the memory: read, write and copy of fast RAM, and code larger than the instruction cache |
| `softice.mk` | Included by `tb/Makefile`: `si-loads`, `si-forms` |

The whole design with the SoftIce memory is every list of `tb/Makefile` with `SI=1`, in build directories of
their own (`build/adapter030si` and so on):

```
make -C tb MMU=1 SI=1 adapter        # the adapter's list
make -C tb MMU=1 SI=1 ide            # the disk's lists
make -C tb MMU=1 SI=1 fast FAST=22   # the list of a test speed
sh tb/softice/sd32.sh                # the controller alone
sh tb/softice/whole.sh               # what is only this build's
```

Without `SI=1` nothing of this directory is part of any build or list.
