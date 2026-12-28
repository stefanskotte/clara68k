#!/bin/sh
# The simulations of bench test 0f (docs/SDHS_TEST.md; an SD card read at 42.5 MHz), from the repository root
# (make -C tb a7f; also the third part of make -C tb a7).  The words are those of tb/a7/run_b.sh:
#   good NAME BINARY "TEXT|TEXT..." settings   the card sees nothing wrong and every text is in the output
#   found NAME BINARY "TEXT|..." settings      a fault of the card: the test must SAY so (the texts), and the
#                                              card still sees nothing wrong
#   mutant NAME BINARY "TEXT|..." settings     a deliberate fault of the design or the program: a run that
#                                              would be good without it must not be good
# The card's delays (tb/a7/tb_sdhs.cpp): the pins add 4,000 ps (tout=3000 tin=1000) unless set; in high
# speed mode the data of a bit is right from odly after the clock edge before its own until ohold after
# its own.  The sampling points lie at 0, 2,058, 3,822, 5,880, 7,938 and 9,702 ps of every 11,760; point 0
# is the system clock edge that raises the card's clock, points -12 to 11 are tried at 42.5 MHz.
A=${A7DIR:-build/a7}
n=0; t=0
ok()  { t=$((t + 1)); n=$((n + 1)); echo "pass  $1"; }
no()  { t=$((t + 1)); echo "FAIL  $1"; }
has() {
  f=$1; rest=$2
  while [ -n "$rest" ]; do
    one=${rest%%|*}; [ "$one" = "$rest" ] && rest="" || rest=${rest#*|}
    grep -q -F -- "$one" "$f" || { missing=$one; return 1; }
  done
  return 0
}
good() {
  name=$1; bin=$2; texts=$3; shift 3
  if $A/$bin "$@" > $A/f_$name.out 2>&1 && has $A/f_$name.out "$texts"; then ok "$name"; else no "$name (${missing:-the card complains})"; tail -4 $A/f_$name.out; fi; missing=""
}
found() {
  name=$1; bin=$2; texts=$3; shift 3
  if $A/$bin "$@" > $A/f_$name.out 2>&1 && has $A/f_$name.out "$texts"
  then ok "$name (said, as it must be: $(grep -m1 -F -- "${texts%%|*}" $A/f_$name.out | cut -c1-110))"; else no "$name: not said (${missing:-the card complains})"; fi; missing=""
}
mutant() {
  name=$1; bin=$2; texts=$3; shift 3
  if $A/$bin "$@" > $A/f_$name.out 2>&1 && has $A/f_$name.out "$texts"; then no "$name: NOT NOTICED"
  else ok "$name (noticed: $(grep -m1 '^BENCH: [^cLtb]' $A/f_$name.out | grep -v 'nothing wrong' | cut -c8-90)$( [ -n "$missing" ] && echo " missing: $missing" ))"; fi; missing=""
}
RO="the card saw nothing but reading commands"
C4=" 4 the card clock at the FPGA's own pin, 21.25 MHz, points 0 to 23: ---oooooooooooo---------"
# ---- the card's delay and what the report must say.  M: the marks of all runs, points -12 to 11
M="all 1 run(s) with this card:               "
BASE="$C4|high speed function: YES; it would switch now: yes|the card CONFIRMS high speed (function 1); speed field now 5A|wrong 0, not come 0|$RO|LEDs at the end 1"
good 0f_fast_card_ten_points tb_0f "$BASE|${M}......oooooooooo........|RESULT: GOOD: 10 point(s) without error in 96 sectors (0 MB) each; best clock edge: point -3 (-5.9 ns), room 5.9 ns before, 11.8 ns after; right from -11.8 to 5.9 ns; the longer check at point -3: 48 sectors without error, |13 the longer check at point -3: 4 places spread over the whole card, 12 sectors at each, read at 21.25 MHz and at 42.50 MHz|      oooo|48 sectors (0 MB): no error; |a bit differs from the bit before it in 49 of 100 places; nearly empty: 0 of 4 places|points -6 to 3|right from -13.8 to 27.3 ns (points -7 to 14); used: point 3|right from -35.3 to 5.9 ns (points -18 to 3)|command 6 as a question 1, as an order 1"
good 0f_card_at_14_ns_six_points tb_0f "$BASE|${M}..........oooooo........|RESULT: GOOD: 6 point(s) without error in 96 sectors (0 MB) each; best clock edge: point 0 (0.0 ns), room 3.8 ns before, 5.9 ns after|points -2 to 3" odly=14000
good 0f_card_at_16_ns_five_points_narrow tb_0f "${M}...........ooooo........|RESULT: NARROW: 5 point(s) without error in 96 sectors (0 MB) each; best clock edge: point 0 (0.0 ns), room 2.1 ns before, 5.9 ns after|points -1 to 3|$RO|LEDs at the end 3" odly=16000
good 0f_two_good_points_neither_a_clock_edge tb_0f "${M}.............oo.........|RESULT: NARROW: 2 point(s) without error in 96 sectors (0 MB) each; but none of them is an edge of the system clock|points 1 to 2|$RO|LEDs at the end 3" odly=20000 ohold=500
good 0f_one_good_point_between_the_edges tb_0f "${M}..............o.........|RESULT: NARROW: 1 point(s) without error in 96 sectors (0 MB) each; but none of them is an edge of the system clock|points 2 to 2|$RO|LEDs at the end 3" odly=22000 ohold=500
good 0f_one_good_point_a_clock_edge tb_0f "${M}............o...........|RESULT: NARROW: 1 point(s) without error in 96 sectors (0 MB) each; best clock edge: point 0 (0.0 ns), room 0.0 ns before, 0.0 ns after|points 0 to 0|$RO|LEDs at the end 3" odly=22000 ohold=500 tout=500 tin=500
good 0f_no_good_point tb_0f "10 42.50 MHz, high speed mode, points -12 to 11, first 4 sectors at each:|      ........................|RESULT: BAD: no sampling point reads the test area without error at 42.5 MHz|points 99 to -99|$RO|LEDs at the end 2" odly=23500 ohold=1800
good 0f_longer_pin_delays_window_moves tb_0f "${M}........oooooooooo......|RESULT: GOOD: 10 point(s)|points -4 to 5|it rises between 7.9 and 9.7 ns|$RO" tout=6000 tin=2000
good 0f_two_runs_are_added_up tb_0f "all 2 run(s) with this card:               ......oooooooooo........|RESULT: GOOD: 10 point(s) without error in 192 sectors (0 MB) each|all 2 run(s) with this card: 96 sectors in the longer check, errors: 0|the longer check at point -3: 96 sectors without error, |a7_0f_sdhs revision 3  run 2|$RO" runs=2
good 0f_slow_card tb_0f "$BASE|55 and 41: 31 times|RESULT: GOOD: 10 point(s)" busy=30 lat=40
good 0f_standard_capacity_1gb_with_high_speed tb_0f "the card: SD, standard capacity, 2097152 sectors (1024 MB)|RESULT: GOOD: 10 point(s)|$RO" kind=2 sectors=2097152
good 0f_card_smaller_than_the_test_area tb_0f_big "the reference: 1024 sectors from sector 0|13 the longer check at point -3: 64 places spread over the whole card, 16 sectors at each|1024 sectors (0 MB): no error; |RESULT: GOOD: 10 point(s) without error in 1024 sectors (0 MB) each|$RO" sectors=1024
found 0f_card_of_no_sectors tb_0f "RESULT: FAILED: the card's register of sizes says 0 sectors" sectors=64
good 0f_empty_card_is_said_to_be_a_weak_test tb_0f "in 0 of 100 places|NOTE: this part of the card is nearly empty|      eeee|nearly empty: 4 of 4 places|RESULT: GOOD|$RO" blank=1
# ---- cards without the function, cards that refuse, no card, a card changed or taken out
# (revision 3: a card that does not switch is read at 42.5 MHz all the same, in the mode it starts in.  By the
# settings its data is then right from tout + tin + dsdly after the falling edge until tout + tin after the next
# one: -2,760 to 15,760 ps, points -1 to 8)
W="RESULT: GOOD WITHOUT THE SWITCH (outside the specification: the card has not agreed to high speed): 10 point(s) without error in 96 sectors (0 MB) each; best clock edge: point 3 (5.9 ns), room 7.9 ns before, 9.7 ns after; right from -2.1 to 15.6 ns; the longer check at point 3: 48 sectors without error, "
NS="10 42.50 MHz, WITHOUT the switch (the mode the card starts in), points -12 to 11, first 4 sectors at each:|${M}...........oooooooooo...|$W|high speed mode 0 ps|as revision 3 means to|$RO|LEDs at the end 5"
good 0f_card_without_the_high_speed_function_is_good_without_the_switch tb_0f "high speed function: NO; it would switch now: NO|NO HIGH SPEED: the card says it has no high speed function.  42.5 MHz is tried all the same, WITHOUT THE SWITCH, which is outside the specification|command 6 as a question 1, as an order 0|13 the longer check at point 3: 4 places spread over the whole card, 12 sectors at each, read at 21.25 MHz and at 42.50 MHz|      oooo|48 sectors (0 MB): no error; |$NS" hs=0
good 0f_card_without_the_function_never_right_at_42_mhz tb_0f "NO HIGH SPEED: the card says it has no high speed function.  42.5 MHz is tried all the same|      ........................|RESULT: NO: the card has no high speed function, and WITHOUT THE SWITCH no sampling point reads the test area without error at 42.5 MHz|wrong 0, not come 0|$RO|LEDs at the end 3" hs=0 no42=1
found 0f_card_without_the_function_rare_error_in_the_longer_check tb_0f "      oxoo|48 sectors (0 MB): sectors with a wrong check sum 1, not come 0, blocks unlike the 21.25 MHz read 0|RESULT: NO: the card has no high speed function, and WITHOUT THE SWITCH the longer check found errors at 42.5 MHz at the chosen point (3): 1 in 48 sectors|${M}...........oooooooooo...|LEDs at the end 3" hs=0 badcrc=7779075,2
found 0f_card_with_the_function_wrong_bit_in_the_longer_check tb_0f "$C4|the card CONFIRMS high speed (function 1); speed field now 5A|$RO|LEDs at the end 2|      oxoo|sectors with a wrong check sum 0, not come 0, blocks unlike the 21.25 MHz read 1|RESULT: BAD: the longer check found errors at 42.5 MHz at the chosen point (-3): 1 in 48 sectors" baddata=7779075,2 runs=1
found 0f_card_taken_out_in_the_longer_check tb_0f "13 the longer check at point -3|RESULT: FAILED: the card stopped answering in the middle of the run (taken out?); this run does not count|seen: command 18 at 42.50 MHz, point -3|$RO" pull=1430
good 0f_card_that_does_not_know_command_6 tb_0f "the switch command (class 10): NO|command 6, the question: answer 04: REFUSED|NO HIGH SPEED: the card does not know the switch command (a card from before version 1.10).  42.5 MHz is tried all the same|command 6 as a question 0, as an order 0|$NS" nocmd6=1
good 0f_version_1_card_1gb tb_0f "the card: SD, version 1, 2097152 sectors (1024 MB)|four data lines: NO|NO HIGH SPEED: the card does not know the switch command|RESULT: GOOD WITHOUT THE SWITCH (outside the specification: the card has not agreed to high speed): 10 point(s)|$RO|LEDs at the end 5" kind=1 sectors=2097152
good 0f_card_says_yes_and_refuses_the_switch tb_0f "high speed function: YES; it would switch now: yes|function F|NO HIGH SPEED: the card REFUSES the switch (it had said yes to the question).  42.5 MHz is tried all the same|command 6 as a question 1, as an order 1|$NS" refuse=1
good 0f_no_card tb_0f "RESULT: no card (nothing answers)|a7_0f_sdhs revision 3  run 2" runs=2 kind=0
good 0f_another_card_is_put_in tb_0f "ANOTHER CARD than in the run before: the sums start again|all 1 run(s) with this card:               ..........oooooo........|RESULT: GOOD: 6 point(s)|RESULT: GOOD: 10 point(s)|name \"SMOTHER\"|$RO" runs=2 swap=1 odly2=14000
found 0f_card_taken_out_in_the_reference tb_0f "RESULT: FAILED: the card stopped answering in the middle of the run (taken out?); this run does not count|seen: command 18 at 21.25 MHz, point 3: answer 00, then: NO DATA CAME; at 5.31 MHz then: only FF|command 13: FF FF; after a longer wait: FF FF; after command 12 (answer FF): FF FF|the card was told to stop first|RESULT: GOOD: 10 point(s) without error in 96 sectors|all 1 run(s) with this card|$RO" runs=2 pull=120
found 0f_card_taken_out_at_42_mhz tb_0f "RESULT: FAILED: the card stopped answering in the middle of the run (taken out?); this run does not count|RESULT: GOOD: 10 point(s) without error in 96 sectors|$RO" runs=2 pull=700
found 0f_card_stays_in_start_up tb_0f "RESULT: FAILED: the card does not leave its start-up state|LEDs at the end 2" stuck=1
# ---- session H2: a card that takes its time to a read's first block (the specification allows 100 ms), and
# what is said when a card is slower than that.  The card complains if it is let go or sent a command in the
# middle of a read, so every `good` run of this file also shows that the program never does either.
SL="RESULT: GOOD: 10 point(s) without error in 96 sectors (0 MB) each; best clock edge: point -3 (-5.9 ns), room 5.9 ns before, 11.8 ns after"
good 0f_every_read_takes_2_ms tb_0f "$BASE|$SL|the first read after the start-up (sector 0 at 5.31 MHz): right, its block began 2.0 ms after the command|the longest wait for a block in this run: 2.0 ms|${M}......oooooooooo........" acc=2000
good 0f_first_read_after_start_up_takes_2_5_ms_two_runs tb_0f "$SL|its block began 2.5 ms after the command|a7_0f_sdhs revision 3  run 2|all 2 run(s) with this card:               ......oooooooooo........|$RO" acc1=2500 runs=2
good 0f_real_waits_first_read_takes_the_100_ms_allowed tb_0f_real "$BASE|$SL|its block began 100.0 ms after the command|the longest wait for a block in this run: 100.0 ms" acc1=100000 busy=30
found 0f_card_slower_than_allowed_is_said_with_what_was_seen tb_0f "RESULT: FAILED: sector 0 cannot be read at 5.31 MHz|the first read after the start-up (sector 0 at 5.31 MHz): NO DATA CAME|NOTE: 1 time(s) the card gave no answer after a read that went wrong, and was waited for; the last time:|seen: command 17 at 5.31 MHz, point 0: answer 00, then: NO DATA CAME; at 5.31 MHz then: a byte that was not FF (FE) after|command 13: FF FF; after a longer wait: 00 00|as this run expects|$RO" acc=6000 late=1
found 0f_card_that_must_be_told_to_stop_is_said tb_0f "RESULT: FAILED: sector 0 cannot be read at 5.31 MHz|1 time(s) it then had to be told to stop (command 12)|command 13: FF FF; after a longer wait: FF FF; after command 12 (answer 00): 00 00|$RO" acc=6000 late=1 wedge=1
mutant 0f_read_left_at_once_as_in_revision_1 tb_0f_leave "$BASE|$SL" acc=2000
found 0f_read_left_at_once_as_in_revision_1_stops_as_on_the_bench tb_0f_leave "RESULT: FAILED: the card stopped answering in the middle of the run (taken out?); this run does not count|seen: command 17 at 21.25 MHz, point -24: answer 7F" acc=2000 late=1 letgo=1
mutant 0f_true_answer_taken_for_the_block tb_0f_notail "$BASE|$SL" acc=2000
# ---- session H3: the new decisions with a deliberate fault
mutant 0f_card_with_the_function_is_not_switched tb_0f_noswitch "$C4|RESULT: GOOD"
mutant 0f_longer_checks_errors_do_not_count tb_0f_longok "RESULT: NO: the card has no high speed function, and WITHOUT THE SWITCH the longer check found errors" hs=0 badcrc=7779075,2
found 0f_longer_checks_errors_do_not_count_would_say_good tb_0f_longok "RESULT: GOOD WITHOUT THE SWITCH|      oxoo" hs=0 badcrc=7779075,2
mutant 0f_good_without_the_switch_is_called_good tb_0f_saygood "RESULT: GOOD WITHOUT THE SWITCH" hs=0
# ---- errors of the card: the test must count them and must not call the point good
found 0f_wrong_check_sum_in_the_reference tb_0f "the reference: 96 sectors from sector 0 at 21.25 MHz: wrong 1, not come 0|RESULT: FAILED: the reference cannot be read without errors at 21.25 MHz|LEDs at the end 2" badcrc=5,1
found 0f_wrong_check_sum_at_the_first_good_point tb_0f "point -6, -11.8 ns: sectors with a wrong check sum 1, not come 0, blocks unlike the reference 0|${M}......xooooooooo........|RESULT: GOOD: 9 point(s)" badcrc=5,2
found 0f_wrong_bit_with_a_fitting_check_sum_at_the_edge_point tb_0f "point -3, -5.9 ns: sectors with a wrong check sum 0, not come 0, blocks unlike the reference 1|${M}......oooxoooooo........|best clock edge: point 0 (0.0 ns), room 3.8 ns before, 5.9 ns after" baddata=50,5
FL="point -6, -11.8 ns: sectors with a wrong check sum|${M}......xooooooooo........|RESULT: GOOD: 9 point(s) without error in 96 sectors (0 MB) each; best clock edge: point 0 (0.0 ns), room 9.7 ns before, 5.9 ns after"
found 0f_a_rare_error_at_the_windows_first_point tb_0f "$FL|      ......oooooooooo........" flake=2500,60000
# ---- must-fail runs: the program and the design with a deliberate fault
mutant 0f_points_judged_by_the_first_look_alone tb_0f_nolong "$FL" flake=2500,60000
mutant 0f_phase_clocks_before_the_system_clock tb_0f "$BASE|RESULT: GOOD" phlead=1
found 0f_phase_clocks_before_the_system_clock_is_said tb_0f "RESULT: FAILED: the sampling phases are not in order" phlead=1
for f in 2 3 4; do mutant 0f_spi_fault_$f tb_0f_f$f "$BASE|${M}......oooooooooo........|right from -35.3 to 5.9 ns (points -18 to 3)"; done
mutant 0f_spi_fault_5_second_check_sum tb_0f_f5 "blocks unlike the reference 1|${M}......oooxoooooo........" baddata=50,5
# ---- the guard: programs that try what must not reach the card
G="Nothing more is sent to the card|$RO|BENCH: the card saw nothing wrong"
found 0f_program_tries_to_write_and_erase_guard_refuses tb_0f_try1 "RESULT: THE GUARD HAS REFUSED A COMMAND (rule 1)|$G" runs=2
found 0f_program_tries_command_6_for_another_group_guard_refuses tb_0f_try2 "RESULT: THE GUARD HAS REFUSED A COMMAND (rule 2)|$G|command 6 as a question 0, as an order 0" runs=2 letgo=1
found 0f_program_hides_an_erase_behind_chip_select_guard_refuses tb_0f_try3 "RESULT: THE GUARD HAS REFUSED A COMMAND (rule 3)|$G|as this run expects" runs=2 letgo=1
found 0f_program_sends_a_data_token_guard_refuses tb_0f_try4 "RESULT: THE GUARD HAS REFUSED A COMMAND (rule 1)|$G" runs=2
mutant 0f_program_tries_to_write_and_erase_guard_off tb_0f_try1_off "$RO" runs=1
mutant 0f_program_tries_command_6_for_another_group_guard_blind tb_0f_try2_off "$RO" runs=1
mutant 0f_program_hides_an_erase_behind_chip_select_guard_blind tb_0f_try3_off "$RO" runs=1
mutant 0f_program_sends_a_data_token_guard_off tb_0f_try4_off "$RO" runs=1
echo "a7f: $n of $t runs pass"
[ "$n" = "$t" ]
