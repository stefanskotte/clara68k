// Simulation stand-ins for the ECP5 cells the adapter's top level instantiates.
// Written for this project; behaviour from Lattice's ECP5 documentation.
`default_nettype none
// output DDR cell: D0 leaves in the high half of SCLK's period, D1 in the low half
module ODDRX1F (input wire D0, input wire D1, input wire SCLK, input wire RST, output wire Q);
    reg q0 = 1'b0, q1 = 1'b0, q1n = 1'b0;
    always @(posedge SCLK) begin q0 <= RST ? 1'b0 : D0; q1 <= RST ? 1'b0 : D1; end
    always @(negedge SCLK) q1n <= q1;
    assign Q = SCLK ? q0 : q1n;
endmodule
// (session D2) input DDR cell: Q0 is the pin at a rising edge of SCLK, Q1 the pin at the falling edge after it;
// both change at the next rising edge
module IDDRX1F (input wire D, input wire SCLK, input wire RST, output wire Q0, output wire Q1);
    reg p = 1'b0, n = 1'b0, r0 = 1'b0, r1 = 1'b0;
    always @(posedge SCLK) begin p <= D; r0 <= RST ? 1'b0 : p; r1 <= RST ? 1'b0 : n; end
    always @(negedge SCLK) n <= D;
    assign Q0 = r0;
    assign Q1 = r1;
endmodule
// (session F1) the pin's bidirectional buffer: T high switches the output off
module BB (input wire I, input wire T, output wire O, inout wire B);
    assign B = T ? 1'bz : I;
    assign O = B;
endmodule
`default_nettype wire

// (row A12) The cell through which a design drives the configuration flash's clock after configuration.
// The bench looks at `mclk`.
module USRMCLK (input wire USRMCLKI, input wire USRMCLKTS);
    wire mclk /* verilator public_flat_rd */ = USRMCLKTS ? 1'b1 : USRMCLKI;
endmodule
