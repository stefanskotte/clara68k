#!/usr/bin/env python3
"""syn/softice/pins.py SOFTICE.lpf OUT.lpf: the pin file of a SoftIce build (session SI1).

The module's own pin file (generated from the routed board; CLAUDE.md names it) is read by path and written
again for the build, line for line, with the changes listed in CHANGES and no other.  Each change is one that the
design needs of a pin whose entry in the module's file was written before the pin had a use; each is a question
to the module's side in docs/SOFTICE.md.  The script fails if a line it wants to change is not there as expected,
if the file has MASTER_SPI_PORT in it (the microcontroller writes the flash; the port must stay with it), or if
it names another FPGA than the one this build is placed for.  It prints what it did."""
import re, sys
src, dst = sys.argv[1:3]
# port: (the IOBUF line's settings as the module's file has them, as the build wants them, why)
CHANGES = {
    'exp[1]': ('IO_TYPE=LVCMOS33 PULLMODE=DOWN', 'IO_TYPE=LVCMOS33 PULLMODE=UP',
               "the debug channel's serial input rests high; pulled down, an open pin would be read as a start bit without end"),
}
text = open(src).read()
if 'LFE5UM-45F-8BG381C' not in text.split('\n')[0]: sys.exit('pins.py: %s is not the pin file of the LFE5UM-45F-8BG381C' % src)
if 'MASTER_SPI_PORT' in text: sys.exit('pins.py: MASTER_SPI_PORT must stay out of the pin file')
out, done = [], set()
for l in text.split('\n'):
    m = re.match(r'IOBUF PORT "([^"]+)" (.*) ;$', l)
    if m and m.group(1) in CHANGES:
        was, now, why = CHANGES[m.group(1)]
        if m.group(2) != was: sys.exit('pins.py: %s is "%s" in the module\'s file, not "%s": look at it again' % (m.group(1), m.group(2), was))
        l = 'IOBUF PORT "%s" %s ;' % (m.group(1), now); done.add(m.group(1))
        print('changed  %s: %s -> %s (%s)' % (m.group(1), was, now, why))
    out.append(l)
if done != set(CHANGES): sys.exit('pins.py: not found in the module\'s file: %s' % sorted(set(CHANGES) - done))
open(dst, 'w').write('\n'.join(out))
print('pins     %d balls placed' % len(re.findall(r'^LOCATE COMP', text, re.M)))
