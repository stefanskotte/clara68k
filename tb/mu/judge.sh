#!/bin/sh
# The verdict of a run of tb/mu/run.sh (session X1), from the repository root:
#   sh tb/mu/judge.sh NAME "PROGRAMS" [REPORTS ...]
# PROGRAMS is the list the run was given, REPORTS the number of reports of MuForce each of them must give (1 where
# none is given; muhit has four illegal accesses).  It passes when the serial port shows that number of reports in
# front of each program's mark, each with the program's name in its line "Name:", and the script's end mark, and
# when the file the script writes last is on the card.  A report is counted by its first line ("LONG READ from",
# "BYTE WRITE to" and so on).
N=${1:?name}; LIST=${2:?programs}; shift; shift
O=build/mu/$N; fail=0
[ -f $O/out.txt ] || { echo "mu judge: FAIL, no $O/out.txt"; exit 1; }
grep '^serial: ' $O/out.txt | sed 's/^serial: //' > $O/serial.txt
awk -v list="$LIST" -v want="$*" '
  BEGIN { n = split(list, p, " "); split(want, w, " "); i = 1; rep = 0; named = 0; bad = 0 }
  /^(BYTE|WORD|LONG) (READ from|WRITE to)/ { rep++; printf "  %-6s %s\n", (i <= n ? p[i] : "?"), $0 }
  /^Name: / { if (i <= n && index($0, "\"DH0:" p[i] "\"")) named++ }
  /<mk>/ { e = (w[i] == "" ? 1 : w[i]);
           if (rep != e || named != e) { printf "mu judge: %s gave %d reports (%d with its name), %d expected\n", p[i], rep, named, e; bad = 1 }
           i++; rep = 0; named = 0 }
  /<end>/ { ended = 1 }
  END { if (i != n + 1) { printf "mu judge: %d of %d programs came to their mark\n", i - 1, n; bad = 1 }
        if (rep) { printf "mu judge: %d reports behind the last mark\n", rep; bad = 1 }
        if (!ended) { print "mu judge: the script did not come to its end mark"; bad = 1 }
        exit bad }' $O/serial.txt || fail=1
export PATH="$HOME/Devel/cleanroom-68020/.venv/bin:/opt/homebrew/bin:$PATH"
if [ -f $O/after.hdf ] && tail -c 4177920 $O/after.hdf > $O/part_after.hdf && xdftool $O/part_after.hdf type end.txt 2> /dev/null | grep -q END; then :; else echo "mu judge: the card has no end.txt"; fail=1; fi
[ $fail = 0 ] && echo "mu judge: PASS ($N: $LIST)" || echo "mu judge: FAIL ($N)"
exit $fail
