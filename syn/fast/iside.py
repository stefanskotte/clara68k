#!/usr/bin/env python3
"""syn/fast/iside.py DIR MUL [seed ...]: the instruction side's latest arrivals in every placement of DIR (session B1).

For each report_N.json (nextpnr's --detailed-timing-report) of a build of syn/fast/build.sh: the latest arrival of
data, in ns after the clock's edge, at four registers of the instruction side: the instruction cache's answer
(u_ports.u_ic.i_ack), and the MMU's instruction request, address and state (u_mmu.u_blk.x_ireq, x_iaddr, i_st);
then the latest arrival of the whole placement, its ratio to the period and where it ends.

Why (29 December 2026, the owner's A500, the 68030 with MMU, FPU and IDE at 22x; three points, not a proven limit):
  revision 8,  seed 2, ratio 1.641:  i_ack  9.69, x_ireq  9.37, x_iaddr 10.49, i_st 10.51: ran (8 starts of a network stack)
  revision 10, seed 1, ratio 1.667:  i_ack 10.66, x_ireq 10.55, x_iaddr 10.68, i_st 10.59: failed with the instruction
                                     cache on (vector 6, vector 4, a halt), good with it off; its 12x file ran.
  revision 10, seed 2, ratio 1.690:  i_ack  9.72, x_ireq 10.01, x_iaddr 10.26, i_st 10.05: ran (11 of 11 starts, the FPU
                                     check, MuForce; the same netlist as seed 1, so seed 1's failure was its timing)
THE RULE FOR CHOOSING A PLACEMENT AT A TEST SPEED since then: not the lowest ratio alone.  Among the placements, take
one whose i_ack and x_ireq are at or below those of a file that ran at that speed, and only then the lowest ratio;
say in the hand-over which it was and show this table.  The figures are the tool's slow-corner numbers: they order
placements, they do not say what the chip does.
"""
import json, re, sys, glob
d, mul = sys.argv[1], int(sys.argv[2]); want = set(sys.argv[3:])
per = 1e3 / (7.09379 * mul)
K = ('u_ports.u_ic.i_ack', 'u_mmu.u_blk.x_ireq', 'u_mmu.u_blk.x_iaddr', 'u_mmu.u_blk.i_st')
print('period %.2f ns; seed: i_ack x_ireq x_iaddr i_st | the latest of all (ratio), its end' % per)
for f in sorted(glob.glob(d + '/report_*.json'), key=lambda f: int(re.findall(r'(\d+)\.json', f)[0])):
    s = re.findall(r'(\d+)\.json', f)[0]
    if want and s not in want: continue
    r = json.load(open(f)); a = {}; w = (0, '')
    for net in r['detailed_net_timings']:
        if net['event'] != 'posedge clk': continue
        for e in net['endpoints']:
            if e['event'] != 'posedge clk': continue
            t = max(e['delay'])
            if t > w[0]: w = (t, re.sub(r'_TRELLIS_FF_Q.*', '', e['cell']) + ':' + e['port'])
            for k in K:
                if e['cell'].startswith(k + '_TRELLIS') and e['port'] not in ('CE', 'LSR'): a[k] = max(a.get(k, 0), t)
    if len(a) != len(K): sys.exit('iside.py: seed %s: a register of the instruction side was not found (%s)' % (s, sorted(a)))
    print('%2s: ' % s + ' '.join('%5.2f' % a[k] for k in K) + ' | %5.2f (%.3f) %s' % (w[0], w[0] / per, w[1][-44:]))
