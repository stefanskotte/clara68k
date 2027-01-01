#!/bin/sh
# The whole design with the IDE board (row A12), from the repository root: make -C tb ide-top
#   sh tb/ide/top.sh            the runs below; "N of N runs pass" and status 0 if all do
#   sh tb/ide/top.sh mutants    runs with one fault bit each (the build with B64_FAULTS): every one must fail
#
# 1. Compatibility.  The build with the board, its flash empty and its socket empty, runs the adapter's test ROM
#    and the profiler's loads; the console must be tb/adapter/rom/rom.exp and the clocks (of the whole run and
#    of the timed pass) must be those of the build without the board, to the clock.  The loads run once more
#    with the ROM in the flash and a card in the socket: the board is then in the chain and nobody uses it.
#    The power-up hold is then longer (the ROM is fetched: 1,056,288 clocks).  The build without the board waits
#    at its 87th bus cycle until the SDRAM is ready, so from there its time is fixed against power-up, and the
#    build with the board never waits there: the program of the run with the board is 1,055,700 clocks later
#    (1,056,288 until session R1, 28 December 2026: the first 87 cycles then had a clock of 7M between two
#    accesses, 49 in all).  The SDRAM's refresh timer runs free from power-up with a period of 640 clocks, so the
#    refreshes fall 340 clocks (1,055,700 mod 640) differently against the program, and an access that meets
#    one waits differently: the FP load's timed pass takes 60,413 clocks and not 60,411.  The reference is
#    therefore the build without the board with its refresh timer started at 340 (the bench's refph=340):
#    against that run the timed pass must be the same to the clock, and the whole run exactly 1,055,700 clocks
#    longer.
# 2. The acceptance program (tb/ide/fw/idetest.c) with lide.rom in the flash model and a card of 8,192 sectors:
#    three kinds of card, the card's and the flash's data 0, 1 and 2 clocks late, with and without the FPU,
#    with waits on the Amiga bus; once from a whole flash image as tools/ide/mkflash.py makes it.  Then no
#    card, and no ROM in the flash.
# lide.rom is not in this repository (docs/IDE_SPEC.md section 10): without the file the runs that need it are
# skipped and the script says so.
A=${ADIR:-build/adapter}
case $A in build/adapter) O=build/ide/top ;; *) O=$A/idetop ;; esac
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
SHA=e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
mkdir -p $O
# (SI1) The build for the SoftIce module (a directory that ends in "si"; docs/SOFTICE.md section 4): the ROM lies
# at $180000 with its letters and check word behind it and is read with the plain read command, so the fetch
# is 1,055,940 clocks and not 1,055,700 (measured by tb/softice/late.sh: 240 clocks more, 20 clocks of 7M, for
# the eight bytes behind the ROM less the dummy byte the plain read command does not have), and the flash image is
# tools/softice/mkimage.py's.  NO SOFTICE BOARD EXISTS.
LATE=1055700; SI=
case $A in *si) SI=1; LATE=${LATE_SI:-1055940} ;; esac
RPH=$((LATE % 640))
# The two runs with wrong bits in written blocks (a_card_bad_writes, a_card_bad_writes2) stand on the card model's
# random numbers: the fast clock is lost when a block fails twice in a row, so with one block in 20 flipped a
# run of 500 written sectors keeps the fast clock about one time in four, and which time depends on the seed and
# on every moment at which the model draws a number.  The seed is one with which the run shows what it is for:
# 9 on the present module's build; on the SoftIce build, whose moments differ, 8 (20 blocks refused, each sent
# again at the fast clock, no fall-back; seeds 1 to 7 and 9 lose the fast clock after 7 to 31 refusals, which
# is the rule too) and 1 for the run with every second block flipped (9 flips the first two).
SW20=9; SW2=9; [ -z "$SI" ] || { SW20=8; SW2=1; }
have=1
if [ ! -f "$LIDE" ]; then have=0; echo "SKIPPED: no file $LIDE; the runs with lide.rom are left out";
elif [ "$(shasum -a 256 < "$LIDE" | cut -d' ' -f1)" != "$SHA" ]; then echo "FAIL: $LIDE is not Release-40.12"; exit 1; fi
: > $O/results.txt

