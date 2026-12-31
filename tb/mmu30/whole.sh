#!/bin/sh
# tb/mmu30/whole.sh: the two probes of the owner's chip, and tb/mmu30/lf.s, on the WHOLE design (b64_top with its
# caches and the SDRAM, the bench of tb/adapter), with the probes' images where a board had them (session T1).
#
#   sh tb/mmu30/whole.sh [build] [lf] [p1] [p2]          (default: build lf p1 p2)     from the repository root
#
# Why: the owner's board (26 December 2026) gave nine frames of data faults with the rerun bits RB, or RC and RB,
# set where the chip and the bench of core and block have them clear (docs/LOG.md, session T1).  The bench of core
# and block answers a fetch in the next clock; on the board the probe's slot lies in the last long word of a line
# of the instruction cache, the words behind it need a second line from the SDRAM, and a fault that is decided at
# once is taken first.  Here the probes run behind the same stand-in for the operating system (tb/mmu30/shim.s,
# WHOLE=1), linked so that the probe's slot lies where the board had it (P1BASE, P2BASE: where the image's
# addresses of the board's text count from, tools/mmu/board_compare.py prints it), with
# their tables at $08040000 as on the board.  The text is compared with the chip's by tools/mmu/board_compare.py,
# as a board's is, and with the board's own lines (tests/mmu/board/).
#   build  the bench (build/whole/tb_adapter), the 68030 with its MMU block, rtl/ as it is
#   lf     tb/mmu30/lf.s at three phases of the Amiga's clock: must pass; its text is kept in build/whole/lf.N.txt
#   p1 p2  the probes (5,587 and 7,415 million clocks since C1, see below: about five and six and a half hours on a
#          core of its own; 2,383 and 3,277 million before), then each text
#          against the chip's file and against the board's own
# Since session C1 (28 December 2026) CACR switches the caches, and both probes write $0808 to it at their start:
# here, and on a board with a build from then on, the probes run with both caches off (5,587 and 7,415 million
# clocks: about twice the time).  Which frames have the rerun bits depends on how fast the words behind an
# instruction come, so they are other cases than the owner's board had on 26 December 2026 with its caches on:
# tb/mmu30/rerun1.off.txt and rerun2.off.txt name them, and the text is compared with the board's file with those
# bits taken out of both (cmp_chip.py -b).  The board's files and its lists (tests/mmu/board/) are as they were.
# PKEEP=1: the probes are not run again; the texts of the last run (build/whole/probe*/out.txt) are judged.
# P1BASE, P2BASE: another place for an image (default: the owner's board's, $08016F30 and $08015F98).
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
W=build/whole
# (SI1) SI=1: the design as it is built for the SoftIce module (the memory with 32 data lines, rtl/softice/b64_sdram32.v,
# and its model), in a build directory of its own.  No such board exists; the board's own lines are the present module's.
SIF=; SIS=
if [ -n "$SI" ]; then W=${W}_si; SIF='+define+B64_SD32 +define+B64_SOFTICE -CFLAGS -DTB_SD32'; SIS=rtl/softice/b64_sdram32.v; fi
mkdir -p $W
P1BASE=${P1BASE:-08016F30}; P2BASE=${P2BASE:-08015F98}
WHAT=${*:-build lf p1 p2}
R=${WHOLE_RTL:-rtl}
BRD=tests/mmu/board/owner_a500
bad=0
for a in $WHAT; do case $a in
build)
  nice verilator --cc --exe --build -j 3 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-PINMISSING \
    -I$R --pins-inout-enables --public-flat-rw -CFLAGS "-O2 -std=c++17 -I$PWD/tb/adapter" +define+CR68030 \
    -CFLAGS "-DTB_MMU" -GPWRUP_BIT=10 -GDBG_BAUD=8 -GDBG_SEC=400000 --top-module b64_top \
    $R/mmu/cr_mmu.v $R/mmu/cr030_mmu.v $R/cr68020.v $R/adapter/b64_grid.v $R/adapter/b64_clk.v \
    $R/adapter/b64_reset.v $R/adapter/b64_decode.v $R/adapter/b64_sdram.v $R/adapter/b64_zorro.v \
    $R/adapter/b64_ctl.v $R/adapter/b64_bus.v $R/adapter/b64_dcache.v $R/adapter/b64_icache.v \
    $R/adapter/b64_ports.v $R/a7/a7_uart_tx.v $R/adapter/b64_dbg.v $R/adapter/b64_top.v $SIF $SIS \
    tb/adapter/ecp5_sim.v tb/adapter/pll_sim.v tb/adapter/tb_adapter.cpp --Mdir $W/obj -o ../tb_adapter \
    > $W/build.log 2>&1 || { echo "ERROR the bench does not build"; tail -5 $W/build.log; exit 2; } ;;
