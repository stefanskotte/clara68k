#!/bin/bash
# tb/mmu/build.sh [RTL-DIR [OUT-DIR]]: build the unit bench of the MMU block (from the repository root).
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
R=${1:-rtl/mmu}; O=${2:-build/mmu}; mkdir -p "$O"
verilator --cc --exe --build -j 2 ${VOPT:--O2} -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL -Wno-PROCASSINIT -CFLAGS "${COPT:--O2} -std=c++17" \
  --top-module cr_mmu "$R/cr_mmu.v" "${TB_CPP:-tb/mmu/tb_mmu.cpp}" --Mdir "$O/obj" -o ../tb_mmu > "$O/build.log" 2>&1 || { echo "tb_mmu: NOT BUILT ($O/build.log)"; exit 1; }
grep -A4 '^%Warning' "$O/build.log" | grep -v '^c++' | head -30
exit 0
