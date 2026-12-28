#!/bin/sh
# MuForce of the MMULib package under a real Kickstart on the whole design (session X1, 28 December 2026), from the
# repository root:
#   sh tb/mu/run.sh NAME "PROGRAMS" [settings of tb_boot ...]
# The machine is the owner's: b64_top with the 68030, its MMU, the FPU and the IDE board (tb/boot, built with
# MMU=1 FPU=1 IDE=1), Kickstart 3.1 by its path (a black box, never copied), lide.rom in the flash model, and an SD
# card with one bootable partition DH0 that holds the package's libraries, MuForce and the test programs.  The
# package (MU=, the unpacked MMULib directory) and the programs (PROGS=, each with one illegal access; their sources
# are beside them) are taken by path: nothing of the package is in this repository, and the card's image stays in
# build/.  No Kickstart and nothing of Commodore's is on the card, so the script uses only the commands that the
# ROM's shell has itself, and five small programs of this project: wt (a pause), mk and en (marks on the serial
# port), ea (three assigns) and sp (SetPatch's public semaphore and nothing else of SetPatch: mmu.library asks for
# it and waits in a requester without it; tb/mu/sp.s).
# The start-up script: MuForce is started in the background (its reports go to the serial port, which the bench
# prints as lines "serial: ..."), then each of PROGRAMS runs with a mark behind it, then a file is written to the
# card and the line "<end>" to the serial port (the bench's serstop= ends the run behind it).  A program that never
# ends is a run that goes on to max=.  ea makes the assigns ENVARC: and ENV: (mmu.library reads its configuration
# from ENVARC:).
#   MU=  PROGS=  KICK=  LIDE_ROM=  BOOT=  MAX=  MUOPT="options of MuForce"  WAIT=fiftieths of a second for MuForce
#   PRE="lines of the script before MuForce is started"  MID="lines behind MuForce and its pause"  POST="lines behind
#   the programs"  NOFORCE=1: no MuForce
# The verdict is tb/mu/judge.sh's.
N=${1:?name}; LIST=${2:-h2 h5 h7 h1 h3 h4 h6}; shift; shift
KICK=${KICK:-$HOME/Devel/m68k-docs/rom/kick40063.rom}
LIDE=${LIDE_ROM:-$HOME/Devel/m68k-docs/ide/lide-release-40.12/lide.rom}
MU=${MU:-build/mu/pkg/MMULib}
PROGS=${PROGS:-$HOME/Devel/cleanroom-68020-bitstreams/mmulib/progs}
BOOT=${BOOT:-build/boot030fpuide}
O=build/mu/$N
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
for f in "$KICK" "$LIDE" "$MU/Libs/mmu.library" "$MU/MuTools/MuForce"; do [ -f "$f" ] || { echo "mu: SKIPPED, no file $f"; exit 0; }; done
command -v rdbtool > /dev/null && command -v xdftool > /dev/null || { echo "mu: SKIPPED, rdbtool and xdftool (amitools) are not installed"; exit 0; }
[ -x $BOOT/tb_boot ] || { echo "mu: FAIL, no $BOOT/tb_boot (make -C tb/boot MMU=1 FPU=1 IDE=1)"; exit 1; }
mkdir -p $O || exit 1
rm -f $O/card.hdf $O/after.hdf $O/out.txt $O/err.txt
for t in wt mk ea en sp; do
  m68k-elf-as -m68020 --defsym WT_TICKS=${WAIT:-100} tb/mu/$t.s -o $O/$t.o && m68k-elf-ld -q -Ttext 0 -e _start $O/$t.o -o $O/$t.elf &&
  python3 tools/fpu/probe/mkhunk.py $O/$t.elf $O/$t || exit 1
done
{ echo "stack 32768"
  echo "DH0:ea"
  echo "DH0:sp"
  [ -z "$PRE" ] || printf '%s\n' "$PRE"
  [ -n "$NOFORCE" ] || echo "run >NIL: DH0:MuForce $MUOPT"
  echo "DH0:wt"
  [ -z "$MID" ] || printf '%s\n' "$MID"
  for p in $LIST; do echo "DH0:$p"; echo "DH0:mk"; done
  [ -z "$POST" ] || printf '%s\n' "$POST"
  echo 'echo "END" >DH0:end.txt'
  echo "DH0:en"; } > $O/ss.txt
FILES="+ write $PWD/$O/wt wt + write $PWD/$O/mk mk + write $PWD/$O/ea ea + write $PWD/$O/en en + write $PWD/$O/sp sp + makedir libs + makedir envarc + makedir c + makedir devs + makedir l + makedir fonts + makedir t"
for l in mmu.library 680x0.library 68030.library; do FILES="$FILES + write $PWD/$MU/Libs/$l libs/$l"; done
[ ! -f $MU/MuTools/disassembler.library ] || FILES="$FILES + write $PWD/$MU/MuTools/disassembler.library libs/disassembler.library"
FILES="$FILES + write $PWD/$MU/EnvArc/MMU-Configuration envarc/MMU-Configuration"
for t in MuForce MuScan MuFastRom MuGuardianAngel MuFastZero; do FILES="$FILES + write $PWD/$MU/MuTools/$t $t"; done
for p in h1 h2 h3 h4 h5 h6 h7 muhit; do FILES="$FILES + write $PROGS/$p $p"; done
( cd $O && rm -f rdb.hdf part.hdf &&
  rdbtool rdb.hdf create size=4Mi + init + add size=100% name=DH0 bootable=true dostype=DOS1 > mk.txt 2>&1 &&
  xdftool part.hdf create size=4177920 + format Carol ffs + makedir s + write ss.txt s/startup-sequence $FILES >> mk.txt 2>&1 &&
  ( head -c 16384 rdb.hdf; cat part.hdf ) > card.hdf && rm -f rdb.hdf part.hdf ) || { echo "mu: FAIL, the card's image could not be made"; cat $O/mk.txt; exit 1; }
nice -n 19 $BOOT/tb_boot "$KICK" gary=56 lide="$LIDE" card=$O/card.hdf cardout=$O/after.hdf max=${MAX:-1200e6} serstop="<end>" mu=${MULOG:-12} "$@" > $O/out.txt 2> $O/err.txt
rc=$?
[ $rc = 0 ] || { echo "mu: FAIL, the bench ended with status $rc"; tail -3 $O/err.txt; exit 1; }
tail -c 4177920 $O/after.hdf > $O/part_after.hdf
grep -m1 '^clocks ' $O/out.txt
if xdftool $O/part_after.hdf type end.txt 2> /dev/null | grep -q END; then echo "mu: the script reached its end"; else echo "mu: the script did not reach its end"; fi
