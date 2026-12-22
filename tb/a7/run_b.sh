#!/bin/sh
# The simulations of the bench tests 0c (the configuration flash), 0d (an SD card in SPI mode, read) and 0e (the
# card write test), from the
# repository root (make -C tb a7b; also the second half of make -C tb a7).
#   good NAME BINARY "TEXT|TEXT..." settings   the models see nothing wrong and every text is in the output
#   found NAME BINARY "TEXT|..." settings      a fault of the device or the card: the test must SAY so (the texts),
#                                              and the models still see nothing wrong
#   mutant NAME BINARY "TEXT|..." settings     a deliberate fault of the design: a run that would be good without it
#                                              must not be good (the model complains, or a text is missing)
A=${A7DIR:-build/a7}
n=0; t=0
ok()  { t=$((t + 1)); n=$((n + 1)); echo "pass  $1"; }
no()  { t=$((t + 1)); echo "FAIL  $1"; }
has() {         # file, texts separated by |: all there?
  f=$1; rest=$2
  while [ -n "$rest" ]; do
    one=${rest%%|*}; [ "$one" = "$rest" ] && rest="" || rest=${rest#*|}
    grep -q -F -- "$one" "$f" || { missing=$one; return 1; }
  done
  return 0
}
good() {
  name=$1; bin=$2; texts=$3; shift 3
  if $A/$bin "$@" > $A/b_$name.out 2>&1 && has $A/b_$name.out "$texts"; then ok "$name"; else no "$name (${missing:-the model complains})"; tail -4 $A/b_$name.out; fi; missing=""
}
found() {
  name=$1; bin=$2; texts=$3; shift 3
  if $A/$bin "$@" > $A/b_$name.out 2>&1 && has $A/b_$name.out "$texts"
  then ok "$name (said, as it must be: $(grep -m1 -F -- "${texts%%|*}" $A/b_$name.out | cut -c1-96))"; else no "$name: not said (${missing:-the model complains})"; fi; missing=""
}
mutant() {
  name=$1; bin=$2; texts=$3; shift 3
  if $A/$bin "$@" > $A/b_$name.out 2>&1 && has $A/b_$name.out "$texts"; then no "$name: NOT NOTICED"
  else ok "$name (noticed: $(grep -m1 '^BENCH: [^cf]' $A/b_$name.out | grep -v 'nothing wrong' | cut -c8-80)$( [ -n "$missing" ] && echo " missing: $missing" ))"; fi; missing=""
}

# ---- the flash images (tools/ide/mkflash.py); a stand-in for the bitstream and for the ROM
python3 -I - $A <<'P'
import random, sys
A = sys.argv[1]
random.seed(7)
open(A + '/fake.bit', 'wb').write(bytes([0xFF, 0x00]) + b'Part: LFE5U-25F-6CABGA256' + bytes(random.randrange(256) for _ in range(300000)))
rom = bytearray(random.randrange(256) for _ in range(32768)); rom[:4] = b'LIV2'; rom[-4:] = b'LIDE'
open(A + '/fake.rom', 'wb').write(rom)
P
MK="python3 -I tools/ide/mkflash.py"
$MK --bit $A/fake.bit --pattern 0C0D0002 --pattern-bytes 3000 -o $A/f_pat.bin > /dev/null || exit 1
$MK --bit $A/fake.bit --rom $A/fake.rom --any-rom --pattern 0C0D0001 --pattern-bytes 3000 -o $A/f_full.bin > $A/f_full.txt || exit 1
CRC=$(sed 's/.*CRC-32 \$\([0-9A-F]*\), SHA.*/\1/' $A/f_full.txt)
T4="clock / 4 (21.25 MHz), sample point 0 to 5: "; T2="clock / 2 (42.50 MHz), sample point 0 to 5: "
FULL="RESULT: the flash is read.  lide.rom: FOUND (unknown release).  pattern: RIGHT (tag 0C0D0001)|CRC-32 of \$100000-\$107FFF: $CRC|W25Q256JV, as expected|addresses of 3 bytes|the same|LEDs at the end 5"

good 0c_bitstream_alone tb_0c "RESULT: the flash is read.  lide.rom: not there.  pattern: not there|$T4 ok ok ok -- -- --|$T2 ok ok -- -- -- --" img=$A/fake.bit runs=1
good 0c_pattern_alone tb_0c "RESULT: the flash is read.  lide.rom: not there.  pattern: RIGHT (tag 0C0D0002)|LEDs at the end 1" img=$A/f_pat.bin runs=1
good 0c_rom_and_pattern_read_twice tb_0c "$FULL|$T4 ok ok ok -- -- --|$T2 ok ok -- -- -- --|readings of the flash so far: 2" img=$A/f_full.bin runs=3
good 0c_output_1_clock_late tb_0c "$FULL|$T4 ok ok ok ok -- --|$T2 -- ok ok -- -- --" img=$A/f_full.bin runs=1 dly=1
good 0c_output_3_clocks_late tb_0c "$FULL|$T4 -- -- ok ok ok ok|$T2 -- -- -- ok ok --" img=$A/f_full.bin runs=1 dly=3
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
if [ -f "$LIDE" ] && $MK --bit $A/fake.bit --rom "$LIDE" --pattern 0C0D0003 -o $A/f_real.bin > /dev/null 2>&1; then
  good 0c_lide_rom_40.12_and_the_whole_pattern tb_0c "lide.rom: FOUND (Release-40.12).  pattern: RIGHT (tag 0C0D0003)|CRC-32 of \$100000-\$107FFF: 36BA8AAB|65504 bytes" img=$A/f_real.bin runs=1
  found 0c_lide_rom_with_one_wrong_bit tb_0c "lide.rom: FOUND (unknown release)" img=$A/f_real.bin runs=1 flip=0x104000
else echo "skip  0c with lide.rom itself: no file $LIDE (it is not in this repository)"; fi
found 0c_flash_does_not_answer tb_0c "RESULT: THE FLASH DOES NOT ANSWER|NO ANSWER|LEDs at the end 2" img=$A/f_full.bin runs=1 dead=1
found 0c_one_wrong_bit_in_the_pattern tb_0c ": WRONG|pattern: DAMAGED" img=$A/f_full.bin runs=1 flip=0x110084
found 0c_one_wrong_bit_in_the_pattern_header tb_0c "DAMAGED: the header is wrong|pattern: DAMAGED" img=$A/f_full.bin runs=1 flip=0x110009
found 0c_one_wrong_bit_in_the_rom_first_byte tb_0c "DAMAGED: only one of LIV2 and LIDE is there|lide.rom: DAMAGED" img=$A/f_full.bin runs=1 flip=0x100000
found 0c_addresses_of_4_bytes tb_0c "ADDRESSES OF 4 BYTES" img=$A/f_full.bin runs=1 ads=1
for f in 2 4 5; do mutant 0c_spi_fault_$f tb_0c_f$f "$FULL|$T4 ok ok ok -- -- --|$T2 ok ok -- -- -- --" img=$A/f_full.bin runs=1; done
found 0c_program_tries_to_write_guard_refuses tb_0c_wr "THE GUARD HAS REFUSED AN INSTRUCTION|RESULT: the flash is read." img=$A/f_full.bin runs=1
mutant 0c_program_tries_to_write_guard_off tb_0c_wr1 "$FULL" img=$A/f_full.bin runs=1

# ---- the card
S4="clock / 4 (21.25 MHz), sample point 0 to 5: "
HC="RESULT: CARD READ.  SDHC, 31116288 sectors (15193 MB)|at 21.25 MHz|partition 1: type 76, first sector 2048, 1048576 sectors|refused, as it must be|check sums wrong: 0;|LEDs at the end 1"
good 0d_sdhc_16gb_twice tb_0d "$HC|$S4 ok ok ok -- -- --|sample point 1|a7_0d_sd  run 2|command 0: answer 01 at try 1|the card counts in sectors" runs=2
good 0d_version_1_card_1gb tb_0d "RESULT: CARD READ.  SD, 2097152 sectors (1024 MB)|not known to the card: a card of version 1|command 16 (sectors of 512 bytes): answer 00|the card counts in bytes" runs=1 kind=1 sectors=2097152
good 0d_standard_capacity_2gb tb_0d "RESULT: CARD READ.  SD, 3862528 sectors (1886 MB)|SD, standard capacity|command 16 (sectors of 512 bytes): answer 00" runs=1 kind=2 sectors=3862528 bl=10
good 0d_sdxc_64gb tb_0d "RESULT: CARD READ.  SDXC, 124735488 sectors (60906 MB)|SDXC (above 32 GB)" runs=1 sectors=124735488
good 0d_output_1_clock_late tb_0d "$HC|$S4 ok ok ok ok -- --|sample point 1" runs=1 dly=1
good 0d_output_3_clocks_late tb_0d "$HC|$S4 -- -- ok ok ok ok|sample point 3" runs=1 dly=3
good 0d_slow_card tb_0d "$HC|command 55 and 41: 31 times" runs=1 busy=30 lat=40
good 0d_command_0_answered_at_the_second_try tb_0d "$HC|command 0: answer 01 at try 2" runs=1 cmd0=2
good 0d_no_card tb_0d "RESULT: no card (nothing answers)|command 0: answer FF at try 3" runs=2 kind=0
found 0d_card_stays_in_start_up tb_0d "RESULT: FAILED: the card does not leave its start-up state|LEDs at the end 2" runs=1 stuck=1
found 0d_wrong_check_sum_in_sector_5 tb_0d "check sums wrong: 1;|RESULT: FAILED: the long read went wrong" runs=1 badcrc=5
found 0d_sector_3_never_comes_and_the_next_run_stops_the_read_first tb_0d "STOPPED EARLY|RESULT: FAILED: the long read went wrong|a7_0d_sd  run 2|the card was told to stop first" runs=2 notoken=3
found 0d_card_reads_behind_its_end tb_0d "IT WAS READ: the size above is too small|RESULT: FAILED: the size is not the card's" runs=1 bigger=1
for f in 2 3 4 5 6; do mutant 0d_spi_fault_$f tb_0d_f$f "$HC|$S4 ok ok ok -- -- --" runs=1; done
found 0d_program_tries_to_write_guard_refuses tb_0d_wr "THE GUARD HAS REFUSED A COMMAND|LEDs at the end 2" runs=1
mutant 0d_program_tries_to_write_guard_off tb_0d_wr1 "$HC" runs=1
good 0d_card_refuses_the_sector_behind_its_end_by_an_error_token tb_0d "$HC" runs=1 oor=1

# ---- the card write test (0e).  block=: the four sectors the test may write to, as the bench expects them
# (45/64 of the card, a multiple of 8): the model complains of a write anywhere else, and of a card that is
# not as it was at the end unless changed=1 says that this is the run's point.
B=block=21878640
W="sectors 21878640 to 21878643 written, read back and restored|writes: 19 blocks to sectors 21878640 to 21878643, 0 outside the block|the card at the end: as it was"
E="RESULT: WRITE TEST PASSED.  SDHC, 31116288 sectors; $W|place 1 of 6, at 70 % of the card|behind it: as before|LEDs at the end 1"
ASIS="0 outside the block; the card at the end: as it was"
BACK="the old contents are back on the card|$ASIS|LEDs at the end 2"
good 0e_sdhc_16gb_tested_once_in_four_runs tb_0e "$E|THE WRITE TEST COMES IN THE NEXT RUN|$S4 ok ok ok -- -- --   used: point 1|it has seen that the card counts in sectors|this card was tested in run 2: WRITE TEST PASSED|59 (check sums on): 01" runs=4 $B
good 0e_version_1_card_1gb tb_0e "RESULT: WRITE TEST PASSED.  SD, 2097152 sectors; sectors 1474560 to 1474563 written|it has seen that the card counts in bytes|0 outside the block; the card at the end: as it was" runs=2 kind=1 sectors=2097152 block=1474560
good 0e_standard_capacity_2gb tb_0e "RESULT: WRITE TEST PASSED.  SD, 3862528 sectors; sectors 2715840 to 2715843 written|counts in bytes|$ASIS" runs=2 kind=2 sectors=3862528 bl=10 block=2715840
good 0e_sdxc_64gb tb_0e "RESULT: WRITE TEST PASSED.  SDXC, 124735488 sectors; sectors 87704640 to 87704643 written|$ASIS" runs=2 sectors=124735488 block=87704640
good 0e_output_1_clock_late tb_0e "$E|$S4 ok ok ok ok -- --   used: point 1" runs=2 $B dly=1
good 0e_output_3_clocks_late tb_0e "$E|$S4 -- -- ok ok ok ok   used: point 3" runs=2 $B dly=3
good 0e_slow_card_long_busy_times tb_0e "$E" runs=2 $B busy=30 lat=40 wbusy=3000
good 0e_card_refuses_by_an_error_token tb_0e "$E" runs=2 $B oor=1
good 0e_one_partition_over_the_whole_card tb_0e "$E|partition 1: type 0B, first sector 2048, 31114240 sectors" runs=2 $B p1=2048,31114240 ptype=0x0B
good 0e_protective_partition_of_a_gpt tb_0e "$E|partition 1: type EE" runs=2 $B p1=1,31116287 ptype=0xEE
good 0e_place_1_is_a_partitions_start_so_place_2 tb_0e "RESULT: WRITE TEST PASSED.  SDHC, 31116288 sectors; sectors 20906256 to 20906259 written|place 2 of 6, at 67 % of the card|$ASIS" runs=2 block=20906256 p1=21000000,8000000
good 0e_place_1_is_a_partitions_middle_so_place_2 tb_0e "RESULT: WRITE TEST PASSED.  SDHC, 31116288 sectors; sectors 20906256 to 20906259 written|place 2 of 6|$ASIS" runs=2 block=20906256 p1=11878640,20000000
good 0e_no_card tb_0e "RESULT: no card (nothing answers)|writes: 0 blocks" runs=2 kind=0
good 0e_card_taken_out_and_put_back_is_tested_again tb_0e "this card was tested in run 2: WRITE TEST PASSED|RESULT: no card (nothing answers)|a7_0e_sdwrite  run 6|writes: 38 blocks to sectors 21878640 to 21878643, $ASIS" runs=6 $B gone=3,4
found 0e_a_write_is_lost tb_0e "read back: WRONG right right right   NOT WHAT WAS WRITTEN|RESULT: FAILED: a write step went wrong (NOT WHAT WAS WRITTEN)|$BACK" runs=2 $B lose=5
found 0e_a_write_of_a_stream_is_lost tb_0e "read back: right WRONG right right   NOT WHAT WAS WRITTEN|$BACK" runs=2 $B lose=11
found 0e_a_write_goes_to_the_wrong_sector tb_0e "NOT WHAT WAS WRITTEN|RESULT: FAILED: a write step went wrong|$BACK" runs=2 $B wrongsec=10
found 0e_a_write_goes_to_the_wrong_sector_outside_the_block tb_0e "NOT WHAT WAS WRITTEN|SECTOR 21878644 IS CHANGED|RESULT: FAILED, AND 1 SECTOR(S) BESIDE THE BLOCK CHANGED|the card at the end: CHANGED in 1 sector(s), the first 21878644" runs=2 $B wrongsec=13 changed=1
found 0e_card_answers_write_error tb_0e "THE CARD SAYS: WRITE ERROR|RESULT: FAILED: a write step went wrong (THE CARD SAYS: WRITE ERROR)|$BACK" runs=2 $B werr=9
found 0e_card_answers_check_sum_wrong tb_0e "data answer EB|RESULT: FAILED: a write step went wrong (THE CARD SAYS: CHECK SUM WRONG)|$BACK" runs=2 $B wcrc=13
found 0e_status_shows_an_error_after_a_write tb_0e "RESULT: FAILED: a write step went wrong (THE STATUS SHOWS AN ERROR)|$BACK" runs=2 $B st2=8
found 0e_card_stays_busy tb_0e "THE CARD STAYS BUSY|CANNOT BE READ|NOT RESTORED.  Leave the card in|THE OLD CONTENTS, kept in the FPGA|RESULT: the card stays busy; nothing is done in this run|$ASIS" runs=3 $B busyfor=4
found 0e_card_takes_no_more_writes_not_restored tb_0e "sector 21878640: NOT RESTORED|RESULT: FAILED, AND 1 SECTOR(S) NOT RESTORED|THE OLD CONTENTS, kept in the FPGA|sector 21878643|RESULT: STILL NOT RESTORED|the card at the end: CHANGED in 1 sector(s), the first 21878640|LEDs at the end 4" runs=3 $B ro=6 changed=1
found 0e_card_takes_writes_again_restored_in_a_later_run tb_0e "RESULT: STILL NOT RESTORED|RESULT: the old contents are back on the card now (the write test of run 2 had FAILED)|this card was tested in run 2: FAILED (the card is as it was)|$ASIS" runs=6 $B ro=6 roend=16
found 0e_not_restored_and_another_card_is_put_in tb_0e "RESULT: THIS IS ANOTHER CARD.  The old contents of sectors 21878640 to 21878643 of the card before are still kept|writes: 14 blocks|LEDs at the end 4" runs=6 $B ro=6 gone=3,4 other=1 changed=1
found 0e_write_protected_card tb_0e "write protection bits 0 1|RESULT: FAILED, NOTHING WRITTEN: the card is write-protected|writes: 0 blocks" runs=2 $B wp=1
found 0e_card_smaller_than_256_mb tb_0e "RESULT: FAILED, NOTHING WRITTEN: the card is smaller than 256 MB|writes: 0 blocks" runs=2 sectors=262144
found 0e_card_reads_behind_its_end tb_0e "IT WAS READ|RESULT: FAILED, NOTHING WRITTEN: the card's size or its way of counting|writes: 0 blocks" runs=2 $B bigger=1
found 0e_card_stays_in_start_up tb_0e "RESULT: FAILED, NOTHING WRITTEN: the card does not leave its start-up state|writes: 0 blocks" runs=1 stuck=1
for f in 2 3 4 5 6 7; do mutant 0e_spi_fault_$f tb_0e_f$f "$E|$S4 ok ok ok -- -- --   used: point 1" runs=2 $B; done
found 0e_program_tries_to_write_outside_guard_refuses tb_0e_out "THE GUARD HAS REFUSED A COMMAND|writes: 1 blocks to sectors 21878643 to 21878643, $ASIS|LEDs at the end 2" runs=2 $B
mutant 0e_program_tries_to_write_outside_guard_off tb_0e_out1 "writes: 1 blocks to sectors 21878643 to 21878643, $ASIS" runs=2 $B
mutant 0e_program_does_not_put_the_old_contents_back tb_0e_nor "RESULT: WRITE TEST PASSED|the card at the end: as it was" runs=2 $B
echo "a7b: $n of $t runs pass"
[ "$n" = "$t" ]
