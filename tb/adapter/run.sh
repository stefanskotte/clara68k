#!/bin/sh
# The adapter's regression, from the repository root (make -C tb adapter).
# Each line of the list is one run of the test ROM: a name and the bench's
# settings.  A run passes when the bench ends with status 0 and the console
# text equals tb/adapter/rom/rom.exp.  Runs marked "!" must fail in the bus
# checker (they test the checker); a must-fail run may also fail in the test
# ROM (its "FAIL nnnn" line), where the rule is one only the program can see.  Runs marked "@" must fail too and use the
# build whose grid constant is wrong.  Runs marked "%" must fail and use the
# build with the fault register (fault=N breaks one rule of the adapter; the
# bits are listed in tb/adapter/README.md).  Runs marked "+" use the build that
# takes the SDRAM's read data at the rising edge; "+!" must fail there.
# Runs marked "~" are the random test of the caches (tb_cache_rt.cpp).
A=${ADIR:-build/adapter}
L=$A/runs.txt
: > $L
for p in 0 1 2 3 4 5 6 7 8 9 10 11; do
  echo "phase_$p phase=$p" >> $L
  echo "phase_${p}_random_waits phase=$p waits=3 seed=$((p + 2))" >> $L
done
# DTACK from early enough for a cycle without waits (4 clocks of 7M) up to late, in 10 ns steps
# (Since the 12x default pair is PHASE_OFS 1 with DTACK_LAT 3, a 68000's own limit lies at 170 ns after AS on this
# model's delays: up to 169.9 ns the cycle has 4 clocks of 7M, from 171 ns on it has 5, for the adapter and for a
# 68000.  165 and 175 ns stand on its two sides.  Between 170.0 and 170.9 ns the adapter still takes a DTACK
# that is up to 0.7 ns late for a 68000's 10 ns of set-up: the pair's look is that much laxer than the data
# sheet's number.  The run at 170.5 ns shows that the checker sees it; it is a known property of the pair and no
# fault of the run (docs/ADAPTER_SPEC.md 4.4, question O-320).  DTACK_LAT 2 is laxer by a whole system clock more:
# its run at 176 ns must fail too, which is why 1 and 2 is not the default.)
for d in 60 100 110 120 130 140 150 160 165 175 180 190 200 210 220 230 240 250 260 270 280 300 320 340; do
  echo "dtack_${d}ns phase=$((d % 12)) dtack=$d data=$((d + 106)) seed=$d" >> $L
