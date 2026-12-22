#!/bin/sh
# tb/mmu30/build.sh: the bench of the core with its MMU block (build/p30/tb_p30) and the two probes linked behind
# the OS stand-in (build/p30/probe/p.bin, build/p30/probe2/p.bin).  From the repository root.
set -e
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
mkdir -p build/p30/obj
nice verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Irtl --top-module cr68030 +define+CR68030 \
  -CFLAGS "-O2 -std=c++17" ${P30_SRC:-rtl/mmu/cr68030.v rtl/mmu/cr030_mmu.v rtl/mmu/cr_mmu.v rtl/cr68020.v} tb/mmu30/tb_p30.cpp \
  --Mdir ${P30_DIR:-build/p30}/obj -o ../tb_p30 > /dev/null
[ -n "$P30_DIR" ] && exit 0
CF="-m68020 -msoft-float -O2 -fomit-frame-pointer -ffreestanding -fno-builtin -fno-pic -fno-pie -fno-tree-loop-distribute-patterns -fno-asynchronous-unwind-tables -w"
m68k-elf-as -m68030 tb/mmu30/shim.s -o build/p30/shim.o
for p in probe probe2; do
  mkdir -p build/p30/$p
  m68k-elf-as -m68030 tools/mmu/$p/harness.s -o build/p30/$p/harness.o
  m68k-elf-gcc $CF -c tools/mmu/$p/main.c -o build/p30/$p/main.o
  m68k-elf-ld -Ttext 0 -e shim_vec build/p30/shim.o build/p30/$p/harness.o build/p30/$p/main.o -o build/p30/$p/p.elf 2>/dev/null
  m68k-elf-objcopy -O binary build/p30/$p/p.elf build/p30/$p/p.bin
done
