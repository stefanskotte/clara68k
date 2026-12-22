#!/bin/bash
# syn/a20/all.sh JOBS NAME[:defines,sources] ...: synthesis of every NAME (JOBS at a time), then seeds 1 to 8 of
# each (JOBS placements at a time), everything with nice.  The machine is shared: JOBS is 4 at most.
J=$1; shift
for a in "$@"; do echo "$a"; done | tr ':' ' ' | xargs -P "$J" -L 1 nice -n 10 bash syn/a20/syn1.sh
for a in "$@"; do n=${a%%:*}; for s in 1 2 3 4 5 6 7 8; do echo "$n $s"; done; done | xargs -P "$J" -L 1 nice -n 10 bash syn/a20/pnr1.sh
for a in "$@"; do n=${a%%:*}; python3 syn/a7/pick.py build/a20/$n 1 2 3 4 5 6 7 8 > build/a20/$n/seeds.txt 2>&1; done
echo ALLDONE