done
echo "!dtack_170.5ns_taken_0.5ns_later_than_a_68000_takes_it phase=2 dtack=170.5 data=276 seed=170 expect=fail max=3000000" >> $L
echo "!variant_dtack_lat_2_takes_a_dtack_6ns_late_for_a_68000 phase=8 dtack=176 data=282 seed=176 bin=lat2 id=12C4 expect=fail max=3000000" >> $L
echo "dtack_60ns_random_waits phase=7 dtack=60 data=160 waits=5 seed=77" >> $L
echo "two_wait_clocks_always phase=3 wbase=2" >> $L
echo "7M_pin_seen_a_clock_later phase=4 buf7=10" >> $L
echo "7M_skew_plus_2ns phase=9 skew=2 waits=2" >> $L
echo "7M_skew_minus_2ns phase=10 skew=-2 waits=2" >> $L
echo "!data_valid_too_late_for_a_68000 phase=1 dtack=100 data=420 expect=fail max=3000000" >> $L
echo "!outputs_70ns_late phase=2 tco=70 expect=fail max=3000000" >> $L
# (the build with PHASE_OFS 4: three system clocks early since the 12x default is 1; one early when it was 3)
echo "@grid_three_clocks_early phase=0 expect=fail max=3000000" >> $L
# interrupts: the three IPL lines change up to 120 ns apart; slow lines
echo "ipl_lines_60ns_apart phase=5 iplskew=60 waits=1 seed=5" >> $L
echo "ipl_lines_120ns_apart phase=2 iplskew=120 seed=9" >> $L
echo "ipl_lines_follow_after_280ns phase=8 ipl=280 iplskew=20 seed=3" >> $L
echo "ipl_lines_one_after_the_other_60ns_steps phase=6 iplskew=120 iplfix=1" >> $L
echo "%no_ipl_filter phase=6 iplskew=120 iplfix=1 fault=1 expect=fail" >> $L
echo "%no_settling_after_interrupt_register_writes phase=0 fault=2 expect=fail" >> $L
echo "%interrupt_level_not_hidden_during_the_clearing_write phase=0 fault=4 expect=fail" >> $L
# bus arbitration: a second master asks for the bus at random moments through the whole ROM
echo "second_master_every_20_clocks phase=1 brrand=20 seed=11" >> $L
echo "second_master_every_20_clocks_random_waits phase=7 brrand=20 waits=2 seed=12" >> $L
echo "second_master_every_6_clocks phase=4 brrand=6 waits=1 seed=13" >> $L
echo "second_master_every_90_clocks_slow_dtack phase=10 brrand=90 dtack=300 data=400 seed=14" >> $L
echo "%bus_given_away_inside_a_read_modify_write phase=0 fault=8 expect=fail" >> $L
echo "!second_master_takes_the_bus_without_BG phase=3 brearly=1 brrand=20 expect=fail max=3000000" >> $L
# the Chip RAM write queue: another access goes to the bus before the queued writes
echo "%other_accesses_overtake_queued_writes phase=0 fault=16 expect=romfail" >> $L
# HALT from outside is not obeyed
echo "%cycles_start_while_HALT_is_low phase=0 fault=32 expect=fail" >> $L
# the SDRAM: its clock and data delayed against the system clock (sdd = the clock's delay on its
# way out plus the data's on its way in).  Falling-edge capture holds up to about 6.3 ns,
# rising-edge capture from about 3.4 ns
echo "sdram_loop_delay_2ns phase=3 sdd=2 seed=21" >> $L
echo "sdram_loop_delay_4ns phase=5 sdd=4 waits=2 seed=22" >> $L
# (SI1) SI=1, the build for the SoftIce module: its memory's access time with latency 2 is 6.0 ns, not 5.4, so
# the falling edge holds up to 5.75 ns: the run at 6 ns is one at 5.5 there, and 6.5 must fail
SDF=6; case $A in *si) SDF=5.5; echo "!sdram_loop_delay_6.5ns phase=8 sdd=6.5 expect=any max=9000000" >> $L ;; esac
echo "sdram_loop_delay_${SDF}ns phase=8 sdd=$SDF brrand=20 seed=23" >> $L
echo "sdram_slow_access_time_6ns_delay_0 phase=1 tac=6.0 seed=24" >> $L
echo "!sdram_loop_delay_7ns phase=3 sdd=7 expect=any max=9000000" >> $L
echo "+rising_edge_capture_loop_delay_4ns phase=2 sdd=4 seed=25 id=13E4" >> $L
echo "+rising_edge_capture_loop_delay_6ns phase=6 sdd=6 waits=2 seed=26 id=13E4" >> $L
echo "+rising_edge_capture_loop_delay_9ns phase=9 sdd=9 brrand=20 seed=27 id=13E4" >> $L
echo "+!rising_edge_capture_loop_delay_2ns phase=2 sdd=2 expect=any max=9000000" >> $L
# rules of the SDRAM broken (the model objects), and of the write buffer (the test ROM notices)
echo "%sdram_precharge_time_one_clock phase=0 fault=256 expect=fail" >> $L
echo "%sdram_refresh_at_half_the_rate phase=0 fault=512 expect=fail" >> $L
# (S7) Whether the test ROM meets this fault depends on where its cases fall against the SDRAM's refresh and the
# write buffer: under translation (make MMU=1 IDENT=1) S6's build met it at 5 of 8 phases tried and S7's, whose
# bus fault frames are 56 word writes longer in this ROM, at 4 of 8, phase 0 no longer among them.
# (S8b, 26 December 2026) With the bus timing default 1 and 3 the cases fall elsewhere again: under translation
# the ROM meets it at 10 of the 12 phases, and phase 1, which this line had for that build since S7, is one of
# the two where it does not (1 and 7).  Phase 0 meets it in both builds.
ph=0
echo "%sdram_reads_overtake_buffered_writes phase=$ph fault=1024 expect=romfail" >> $L
# A3's two: Chip RAM writes not queued (the bench's stopwatch objects), fast RAM stops while
# another master has the bus (the test ROM notices)
echo "%chip_ram_writes_not_queued phase=0 fault=2048 expect=fail" >> $L
echo "%fast_ram_waits_for_the_amiga_bus phase=0 fault=4096 expect=romfail" >> $L
# The caches without the core ("~": tb_cache_rt, no test ROM): random accesses at both ports,
# every answer compared with a plain memory model.  "~%" must fail: one rule of the caches is
# taken away (fault=N) and the comparison, or a rule about the cache's events, must notice.
for sd in 1 2 3 4; do echo "~random_accesses_seed_$sd n=20000000 seed=$sd" >> $L; done
echo "~random_accesses_program_like_seed_5 n=20000000 seed=5 mix=1" >> $L
echo "~random_accesses_program_like_seed_6 n=20000000 seed=6 mix=1" >> $L
echo "~random_accesses_no_control_events n=10000000 seed=7 quiet=1" >> $L
echo "~%writes_do_not_reach_the_instruction_cache n=3000000 seed=5 fault=64 expect=fail" >> $L
echo "~%reads_do_not_wait_for_pending_writes n=3000000 seed=5 fault=128 expect=fail" >> $L
echo "~%cache_clr_ignored n=3000000 seed=5 fault=8192 expect=fail" >> $L
echo "~%instruction_cache_ignores_its_switch n=3000000 seed=5 fault=16384 expect=fail" >> $L
# (C1) the cache switch (docs/ADAPTER_SPEC.md 13.5): CACR never written (the levels at the port change at random and
# must not matter), and one run for each rule of the switch that is broken by a bit of faultc
echo "~random_accesses_CACR_never_written n=10000000 seed=4 sw=0" >> $L
echo "~%data_cache_ignores_its_switch n=3000000 seed=5 faultc=1 expect=fail" >> $L
echo "~%data_cache_does_not_follow_writes_while_off n=3000000 seed=5 faultc=2 expect=fail" >> $L
echo "~%read_past_the_data_cache_writes_its_memory n=3000000 seed=5 faultc=4 expect=fail" >> $L
echo "~%read_past_the_data_cache_writes_its_tags n=3000000 seed=5 faultc=8 expect=fail" >> $L
echo "~%data_cache_ignores_freeze n=3000000 seed=5 faultc=16 expect=fail" >> $L
echo "~%read_over_two_past_the_data_cache_takes_its_words_from_the_cache n=3000000 seed=5 faultc=32 expect=fail" >> $L
echo "~%CACR_rules_without_being_written n=3000000 seed=5 faultc=64 expect=fail" >> $L
echo "~%RESET_instruction_does_not_give_the_caches_back n=3000000 seed=5 faultc=128 expect=fail" >> $L
echo "~%instruction_cache_does_not_follow_writes_while_off n=3000000 seed=5 faultc=512 expect=fail" >> $L
echo "~%strict_mode_ignored n=3000000 seed=5 faultc=1024 expect=fail" >> $L
echo "~%reset_does_not_give_the_caches_back n=3000000 seed=5 faultc=2048 expect=fail" >> $L
echo "~%line_fill_kept_after_a_write_to_its_line n=3000000 seed=5 fault=65536 expect=fail" >> $L
echo "~%hits_not_held_during_a_write n=3000000 seed=5 fault=131072 expect=fail" >> $L
echo "~%cache_clre_ignored n=3000000 seed=5 fault=262144 expect=fail" >> $L
echo "~%writes_do_not_update_the_data_cache n=3000000 seed=5 fault=524288 expect=fail" >> $L
echo "~%line_fill_leaves_the_replaced_line_among_the_recent_ones n=3000000 seed=5 fault=268435456 expect=fail" >> $L
echo "~%second_line_of_a_read_over_two_not_looked_up n=3000000 seed=5 fault=536870912 expect=fail" >> $L
echo "~%reads_over_two_long_words_do_not_wait_for_pending_writes n=3000000 seed=5 fault=1073741824 expect=fail" >> $L
echo "~%a_write_does_not_stop_the_next_lines_look_up n=3000000 seed=5 fault=2147483648 expect=fail" >> $L
# the caches' rules, where the test ROM itself notices (its cache cases, checks $19xx)
echo "%rom_writes_do_not_reach_the_instruction_cache phase=0 fault=64 expect=romfail" >> $L
echo "%rom_cache_clr_ignored phase=0 fault=8192 expect=romfail" >> $L
echo "%rom_instruction_cache_ignores_its_switch phase=0 fault=16384 expect=romfail" >> $L
# (C1) the cache switch on the whole design (the test ROM's checks $1Axx and $1Bxx)
echo "%rom_data_cache_ignores_its_switch phase=0 fault3=1 expect=romfail" >> $L
echo "%rom_data_cache_does_not_follow_writes_while_off phase=0 fault3=2 expect=romfail" >> $L
echo "%rom_read_past_the_data_cache_writes_its_memory phase=0 fault3=4 expect=romfail" >> $L
echo "%rom_read_past_the_data_cache_writes_its_tags phase=0 fault3=8 expect=any max=16000000" >> $L
echo "%rom_data_cache_ignores_freeze phase=0 fault3=16 expect=romfail" >> $L
echo "%rom_read_over_two_past_the_data_cache_takes_its_words_from_the_cache phase=0 fault3=32 expect=romfail" >> $L
echo "%rom_CACR_rules_without_being_written phase=0 fault3=64 expect=romfail" >> $L
echo "%rom_RESET_instruction_does_not_give_the_caches_back phase=0 fault3=128 expect=romfail" >> $L
case $A in *030*) echo "%rom_68030_data_cache_never_gets_its_own_bits phase=0 fault3=256 expect=romfail" >> $L ;; esac
echo "%rom_instruction_cache_does_not_follow_writes_while_off phase=0 fault3=512 expect=romfail" >> $L
echo "%rom_strict_mode_ignored phase=0 fault3=1024 expect=romfail" >> $L
echo "%rom_reset_does_not_give_the_caches_back phase=0 fault3=2048 expect=romfail" >> $L
# (S5b) Under translation too (make MMU=1 IDENT=1). In S5 this fault was not seen there and a run that had to pass
# stood in its place: a page's code and data shared one entry of the translation cache, so a fetch behind a write
# to its page came after a search of the tables, long after the write. Since the function code is in the index
# (O-180) the fetch is three clocks behind the write, and the adapter's hold is again what gives it the new word.
echo "%rom_hits_not_held_during_a_write phase=0 fault=131072 expect=romfail" >> $L
echo "%rom_cache_clre_ignored phase=0 fault=262144 expect=romfail" >> $L
echo "%rom_writes_do_not_update_the_data_cache phase=0 fault=524288 expect=romfail" >> $L
# the control board and MapROM (session A6): one rule taken away each; the test ROM notices
# (checks $13xx and $14xx), and so does the random test
i=0
for r in map_change_not_signalled_to_the_instruction_cache load_bit_not_cleared_by_reset reset_vectors_not_from_the_image \
         active_bit_cleared_by_reset register_writes_without_the_key writes_to_the_active_image_not_dropped; do
  f=$((1048576 << i)); i=$((i + 1))
  echo "%rom_$r phase=0 fault=$f expect=romfail" >> $L
  echo "~%$r n=3000000 seed=5 fault=$f expect=fail" >> $L
