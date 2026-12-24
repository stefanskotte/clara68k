# Third-party material

What in this repository comes from other people's work, and what was
looked at without being used. Started in session A1 (15 December 2026).
Every session that reuses a file, or facts from one, adds to this
document.

The core (`rtl/cr68020.v`, `rtl/gen/`, `tools/ucode/`) has no third-party
material: see `docs/REPORT.md` and `docs/LOG.md`.

## 1. Files copied from elsewhere

None so far.

When a file is copied, it keeps its author's header and gets a row here:
file, where it came from (repository, path, commit), author, licence,
and what was changed.

## 2. Facts and numbers taken from jbilander's Base64 gateware

Source: jbilander's `base64_gateware`, in the copy without its CPU cores
at `~/Devel/m68k-ref/base64_gateware-adapter` (its `SOURCE.txt` names
commit `dac50c8`). The owner allowed its reuse on 15 December 2026. The
copy has no licence file, and most of its files have no licence header.

**The owner's understanding of its terms** (answer to open point O-10 of
`docs/ADAPTER_SPEC.md`, 15 December 2026), in the owner's words: "it's
his design this will run on in the end, and he opened it for all". This
is recorded as the owner's understanding, not as a licence text. The
files that carry a GPL header keep their own terms (section 4), and the
rule of `CLAUDE.md` for them stands: they are not copied here without
asking the owner first.

Facts used in session A2 (all already in the table below; nothing new
was read from the copy in that session except `SOURCE.txt`): the
power-up hold of about 394 ms, the 132 clocks of 7M for the RESET
instruction, VMA asserted at E clock 1 and held half a clock of 7M past
E's fall, and DTACK 294 ns / read data 400 ns after AS as the Amiga
model's first timing.

Fact used on 24 December 2026 (branch `a7-cia`, after the first fault on
hardware), from `rtl/base64_fx68k/base64_top.sv` of the copy (its head,
note 8; the comments at its parameters `E_VMA_AT` and `VMA_HOLD`; its E
counter; the end of the VPA cycle in its bus bridge and in its
pass-through path; no source text was copied): **past E's fall it holds
not only VMA but AS, both data strobes, R/W and the write data, for half
a clock of 7M, and lets them go together.** Its author's reasons, as
that file gives them: a CIA takes a write at E's falling edge with its
select still there; the select is gated with VMA; with VMA going at the
edge at which E falls, whether the write lands is a race decided by the
board; the symptom was a CIA timer test on remade A500 boards that
counted ticks correctly and saw no interrupts, with original boards
passing. Session A2 had taken over only the VMA part. What this
repository does with it is its own (`docs/ADAPTER_SPEC.md` 4.5): the
strobes stand 3 system clocks, not half a clock of 7M, so that the
68000 manual's limits hold; R/W, the data and VMA a whole clock of 7M.
Also noted and **not** taken over: that file's E changes at the edge it
calls the rising edge of 7M; this adapter's E changes at the falling
edge, as the 68000 manual's table gives it (clock low to E).

No source text was copied. These facts were:

