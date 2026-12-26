#!/bin/bash
# syn/carol/mustfail.sh: a wrong processor, a wrong bus timing pair, a wrong SDRAM edge, a placement without
# the margin or a changed bitstream cannot be handed over unnoticed.  Every case below must be REFUSED by
# syn/carol/build.sh or by syn/carol/deliver.sh; the script fails if one is let through.  From the repository
# root, after the four files are built (it uses build/carol/ and writes only to build/carol_mustfail/):
#   sh syn/carol/mustfail.sh          about two minutes: one synthesis (case 7), the rest are seconds
# Case 7 synthesises the design with DTACK_LAT 2 on purpose, by its own call of the synthesis (build.sh offers no
# way to do that): this script is therefore on the list of syn/busdef.sh.
set -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
G=build/carol; M=build/carol_mustfail; rm -rf $M; mkdir -p $M
A=carol68k_030_fpu_rise; B=carol68k_020_fpu_rise; F=carol68k_030_fpu_fall
for n in $A $B $F; do [ -f $G/$n/result.txt ] || { echo "mustfail: $n is not built"; exit 1; }; done
n=0; bad=0
# refused NAME WORDS -- command...: the command must fail and its output must hold WORDS
refused() {
  local name=$1 words=$2; shift 3; n=$((n + 1))
  out=$("$@" 2>&1); rc=$?
  if [ $rc != 0 ] && echo "$out" | grep -q -- "$words"; then echo "refused, as it must be: $name ($(echo "$out" | grep -m1 -- "$words" | cut -c1-150))"
  else echo "NOT REFUSED: $name (status $rc: $(echo "$out" | tail -1 | cut -c1-150))"; bad=$((bad + 1)); fi
}
copy() { mkdir -p $M/$2; for f in cpu.txt id.txt yosys.log net.json pins.lpf pins.txt seeds.txt result.txt commit.txt; do cp $G/$1/$f $M/$2/; done
         cp $G/$1/report_*.json $G/$1/s*.config $M/$2/; cp $G/$1/$1.bit $M/$2/$2.bit; cp $G/$1/${1}_flash.bin $M/$2/${2}_flash.bin; }
# 0. (the check of this script itself: the good file is proved, in a copy too)
syn/carol/deliver.sh prove $A > /dev/null || { echo "mustfail: the good file is not proved"; exit 1; }
copy $A $A; CAROL_OUT=$M syn/carol/deliver.sh prove $A > /dev/null || { echo "mustfail: a copy of the good file is not proved"; exit 1; }
# 1 to 5: what build.sh refuses before it does anything
refused "1. CPU=020 for a file of the 68030" "the name decides" -- env CPU=020 STEP=synth CAROL_OUT=$M/x syn/carol/build.sh $A
refused "2. CPU=030 for a file of the 68020" "the name decides" -- env CPU=030 STEP=synth CAROL_OUT=$M/x syn/carol/build.sh $B
refused "3. a bus constant through PAR" "refused" -- env PAR="chparam -set DTACK_LAT 4'd2 b64_top;" STEP=synth CAROL_OUT=$M/x syn/carol/build.sh $A
refused "4. a bus constant through TOPPAR, with BUSDEF_OK" "refused" -- env TOPPAR="PHASE_OFS 2 DTACK_LAT 2" BUSDEF_OK=1 STEP=synth CAROL_OUT=$M/x syn/carol/build.sh $A
refused "5. a file without the FPU" "O-321" -- env STEP=synth CAROL_OUT=$M/x syn/carol/build.sh carol68k_030_nofpu_rise
[ -e $M/x ] && { echo "NOT REFUSED IN TIME: something was written before the refusal"; bad=$((bad + 1)); }
# 6. the 68020's netlist, placement and bitstream under the 68030's name: the processor's file, and then,
#    with that file forged too, what the synthesis' log says
rm -rf $M/$A; copy $B $A
refused "6a. the 68020's build under the 68030's name: pack" "another processor" -- env STEP=pack CAROL_OUT=$M syn/carol/build.sh $A
refused "6b. the same: hand-over" "another processor" -- env CAROL_OUT=$M syn/carol/deliver.sh prove $A
echo 030 > $M/$A/cpu.txt; sed -i '' "s/$B/$A/; s/b=51/b=53/; s/the 68020;/the 68030 with its MMU;/" $M/$A/id.txt
refused "6c. the same with cpu.txt and id.txt forged: pack" "b is 51, not 53" -- env STEP=pack CAROL_OUT=$M syn/carol/build.sh $A
refused "6d. the same: hand-over" "b is 51, not 53" -- env CAROL_OUT=$M syn/carol/deliver.sh prove $A
# 7. the 68030 synthesised with another bus timing pair (DTACK_LAT 2), under the right name
rm -rf $M/$A; copy $A $A
( . syn/synth.sh; synth $M/$A/net b64_top "chparam -set SD_RD_EDGE 1 b64_top; chparam -set DTACK_LAT 4'd2 b64_top;" -DB64_IDE -DCR68030 -DCR68020_FPU \
    rtl/cr68020.v rtl/mmu/cr_mmu.v rtl/mmu/cr030_mmu.v rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_flash.v rtl/adapter/b64_sdspi.v rtl/adapter/b64_ide.v rtl/adapter/b64_top.v rtl/cr_fpu.v ) > $M/synth7.log 2>&1 \
  && mv $M/$A/net.log $M/$A/yosys.log || { echo "mustfail: the synthesis of case 7 failed"; exit 1; }
