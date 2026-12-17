#!/usr/bin/env python3
"""Puts the addresses of a linked program into its expected log: @label+n.  usage: resolve.py program.elf program.exp  (m68k-elf-nm)"""
import subprocess, sys
at = {}
for l in subprocess.run(['m68k-elf-nm', sys.argv[1]], capture_output=True, text=True, check=True).stdout.splitlines():
    v, _, n = l.split(); at[n] = int(v, 16)
out = []
for l in open(sys.argv[2]):
    if l[0] == '@':
        v, note = l[1:].split(' ', 1); n, o = v.split('+'); l = '%08x %s' % (at[n] + int(o) & 0xffffffff, note)
    out.append(l)
open(sys.argv[2], 'w').writelines(out)