done
# The neighbours of the 12x default pair (PHASE_OFS 1, DTACK_LAT 3 since 26 December 2026; docs/ADAPTER_SPEC.md
# 4.4): the same ROM, text and checks.  "bin=x" is the build tb_adapter_x.  PHASE_OFS 0 and 2 are the grid one
# system clock later and earlier; DTACK_LAT 2 and 4 the look at DTACK one clock later and earlier (2 is the
# other form of the look, CAP_NOW in b64_bus.v).  PHASE_OFS 4 is right only where 7M is seen later, and
# PHASE_OFS 0 is wrong where 7M is seen 26 ns later: the two must-fail builds, one at each end
echo "variant_phase_ofs_0 phase=7 bin=ofs0 id=03C4" >> $L
echo "variant_phase_ofs_0_random_waits phase=1 waits=3 seed=34 brrand=20 bin=ofs0 id=03C4" >> $L
echo "!variant_phase_ofs_0_7M_seen_26ns_later phase=5 buf7=26 bin=ofs0 id=03C4 expect=fail max=3000000" >> $L
echo "variant_phase_ofs_2 phase=2 bin=ofs2 id=23C4" >> $L
echo "variant_phase_ofs_2_random_waits phase=9 waits=3 seed=31 brrand=20 bin=ofs2 id=23C4" >> $L
echo "variant_phase_ofs_4_7M_seen_a_clock_later phase=8 buf7=16 bin=ofs id=43C4" >> $L
echo "variant_phase_ofs_4_later_random_waits phase=3 buf7=16 waits=3 seed=32 brrand=20 bin=ofs id=43C4" >> $L
for v in 2 4; do
  echo "variant_dtack_lat_$v phase=4 bin=lat$v id=1${v}C4" >> $L
  echo "variant_dtack_lat_${v}_random_waits phase=11 waits=3 seed=33 brrand=20 bin=lat$v id=1${v}C4" >> $L
  for d in 100 130 160 190 220 250 280; do echo "variant_dtack_lat_${v}_dtack_${d}ns phase=$((d % 12)) dtack=$d data=$((d + 106)) seed=$d bin=lat$v id=1${v}C4" >> $L; done
