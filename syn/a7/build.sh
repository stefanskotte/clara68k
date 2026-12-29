#!/bin/bash
# Build one bitstream of session A7 (docs/PLAN.md, "A7, step by step") from the repository root:
#   syn/a7/build.sh NAME [seeds...]      NAME: a7_0_hello, a7_0_sdram_fall, a7_0_sdram_rise, a7_1_pins,
#                                        a7_2_sdram_fall, a7_2_sdram_rise,
#                                        a7_3_plain, a7_3_X_fall, a7_3_X_rise with X = full, ofs2, ofs4, lat2, lat4,
#                                        a7_0c_flash, a7_0d_sd, a7_0e_sdwrite, a7_0g_sdfast, a7_0h_sd4, a7_0i_sd4w (the bench tests for the disk of row A12)
# Every seed is placed; the one with the shortest worst path is packed into build/a7/NAME/NAME.bit and
# its pins are checked in the bitstream itself (syn/a7/pincheck.py).
set -e -o pipefail
export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift; SEEDS=${*:-1 2 3 4}
echo "== a7/build.sh $N: a processor in this file is the 68020 (the files of row A7's steps are 68020 files; the 68030 is built by syn/a19/build.sh and syn/a20/build.sh, syn/cpu.sh)"
O=build/a7/$N; mkdir -p "$O"
MT="rtl/cr68020.v rtl/adapter/b64_sdram.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/a7/a7_memtest.v rtl/a7/a7_0_sdram.v"
PAR=""
# step 3: b64_top as it is simulated, the pin file of the board
FULL="rtl/cr68020.v rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_top.v"
case $N in
  a7_0_hello)      TOP=a7_hello;   LPF=a7_0_hello; FREQ=25;    SRC="rtl/a7/a7_uart_tx.v rtl/a7/a7_hello.v" ;;
  a7_0_sdram_fall) TOP=a7_0_sdram; LPF=a7_0_sdram; FREQ=85.13; SRC=$MT; PAR="chparam -set SD_RD_EDGE 0 a7_0_sdram;" ;;
  a7_0_sdram_rise) TOP=a7_0_sdram; LPF=a7_0_sdram; FREQ=85.13; SRC=$MT; PAR="chparam -set SD_RD_EDGE 1 a7_0_sdram;" ;;
  a7_0c_flash|a7_0d_sd|a7_0e_sdwrite) TOP=$N; LPF=$N; FREQ=85.13
                   SRC="rtl/cr68020.v rtl/a7/a7_uart_tx.v rtl/a7/a7_spi.v rtl/a7/a7_bench.v rtl/a7/a7_clk85.v rtl/a7/$N.v" ;;
  a7_0g_sdfast)    TOP=$N; LPF=$N; FREQ=85.13       # (D2) the card written at the fast clock by the design's own card side
                   SRC="rtl/adapter/b64_sdspi.v rtl/a7/a7_uart_tx.v rtl/a7/a7_clk85.v rtl/a7/$N.v" ;;
  a7_0i_sd4w)      TOP=$N; LPF=$N; FREQ=85.13       # (S4) the card written in its own mode with four lines by the design's own card side
                   SRC="rtl/adapter/b64_sdc.v rtl/a7/a7_uart_tx.v rtl/a7/a7_clk85.v rtl/a7/$N.v" ;;
  a7_0h_sd4)       TOP=$N; LPF=$N; FREQ=85.13       # (D2) the card read in its own mode, one data line and four, read only
                   SRC="rtl/a7/a7_uart_tx.v rtl/a7/a7_clk85.v rtl/a7/$N.v" ;;
  a7_1_pins)       TOP=a7_pins;    LPF=a7_1_pins;  FREQ=85.13; SRC="rtl/a7/a7_uart_tx.v rtl/adapter/b64_grid.v rtl/adapter/b64_reset.v rtl/a7/a7_pins.v" ;;
  a7_2_sdram_fall) TOP=a7_2_sdram; LPF=a7_2_sdram; FREQ=85.13; SRC="${MT/a7_0_sdram/a7_2_sdram}"; PAR="chparam -set SD_RD_EDGE 0 a7_2_sdram;" ;;
  a7_2_sdram_rise) TOP=a7_2_sdram; LPF=a7_2_sdram; FREQ=85.13; SRC="${MT/a7_0_sdram/a7_2_sdram}"; PAR="chparam -set SD_RD_EDGE 1 a7_2_sdram;" ;;
  a7_3_*)          TOP=b64_top; LPF=../adapter/base64_revc; FREQ=85.13; SRC=$FULL
                   case $N in *_rise) PAR="chparam -set SD_RD_EDGE 1 b64_top;" ;; *_fall | a7_3_plain) PAR="chparam -set SD_RD_EDGE 0 b64_top;" ;; *) echo "unknown bitstream $N"; exit 1 ;; esac
                   case $N in
                     a7_3_full_*) ;;
                     a7_3_plain)  PAR="$PAR chparam -set PLAIN 1 b64_top;" ;;
                     a7_3_ofs2_*) PAR="$PAR chparam -set PHASE_OFS 4'd2 b64_top;" ;;
                     a7_3_ofs4_*) PAR="$PAR chparam -set PHASE_OFS 4'd4 b64_top;" ;;
                     a7_3_lat2_*) PAR="$PAR chparam -set DTACK_LAT 4'd2 b64_top;" ;;
                     a7_3_lat4_*) PAR="$PAR chparam -set DTACK_LAT 4'd4 b64_top;" ;;
                     *) echo "unknown bitstream $N"; exit 1 ;;
                   esac ;;
  *) echo "unknown bitstream $N"; exit 1 ;;
esac
yowasp-yosys -q -l "$O/yosys.log" -p "read_verilog -Irtl $SRC; $PAR synth_ecp5 -abc9 -top $TOP -json $O/net.json"
for s in $SEEDS; do
  (yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "syn/a7/$LPF.lpf" --freq $FREQ --seed "$s" \
    --report "$O/report_$s.json" --textcfg "$O/s$s.config" > "$O/nextpnr_$s.log" 2>&1 || echo "seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")") &
done
wait
python3 syn/a7/pick.py "$O" $SEEDS | tee "$O/seeds.txt"
S=$(tail -1 "$O/seeds.txt" | sed 's/.*seed //; s/ .*//')
ecppack --compress --input "$O/s$S.config" --bit "$O/$N.bit"
ecpunpack --input "$O/$N.bit" --textcfg "$O/unpacked.config"
python3 syn/a7/pincheck.py "$N" "$O/s$S.config" > /dev/null      # the router's own file, then the bitstream
python3 syn/a7/pincheck.py "$N" "$O/unpacked.config" | tee "$O/pins.txt"
shasum -a 256 "$O/$N.bit"