| Used in | Fact | From (file in the copy) |
|---|---|---|
| `syn/adapter/base64_revc.lpf` | The FPGA ball of every Base64 signal, the SDRAM, LED, SD and serial pins, and the I/O types. One ball was changed after the check against the board file (`docs/ADAPTER_SPEC.md` 2.3) | `fpga/base64_icesugarpro.lpf` |
| `docs/ADAPTER_SPEC.md` 3 | One 12x clock; 7M sampled on the falling clock edge; a 12-step counter locked to it; the phase constant's measured value | `rtl/base64_fx68k/base64_top.sv` |
| `docs/ADAPTER_SPEC.md` 4.4, 4.5, 6, 7 | Measured on hardware by its author: where DTACK is looked at; VMA asserted at E clock 1 and held half a clock past E's fall; RESET stretched to 132 clocks; power-up hold of about 394 ms; the IPL filter; the observation that the first start after power-up failed | the same |
| `docs/ADAPTER_SPEC.md` 9, 10, 11 | Manufacturer number 5194 and product numbers 13 and 14 (assigned to the Base64); the type bytes; the smaller-size fallback of the RAM board; the SDRAM layout of the memory regions; the control register's offsets, identification word and key | `rtl/base64_fx68k/fastmem_zii.v`, `rtl/base64_fx68k/turbomem_zii.v` |
| `docs/ADAPTER_SPEC.md` 12 | SDRAM address arrangement (row, bank, column); inverted SDRAM clock; CAS latency 2 at this clock on this board | `rtl/base64_fx68k/sdram_ctrl.v` |
| `rtl/adapter/b64_zorro.v`, `b64_decode.v`, `b64_sdram.v` (session A4) | The same facts as the two rows above, now in RTL: the manufacturer and product numbers, the type byte, the smaller-size fallback, the SDRAM layout of the regions, the address arrangement, the inverted clock, CAS latency 2. No source text: the modules are written from the specification, the Amiga Hardware Reference Manual and the SDRAM's datasheet; the reference's files were not opened in session A4 (only the `sdram_dqm` lines of its pin file) | as above |
| `docs/ADAPTER_ARCH.md` 8.1 | The Amiga model's first timing values: DTACK 294 ns and read data 400 ns after AS | `sim/tb_base64.sv` |

