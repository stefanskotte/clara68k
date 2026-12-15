#!/bin/sh
# The adapter's regression, from the repository root (make -C tb adapter).
# Each line of the list is one run of the test ROM: a name and the bench's
# settings.  A run passes when the bench ends with status 0 and the console
# text equals tb/adapter/rom/rom.exp.  Runs marked "!" must fail in the bus
# checker (they test the checker).  Runs marked "@" use the build whose grid
# constant is wrong.
A=build/adapter
L=$A/runs.txt
: > $L
for p in 0 1 2 3 4 5 6 7 8 9 10 11; do
  echo "phase_$p phase=$p" >> $L
  echo "phase_${p}_random_waits phase=$p waits=3 seed=$((p + 2))" >> $L
done
# DTACK from early enough for a cycle without waits (4 clocks of 7M) up to late, in 10 ns steps
for d in 60 100 110 120 130 140 150 160 170 180 190 200 210 220 230 240 250 260 270 280 300 320 340; do
  echo "dtack_${d}ns phase=$((d % 12)) dtack=$d data=$((d + 106)) seed=$d" >> $L
done
echo "dtack_60ns_random_waits phase=7 dtack=60 data=160 waits=5 seed=77" >> $L
echo "two_wait_clocks_always phase=3 wbase=2" >> $L
echo "7M_pin_seen_a_clock_later phase=4 buf7=10" >> $L
echo "7M_skew_plus_2ns phase=9 skew=2 waits=2" >> $L
echo "7M_skew_minus_2ns phase=10 skew=-2 waits=2" >> $L
echo "!data_valid_too_late_for_a_68000 phase=1 dtack=100 data=420 expect=fail max=3000000" >> $L
echo "!outputs_70ns_late phase=2 tco=70 expect=fail max=3000000" >> $L
echo "@grid_one_clock_early phase=0 expect=fail max=3000000" >> $L
# eight runs at a time
xargs < $L -P 8 -L 1 sh -c '
  A=build/adapter
  name=$0; bin=$A/tb_adapter; must=pass
  case $name in
    !*) must=fail ;;
    @*) must=fail; bin=$A/tb_adapter_ofs ;;
  esac
  f=$A/run_$(echo $name | tr -d "!@")
  if $bin $A/rom.bin "$@" > $f.out 2> $f.err; then st=0; else st=1; fi
  if [ $must = pass ]; then
    if [ $st = 0 ] && cmp -s tb/adapter/rom/rom.exp $f.out; then echo "pass  $name: $(tail -1 $f.err | sed "s/.*clocks; //")"
    else echo "FAIL  $name"; tail -4 $f.err; fi
  else
    if [ $st = 0 ]; then echo "pass  $name (the checker objects, as it must; first message: $(grep -m1 CHECK $f.err | sed "s/.*]: //"))"
    else echo "FAIL  $name: the checker did not object"; fi
  fi' > $A/results.txt
grep -v '^pass' $A/results.txt
n=$(grep -c '^pass' $A/results.txt); t=$(wc -l < $L | tr -d ' ')
echo "adapter: $n of $t runs pass"
[ "$n" = "$t" ]