# run NAME BINARY ROM ARGS...: the bench's output to $O/NAME.err, the console to $O/NAME.out
# With TBJ=N in the environment at most N runs go at once (go waits for a free place); without it all of a group do.
# TBJ=auto: one run at a time while the machine's load is 7 or more, three below that (the rule of a shared machine)
go() { while [ -n "$TBJ" ]; do
         m=$TBJ; [ "$TBJ" != auto ] || { if [ "$(sysctl -n vm.loadavg | awk '{ print int($2) }')" -ge 7 ]; then m=1; else m=3; fi; }
         [ "$(jobs -pr | wc -l)" -ge "$m" ] || break; sleep 3
       done; }
run() { n=$1; b=$2; r=$3; shift 3; $A/$b $A/$r "$@" > $O/$n.out 2> $O/$n.err; echo $? > $O/$n.rc; }
# the clocks of a run: the whole run's, and the timed pass's
clk() { grep -E '^bench c from|^phase [0-9]+, waits' $O/$1.err | sed -e 's/; cycles.*//' ; }
res() { echo "$1  $2" >> $O/results.txt; }
whole() { grep -E '^phase [0-9]+, waits' $O/$1.err | sed -e 's/; cycles.*//' -e 's/.*: \([0-9]*\) clocks$/\1/'; }

