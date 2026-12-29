#!/usr/bin/env python3
"""tb/eqv/gen.py: old and new side by side (session T2, revision 11; docs/MMU_SPEC.md 12.8).

  python3 tb/eqv/gen.py [BASE]      BASE: the commit whose modules are "old" (default: revision 10, 02254b5)

For each module of MODS it writes into build/eqv/:
  NAME_old.v    the module's text at BASE, under the name NAME_old;
  NAME_eqv.vh   an instance of NAME_old with every input of NAME, and for every output a check that stops the
                simulation in the first clock in which the two modules' outputs differ, with the output's name.
The module's own file includes both when the define TB_EQV is set (the .vh inside the module, at its end; the old
text behind it), so any bench is a side-by-side run when it is built with
  +define+TB_EQV -Ibuild/eqv
(`make -C tb ... EQV=1`, and EQV=1 in the benches' build scripts).  Nothing of it is in a synthesised design.
The lists of ports are read from the new text, without the ports the old text does not have; lines of the
preprocessor inside a port list are kept in their place.
"""
import re, subprocess, sys, os
BASE = sys.argv[1] if len(sys.argv) > 1 else '02254b5'
MODS = [  # file, module, parameters that the instance passes on (with the condition they exist under)
    ('rtl/mmu/cr_mmu.v', 'cr_mmu', [('SPEC_NOSEARCH', None), ('FAST', None), ('LDN', None), ('LIN', None)]),
    ('rtl/adapter/b64_ide.v', 'b64_ide', [('HOLD', 'B64_FAST')]),
    ('rtl/adapter/b64_icache.v', 'b64_icache', []),
]
os.makedirs('build/eqv', exist_ok=True)
for path, mod, pars in MODS:
    old = subprocess.run(['git', 'show', '%s:%s' % (BASE, path)], check=True, capture_output=True, text=True).stdout
    n = len(re.findall(r'^module %s\b' % mod, old, re.M))
    assert n >= 1, (mod, 'not in the old text')
    old = re.sub(r'^module %s\b' % mod, 'module %s_old' % mod, old, flags=re.M)
    old = old.replace('`ifdef TB_EQV', '`ifdef TB_EQV_NEVER')
    open('build/eqv/%s_old.v' % mod, 'w').write('// %s at %s under the name %s_old (tb/eqv/gen.py): not a source file\n' % (path, BASE, mod) + old)
    new = open(path).read()
    # (a port that the old text does not have is left out: the old module does not know it)
    mo_ = list(re.finditer(r'^module %s_old\b' % mod, old, re.M))[-1]
    oldports = set()
    for ln in old[mo_.end():].split('\n'):
        s = ln.split('//')[0].strip()
        if s == ');': break
        d = re.match(r'(input|output)\s+(?:wire|reg)?\s*(\[[^\]]+\])?\s*([A-Za-z_0-9, ]+)$', s)
        if d: oldports.update(x.strip() for x in d.group(3).split(',') if x.strip())
    # the port list: from the last "module NAME" header's "(" that follows the parameters to its ");"
    m = list(re.finditer(r'^module %s\b' % mod, new, re.M))[-1]
    body = new[m.end():]
    inst, chk, seen = [], [], False
    for ln in body.split('\n'):
        s = ln.split('//')[0].strip()
        if s == ');': break
        if s.startswith('`'):
            if seen: inst.append(s); chk.append(s)
            continue
        d = re.match(r'(input|output)\s+(?:wire|reg)?\s*(\[[^\]]+\])?\s*([A-Za-z_0-9, ]+)$', s)
        if not d: continue
        for nm in [x.strip() for x in d.group(3).split(',') if x.strip()]:
            if nm not in oldports: continue
            lead = '        , ' if seen else '          '; seen = True
            if d.group(1) == 'input': inst.append('%s.%s(%s)' % (lead, nm, nm))
            else:
                chk.append('    wire %s eqv_o_%s;' % (d.group(2) or '', nm))
                chk.append('    always @(posedge clk) if (!eqv_off && %s !== eqv_o_%s) begin $display("%s: side by side: the output %s is %%h and revision 10 gives %%h", %s, eqv_o_%s); $stop; end' % (nm, nm, mod, nm, nm, nm))
                inst.append('%s.%s(eqv_o_%s)' % (lead, nm, nm))
    out = ['// written by tb/eqv/gen.py: %s of %s beside this module' % (mod, BASE),
           '    reg eqv_off = 1\'b0;     // (a bench may set it: a run in which the two are known to differ)'] + chk
    plain = ', '.join('.%s(%s)' % (nm, nm) for nm, c in pars if c is None)
    cond = [(nm, c) for nm, c in pars if c]
    if cond:
        out.append('`ifdef %s\n    %s_old #(%s) u_eqv_old (\n`else\n    %s_old u_eqv_old (\n`endif' % (cond[0][1], mod, ', '.join('.%s(%s)' % (nm, nm) for nm, _ in cond), mod))
    else:
        out.append('    %s_old %su_eqv_old (' % (mod, '#(%s) ' % plain if plain else ''))
    out += inst
    out.append('        );')
    open('build/eqv/%s_eqv.vh' % mod, 'w').write('\n'.join(out) + '\n')
    print('build/eqv/%s_old.v, %s_eqv.vh: %d inputs, %d outputs' % (mod, mod, sum('(eqv_o_' not in x and '.' in x for x in inst), sum('(eqv_o_' in x for x in inst)))
