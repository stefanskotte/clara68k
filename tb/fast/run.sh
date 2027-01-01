#!/bin/sh
# tb/fast/run.sh: the regression of the test speeds 16x, 20x and 22x of 7M (session F1), from the repository
# root (make -C tb MMU=1 fast).  FAST="16 20 22": the speeds (default all three).
# It writes one list of runs for each speed and gives it to the adapter's own engine (tb/adapter/run.sh, which
# says what the marks mean: "!" must fail in a checker, "%" must fail and uses a build with the fault registers,
# "~" the caches alone).  bin=x is the build tb_adapter_x of tb/fast/fast.mk.  Every run that must pass also has
# the SDRAM model's rules in nanoseconds (tb/adapter/sdram_model.h: tRCD, tRP, tRC, tRAS, tRRD, tDPL, the
# refresh, the clock's period for the latency), the bus checker of the Amiga side, and the debug channel's id.
# What the lists hold, for a speed S:
#   - all 12 phases of 7M, plain and with random waits, the new clock at places across the whole window of the
#     crossing (pll=, specification 3.2) and one beyond each end, which is the same machine a clock away;
#   - DTACK from 60 to 340 ns, 7M skewed, the pin seen later, interrupts, another master, a start under a
#     running Amiga, the ROM link, the 68030's translation, the FPU;
#   - the neighbours of the grid (Se, Sl), each with its id;
#   - the SDRAM's loop delay across the window of the speed's read edge and one beyond each end; the other edges;
#   - the IDE board: the acceptance program with lide.rom and a card of each kind, the flash's and the card's
#     answers 0 to 3 clocks late, no card, no ROM;
#   - one clock too few of each new constant (fault4=, b64_top.v): tRCD, tRC, the clock behind a write, the
#     late read, the flash's and the card's clocks; and the old ones (tRP, the refresh) at this speed;
#   - CAS latency 2 at this period: the SDRAM model must object.
A=${ADIR:-build/adapter}
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
SHA=e151f10b75678537ab93144d80c26bf3dde2aabad1305d64428f95974b893b37
have=1
if [ ! -f "$LIDE" ]; then have=0; echo "SKIPPED: no file $LIDE; the runs with lide.rom are left out";
elif [ "$(shasum -a 256 < "$LIDE" | cut -d' ' -f1)" != "$SHA" ]; then echo "FAIL: $LIDE is not Release-40.12"; exit 1; fi
mkdir -p $A/fast
bad=0
for S in ${FAST:-16 20 22}; do
  L=$A/fast/runs_$S.txt; : > $L
  case $S in
    16) ID=34E6; IDE=24E6; IDL=04E6; PLLS="-1 0 1.75 3 4 5 6 7 -0.5 2.5 6.5 1"; PLO=-3.5; PHI=9.5
        SDD="2.5 3 4.5 7"; SLO=1.2; SHI=8.5; OTH="16fall:34C6:2:4.5 16late:34C9:7:4.5 16late:34C9:11:13" ;;
    20) ID=55E7; IDE=25E7; IDL=35E7; PLLS="-0.8 0 1.75 3 4 5 5.5 -0.4 2.5 1 4.5 0.5"; PLO=-3; PHI=7.6
        SDD="1.5 3 4.5 5"; SLO=0.3; SHI=5.9; OTH="20fall:55C7:1:3 20late:55CA:5:3.5 20late:55CA:8:9.5" ;;
    22) ID=56E8; IDE=96E8; IDL=36E8; PLLS="-0.7 0 1.75 3 4 5 -0.3 2.5 1 4.5 0.5 3.5"; PLO=-2.8; PHI=7
        SDD="1.2 2 3 3.9"; SLO=0.1; SHI=4.9; OTH="22fall:56C8:0.5:2 22late:56CB:5:3.2 22late:56CB:7:8.1" ;;
  esac
  p=0
  for q in $PLLS; do
    echo "x${S}_phase_$p phase=$p bin=$S" >> $L
    echo "x${S}_phase_${p}_random_waits_new_clock_at_${q}ns phase=$p waits=3 seed=$((p + S)) pll=$q bin=$S" >> $L
    p=$((p + 1))
  done
  # the window for m7 is one period of the new clock wide: a place beyond either end is the same machine a clock
  # earlier or later, and must pass as well (the bus checker measures every edge in nanoseconds)
  echo "x${S}_new_clock_at_${PLO}ns_a_period_wraps phase=0 waits=2 seed=91 pll=$PLO bin=$S" >> $L
  echo "x${S}_new_clock_at_${PHI}ns_a_period_wraps phase=7 waits=2 seed=92 pll=$PHI bin=$S" >> $L
  for d in 60 100 120 140 160 165 175 180 200 220 240 260 280 300 320 340; do echo "x${S}_dtack_${d}ns phase=$((d % 12)) dtack=$d data=$((d + 106)) seed=$d bin=$S" >> $L; done
  echo "x${S}_dtack_60ns_random_waits phase=7 dtack=60 data=160 waits=5 seed=77 bin=$S" >> $L
  echo "x${S}_two_wait_clocks_always phase=3 wbase=2 bin=$S" >> $L
  echo "x${S}_7M_pin_seen_a_clock_later phase=4 buf7=10 bin=$S" >> $L
  echo "x${S}_7M_skew_plus_2ns phase=9 skew=2 waits=2 bin=$S" >> $L
  echo "x${S}_7M_skew_minus_2ns phase=10 skew=-2 waits=2 bin=$S" >> $L
  echo "!x${S}_data_valid_too_late_for_a_68000 phase=1 dtack=100 data=420 expect=fail max=3000000 bin=$S" >> $L
  echo "!x${S}_outputs_70ns_late phase=2 tco=70 expect=fail max=3000000 bin=$S" >> $L
  echo "x${S}_grid_a_step_earlier phase=3 waits=2 seed=71 bin=${S}e id=$IDE" >> $L
  echo "x${S}_grid_a_step_earlier_second_master phase=8 waits=3 brrand=20 seed=72 pll=1 bin=${S}e id=$IDE" >> $L
  echo "x${S}_grid_a_step_later phase=6 waits=2 seed=73 bin=${S}l id=$IDL" >> $L
  echo "x${S}_grid_a_step_later_second_master phase=11 waits=3 brrand=20 seed=74 pll=1 bin=${S}l id=$IDL" >> $L
  echo "x${S}_ipl_lines_60ns_apart phase=5 iplskew=60 waits=1 seed=5 bin=$S" >> $L
  echo "x${S}_ipl_lines_skewed phase=5 ipl=100 iplskew=120 seed=74 bin=$S" >> $L
  echo "x${S}_ipl_lines_follow_after_280ns phase=8 ipl=280 iplskew=20 seed=3 bin=$S" >> $L
  echo "x${S}_second_master_every_20_clocks_random_waits phase=7 brrand=20 waits=2 seed=75 bin=$S" >> $L
  echo "x${S}_second_master_every_6_clocks phase=4 brrand=6 waits=1 seed=76 max=$((40000000 * S / 12)) bin=$S" >> $L
  echo "x${S}_second_master_every_90_clocks_slow_dtack phase=10 brrand=90 dtack=300 data=400 seed=14 bin=$S" >> $L
  echo "!x${S}_second_master_takes_the_bus_without_BG phase=3 brearly=1 brrand=20 expect=fail max=3000000 bin=$S" >> $L
  i=0
  for d in $SDD; do i=$((i + 1)); echo "x${S}_sdram_loop_delay_${d}ns phase=$((i * 3 % 12)) sdd=$d waits=$((i % 3)) seed=$((80 + i)) bin=$S" >> $L; done
  echo "!x${S}_sdram_loop_delay_${SLO}ns_too_short phase=2 sdd=$SLO expect=any max=9000000 bin=$S" >> $L
  echo "!x${S}_sdram_loop_delay_${SHI}ns_too_long phase=2 sdd=$SHI expect=any max=9000000 bin=$S" >> $L
  echo "x${S}_sdram_slow_access_time_5.4ns phase=1 tac=5.4 sdd=3 seed=24 bin=$S" >> $L
  for o in $OTH; do
    b=${o%%:*}; r=${o#*:}; id=${r%%:*}; r=${r#*:}; ok=${r%%:*}; no=${r#*:}
    echo "x${S}_other_edge_${b}_loop_delay_${ok}ns phase=6 sdd=$ok waits=1 seed=85 bin=$b id=$id" >> $L
    echo "!x${S}_other_edge_${b}_loop_delay_${no}ns phase=6 sdd=$no expect=any max=9000000 bin=$b id=$id" >> $L
  done
  [ $S = 22 ] && { echo "x22_dtack_lat_5 phase=4 waits=2 seed=86 bin=22lat5 id=55E8" >> $L
                   for d in 100 160 220 280; do echo "x22_dtack_lat_5_dtack_${d}ns phase=$((d % 12)) dtack=$d data=$((d + 106)) seed=$d bin=22lat5 id=55E8" >> $L; done; }
  [ $S = 16 ] && echo "!x16_cas_latency_2_at_8.8ns phase=0 expect=fail max=9000000 bin=16cl2" >> $L
  # the moments of the 12x list, at the same time of the machine (a moment is in clocks of the system clock)
  # (B1, with session R1's bus change: specification 4.11) no pause between two accesses on the Amiga bus, at
  # this speed: the runs of tb/adapter/run.sh's list with this speed's builds, and the five planted faults
  for p in 0 1 2 3 4 5 6 7 8 9 10 11; do echo "x${S}_no_pause_phase_$p phase=$p rom=nogap nogap=1 bin=$S" >> $L; done
  echo "x${S}_no_pause_random_waits phase=5 waits=3 seed=101 rom=nogap nogap=1 bin=$S" >> $L
  echo "x${S}_no_pause_second_master_random_waits phase=9 waits=1 brrand=20 seed=102 rom=nogap nogap=1 bin=$S" >> $L
  echo "x${S}_no_pause_second_master_every_6_clocks phase=4 waits=1 brrand=6 seed=103 rom=nogap nogap=1 bin=$S" >> $L
  echo "x${S}_no_pause_dtack_60ns phase=7 dtack=60 data=160 rom=nogap nogap=1 bin=$S" >> $L
  echo "x${S}_no_pause_fault_build_no_fault phase=0 rom=nogap nogap=1 bin=${S}f" >> $L
  echo "%x${S}_no_pause_without_the_early_answer phase=0 fault4=32768 rom=nogap nogap=1 expect=fail bin=${S}f" >> $L
  echo "%x${S}_no_pause_without_the_late_start phase=0 fault4=65536 rom=nogap nogap=1 expect=fail bin=${S}f" >> $L
  echo "%x${S}_no_pause_answer_a_clock_too_soon phase=0 fault4=131072 rom=nogap nogap=1 expect=fail max=3000000 bin=${S}f" >> $L
  echo "%x${S}_no_pause_start_up_to_15_clocks_late phase=0 fault4=262144 rom=nogap nogap=1 expect=fail bin=${S}f" >> $L
  echo "%x${S}_no_pause_start_although_another_master_asks phase=0 fault4=524288 rom=nogap nogap=1 expect=fail bin=${S}f" >> $L
  for c in 1500007 6000011; do cc=$((c * S / 12)); echo "x${S}_loaded_under_a_running_amiga_at_$cc phase=$((c % 12)) reload=$cc waits=1 bin=$S" >> $L; done
  echo "x${S}_rom_link phase=0 rom=link link=1 bin=$S" >> $L
  echo "x${S}_rom_link_second_master phase=9 waits=1 brrand=20 seed=82 rom=link link=1 bin=$S" >> $L
  echo "x${S}_debug_commands phase=5 waits=3 cmds=1 bin=$S" >> $L
  echo "!x${S}_debug_id_of_the_12x_build phase=0 id=13C4 expect=dbg bin=$S" >> $L
  case $A in *030*)
    echo "x${S}_xlat phase=7 waits=2 seed=99 rom=xlat bin=$S" >> $L
    echo "x${S}_xlat_second_master phase=9 waits=1 brrand=20 seed=96 rom=xlat bin=$S" >> $L ;;
  esac
  # the build that goes to the board: the IDE board and the FPU.  The test ROM, the FPU's ROM, then the disk
  echo "x${S}_ide_fpu_build_test_rom phase=3 bin=${S}i" >> $L
  echo "x${S}_ide_fpu_build_test_rom_random_waits phase=10 waits=3 seed=92 brrand=20 bin=${S}i" >> $L
  echo "x${S}_ide_fpu_build_fpu_rom phase=2 rom=fpu bin=${S}i" >> $L
  echo "x${S}_ide_fpu_build_fpu_rom_random_waits phase=7 waits=3 seed=93 brrand=20 rom=fpu bin=${S}i" >> $L
  echo "!x${S}_debug_item_b_of_the_12x_build phase=0 b=63 expect=dbg bin=${S}i" >> $L
  echo "x${S}_ide_no_rom phase=0 rom=ide_2 text=PASS bin=${S}i" >> $L
  echo "x${S}_ide_no_rom_card phase=0 rom=ide_2 card=8192 text=PASS bin=${S}i" >> $L
  if [ $have = 1 ]; then
    printf 'not a bitstream: the bench does not load it\n' > $A/fast/fake.bit
    case $A in
      *si) # (SI1) the build for the SoftIce module: the ROM at $180000 with its letters and check word (tools/softice/mkimage.py)
        printf 'not a bitstream: the bench does not load it \342\000\000\000\001\021\040\103\n' > $A/fast/fake.bit
        python3 -I tools/softice/mkimage.py --bit $A/fast/fake.bit --rom "$LIDE" -o $A/fast/flash.img > $A/fast/mkflash.txt 2>&1 || { echo "FAIL: mkimage.py"; exit 1; } ;;
      *)
    python3 -I tools/ide/mkflash.py --bit $A/fast/fake.bit --rom "$LIDE" -o $A/fast/flash.img > $A/fast/mkflash.txt 2>&1 || { echo "FAIL: mkflash.py"; exit 1; }
        ;;
    esac
    echo "x${S}_ide_card_blocks phase=0 rom=ide_0 lide=$LIDE card=8192 cardcheck=1 max=600e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_card_bytes_whole_flash_image_answers_at_once phase=5 waits=2 seed=3 rom=ide_0 flashimg=$A/fast/flash.img card=8192 cardkind=1 spid=0 cardcheck=1 max=600e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_card_v1_answers_2_clocks_late phase=9 seed=4 rom=ide_0 lide=$LIDE card=8192 cardkind=2 spid=2 cardcheck=1 max=600e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_card_blocks_answers_3_clocks_late phase=4 seed=5 rom=ide_0 lide=$LIDE card=8192 spid=3 cardcheck=1 max=600e6 text=PASS bin=${S}i" >> $L
    # (D2) the card's clock at this speed (a bit of the fast clock is four system clocks): the sampling point the
    # search must find for a card in high speed mode (2) and for one that refuses the switch (5), and the way
    # back to the slow clock when blocks read wrong at the fast one
    echo "x${S}_ide_card_point phase=0 rom=ide_0 lide=$LIDE card=8192 cardcheck=1 wantmode=own4 wantpt=2 wantfb=0 wantfastrd=1 wantfastwr=1 max=600e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_card_refuses_the_switch phase=0 rom=ide_0 lide=$LIDE card=8192 cardcheck=1 cardhs=0 wantpt=5 wantfb=0 wantfastrd=1 wantfastwr=1 max=600e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_card_wrong_bits_at_the_fast_clock phase=0 rom=ide_0 lide=$LIDE card=8192 cardfliprd=2 wantfb=1 seed=8 max=1200e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_card_wrong_bits_in_written_blocks phase=0 rom=ide_0 lide=$LIDE card=8192 cardflipwr=2 wantfb=1 wantfastwr=1 seed=9 max=1200e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_no_card phase=0 rom=ide_1 lide=$LIDE text=PASS bin=${S}i" >> $L
    # (S4, revision 12) the card's own mode at this speed: a card that refuses four lines, one left in SPI mode by an
    # earlier file, one found in a read stream, wrong bits on one data line at any clock (the board ends on one line)
    echo "x${S}_ide_card_refuses_four_lines phase=0 rom=ide_0 lide=$LIDE card=8192 cardcheck=1 cardw4=1 wantmode=own1 wantfb=0 seed=3 max=900e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_card_left_in_spi_mode phase=0 rom=ide_0 lide=$LIDE card=8192 cardcheck=1 cardspi=1 wantmode=spi wantfb=0 seed=4 max=900e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_card_found_in_a_read_stream phase=0 rom=ide_0 lide=$LIDE card=8192 cardcheck=1 cardpre=2 wantmode=own4 seed=5 max=900e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_card_wrong_bits_on_one_line phase=0 rom=ide_0 lide=$LIDE card=8192 cardfliprd=20 cardflipall=1 cardflipline=2 wantmode=own1 seed=7 max=1200e6 text=PASS bin=${S}i" >> $L
    echo "x${S}_ide_fault_build_no_fault phase=0 rom=ide_0 lide=$LIDE card=8192 cardcheck=1 max=600e6 text=PASS bin=${S}f" >> $L
    echo "%x${S}_card_clock_at_twice_the_speed phase=0 rom=ide_0 lide=$LIDE card=8192 fault4=32 max=600e6 expect=fail bin=${S}f" >> $L
    echo "%x${S}_card_start_up_at_full_speed phase=0 rom=ide_0 lide=$LIDE card=8192 fault4=64 max=600e6 expect=fail bin=${S}f" >> $L
    echo "%x${S}_flash_clock_at_twice_the_speed_answers_4_clocks_late phase=0 rom=ide_1 lide=$LIDE spid=4 fault4=16 expect=romfail bin=${S}f" >> $L
    echo "x${S}_flash_answers_4_clocks_late phase=0 rom=ide_1 lide=$LIDE spid=4 text=PASS bin=${S}f" >> $L
  fi
  # one clock too few of each constant: the SDRAM model objects
  echo "%x${S}_sdram_tRCD_a_clock_short phase=0 fault4=1 expect=fail bin=${S}f" >> $L
  echo "%x${S}_sdram_tRC_a_clock_short phase=0 fault4=2 expect=fail bin=${S}f" >> $L
  echo "%x${S}_sdram_tRP_a_clock_short phase=0 fault=256 expect=fail bin=${S}f" >> $L
  echo "%x${S}_sdram_refresh_at_half_the_rate phase=0 fault=512 expect=fail bin=${S}f" >> $L
  # (the clock more behind a write: at 22x tRAS needs it.  At 20x it is there for NTSC's shorter period, 41.9 ns
  # without it; with the bench's PAL period the SDRAM gets 42.3 ns without it, so no model can object there)
  # The test ROM never asks for a precharge or a refresh right behind a write, so that case is given to the
  # caches' bench with its random accesses (the model then names tRAS, 38.4 ns, and tRC, 57.7 ns).
  [ $S = 22 ] && echo "~%x22_sdram_no_clock_more_behind_a_write n=3000000 seed=6 sdd=3 fault4=4 expect=fail bin=cache_rt22" >> $L
  # (a read taken a clock early is wrong data: where it shows is not fixed, here the test ROM reports it)
  [ $S = 22 ] && { echo "x22_late_edge_fault_build_no_fault phase=0 sdd=5 id=56CB bin=22lf" >> $L; echo "%x22_sdram_late_read_a_clock_early phase=0 fault4=8 sdd=5 id=56CB expect=any bin=22lf" >> $L; }
  # the caches alone with this speed's SDRAM controller
  SC=3
  for sd in 1 2; do echo "~x${S}_random_accesses_seed_$sd n=20000000 seed=$((sd + S)) mix=$((sd - 1)) sdd=$SC bin=cache_rt$S" >> $L; done
  [ $S = 22 ] && echo "~%x22_random_accesses_falling_edge_as_at_12x n=3000000 seed=5 sdd=3 expect=fail bin=cache_rt22fall" >> $L
  [ -z "$ONLY" ] || { grep -e "$ONLY" $L > $L.only; mv $L.only $L; }
  RUNLIST=$L RUNRES=$A/fast/results_$S.txt RUNNAME="fast ${S}x" ONLY= sh tb/adapter/run.sh > $A/fast/out_$S.txt 2>&1 || bad=1
  grep -v '^pass' $A/fast/out_$S.txt
done
[ $bad = 0 ]