if [ "$1" = mutants ]; then
  # fault2: bit 18 the board is offered without the ROM's marks, 19 one half of each word of the ROM,
  # 1 the data bytes swapped, 16 the card's busy time not waited for, 20 the card's status not read after a
  # write, 21 what it says not looked at, 22 an error reported after every write, 23 the board's inputs not
  # behind registers (an access is answered a clock sooner, which the bench's count of clocks must notice);
  # the ROM until the first write to a register (specification 2): 25 it is never shown at the registers'
  # addresses (the board as it was until 26 December 2026: lide.rom's loader finds no driver), 26 a write does
  # not end it, 27 RESET does not bring it back; the held read of the status (specification 2, revision 7): 28 no
  # read is held (the board until revision 6), 29 a hold has no end but BSY's, 30 a held read answers with the
  # status of its first step, 31 every read of the task file is held while BSY is set
  go; run m18 tb_adapter_ideflt ide_2.bin fault2=262144 &
  if [ $have = 1 ]; then
    go; run m19 tb_adapter_ideflt ide_1.bin lide=$LIDE fault2=524288 &
    go; run m1  tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=2 max=60e6 &
    go; run m16 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=65536 max=120e6 &
    go; run m20 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=1048576 max=400e6 &
    go; run m21 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=2097152 max=400e6 &
    go; run m22 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=4194304 max=400e6 &
    go; run m23 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=8388608 max=400e6 &
    go; run m25 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=33554432 max=400e6 &
    go; run m26 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=67108864 max=400e6 &
    go; run m27 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault2=134217728 max=400e6 &
    go; run m28 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 heldchk=1 fault2=268435456 max=400e6 &
    go; run m29 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 heldchk=1 fault2=536870912 max=400e6 &
    go; run m30 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 heldchk=1 fault2=1073741824 max=400e6 &
    go; run m31 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 heldchk=1 fault2=2147483648 max=400e6 &
    # (D2) fault4: the card's clock and check sums (b64_sdspi.v's fault 8 to 13 are bits 6 and 20 to 24), the ring
    # (b64_ide.v's fault_r 2 is bit 27) and the green light (bits 8 and 7: 1 for ever, 2 two flashes, 3 lit at the
    # end).  38 the start-up at full speed (the card's rules); 39 a block's check sum is not looked at, with wrong
    # bits on the lines in every 20th block read; 40 no second try at the slow clock, with the same lines; 41 a
    # sector is sent with $FFFF for its check sum; 42 a row one too short is enough, with a card that has such a
    # row; 43 the first point of the row is taken; 34 DRQ a sector early
    go; run m38 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardcheck=1 fault4=64 max=400e6 &
    go; run m39 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardfliprd=20 fault4=1048576 max=400e6 &
    go; run m40 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardfliprd=20 fault4=4194304 max=400e6 &
    go; run m41 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault4=8388608 max=400e6 &
    go; run m42 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 carddly=0.5,14.7 wantfastrd=0 fault4=16777216 max=400e6 &
    go; run m43 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 wantpt=1 fault4=2097152 max=400e6 &
    go; run m34 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault4=134217728 max=400e6 &
    # (writes at the fast clock) 44: no second try at the slow clock (bit 40's fault) with wrong bits on the lines
    # in every 20th block written
    go; run m44 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardflipwr=2 fault4=4194304 max=900e6 &
    go; run mg1 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault4=128 max=400e6 &
    go; run mg2 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault4=256 max=400e6 &
    go; run mg3 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 fault4=384 max=400e6 &
    # (S4, revision 12) the card's own mode, b64_sdc.v's fault 14 to 17 (bits 9 to 12 of fault4): 9 the own mode is
    # not tried; 10 four lines are kept though their check failed, with a card that has a data line stuck (the ways
    # back still end on one line with right data, so the run also asks for the fast clock, which the fault costs);
    # 11 the card's word on a written block is not looked at, with wrong bits in every second block written at the
    # fast clock (wrong bits at ANY clock end in the card's error at the last step of the ways back, as they
    # must, so that is no run to judge a fault against); 12 the check
    # sums of data lines 1 to 3 are not looked at, with wrong bits on line 2 in every 20th block read.  (The three
    # faults of reading ahead, b64_ide.v's fault_a, need reads that follow on or a write in between, which the
    # acceptance program does not make in the right order: they are the unit bench's, make -C tb/ide SD4=1
    # sd4-mutants.)
    go; run m9  tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 wantmode=own4 fault4=512 max=400e6 &
    go; run m10 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardw4=2 cardbadline=3 wantmode=own1 wantfastrd=1 fault4=1024 max=600e6 &
    go; run m11 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardflipwr=2 fault4=2048 max=900e6 &
    go; run m12 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardfliprd=20 cardflipall=1 cardflipline=2 fault4=4096 max=600e6 &
    go; run m0s tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardw4=2 cardbadline=3 wantmode=own1 wantfastrd=1 max=600e6 &
    go; run m0l tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardfliprd=20 cardflipall=1 cardflipline=2 wantmode=own1 max=900e6 &
    # ... and the runs that the faults are judged against must pass without them
    go; run m0f tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardfliprd=2 wantfb=1 max=900e6 &
    go; run m0w tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardflipwr=2 wantfb=1 wantfastwr=1 max=900e6 &
    go; run m0r tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 carddly=0.5,14.7 wantfastrd=0 max=400e6 &
    go; run m0  tb_adapter_ideflt ide_1.bin lide=$LIDE &
    go; run m00 tb_adapter_ideflt ide_0.bin lide=$LIDE card=8192 cardcheck=1 heldchk=1 max=400e6 &
  fi
  wait
  k=0; t=0
  for n in m18 m19 m1 m16 m20 m21 m22 m23 m25 m26 m27 m28 m29 m30 m31 m34 m38 m39 m40 m41 m42 m43 m44 m9 m10 m11 m12 mg1 mg2 mg3; do
    [ -f $O/$n.rc ] || continue
    t=$((t + 1))
    if [ "$(cat $O/$n.rc)" != 0 ]; then k=$((k + 1)); echo "fault bit ${n#m}: found ($(grep -m1 -E '^FAIL|CHECK' $O/$n.err $O/$n.out | cut -d: -f2- | cut -c1-90))"; else echo "fault bit ${n#m}: MISSED"; fi
  done
  # (and the same build with no fault set must pass)
  if [ -f $O/m0.rc ]; then t=$((t + 1)); if [ "$(cat $O/m0.rc)" = 0 ]; then k=$((k + 1)); echo "no fault bit: passes"; else echo "no fault bit: FAILS"; fi; fi
  if [ -f $O/m00.rc ]; then t=$((t + 1)); if [ "$(cat $O/m00.rc)" = 0 ]; then k=$((k + 1)); echo "no fault bit, with a card: passes"; else echo "no fault bit, with a card: FAILS"; fi; fi
  if [ -f $O/m0f.rc ]; then t=$((t + 1)); if [ "$(cat $O/m0f.rc)" = 0 ]; then k=$((k + 1)); echo "no fault bit, wrong bits on the lines in every second block read: passes"; else echo "no fault bit, wrong bits on the lines: FAILS"; fi; fi
  if [ -f $O/m0w.rc ]; then t=$((t + 1)); if [ "$(cat $O/m0w.rc)" = 0 ]; then k=$((k + 1)); echo "no fault bit, wrong bits on the lines in every second block written: passes"; else echo "no fault bit, wrong bits on the lines in written blocks: FAILS"; fi; fi
  if [ -f $O/m0r.rc ]; then t=$((t + 1)); if [ "$(cat $O/m0r.rc)" = 0 ]; then k=$((k + 1)); echo "no fault bit, a card whose row of right points is one too short: passes"; else echo "no fault bit, a short row: FAILS"; fi; fi
  for x in "m0s:a card with a data line stuck" "m0l:wrong bits on data line 2 in every 20th block read, at any clock"; do
    n=${x%%:*}; [ -f $O/$n.rc ] || continue
    t=$((t + 1)); if [ "$(cat $O/$n.rc)" = 0 ]; then k=$((k + 1)); echo "no fault bit, ${x#*:}: passes"; else echo "no fault bit, ${x#*:}: FAILS"; fi
  done
  echo "$k of $t runs of the whole design with fault bits as they must be"
  [ $k = $t ]; exit
