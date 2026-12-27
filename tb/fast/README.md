# tb/fast: the benches of the test speeds 16x, 20x and 22x of 7M (session F1)

What the speeds are and why they are outside the design rule: `docs/ADAPTER_SPEC.md` 3.2 and 12.5.
Everything here is built with the define `B64_FAST`; without it the design is the 12x (and 14x) one of
before, and `b64_top.v` refuses a speed above 14x.

| Command (from the repository root) | What it does |
|---|---|
| `tb/fast/same12.sh` | Proves with Yosys that every module of `rtl/adapter` that the session changed is, with the parameters of a 12x build, the same machine as at commit b63066e: every output and every register's next value equal in every clock. Three cases must differ (one of 16x's waits, the clock behind a write, 16x's look at DTACK). |
| `syn/fast/same12net.sh selftest` | Synthesises the four 12x files of `syn/carol/build.sh` before and after and compares the netlists without looking at names (`syn/fast/isonet.py`). The self-test compares the 68030's netlist with the 68020's, which must differ. |
| `make -C tb fastmem` | The memory test file of each speed (`rtl/fast/fast_sdram.v`) with the SDRAM model: the loop delay across each read edge's window and beyond both ends, a stuck data line, a wrong bit, a PLL that never locks, the file's own constants with the serial rate measured in nanoseconds. `tb/fast/mem.sh`, `tb/fast/tb_fastmem.cpp`. `ONLY=text` runs the cases whose name has that text. |
| `make -C tb MMU=1 fast` | The whole design at each speed (`FAST="16 20 22"`): `tb/fast/fast.mk` builds the variants, `tb/fast/run.sh` writes the run lists and hands them to the adapter's own engine (`tb/adapter/run.sh`). Without `MMU=1`: the 68020. `ONLY=text` as above. |

The SDRAM model (`tb/adapter/sdram_model.h`) checks the device's limits in nanoseconds on every command, at
whatever period the bench runs: tRCD, tRP, tRC, tRAS, tRRD, tDPL, the refresh interval, the mode register,
and since this session the clock's period against the CAS latency that was set (6 ns at latency 3, 10 ns at
latency 2). Read data are driven 5.4 ns after the SDRAM's clock edge and held 2.5 ns after the next, and
are random outside that, so a read taken at the wrong edge or clock shows as wrong data.

The fault inputs of this session (`fault3=` of the bench, `tb_fault3` of `b64_top.v`, only in a build with
`B64_FAULTS`), each of which breaks one constant by one clock and must be noticed:

| `fault3=` | What it breaks | Noticed by |
|---|---|---|
| 1 | activate to read or write a clock short (`T_RCD`) | the SDRAM model, tRCD |
| 2 | refresh to the next command a clock short (`T_RC`) | the SDRAM model, tRC |
| 4 | no clock more behind a write (`T_WRX`; 22x) | the SDRAM model, tRAS |
| 8 | the late read data taken a clock early (`RD_EDGE` 2; 22x) | wrong data: the test ROM |
| 16 | the flash's clock at twice the speed | the flash model's answer comes too late for the look |
| 32 | the card's clock at twice the speed after the start-up | the card model: over 25 MHz |
| 64 | the card's start-up at full speed | the card model: over 400 kHz |
