#!/bin/sh
# Session A7's simulations, from the repository root (make -C tb a7).
# The memory test runs on 256 KB here; `make -C tb a7full` runs one pass over
# all 32 MB with the bitstream's own parameters.
A=${A7DIR:-build/a7}
n=0; t=0
ok()  { t=$((t + 1)); n=$((n + 1)); echo "pass  $1"; }
bad() { t=$((t + 1)); echo "FAIL  $1"; }

if $A/tb_hello > $A/hello.out; then ok "hello: LEDs and text"; else bad "hello"; cat $A/hello.out; fi
if $A/tb_pins > $A/pins.out; then ok "pins: hold, E, switches off, blue's codes 0 to 9, slip, 7M missing"; else bad "pins"; cat $A/pins.out; fi

# must_pass name binary settings: three clean passes, red never on, no SDRAM rule broken
must_pass() {
  name=$1; bin=$2; shift 2
  if $A/$bin passes=3 "$@" > $A/$name.out 2> $A/$name.err && [ "$(grep -c '^pass .*: ok,' $A/$name.out)" = 3 ] && grep -q 'red never' $A/$name.err
  then ok "$name"; else bad "$name"; tail -3 $A/$name.out $A/$name.err; fi
}
# must_fail name text binary settings: a line with the text comes, and red comes on
must_fail() {
  name=$1; text=$2; bin=$3; shift 3
  $A/$bin passes=1 max=30000000 "$@" > $A/$name.out 2> $A/$name.err
  if grep -q "$text" $A/$name.out && grep -q 'red on' $A/$name.err
  then ok "$name (found, as it must be: $(grep -m1 "$text" $A/$name.out | cut -c1-88))"; else bad "$name: not noticed"; fi
}
must_pass fall_loop_delay_0ns mt_fall sdd=0
must_pass fall_loop_delay_4ns mt_fall sdd=4
must_pass fall_loop_delay_6ns mt_fall sdd=6
must_pass rise_loop_delay_4ns mt_rise sdd=4
must_pass rise_loop_delay_9ns mt_rise sdd=9
must_pass step2_rise_loop_delay_4ns mt_s2 sdd=4
must_fail fall_loop_delay_7ns 'ERROR test 1' mt_fall sdd=7
must_fail rise_loop_delay_2ns 'ERROR test 1' mt_rise sdd=2
must_fail data_line_3_stuck 'ERROR test 1' mt_fall stuck=3
must_fail address_line_5_stuck 'ERROR test 1' mt_fall alias=5
must_fail one_wrong_bit_in_100003_reads 'ERROR test' mt_fall flip=100003
must_fail byte_mask_not_connected 'ERROR test 6' mt_fall mask=1
must_fail watchdog 'vector 31 ' mt_wd sdd=4
echo "a7: $n of $t runs pass"
[ "$n" = "$t" ]
