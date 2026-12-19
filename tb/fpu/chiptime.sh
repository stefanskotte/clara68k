#!/bin/bash
# The 68882 probe's timing loops (group Z) on the whole design with the FPU, from fast RAM, at 12x and 14x, beside the
# chip's times.  usage: tb/fpu/chiptime.sh [the probe's result files from the chip ...]
# (docs/FPU_ARCH.md 10.6.)  The loops are those of tools/fpu/probe/harness.s: their bytes are compared here.
cd "$(dirname "$0")/../.."; export PATH="$PWD/.venv/bin:/opt/homebrew/bin:$PATH"; A=build/adapter; set -e
make -s -C tb $PWD/$A/tb_adapter_fpu $PWD/$A/tb_adapter_14fpu $PWD/$A/fputime.bin
m68k-elf-nm $A/fputime.elf > $A/fputime.sym
# the loops are the probe's own: the same bytes from tb0 to the end of tb9
m68k-elf-as -m68020 -m68882 tools/fpu/probe/harness.s -o $A/harness.o
python3 - $A <<'EOF'
import subprocess, sys
A = sys.argv[1]
def part(obj, first, last):
    subprocess.check_call(['m68k-elf-objcopy', '-O', 'binary', '-j', '.text', obj, A + '/cmp.bin'])
    s = {f[2]: int(f[0], 16) for f in (l.split() for l in subprocess.check_output(['m68k-elf-nm', obj], text=True).splitlines()) if len(f) == 3}
    return open(A + '/cmp.bin', 'rb').read()[s[first]:s[last]]
p = part(A + '/harness.o', 'tb0', 'bu0'); o = part(A + '/fputime.o', 'tb0', 'tbend')
if p != o: sys.exit('the loops of fputime.s are not the probe\'s (%d and %d bytes)' % (len(o), len(p)))
s = {f[2]: int(f[0], 16) for f in (l.split() for l in open(A + '/fputime.sym')) if len(f) == 3}
if s['xend'] - s['prog'] > 0x200 or s['main'] - s['prog'] < 0x200: sys.exit('the loops do not fit the bench\'s profile')
print('the ten loops are the probe\'s, byte for byte (%d bytes)' % len(p))
EOF
for m in fpu 14fpu; do
  $A/tb_adapter_$m $A/fputime.bin iprof=1 phase=0 max=60000000 > $A/ft_$m.out 2> $A/ft_$m.err || { tail -3 $A/ft_$m.err; exit 1; }
  grep '^prof' $A/ft_$m.err > $A/ft_$m.prof
done
# (a profile line: prof, set, address, times run, clocks, ...)
awk '$4 == 1000' $A/ft_fpu.prof > $A/ft_a.txt; awk '$4 == 1000' $A/ft_14fpu.prof > $A/ft_b.txt
[ "$(wc -l < $A/ft_a.txt)" -gt 100 ] && [ "$(wc -l < $A/ft_a.txt)" = "$(wc -l < $A/ft_b.txt)" ] || { echo "the profiles are not complete"; exit 1; }
if awk 'NR == FNR { a[FNR] = $5; next } { d = $5 - a[FNR]; if (d < 0) d = -d; if (d > m) m = d; if ($3 != 0 && d) n++ } END { printf "14x against 12x: %d of %d instructions of the loops differ in their clocks for 1,000 turns, by %d at most\n", n, FNR, m; exit m > 20 }' $A/ft_a.txt $A/ft_b.txt
then echo "(the table below uses each loop's second call; differences of a clock or two are in the first calls, where the caches fill)"
else echo "14x differs from 12x:"; diff $A/ft_a.txt $A/ft_b.txt | head; fi
echo
python3 tools/fpu/chiptime.py $A/ft_fpu.prof $A/fputime.sym "$@"