refused "7a. the pair 1 and 2 under the right name: place" "id is 12E4, not 13E4" -- env STEP=place CAROL_OUT=$M syn/carol/build.sh $A
refused "7b. the same: hand-over" "DTACK_LAT is 2, not 3" -- env CAROL_OUT=$M syn/carol/deliver.sh prove $A
# 8. the falling edge's build under the rising edge's name
rm -rf $M/$A; copy $F $A; sed -i '' "s/$F/$A/; s/13C4/13E4/; s/falling/rising/" $M/$A/id.txt
refused "8. the other SDRAM edge under this name: hand-over" "id is 13C4, not 13E4" -- env CAROL_OUT=$M syn/carol/deliver.sh prove $A
# 9. the right build with one byte of the bitstream changed (and result.txt forged to its new sum)
rm -rf $M/$A; copy $A $A
python3 -c "import sys; p = sys.argv[1]; b = bytearray(open(p, 'rb').read()); b[len(b) // 2] ^= 1; open(p, 'wb').write(b)" $M/$A/$A.bit
sed -i '' "s/^bit .*/bit $(shasum -a 256 < $M/$A/$A.bit | cut -d' ' -f1)/" $M/$A/result.txt
refused "9. one bit of the bitstream changed: hand-over" "not the bitstream of seed" -- env CAROL_OUT=$M syn/carol/deliver.sh prove $A
# 10. a netlist that is not the one the check was made for (one byte added)
rm -rf $M/$A; copy $A $A; echo >> $M/$A/net.json
refused "10. another netlist than the checked one: pack" "does not belong" -- env STEP=pack CAROL_OUT=$M syn/carol/build.sh $A
# 11. a margin that no placement has (1.5 ns asked of a build whose best has less): nothing is packed
rm -rf $M/$A; copy $A $A; rm $M/$A/$A.bit
refused "11. no placement with the margin asked for: pack" "nothing is packed" -- env MARGIN=1.5 STEP=pack CAROL_OUT=$M syn/carol/build.sh $A
[ -e $M/$A/$A.bit ] && { echo "NOT REFUSED IN TIME: a bitstream was packed in case 11"; bad=$((bad + 1)); }
# 12. the whole hand-over with one wrong file among the four writes nothing
rm -rf $M/$A; copy $B $A; for x in $B $F carol68k_020_fpu_fall; do [ -f $G/$x/result.txt ] && copy $x $x; done
refused "12. the hand-over script with a 68020 build under the 68030's name" "NOTHING WAS WRITTEN" -- env CAROL_OUT=$M NAMES="$B $A" syn/carol/deliver.sh $M/out
[ -e $M/out ] && { echo "NOT REFUSED IN TIME: a folder was written in case 12"; bad=$((bad + 1)); }
rm -rf $M
echo "mustfail: $((n - bad)) of $n cases refused"
[ $bad = 0 ]
