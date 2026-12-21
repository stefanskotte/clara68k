# syn/synth.sh: synthesis with the mapper settings of session A9 (docs/ADAPTER_ARCH.md section 9.13).
#   . syn/synth.sh; synth OUT TOP "parameters;" sources...     writes OUT.json, log in OUT.log
# It is `synth_ecp5 -abc9` in its three parts, with two things changed in the mapping step in the middle:
#   -W 600   the wire delay the mapper assumes for each level, in ps (Yosys has 300).  In the placed design a
#            level costs about 1.2 ns, of which 0.24 is the lookup table.
#   no &dc2  the step that saves area before the mapping.  It shares logic between cones and so makes the
#            deepest ones deeper: without it the core has 5 levels where it had 6, for about 50 cells.
# PNR_OPT: what place and route is asked for besides the device, the pins and the seed, since the timing round of
# 20 December 2026 (docs/ADAPTER_ARCH.md section 9.19):
#   --placer-heap-timingweight 30   the weight the placer gives the timing of a net against its length (nextpnr
#            has 10).  With 10 the cells between two far groups of registers were put on the wrong side, and a
#            path crossed the device twice; with 30 the same netlists place 0.6 to 1.4 ns shorter on the worst seed.
PNR_OPT="--placer-heap-timingweight 30"
synth() {
  local out=$1 top=$2 par=$3; shift 3
  yowasp-yosys -q -l "$out.log" -p "read_verilog -Irtl $*; $par synth_ecp5 -abc9 -top $top -run begin:map_luts; \
techmap -map +/lattice/latches_map.v; \
abc9 -W 600 -script +&scorr;,&sweep;,&dch,-f,-r;,&ps;,&if,{W},{D},{R},-v;,&mfs; clean; \
synth_ecp5 -abc9 -top $top -run map_cells:; write_json $out.json"
}