done
# the build without boards: the ROM's text is right up to autoconfig, which then finds nothing
echo "plain_up_to_autoconfig phase=1 plain=1 bin=plain text=plain expect=romfail" >> $L
echo "plain_no_boards phase=6 plain=1 bin=plain rom=dbg sel=7 id=13D4" >> $L
# the debug channel (dbg_check.h): every run that must pass compares its counts and its traces with the
# model's record.  Here: commands while the ROM runs, and the small ROM (rom/dbg.s), a run for each reason
echo "debug_commands phase=5 waits=3 cmds=1" >> $L
# the build's number: `id` with the version of the lines (2: last digit 4 at 12x, 5 at 14x) and the item `b`
# (revision, and 1 with the FPU): the bench must object to version 1's number and to the other build's `b`
echo "!debug_id_of_version_1 phase=0 id=13C1 expect=dbg" >> $L
echo "!debug_item_b_of_the_build_with_the_fpu phase=0 b=11 expect=dbg" >> $L
echo "!debug_item_b_of_the_build_without_the_fpu phase=3 b=10 bin=fpu expect=dbg" >> $L
# ... and to the other processor's `b` (its second digit has 2 more for the 68030)
case $A in *030*) echo "!debug_item_b_of_the_68020_build phase=6 b=10 expect=dbg" >> $L ;;
           *)     echo "!debug_item_b_of_the_68030_build phase=6 b=12 expect=dbg" >> $L ;; esac