fi

# ---- 1. compatibility
go; run c_rom_ref tb_adapter     rom.bin &
go; run c_rom_ide tb_adapter_ide rom.bin &
go; run c_rom_ref7 tb_adapter     rom.bin phase=7 waits=3 seed=9 &
go; run c_rom_ide7 tb_adapter_ide rom.bin phase=7 waits=3 seed=9 &
for l in bench_c cc copy os; do
  go; run p_${l}_ref tb_adapter     prof_$l.bin &
  go; run p_${l}_ide tb_adapter_ide prof_$l.bin &
  [ $have = 1 ] && { go; run p_${l}_brd tb_adapter_ide prof_$l.bin lide=$LIDE card=8192 & }
  [ $have = 1 ] && { go; run p_${l}_rph tb_adapter    prof_$l.bin refph=$RPH & }
done
go; run p_fp_ref tb_adapter_fpu    prof_fp.bin &
go; run p_fp_ide tb_adapter_idefpu prof_fp.bin &
[ $have = 1 ] && { go; run p_fp_brd tb_adapter_idefpu prof_fp.bin lide=$LIDE card=8192 cardkind=1 & }
[ $have = 1 ] && { go; run p_fp_rph tb_adapter_fpu prof_fp.bin refph=$RPH & }
wait
# ---- 2. the acceptance program
if [ $have = 1 ]; then
  printf 'not a bitstream: the bench does not load it\n' > $O/fake.bit
  if [ -n "$SI" ]; then
    printf 'not a bitstream: the bench does not load it \342\000\000\000\001\021\040\103\n' > $O/fake.bit
    python3 -I tools/softice/mkimage.py --bit $O/fake.bit --rom "$LIDE" -o $O/flash.img > $O/mkflash.txt 2>&1 || { echo "FAIL: mkimage.py"; cat $O/mkflash.txt; exit 1; }
  else
  python3 -I tools/ide/mkflash.py --bit $O/fake.bit --rom "$LIDE" -o $O/flash.img > $O/mkflash.txt 2>&1 || { echo "FAIL: mkflash.py"; cat $O/mkflash.txt; exit 1; }
  fi
  go; run a_card_blocks      tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 heldchk=1 max=400e6 &
  go; run a_card_bytes_image tb_adapter_ide    ide_0.bin flashimg=$O/flash.img card=8192 cardkind=1 spid=0 cardcheck=1 heldchk=1 phase=5 waits=2 seed=3 max=400e6 &
  go; run a_card_v1_fpu      tb_adapter_idefpu ide_0.bin lide=$LIDE card=8192 cardkind=2 spid=2 cardcheck=1 heldchk=1 phase=9 seed=4 max=400e6 &
  # (D1) cards that are slow as real ones are: before a block and busy after a written one; irregular; and a second
  # bus master that asks for the bus at random, which must get it during held reads too
  go; run a_card_slow        tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 heldchk=1 cardfirst=2500 cardeach=40 cardbusy=600 max=900e6 &
  go; run a_card_irregular   tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 heldchk=1 cardfirst=600 cardbusy=200 cardirr=4,2500 seed=6 max=900e6 &
  go; run a_card_busmaster   tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 heldchk=1 heldbg=1 brrand=40 seed=8 max=600e6 &
  # (D2) the card's clock: a card that has switched to high speed (the runs above: the point must be 1), one that
  # refuses the switch, one without the command, one without check sums, one that gives nonsense above 25 MHz,
  # wrong bits on the lines at the fast clock, and a slow card at the fast clock
  go; run a_card_point       tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 wantmode=own4 wantpt=1 wantfb=0 wantfastrd=1 wantfastwr=1 wantgreen=4 max=400e6 &
  go; run a_card_refuses     tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardhs=0 wantpt=3 wantfb=0 wantfastrd=1 wantfastwr=1 max=400e6 &
  go; run a_card_no_cmd6     tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardkind=1 cardhs=-1 wantpt=3 wantfb=0 seed=5 max=400e6 &
  # (a card without CMD59 is SPI mode's matter: in its own mode a card always checks, and writes are fast; the SPI
  # rule, no fast writes to a card that does not check them, is kept by a card that was left in SPI mode)
  go; run a_card_no_crc      tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardnocrc=1 wantmode=own4 wantpt=1 wantfb=0 wantfastrd=1 wantfastwr=1 seed=6 max=400e6 &
  go; run a_card_no_crc_spi  tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardnocrc=1 cardspi=1 wantmode=spi wantfb=0 wantfastrd=1 wantfastwr=0 seed=6 max=600e6 &
  go; run a_card_25mhz       tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardmax=25 wantpt=-1 wantfastrd=0 seed=7 max=600e6 &
  go; run a_card_bad_reads   tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardfliprd=2 wantfb=1 seed=8 max=900e6 &
  go; run a_card_bad_reads20 tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardfliprd=20 seed=8 max=600e6 &
  # (D2, writes at the fast clock, SDC_WFAST = 1) wrong bits on the lines in every 20th block WRITTEN at the fast
  # clock: the card refuses the sector by its check sum, the board gives the fast clock up and sends it again at
  # the slow clock; the card must hold what the program wrote
  # (revision 12: a block that fails at the fast clock is sent once more at the fast clock, and only a second
  # failure in a row costs the fast clock: one block in 20 does not, one in 2 does)
  go; run a_card_bad_writes  tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardflipwr=20 wantfb=0 wantfastwr=1 seed=$SW20 max=600e6 &
  go; run a_card_bad_writes2 tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardflipwr=2 wantfb=1 wantfastwr=1 seed=$SW2 max=900e6 &
  go; run a_card_slow_fast   tb_adapter_idefpu ide_0.bin lide=$LIDE card=8192 cardcheck=1 heldchk=1 cardhs=0 cardfirst=2500 cardeach=40 cardbusy=600 wantpt=3 max=900e6 &
  # (S4, revision 12) the card's own mode: four lines (the runs above; a_card_point asks for it), a card that
  # refuses four lines, one with a data line stuck, a card left in SPI mode by an earlier file, cards found in
  # other states (at rest in their own mode, in a read stream, in a write), wrong bits on one data line alone at
  # any clock (the board ends on one line), an answer two clocks early
  go; run a_card_one_line    tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardw4=1 wantmode=own1 wantfb=0 wantfastrd=1 max=600e6 &
  go; run a_card_stuck_line  tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardw4=2 cardbadline=3 wantmode=own1 seed=3 max=600e6 &
  go; run a_card_left_in_spi tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardspi=1 wantmode=spi wantfb=0 wantfastrd=1 wantfastwr=1 max=600e6 &
  go; run a_card_found_idle  tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardpre=1 wantmode=own4 seed=4 max=600e6 &
  go; run a_card_found_read  tb_adapter_idefpu ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardpre=2 wantmode=own4 seed=5 max=600e6 &
  go; run a_card_found_write tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardpre=4 wantmode=own4 seed=6 max=600e6 &
  go; run a_card_bad_line    tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardfliprd=20 cardflipall=1 cardflipline=2 wantmode=own1 seed=7 max=900e6 &
  go; run a_card_early       tb_adapter_ide    ide_0.bin lide=$LIDE card=8192 cardcheck=1 cardearly=1 wantmode=own4 seed=8 max=600e6 &
  go; run a_no_card          tb_adapter_ide    ide_1.bin lide=$LIDE &
