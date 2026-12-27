#!/bin/sh
# What `maprom` says about files, and without a board (session M1): make -C tools/maprom test
# The program runs in vamos, amitools' AmigaOS run-time on the host (exec and dos, no expansion.library and so no
# board): this tests the command line, the reading of the file and every refusal, not the hardware part, which
# tb/maprom tests in simulation.  The files are made by mkrom.py; nothing of Commodore's is used.  If the three ROM
# images of this machine are there (outside the repository), the program's verdict on each is printed as well.
# (vamos 0.4.0 calls time.clock, which Python no longer has: it is started through one line that puts it back.)
B=$1
T=$B/t
command -v vamos > /dev/null || { echo "maprom test: SKIPPED, vamos (amitools) is not installed"; exit 0; }
VPY=$(head -1 "$(command -v vamos)" | sed 's/^#!//')
mkdir -p $T && cp $B/maprom $T/ && cd $T || exit 1
vam() { "$VPY" -c "import time,sys; time.clock=time.perf_counter; sys.argv[0]='vamos'; from amitools.tools.vamos import main; sys.exit(main())" "$@" 2>&1; }
M="python3 $OLDPWD/mkrom.py"
$M good512 524288 ver=47.111; $M good256 262144 ver=34.5
$M short 300000; $M big 1048576; $M sum 524288 bad=sum; $M len 524288 bad=len; $M magic 524288 bad=magic
$M swap 524288 bad=swap; $M enc 524288 bad=enc; $M f0 524288 start=F000D2; $M low 524288 start=2000D2
$M odd 524288 start=F800D3; $M hi256 524288 start=FC00D2; $M no11 524288 bad=no11; printf 'hello' > tiny
bad=0
# name | arguments | exit code | a piece of the text that must be there
while IFS='|' read -r name args rc want; do
  [ -z "$name" ] && continue
  out=$(vam maprom $args); got=$?
  if [ "$got" = "$rc" ] && echo "$out" | grep -q -- "$want"; then echo "pass  $name"
  else echo "FAIL  $name: exit code $got (wanted $rc), text: $out"; bad=1; fi
done <<END
a Kickstart of 512 KB is recognised|CHECK good512|0|524288 bytes, a Kickstart, version 47.111, starts at \$00F800D2
... and its checksum and length|CHECK good512|0|Checksum and length are right
a Kickstart of 256 KB|CHECK good256|0|262144 bytes, a Kickstart, version 34.5, starts at \$00FC00D2
lower case|check good512 force|0|Checksum and length are right
a file of 300,000 bytes is refused|CHECK short|10|300000 bytes
a ROM of 1 MB is refused|CHECK big|10|a ROM of 1 MB has a half for \$E00000
a wrong checksum is refused|CHECK sum|10|Its checksum is wrong
... and says how to load it all the same|CHECK sum|10|FORCE after the name
... and is taken with FORCE|CHECK sum FORCE|0|Its checksum is wrong
a wrong stored length is refused|CHECK len|10|is not the file's length
a ROM for \$F80000 without the jump (as DiagROM)|CHECK magic|10|but not a Kickstart
... says how to load it all the same|CHECK magic|10|FORCE after the name
... and is taken with FORCE|CHECK magic FORCE|0|but not a Kickstart
a file that does not begin with \$11|CHECK no11|10|not a ROM for the Kickstart's place
... is not taken with FORCE either|CHECK no11 FORCE|10|not a ROM for the Kickstart's place
exchanged bytes|CHECK swap|10|the two bytes of every word are exchanged
an encrypted ROM file|CHECK enc|10|an encrypted ROM file
a ROM for \$F00000|CHECK f0|10|a ROM that starts at \$00F000D2
a ROM for \$200000|CHECK low|10|a ROM that starts at \$002000D2
a ROM with an odd start|CHECK odd|10|not a ROM for the Kickstart's place
... is not taken with FORCE either|CHECK odd FORCE|10|not a ROM for the Kickstart's place
a file of 5 bytes|CHECK tiny|10|cannot be read, or is no ROM file
a file that is not there|CHECK nofile|10|cannot be opened
no command: the state needs the board|STATUS|20|expansion.library cannot be opened
LOAD looks for the board before anything else|LOAD good512|20|expansion.library cannot be opened
OFF needs the board|OFF|20|expansion.library cannot be opened
an unknown word: the usage|FROB|5|maprom LOAD file
LOAD without a file: the usage|LOAD|5|maprom LOAD file
a third word that is not FORCE: the usage|CHECK good512 NOW|5|maprom LOAD file
END
for f in kick40063.rom kick47111_a500.rom diagrom_v2_20260320.rom; do
  if [ -f "$HOME/Devel/m68k-docs/rom/$f" ]; then
    printf 'note  %s (read in place, not copied): ' "$f"
    vam -V "rom:$HOME/Devel/m68k-docs/rom" maprom CHECK rom:$f | tr '\n' ' '; echo
  fi
done
if [ $bad = 0 ]; then echo "maprom test: PASS"; else echo "maprom test: FAIL"; fi
exit $bad