echo "debug_double_bus_fault phase=0 bin=wd rom=dbg sel=1 trig=H" >> $L
echo "debug_cycle_without_answer phase=3 bin=wd rom=dbg sel=2 trig=S" >> $L
echo "debug_no_cycles phase=6 bin=wd rom=dbg sel=3 trig=W" >> $L
echo "debug_bus_kept_by_another_master phase=9 bin=wd rom=dbg sel=4 trig=G" >> $L
echo "debug_address_error phase=11 bin=wd rom=dbg sel=5 trig=E" >> $L
# a bitstream loaded while the Amiga runs: everything let go for 1 ms in the middle of the work
for c in 1500007 3000000 6000011 9000005; do echo "loaded_under_a_running_amiga_at_$c phase=$((c % 12)) reload=$c waits=1" >> $L; done
# the ROM link (specification 8.1, W-1): a device in the Kickstart socket that counts reads.  Every bus
# cycle in the ROM space is compared with a list, in number and order, with interrupts arriving
echo "rom_link phase=0 rom=link link=1" >> $L
echo "rom_link_random_waits phase=5 waits=3 seed=41 rom=link link=1" >> $L
echo "rom_link_second_master phase=9 waits=1 brrand=20 seed=42 rom=link link=1" >> $L
echo "rom_link_dtack_60ns phase=7 dtack=60 data=160 rom=link link=1" >> $L
echo "rom_link_dtack_lat_2 phase=2 waits=2 seed=43 rom=link link=1 bin=lat2 id=12C4" >> $L
echo "rom_link_dtack_lat_4 phase=10 waits=2 seed=44 rom=link link=1 bin=lat4 id=14C4" >> $L
echo "%rom_link_one_read_of_the_rom_run_twice phase=0 fault=67108864 rom=link link=1 expect=fail" >> $L
echo "%rom_link_a_data_cache_over_the_rom phase=0 fault=134217728 rom=link link=1 expect=fail" >> $L
# (session R1) no pause between two accesses on the Amiga bus (rom/nogap.s, gap_check.h, specification 4.11): the
# order, strobes and data of every cycle in the test's part of Chip RAM and in the register space, and S0 behind
# S7 where the rule gives it, at each of 7M's twelve clocks, with waits, another master, an early DTACK, the other
# capture stages and 14x.  The must-fail runs: no early answer, no late start, the answer a clock too soon (the
# program does not get through), a start up to 15 clocks after step 0 (the function code's time before AS), and a
# start at S7's end although another master asks (it waits more than 100 clocks for the bus)
for p in 0 1 2 3 4 5 6 7 8 9 10 11; do echo "no_pause_phase_$p phase=$p rom=nogap nogap=1" >> $L; done
echo "no_pause_random_waits phase=5 waits=3 seed=101 rom=nogap nogap=1" >> $L
echo "no_pause_second_master_random_waits phase=9 waits=1 brrand=20 seed=102 rom=nogap nogap=1" >> $L
echo "no_pause_second_master_every_6_clocks phase=4 waits=1 brrand=6 seed=103 rom=nogap nogap=1" >> $L
echo "no_pause_dtack_60ns phase=7 dtack=60 data=160 rom=nogap nogap=1" >> $L
echo "no_pause_dtack_lat_2 phase=2 waits=2 seed=104 rom=nogap nogap=1 bin=lat2 id=12C4" >> $L
echo "no_pause_dtack_lat_4 phase=10 waits=2 seed=105 rom=nogap nogap=1 bin=lat4 id=14C4" >> $L
echo "x14_no_pause phase=0 rom=nogap nogap=1 bin=14" >> $L
echo "x14_no_pause_second_master_random_waits phase=7 waits=2 brrand=20 seed=106 rom=nogap nogap=1 bin=14" >> $L
echo "%no_pause_without_the_early_answer phase=0 fault4=32768 rom=nogap nogap=1 expect=fail" >> $L
echo "%no_pause_without_the_late_start phase=0 fault4=65536 rom=nogap nogap=1 expect=fail" >> $L
echo "%no_pause_answer_a_clock_too_soon phase=0 fault4=131072 rom=nogap nogap=1 expect=fail max=3000000" >> $L
echo "%no_pause_start_up_to_15_clocks_late phase=0 fault4=262144 rom=nogap nogap=1 expect=fail" >> $L
echo "%no_pause_start_although_another_master_asks phase=0 fault4=524288 rom=nogap nogap=1 expect=fail" >> $L
# (session Q1) the interrupt just behind the write that disables it (rom/irqoff.s, irq_check.h, specification 6.1):
# a request at every clock around the write, the write at each of 7M's twelve clocks, levels 1 to 6.  The first run
# is the whole sweep (107,640 trials); sel=1 is a third of it.  The must-fail runs: the level not hidden during the
# access, no settling time, the first clock of the access not hidden, and the rule as it was before session Q1
echo "irq_behind_the_disabling_write phase=0 rom=irqoff irqoff=1 max=600000000" >> $L
echo "irq_behind_the_disabling_write_lines_60ns_apart phase=7 iplskew=60 seed=51 rom=irqoff irqoff=1 sel=1 max=300000000" >> $L
echo "irq_behind_the_disabling_write_lines_follow_after_280ns phase=4 ipl=280 iplskew=20 seed=52 rom=irqoff irqoff=1 sel=1 max=300000000" >> $L
echo "irq_behind_the_disabling_write_random_waits_second_master phase=10 waits=2 brrand=20 seed=53 rom=irqoff irqoff=1 sel=1 max=400000000" >> $L
echo "%irq_behind_the_disabling_write_level_not_hidden phase=0 fault=4 rom=irqoff irqoff=1 sel=1 expect=fail max=40000000" >> $L
echo "%irq_behind_the_disabling_write_no_settling phase=0 fault=2 rom=irqoff irqoff=1 sel=1 expect=fail max=40000000" >> $L
# (not with the 68030's translation on, make MMU=1 IDENT=1: there b64_top.v's ipl_blk hides the level from the core's
# own request to the clock in which the port's hiding takes over, so this clock is covered twice and taking the
# port's away shows nothing: the full sweep with fault=32768 passes there, tried in session Q1)
[ -n "$IDENT" ] || echo "%irq_behind_the_disabling_write_first_clock_not_hidden phase=0 fault=32768 rom=irqoff irqoff=1 sel=1 expect=fail max=300000000" >> $L
echo "!irq_behind_the_disabling_write_by_the_rule_before_session_q1 phase=0 strict=1 rom=irqoff irqoff=1 sel=1 expect=fail max=40000000" >> $L
# 14x (b64_clk.v, the bench is the PLL): the phases of 7M with and without random waits, the new clock's
# place against the reference (pll=), DTACK, interrupts, another master, the SDRAM's loop delay, a start under
# a running Amiga, the ROM link.  The bench also checks that the PLL's reference never moves against 7M
for p in 0 1 2 3 4 5 6 7 8 9 10 11; do
  echo "x14_phase_$p phase=$p bin=14" >> $L
  echo "x14_phase_${p}_random_waits phase=$p waits=3 seed=$((p + 60)) pll=$((p % 6)) bin=14" >> $L