fi
go; run a_no_rom             tb_adapter_ide    ide_2.bin &
go; run a_no_rom_card        tb_adapter_ide    ide_2.bin card=8192 &
wait

for n in c_rom_ref c_rom_ide c_rom_ref7 c_rom_ide7; do
  if [ "$(cat $O/$n.rc)" = 0 ] && cmp -s $O/$n.out tb/adapter/rom/rom.exp; then res pass "$n: the test ROM's text is right"; else res FAIL "$n"; fi
done
cmpclk() {   # NAME REF OTHER WHAT
  if [ "$(cat $O/$2.rc)" != 0 ] || [ "$(cat $O/$3.rc)" != 0 ]; then res FAIL "$1: a run failed"
  elif [ -n "$(clk $2)" ] && [ "$(clk $2 | $4)" = "$(clk $3 | $4)" ]; then res pass "$1: the same clocks ($(clk $3 | $4 | sed -e 's/.*clocks=\([0-9]*\).*/timed pass \1/' -e 's/.*: \([0-9]* clocks\)$/whole run \1/' | tr '\n' ' '))"
  else res FAIL "$1: the clocks differ: $(clk $2 | tr '\n' ' ') / $(clk $3 | tr '\n' ' ')"; fi
}
cmpclk "test ROM, board absent" c_rom_ref c_rom_ide cat
cmpclk "test ROM with waits, board absent" c_rom_ref7 c_rom_ide7 cat
for l in bench_c cc copy os fp; do
  cmpclk "load $l, board absent" p_${l}_ref p_${l}_ide cat
  if [ $have = 1 ] && [ -n "$IDENT" ]; then
    # (S5, make MMU=1 IDENT=1) Under the identity mapping the timed part has bus cycles of the Amiga (every search
    # of the tables reads Chip RAM), and the run with the board starts at another moment of everything that runs
    # from power-up: the same accesses in the same order, a few of them 2 clocks apart.  So the instructions are
    # compared, not the clocks.
    ins() { clk $1 | grep ^bench | sed 's/ clocks=.*//'; }
    if [ "$(cat $O/p_${l}_rph.rc)" = 0 ] && [ "$(cat $O/p_${l}_brd.rc)" = 0 ] && [ -n "$(ins p_${l}_brd)" ] && [ "$(ins p_${l}_rph)" = "$(ins p_${l}_brd)" ]; then
      res pass "load $l, board there and idle, under the identity mapping: both end, the same instructions ($(ins p_${l}_brd | sed 's/.*instructions=//')); clocks $(clk p_${l}_rph | grep ^bench | sed 's/.*clocks=\([0-9]*\).*/\1/') and $(clk p_${l}_brd | grep ^bench | sed 's/.*clocks=\([0-9]*\).*/\1/'), not compared"
    else res FAIL "load $l, board there and idle, under the identity mapping: $(ins p_${l}_rph) / $(ins p_${l}_brd)"; fi
    res pass "load $l, board there and idle, under the identity mapping: the whole run's clocks are not compared"
  elif [ $have = 1 ]; then
    cmpclk "load $l, board there and idle" p_${l}_rph p_${l}_brd "grep ^bench"
    d=$(( $(whole p_${l}_brd) - $(whole p_${l}_rph) ))
    if [ $d = $LATE ]; then res pass "load $l, board there and idle: the whole run is the reference's, $LATE clocks later"; else res FAIL "load $l, board there and idle: the whole run is $d clocks later, not $LATE"; fi
  fi
