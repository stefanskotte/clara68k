#!/usr/bin/env python3
"""Checks the files that mmuprobe 2 wrote, before anything is read from them.

usage: check.py FOLDER            a folder with run1/ and run2/ (the floppy's contents), or with
                                  run1.txt, run1.bak, run2.txt, run2.bak (as uae.sh leaves them)
       check.py FILE [FILE ...]   single files, each checked on its own

Every file: each line that is not empty ends with " ~XXXX", the 16-bit sum of the bytes of the line
before it; the last line is "END lines=N sum=XXXXXXXX" with N the number of lines before it and the
sum that of all bytes before it (modulo 2^32).  A folder: the .bak of each run is the .txt byte for
byte, and the two runs agree apart from the times (lines that start with Z), the line of the
translation cache's replacement (Q10, for information) and the internal words of the frames, which
the manual does not define.  Exit status 0 if everything holds.
"""
import os
import re
import sys

END = re.compile(rb"^END lines=(\d+) sum=([0-9A-F]{8})(?: \(.*\))?$")
# Words of a frame that are compared between the runs (word 0 is the status register).  A short frame
# (format $A, 16 words): all but the internal words 4, 10, 11, 14 and 15.  A long one (format $B, 46
# words): the same of its first 16, and the stage B address and the data input buffer.
KEEP = {0, 1, 2, 3, 5, 6, 7, 8, 9, 12, 13, 18, 19, 22, 23}


def check_file(path):
    """Returns (list of faults, list of lines without their checksums or None)."""
    try:
        data = open(path, "rb").read()
    except OSError as e:
        return ["%s: %s" % (path, e)], None
    bad = []
    if not data.endswith(b"\n"):
        bad.append("the file does not end with a line end: it was cut short")
    lines = data.split(b"\n")
    if lines and lines[-1] == b"":
        lines.pop()
    out = []
    end_at = None
    offset = 0
    offsets = []
    for n, line in enumerate(lines, 1):
        offsets.append(offset)
        offset += len(line) + 1
        if line == b"":
            out.append(b"")
            continue
        m = re.search(rb" ~([0-9A-F]{4})$", line)
        if not m:
            bad.append("line %d has no checksum" % n)
            out.append(line)
            continue
        body = line[: m.start()]
        if sum(body) & 0xFFFF != int(m.group(1), 16):
            bad.append("line %d: its checksum is wrong (a damaged line)" % n)
        out.append(body)
        if END.match(body):
            end_at = n
    if end_at is None:
        bad.append("no END line: the run did not finish, or the file was cut short")
    else:
        if end_at != len(lines):
            bad.append("there are lines after the END line")
        m = END.match(out[end_at - 1])
        if int(m.group(1)) != end_at - 1:
            bad.append("END says %s lines, the file has %d before it (lines are missing or added)" % (m.group(1).decode(), end_at - 1))
        total = sum(data[: offsets[end_at - 1]]) & 0xFFFFFFFF
        if total != int(m.group(2), 16):
            bad.append("the checksum over the whole text is wrong: END says %s, the file gives %08X" % (m.group(2).decode(), total))
    if len(bad) > 12:
        bad = bad[:12] + ["... and %d more" % (len(bad) - 12)]
    return bad, out


def comparable(lines):
    """The lines of a run that must be the same in the other one."""
    res = []
    at = None                           # index of the next word of the frame being read, or None
    internal = False
    for line in lines:
        if line.startswith(b"Z") or line.startswith(b"Q10.") or END.match(line):
            continue                    # times; which entries the cache replaced (it depends on what
                                        # came before, for information); and END's sum covers them
        m = re.match(rb"^(  frame:)((?: [0-9A-F]{4})+)$", line)
        c = re.match(rb"^( {8})((?: [0-9A-F]{4})+)$", line) if at is not None else None
        if m or c:
            g = m or c
            words = g.group(2).split()
            if m:
                at = 0
                internal = len(words) > 3 and words[3][:1] in (b"A", b"B")
            if internal:
                words = [w if at + i in KEEP else b"...." for i, w in enumerate(words)]
            at += len(words)
            line = g.group(1) + b" " + b" ".join(words)
        else:
            at = None
        res.append(line)
    return res


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    status = 0

    def report(name, bad):
        nonlocal status
        if bad:
            status = 1
            print("%s: FAULTS" % name)
            for b in bad:
                print("    " + b)
        else:
            print("%s: good" % name)

    if len(argv) == 2 and os.path.isdir(argv[1]):
        d = argv[1]
        runs = {}
        for r in ("run1", "run2"):
            cands = [(os.path.join(d, r, "mmuprobe2.txt"), os.path.join(d, r, "mmuprobe2.bak")),
                     (os.path.join(d, r + ".txt"), os.path.join(d, r + ".bak"))]
            txt, bak = next((c for c in cands if os.path.exists(c[0]) or os.path.exists(c[1])), cands[0])
            bad_t, lines_t = check_file(txt)
            report(txt, bad_t)
            bad_b, lines_b = check_file(bak)
            report(bak, bad_b)
            if lines_t is not None and lines_b is not None:
                same = open(txt, "rb").read() == open(bak, "rb").read()
                if same:
                    print("%s: the second copy is the same, byte for byte" % r)
                else:
                    status = 1
                    print("%s: the two copies DIFFER%s" % (r, "; use the one that is good" if not bad_t or not bad_b else ""))
            if lines_t is not None and not bad_t:
                runs[r] = lines_t
            elif lines_b is not None and not bad_b:
                runs[r] = lines_b
        if len(runs) == 2:
            a, b = comparable(runs["run1"]), comparable(runs["run2"])
            diff = [(i, x, y) for i, (x, y) in enumerate(zip(a, b), 1) if x != y]
            if len(a) != len(b):
                status = 1
                print("run1 and run2: a different number of lines (%d and %d)" % (len(a), len(b)))
            elif diff:
                status = 1
                print("run1 and run2: %d lines DIFFER (times, Q10 and frames' internal words left out):" % len(diff))
                for i, x, y in diff[:10]:
                    print("    run1: " + x.decode("latin-1")[:150])
                    print("    run2: " + y.decode("latin-1")[:150])
            else:
                print("run1 and run2 agree (times, Q10 and frames' internal words left out), %d lines compared" % len(a))
            for r in ("run1", "run2"):
                for line in runs[r]:
                    if line.startswith(b"SUMMARY"):
                        print("%s %s" % (r, line.decode("latin-1")))
        else:
            status = 1
            print("the two runs cannot be compared: a good file of each is needed")
    else:
        for p in argv[1:]:
            bad, _ = check_file(p)
            report(p, bad)
    print("RESULT: " + ("everything holds" if status == 0 else "NOT GOOD, see above"))
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv))