done
for d in 60 100 120 140 160 180 200 220 240 260 280 300 320 340; do echo "x14_dtack_${d}ns phase=$((d % 12)) dtack=$d data=$((d + 106)) seed=$d bin=14" >> $L; done
echo "x14_new_clock_1ns_early phase=4 pll=-1 bin=14" >> $L
echo "x14_new_clock_5ns_late phase=7 pll=5 bin=14" >> $L
echo "x14_7M_skew_plus_2ns phase=9 skew=2 waits=2 bin=14" >> $L
echo "x14_7M_skew_minus_2ns phase=10 skew=-2 waits=2 bin=14" >> $L
echo "x14_reference_a_step_earlier phase=3 pll=5 waits=2 seed=71 bin=14ref3 id=73E5" >> $L
echo "x14_reference_a_step_later phase=8 pll=2 waits=2 seed=72 bin=14ref5 id=93E5" >> $L
echo "x14_dtack_lat_4 phase=11 waits=3 seed=73 brrand=20 bin=14lat4 id=84E5" >> $L
echo "x14_ipl_lines_skewed phase=5 ipl=100 iplskew=120 seed=74 bin=14" >> $L
echo "x14_second_master_every_20_clocks_random_waits phase=7 brrand=20 waits=2 seed=75 bin=14" >> $L
echo "x14_second_master_every_6_clocks phase=4 brrand=6 waits=1 seed=76 bin=14" >> $L
echo "x14_sdram_loop_delay_3ns phase=2 sdd=3 seed=77 bin=14" >> $L
echo "x14_sdram_loop_delay_6ns phase=6 sdd=6 waits=2 seed=78 bin=14" >> $L
echo "x14_sdram_loop_delay_9ns phase=9 sdd=9 brrand=20 seed=79 bin=14" >> $L
echo "x14_sdram_cas_latency_2 phase=1 waits=1 seed=80 bin=14cl2" >> $L
echo "x14_sdram_falling_edge_loop_delay_4ns phase=3 sdd=4 seed=81 bin=14fall id=83C5" >> $L
for c in 1500007 6000011; do echo "x14_loaded_under_a_running_amiga_at_$c phase=$((c % 12)) reload=$c waits=1 bin=14" >> $L; done
echo "x14_rom_link phase=0 rom=link link=1 bin=14" >> $L
echo "x14_rom_link_second_master phase=9 waits=1 brrand=20 seed=82 rom=link link=1 bin=14" >> $L
echo "!x14_grid_one_clock_early phase=0 expect=fail max=3000000 bin=14ofs id=93E5" >> $L
echo "!x14_new_clock_4ns_early phase=0 pll=-4 expect=fail max=3000000 bin=14" >> $L
echo "!x14_sdram_loop_delay_2ns phase=2 sdd=2 expect=any max=9000000 bin=14" >> $L
echo "!x14_sdram_falling_edge_loop_delay_6ns phase=3 sdd=6 expect=any max=9000000 bin=14fall id=83C5" >> $L
for sd in 1 2 3; do echo "~x14_random_accesses_seed_$sd n=20000000 seed=$((sd + 20)) mix=$((sd / 3)) bin=cache_rt14" >> $L; done
# the build with the FPU: its small ROM (rom/fpu.s: CPU space, arithmetic, an exception) and the test ROM
echo "fpu_rom phase=0 rom=fpu bin=fpu" >> $L
echo "fpu_rom_random_waits phase=5 waits=3 seed=91 brrand=20 rom=fpu bin=fpu" >> $L
echo "fpu_test_rom phase=3 bin=fpu" >> $L
echo "fpu_test_rom_random_waits phase=10 waits=3 seed=92 brrand=20 bin=fpu" >> $L
echo "x14_fpu_rom phase=2 rom=fpu bin=14fpu" >> $L
echo "x14_fpu_rom_random_waits phase=7 waits=3 seed=93 brrand=20 rom=fpu bin=14fpu" >> $L
echo "x14_fpu_test_rom_random_waits phase=8 waits=3 seed=94 bin=14fpu" >> $L
echo "!fpu_rom_on_the_build_without_it phase=0 rom=fpu expect=romfail" >> $L
# (S9) the 68030 build: the faster form of translation, with the program's own tables (rom/xlat.s)
case $A in *030*)
  echo "xlat phase=0 rom=xlat" >> $L
  echo "xlat_random_waits phase=5 waits=3 seed=95 rom=xlat" >> $L
  echo "xlat_second_master phase=9 waits=1 brrand=20 seed=96 rom=xlat" >> $L
  echo "xlat_sdram_loop_delay_${SDF}ns phase=8 sdd=$SDF brrand=6 seed=97 rom=xlat" >> $L
  echo "xlat_fpu_build phase=3 waits=2 seed=98 rom=xlat bin=fpu" >> $L
  echo "x14_xlat phase=7 waits=2 seed=99 rom=xlat bin=14" >> $L ;;
