#!/usr/bin/env python3
"""ref030.py RECORDS.t68 TB_REF.out: the reference records on the core as a 68030 (make -C tb CPU=030 ref).

The reference (tests/ref) is a 68020's.  A 68030 differs from it, in what these records can see, in one place
(docs/MMU_SPEC.md section 3): a word of line F with coprocessor number 0 and type 000 ($F000 to $F03F) is
privileged, so in user state it takes vector 8 where the 68020 takes vector 11.  This passes if every record
that failed is such a record (its operation word and its starting SR are read from the record itself) and
failed in just that way, and if the bench ran all the records."""
import re, sys

recs, name = {}, None
for l in open(sys.argv[1]):
    if l.startswith('T '): name = l.split()[1]
    elif l.startswith('R ') and name: recs.setdefault(name, {})['sr'] = int(l.split()[19], 16)
    elif l.startswith('C ') and name: recs.setdefault(name, {})['op'] = int(l.split()[2][:4], 16)
fails, summary = [], None
for l in open(sys.argv[2]):
    if l.startswith('FAIL '): fails.append(l.strip())
    if l.startswith('records run'): summary = l.strip()
if summary is None:
    sys.exit('FAIL: the bench did not finish')
bad = 0
for l in fails:
    m = re.match(r'FAIL (\S+): exception=8\(exp 11\) ', l)
    r = recs.get(m.group(1)) if m else None
    if not (r and 0xF000 <= r['op'] <= 0xF03F and not r['sr'] & 0x2000):
        print('NOT EXPLAINED:', l); bad += 1
print(summary)
print('%s: %d records differ from the 68020 reference; %d of them are not a word $F000 to $F03F in user state taking vector 8 for 11'
      % ('FAIL' if bad else 'PASS', len(fails), bad))
sys.exit(1 if bad else 0)
