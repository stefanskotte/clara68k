#!/bin/bash
# syn/a20/place.sh: place and route netlists that syn/a20/build.sh has synthesised (SYNTHONLY=1), several builds
# through one pool of jobs (session S9g: 16 seeds a build, and the machine is shared).
#   syn/a20/place.sh NAME:seeds [NAME:seeds ...]      seeds: "1-16", "9-16", "3,5,7"
#   JOBS=n      placements at a time (default 6)
#   DETAIL=1    reports with every net's arrival times (--detailed-timing-report), for syn/a20/fam.py; they are
#               large (about 60 MB each): fam.py -pack makes a small file of each and they can be deleted then
#   TLIMIT=s    a placement is stopped after this many seconds (default 5400)
# Each seed: build/a20/NAME/report_N.json and nextpnr_N.log, as build.sh makes them; then seeds_all.txt.
set -e -o pipefail
export PATH="$PWD/.venv/bin:$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
. syn/synth.sh
JOBS=${JOBS:-6}; TLIMIT=${TLIMIT:-5400}
[ -n "$DETAIL" ] && PNR_OPT="$PNR_OPT --detailed-timing-report"
export PNR_OPT TLIMIT
list() { case $1 in *-*) seq "${1%-*}" "${1#*-}" ;; *) echo "$1" | tr ',' '\n' ;; esac; }
one() {
  O=build/a20/$1; s=$2
  rm -f "$O/report_$s.json"
  nice timeout "$TLIMIT" yowasp-nextpnr-ecp5 --25k --package CABGA256 --speed 6 --json "$O/net.json" --lpf "$O/pins.lpf" --freq 85.13 \
    --seed "$s" $PNR_OPT --report "$O/report_$s.json" > "$O/nextpnr_$s.log" 2>&1 || echo "$1 seed $s failed: $(grep -m1 ERROR "$O/nextpnr_$s.log")"
  [ -z "$DETAIL" ] || [ -s "$O/report_$s.json" ]     # (S8b: without DETAIL this line failed every seed and stopped the script before seeds_all.txt)
}
export -f one
for a in "$@"; do for s in $(list "${a#*:}"); do echo "${a%%:*} $s"; done; done | xargs -P "$JOBS" -L 1 bash -c 'one $0 $1'
for a in "$@"; do
  O=build/a20/${a%%:*}
  S=$(ls "$O" | sed -n 's/^report_\([0-9]*\)\.json$/\1/p' | sort -n | tr '\n' ' ')
  python3 syn/a7/pick.py "$O" $S > "$O/seeds_all.txt" || true
done
