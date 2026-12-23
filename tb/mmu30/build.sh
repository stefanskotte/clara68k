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
# The second probe once more without its group F (S5 only): a fetch that faults is a double fault until the
# frames of session S6 are built, and the probe's groups Q and Z come behind F.  The source is the probe's, with
# the one line that calls group F taken out, made in build/; everything else is unchanged.
mkdir -p build/p30/probe2nf
grep -c '^    group_f(); flush(); sync(handler());$' tools/mmu/probe2/main.c | grep -qx 1
sed 's/^    group_f(); flush(); sync(handler());$//' tools/mmu/probe2/main.c > build/p30/probe2nf/main.c
m68k-elf-gcc $CF -iquote tools/mmu/probe2 -Wno-unused-function -c build/p30/probe2nf/main.c -o build/p30/probe2nf/main.o
m68k-elf-ld -Ttext 0 -e shim_vec build/p30/shim.o build/p30/probe2/harness.o build/p30/probe2nf/main.o -o build/p30/probe2nf/p.elf 2>/dev/null
m68k-elf-objcopy -O binary build/p30/probe2nf/p.elf build/p30/probe2nf/p.bin
# The second probe's group Z alone (the chip's times, C-6 of docs/MMU_SPEC.md section 15): the source is the
# probe's with the lines that call the other groups taken out, made in build/.  Group Z comes behind groups that
# need the frames of session S6, so in S5 it is reached only this way.
mkdir -p build/p30/probe2z
grep -c '^    group_[rxsatfq](); flush(); sync(handler());$' tools/mmu/probe2/main.c | grep -qx 7
sed '/^    group_[rxsatfq](); flush(); sync(handler());$/d' tools/mmu/probe2/main.c > build/p30/probe2z/main.c
m68k-elf-gcc $CF -iquote tools/mmu/probe2 -Wno-unused-function -c build/p30/probe2z/main.c -o build/p30/probe2z/main.o
m68k-elf-ld -Ttext 0 -e shim_vec build/p30/shim.o build/p30/probe2/harness.o build/p30/probe2z/main.o -o build/p30/probe2z/p.elf 2>/dev/null
m68k-elf-objcopy -O binary build/p30/probe2z/p.elf build/p30/probe2z/p.bin
# the directed programs: PTEST's address register (C-1), the translation cache's places (O-180), and a write and a
# guessed fetch beside a table search (gw.s)
for d in c1 fl gw; do
  mkdir -p build/p30/$d
  m68k-elf-as -m68030 tb/mmu30/$d.s -o build/p30/$d/$d.o
  m68k-elf-ld -Ttext 0 -e vec build/p30/$d/$d.o -o build/p30/$d/$d.elf 2>/dev/null
  m68k-elf-objcopy -O binary build/p30/$d/$d.elf build/p30/$d/$d.bin
done
