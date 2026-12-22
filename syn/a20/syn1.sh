#!/bin/bash
# syn/a20/syn1.sh NAME [defines and extra sources...]: synthesis of b64_top for the 68030 timing trial
# (docs/TRIAL_68030.md), with the IDE board, the falling edge and the flow of syn/a19/build.sh.
#   NAME ends in _fpu or _nofpu.  The netlist goes to build/a20/NAME/net.json.
set -e -o pipefail
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
N=$1; shift
O=build/a20/$N; mkdir -p "$O"
SRC="rtl/cr68020.v rtl/adapter/b64_grid.v rtl/adapter/b64_clk.v rtl/adapter/b64_reset.v rtl/adapter/b64_bus.v rtl/adapter/b64_decode.v rtl/adapter/b64_sdram.v rtl/adapter/b64_zorro.v rtl/adapter/b64_ctl.v rtl/adapter/b64_dcache.v rtl/adapter/b64_icache.v rtl/adapter/b64_ports.v rtl/a7/a7_uart_tx.v rtl/adapter/b64_dbg.v rtl/adapter/b64_flash.v rtl/adapter/b64_sdspi.v rtl/adapter/b64_ide.v rtl/adapter/b64_top.v"
case $N in
  *_nofpu) DEF="-DB64_IDE" ;;
  *_fpu)   DEF="-DB64_IDE -DCR68020_FPU"; SRC="$SRC rtl/cr_fpu.v" ;;
  *) echo "unknown name $N"; exit 1 ;;
esac
sed -e 's/"sd_d\[3\]"/"sd_cs_n"/' syn/adapter/base64_revc.lpf > "$O/pins.lpf"
cat >> "$O/pins.lpf" <<'PINS'
LOCATE COMP "flash_cs_n" SITE "N8" ;
IOBUF PORT "flash_cs_n" IO_TYPE=LVCMOS33 PULLMODE=UP ;
LOCATE COMP "flash_mosi" SITE "T8" ;
IOBUF PORT "flash_mosi" IO_TYPE=LVCMOS33 ;
LOCATE COMP "flash_miso" SITE "T7" ;
IOBUF PORT "flash_miso" IO_TYPE=LVCMOS33 PULLMODE=UP ;
PINS
. syn/synth.sh
synth "$O/net" b64_top "chparam -set SD_RD_EDGE 0 b64_top;" $DEF "$@" $SRC
mv "$O/net.log" "$O/yosys.log"
echo "synth $N done"