done
for n in a_card_blocks a_card_bytes_image a_card_v1_fpu a_card_slow a_card_irregular a_card_busmaster a_card_point a_card_refuses a_card_no_cmd6 a_card_no_crc a_card_25mhz a_card_bad_reads a_card_bad_reads20 a_card_bad_writes a_card_bad_writes2 a_card_no_crc_spi a_card_slow_fast a_card_one_line a_card_stuck_line a_card_left_in_spi a_card_found_idle a_card_found_read a_card_found_write a_card_bad_line a_card_early a_no_card a_no_rom a_no_rom_card; do
  [ -f $O/$n.rc ] || continue
  if [ "$(cat $O/$n.rc)" = 0 ] && grep -q '^PASS$' $O/$n.out; then res pass "$n: $(grep -E '^IDE: ' $O/$n.err | sed -e 's/^IDE: //' -e 's/ by the driver//' | tr '\n' ';' | cut -c1-160) $(grep -m1 '^IDE board: reads of the status held' $O/$n.err | sed -e 's/^IDE board: //' | cut -c1-200)"
  else res FAIL "$n: $(grep -m1 -E '^FAIL' $O/$n.out $O/$n.err | cut -c1-120)"; fi
done
cat $O/results.txt
n=$(grep -c '^pass' $O/results.txt); t=$(wc -l < $O/results.txt | tr -d ' ')
echo "$n of $t runs of the whole design with the IDE board pass"
[ "$n" = "$t" ]