esac
# the PLAIN build finds no board: the failure number of the first autoconfig test
(head -13 tb/adapter/rom/rom.exp; echo "FAIL 1101") > $A/plain.exp
# ONLY=text: just the runs with that text in their line
[ -z "$ONLY" ] || { grep -e "$ONLY" $L > $L.only; mv $L.only $L; }
# (F1) RUNLIST=file: that list in place of the one above, with its results in RUNRES (tb/fast/run.sh)
[ -z "$RUNLIST" ] || L=$RUNLIST
R=${RUNRES:-$A/results.txt}
# eight runs at a time (TBJ=N: N).  TBJ=auto: one run at a time while the machine's load is 7 or more, three below
# that (the rule of a shared machine): three workers, of which the second and third wait while the load is high
rm -rf $A/.slot1 $A/.slot2 $A/.slot3
case "$TBJ" in auto) NP=3; export TBGATE=1 ;; *) NP=${TBJ:-8}; unset TBGATE ;; esac
xargs < $L -P $NP -L 1 sh -c '
  A=${ADIR:-build/adapter}
  if [ -n "$TBGATE" ]; then
    slot=
    while [ -z "$slot" ]; do
      n=1; [ "$(sysctl -n vm.loadavg | awk "{ print int(\$2) }")" -ge 7 ] || n=3
      for i in 1 2 3; do [ $i -le $n ] || break; if mkdir $A/.slot$i 2> /dev/null; then slot=$i; break; fi; done
      [ -n "$slot" ] || sleep 3
    done
    trap "rmdir $A/.slot$slot" EXIT
  fi
  name=$0; bin=$A/tb_adapter; must=pass; rom=rom; exp=tb/adapter/rom/rom.exp; want=
  case $name in
    ~%*) must=fail; bin=$A/tb_cache_rt ;;
    ~*) bin=$A/tb_cache_rt ;;
    !*) must=fail ;;
    @*) must=fail; bin=$A/tb_adapter_ofs ;;
    %*) must=fail; bin=$A/tb_adapter_flt ;;
    +!*) must=fail; bin=$A/tb_adapter_re ;;
    +*) bin=$A/tb_adapter_re ;;
  esac
  for a in "$@"; do case $a in
    bin=cache_rt*) bin=$A/tb_${a#bin=} ;;
    bin=*) bin=$A/tb_adapter_${a#bin=} ;;
    rom=*) rom=${a#rom=}; exp=/dev/null ;;
    text=plain) exp=$A/plain.exp ;;
    text=PASS) exp=; want=PASS ;;
  esac; done
  f=$A/run_$(echo $name | tr -d "!@%+~")
  case $name in
    ~*) if $bin "$@" > $f.out 2> $f.err; then st=0; else st=1; fi
        if [ $must = pass ] && [ $st = 0 ]; then echo "pass  $name: $(grep "random test" $f.err | sed "s/ (.*//; s/.*clocks: //"), $(tail -1 $f.err | sed "s/.*; //")"; exit 0; fi
        if [ $must = pass ]; then echo "FAIL  $name"; grep -m3 CHECK $f.err; exit 0; fi ;;
    *)  if $bin $A/$rom.bin "$@" > $f.out 2> $f.err; then st=0; else st=1; fi ;;
  esac
  if [ $must = pass ]; then
    if [ $st = 0 ] && { [ -z "$exp" ] || cmp -s $exp $f.out; } && { [ -z "$want" ] || grep -q "^$want\$" $f.out; }; then echo "pass  $name: $(grep "checker errors" $f.err | sed "s/.*clocks; //")"
    else echo "FAIL  $name"; tail -4 $f.err; fi
  else
    if [ $st = 0 ]; then echo "pass  $name (the run fails, as it must; first message: $( (grep -m1 CHECK $f.err || grep -m1 FAIL $f.out || grep -m1 "DEBUG CHANNEL" $f.err) | sed "s/.*]: //"))"
    else echo "FAIL  $name: the run did not fail"; fi
  fi' > $R
grep -v '^pass' $R
n=$(grep -c '^pass' $R); t=$(wc -l < $L | tr -d ' ')
echo "${RUNNAME:-adapter}: $n of $t runs pass"
[ "$n" = "$t" ]