lf)
  m68k-elf-as -m68030 --defsym WHOLE=1 tb/mmu30/lf.s -o $W/lf.o || exit 2
  m68k-elf-ld -Ttext 0x08000000 -e vec $W/lf.o -o $W/lf.elf 2>/dev/null || exit 2
  m68k-elf-objcopy -O binary $W/lf.elf $W/lf.bin || exit 2
  for ph in 0 3 7; do
    ( nice $W/tb_adapter $W/lf.bin phase=$ph max=400000000 dbg=0 > $W/lf.$ph.txt 2> $W/lf.$ph.err; echo $? > $W/lf.$ph.st ) &
    [ -z "$WSEQ" ] || wait       # (SI1) WSEQ=1: one run at a time (a shared machine)
  done
  wait
  for ph in 0 3 7; do
    if [ "$(cat $W/lf.$ph.st)" = 0 ] && grep -q '^RB=' $W/lf.$ph.txt; then echo "pass  lf on the whole design, phase $ph: $(grep '^RB=' $W/lf.$ph.txt)"
    else echo "FAIL  lf on the whole design, phase $ph: $(grep -o 'reports code [0-9]*' $W/lf.$ph.err)"; bad=1; fi
  done ;;
p1|p2)
  n=${a#p}; d=probe; b=$P1BASE; [ $n = 2 ] && { d=probe2; b=$P2BASE; }
  CF="-m68020 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -w"
  mkdir -p $W/$d
  m68k-elf-as -m68030 --defsym WHOLE=1 tb/mmu30/shim.s -o $W/$d/shim.o || exit 2
  m68k-elf-as -m68030 tools/mmu/$d/harness.s -o $W/$d/harness.o || exit 2
  m68k-elf-gcc $CF -c tools/mmu/$d/main.c -o $W/$d/main.o || exit 2
  # The probe's slot (in its .bss, which AmigaOS loads as a piece of its own) goes where the board had it: the
  # board's text names addresses in that piece (after A1=$), which tools/mmu/board_compare.py turns into
  # distances from $b; the bench of core and block has the slot at the distance its own link gives
  # (build/p30/$d/p.elf, from tb/mmu30/build.sh).  The program itself lies in front of that piece, its start
  # where the board's line `program at` has it ($b + $610 for the first probe, + 8 for the second).
  [ -f build/p30/$d/p.elf ] || { echo "ERROR run tb/mmu30/build.sh first"; exit 2; }
  so=$(m68k-elf-nm build/p30/$d/p.elf | awk '$3 == "slot" { print $1 }')
  bo=$(m68k-elf-nm build/p30/$d/p.elf | awk '$3 == "__bss_start" { print $1 }')
  po=610; [ $n = 2 ] && po=8
  lds() { printf 'SECTIONS { . = 0x%X; .text : { *(.text*) } .rodata : { *(.rodata*) } .data : { *(.data*) } _edata = .;\n . = 0x%X; __bss_start = .; .bss : { *(.bss*) *(COMMON) } _end = .; }\n' $1 $2 > $W/$d/p.ld
          m68k-elf-ld -T $W/$d/p.ld -e shim_vec $W/$d/shim.o $W/$d/harness.o $W/$d/main.o -o $W/$d/p.elf 2>/dev/null || exit 2; }
  want=$(printf '%08x' $((0x$b + 0x$so)))
  lds $((0x$b)) $((0x$b + 0x$bo))                       # first anywhere, then each piece moved by what is missing
  st=$(m68k-elf-nm $W/$d/p.elf | awk '$3 == "_start" { print $1 }')
  s=$(m68k-elf-nm $W/$d/p.elf | awk '$3 == "slot" { print $1 }')
  lds $((0x$b + 0x$b + 0x$po - 0x$st)) $((0x$b + 0x$bo + 0x$want - 0x$s))
  s=$(m68k-elf-nm $W/$d/p.elf | awk '$3 == "slot" { print $1 }')
  [ "$s" = "$want" ] || { echo "ERROR probe $n: the slot is at $s, not at $want"; exit 2; }
  m68k-elf-nm $W/$d/p.elf | awk '$3 == "_edata" { e = $1 } $3 == "__bss_start" { b = $1 } END { if (e > b) exit 1 }' || { echo "ERROR probe $n: the program runs into its .bss"; exit 2; }
  echo "probe $n: the slot at $want, the program at $(m68k-elf-nm $W/$d/p.elf | awk '$3 == "_start" { print $1 }'); the image's addresses count from $b"
  m68k-elf-objcopy -O binary $W/$d/p.elf $W/$d/p.bin || exit 2
  # the text of the run before is kept (out.prev.txt): a run is two hours
  [ -n "$PKEEP" ] || { [ -s $W/$d/out.txt ] && mv $W/$d/out.txt $W/$d/out.prev.txt; }
  [ -n "$PKEEP" ] ||
  ( nice $W/tb_adapter $W/$d/p.bin phase=${PHASE:-0} max=${PMAX:-12000000000} dbg=0 > $W/$d/out.txt 2> $W/$d/err.txt; echo $? > $W/$d/st ) & ;;
esac; done
wait
for a in $WHAT; do case $a in
p1|p2)
  n=${a#p}; d=probe; b=$P1BASE; [ $n = 2 ] && { d=probe2; b=$P2BASE; }
  if [ "$(cat $W/$d/st)" = 0 ] && grep -q '^END' $W/$d/out.txt; then echo "pass  probe $n ran to END on the whole design ($(grep -o ': [0-9]* clocks' $W/$d/err.txt | head -1))"
  else echo "FAIL  probe $n on the whole design: $(tail -2 $W/$d/err.txt | cut -c1-200)"; bad=1; fi
  # against the chip, as a board's file is compared, with the rerun bits in exactly the cases of the list (the
  # caches off, see the head of this file)
  f=mmuprobe.txt; g=XSATF; [ $n = 2 ] && { f=mmuprobe2.txt; g=QRF; }
  if [ "$b" = "$([ $n = 1 ] && echo 08016F30 || echo 08015F98)" ]; then l="--rerun-list tb/mmu30/rerun$n.off.txt"; else l=""; fi
  r=$(python3 tools/mmu/board_compare.py $W/$d/out.txt --image-base $b $l | tail -2)
  case "$r" in *PASS:*) echo "pass  probe $n on the whole design against the chip: $(echo "$r" | tail -1 | sed 's/PASS: //'); rerun bits in $(echo "$r" | head -1 | sed 's/.*explained: //')" ;;
               *) echo "FAIL  probe $n on the whole design against the chip:"; python3 tools/mmu/board_compare.py $W/$d/out.txt --image-base $b $l | tail -12 | cut -c1-300; bad=1 ;; esac
  # and against the board's own file, case by case and character by character apart from the rerun bits (-b; only
  # at the board's place)
  if [ -n "$l" ]; then
    # (R00, "the MMU registers as found", is the machine's state before the probe starts: the board's registers
    # held what earlier software left, the bench's are 0.  It is the one line that may differ, and only it.)
    r=$(python3 tb/mmu30/cmp_chip.py $W/$d/out.txt $BRD/$f -g $g -d -b | tail -1)
    dl=$(python3 tb/mmu30/cmp_chip.py $W/$d/out.txt $BRD/$f -g $g -d -b | grep '^DIFFERS' | tr '\n' ' ')
    case "$r" in *", 0 explained, "*) ;; *) dl="$dl (explained cases)" ;; esac
    case "$dl" in ""|"DIFFERS R00 ") echo "pass  probe $n on the whole design against the board's file: $(echo "$r" | sed 's/^[A-Z]*: //; s/the chip/the board/')${dl:+ (R00, the registers as found)}" ;;
                 *) echo "FAIL  probe $n on the whole design against the board's file: $r"; python3 tb/mmu30/cmp_chip.py $W/$d/out.txt $BRD/$f -g $g -d -b | head -12 | cut -c1-300; bad=1 ;; esac
  fi ;;
esac; done
exit $bad
