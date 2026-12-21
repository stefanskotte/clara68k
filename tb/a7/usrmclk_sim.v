// Simulation stand-in for the ECP5's USRMCLK block (bench test 0c): the clock for the configuration
// flash and its tristate input, shown to the bench.  Written for this project; the two ports from
// Lattice's sysCONFIG guide.
`default_nettype none
module USRMCLK (input wire USRMCLKI, input wire USRMCLKTS);
    wire mclk /*verilator public_flat_rd*/ = USRMCLKI;
    wire ts   /*verilator public_flat_rd*/ = USRMCLKTS;
endmodule
`default_nettype wire