Facts used in session A6, from `rtl/base64_fx68k/turbomem_zii.v` of the
copy (read in full; it has no GPL header; no source text was copied):
that board's place in the chain behind the fast RAM board, its type
byte `$D1` and product 14 (already in the table), **the boot vector
value `$2000` with the ROM image repeated so that a byte offset and a
word offset both find it, and its author's note that this and `$0000`
were tried on hardware under Kickstart 1.3 and 3.1.4 and that the
configuration routine runs and `AddMemList` is used there**; the
register offsets `$F000` (identification `$544D`), `$F002` to `$F006`
(a flags word and two counters, which this adapter does not have) and
`$F008` (MapROM control: bit 0 load, bit 1 active, written as a word
with `$5A` in bits 15 to 8). One thing is deliberately different: in
that file both MapROM bits are cleared by a reset; here active survives
(the owner's requirement). The file's header names an emulator's
expansion code and another accelerator's design as its author's
sources. Neither was opened, fetched or searched for, and nothing is
taken from them; the facts above are used as that file states them.
The reference gateware's boot ROM image (454 bytes, no source) was not
opened: `fw/bootrom.s` is written from Commodore's documentation.

`fastmem_zii.v` credits a third project ("gottagofast") for its origin.
Only what the table lists was taken from it, and the smaller-size
fallback is the one design idea among those; the autoconfig logic of
this repository is written from the Amiga Hardware Reference Manual.

## 3. Hardware documentation

| Used for | Source | Licence |
|---|---|---|
| Pin check: every 68000 socket signal followed to its FPGA ball | jbilander/Base64, `KiCad/Base64.kicad_pcb` (Rev C), in `~/Devel/base64/repo` | CC BY-SA (hardware design; no part of it is in this repository) |
| Module pins | muselab iCESugar-Pro v1.3 schematic and README; Lattice's LFE5U-25F pin list | vendor documentation |
| `rtl/a7/`, `syn/a7/` (session A7): the oscillator on P6, the LEDs' polarity and colours, the serial pins; the autoconfig header J2 and R5 | the same schematic and README; the Rev C board file; jbilander's README in the gateware copy (the jumper on J2) | as above |
| `docs/ADAPTER_SPEC.md` 7.1 and 15.1 (session A7, part 2): the USB 5 V net, the two serial pads not on the carrier connector, no resistors on the switch enables | the same schematic; the Rev C board file | as above |
| Parts | Datasheets: IS42S16160J (ISSI), SN74CBTD3861 (TI), ICS570B (Renesas/IDT), ECP5 family data sheet and technical notes (Lattice) | vendor documentation |
| The bus | MC68000 User's Manual (Motorola/NXP M68000UM) | vendor documentation |
| The Amiga | Amiga Hardware Reference Manual, 3rd edition; A500/A2000 Technical Reference Manual (Commodore) | Commodore documentation |

All of these are under `~/Devel/m68k-docs/adapter/`, outside the
repository. No text or figure from them is in the repository; behaviour
is described in this project's own words and tables.

## 4. Looked at, not used

Read to learn how the board behaves, as `CLAUDE.md` allows. Nothing from
these is in the repository.

| File in the copy | Licence or origin | Note |
|---|---|---|
| `rtl/sdram.sv` | GPL v3 or later (header names another project's lineage) | A second SDRAM controller, not the one the Base64 build uses. A helper read it to report its licence and what it is; nothing was taken |
| `rtl/base64_fx68k/sdcard.v`, `fifo.v`, `shifter.v`, `rx_cpu_buf.v`, `tx_cpu_buf.v` | GPL-2.0-only, copyright Niklas Ekström | The SD card subsystem. Needed only for the later SD stage: open point O-3 |
| `rtl/base64_fx68k/autoconfig_zii.v`, `sd_subsystem.v` | no licence header; adapted from another accelerator's gateware, by their own comments | Not used |
| `rtl/base64_fx68k/sfsd.mem` | no licence; a driver ROM image from that other project | Not used |
| `rtl/base64_fx68k/turbomem.mem` | no licence, no source | Not used; this project writes its own boot ROM |
| `fw/libsoc/minfat.c`, the jtag capture files | GPL v3 or later | Not used |
| `rtl/autoconfig/autoconfig.v` | header says it is another Amiga project's autoconfig logic | **A helper read its first 71 lines before stopping.** That project is on the forbidden list. Nothing from it was reported in detail or used; the autoconfig of this repository is specified from the Hardware Reference Manual. Recorded in `docs/LOG.md` |

## 4a. lide.rom (row A12): used, but not in this repository

`lide.rom` of LIV2's lide.device, Release-40.12 (GPL-2.0-only; 32,768 bytes, SHA-256
`e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37`), is the driver ROM of the IDE board
(`docs/IDE_SPEC.md`). By the owner's decision of 21 December 2026 it was disassembled to learn what it asks of
the hardware (notes in our own words: `docs/STUDY_IDE.md` section 8) and it is built into the flash image
behind the bitstream, unchanged. **No byte of it and no listing of it is in this repository**: the build step
(`tools/ide/mkflash.py`) and the run in `tb/ide/` take the file by path and check its digest. What goes with an
image that is passed on: `docs/IDE_SPEC.md` section 10. lide.device's source code and RIPPLE-IDE's CPLD source
were not read.

Decided by the owner on 21 December 2026 (O-67 to O-69): the file stays out of this repository; and an image
with it in it is passed on together with the licence's text (`COPYING`), the notice, and **the complete source
of that release as its author's archive, unopened**: `lide.device-Release-40.12.tar.gz`, 121,583 bytes, SHA-256
`5c66a7195d5061afa4657a9ebc234aebe258c38a5d84f2225b66b731451f8baf`, kept under
`~/Devel/m68k-docs/ide/lide-src-40.12/`. This project copies that archive as a file and checks its digest;
**it is not extracted, listed or read.** The first folder made so is `a7/a7_0c_flash` of the bitstream folders
(bench test 0c).

## 5. Not opened

These were in the copy although they should not have been (open point
O-11): `sim/TG68KdotC_Kernel.v` and `sim/tg68.v` (a 68k CPU core),
`rtl/tg68wrapper.sv`, `rtl/cpu_pkg.sv`, `rtl/cpu_probe.sv` (CPU glue).
No session opened them. **They were removed from the copy on 15 December
2026**, together with `rtl/autoconfig/autoconfig.v` (section 4); the
copy's `SOURCE.txt` lists what was removed.

## 6. Test oracles

Musashi (MIT) and WinUAE's cputest data (GPL) are used as black boxes
for the core: `tests/README.md` and `tests/WINUAE.md`. Neither is part
of the adapter.
