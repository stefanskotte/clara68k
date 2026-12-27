// Simulation stand-ins for the ECP5 parts of bench test 0f (rtl/a7/a7_0f_sdhs.v, rtl/a7/a7_clk85p.v): the PLL
// with its three outputs of 85 MHz, the clock gate, and the two-way pad of the card clock.
// Written for this project; behaviour from Lattice's ECP5 documentation.
// The PLL's CLKOS here IS its input clock (the bench drives the oscillator pin at the rate the PLL would
// give); CLKOS2 and CLKOS3 are levels the bench sets itself, at the moments their phases ask for.  LOCK
// comes after 100 clocks.  The pad's input buffer gives a level the bench sets: the pin as the FPGA would
// see it, later than its own output by the pad's delays.
`default_nettype none
module EHXPLLL #(
    parameter PLLRST_ENA = "DISABLED", INTFB_WAKE = "DISABLED", STDBY_ENABLE = "DISABLED", DPHASE_SOURCE = "DISABLED",
    parameter OUTDIVIDER_MUXA = "DIVA", OUTDIVIDER_MUXB = "DIVB", OUTDIVIDER_MUXC = "DIVC", OUTDIVIDER_MUXD = "DIVD",
    parameter FEEDBK_PATH = "CLKOP", CLKOP_ENABLE = "ENABLED", CLKOS_ENABLE = "DISABLED",
    parameter CLKOS2_ENABLE = "DISABLED", CLKOS3_ENABLE = "DISABLED",
    parameter integer CLKI_DIV = 1, CLKFB_DIV = 1, CLKOP_DIV = 8, CLKOP_CPHASE = 0, CLKOP_FPHASE = 0,
    parameter integer CLKOS_DIV = 8, CLKOS_CPHASE = 0, CLKOS_FPHASE = 0,
    parameter integer CLKOS2_DIV = 8, CLKOS2_CPHASE = 0, CLKOS2_FPHASE = 0,
    parameter integer CLKOS3_DIV = 8, CLKOS3_CPHASE = 0, CLKOS3_FPHASE = 0
) (
    input  wire RST, STDBY, CLKI, CLKFB, PHASESEL0, PHASESEL1, PHASEDIR, PHASESTEP, PHASELOADREG, PLLWAKESYNC,
    input  wire ENCLKOP, ENCLKOS, ENCLKOS2, ENCLKOS3,
    output wire CLKOP, CLKOS, CLKOS2, CLKOS3, CLKINTFB, LOCK
);
    reg [6:0] n = 7'd0;
    reg       c2 /*verilator public_flat_rw*/ = 1'b0;
    reg       c3 /*verilator public_flat_rw*/ = 1'b0;
    always @(posedge CLKI) if (n != 7'd100) n <= n + 7'd1;
    assign LOCK = n == 7'd100;
    assign CLKOS = CLKI;
    assign CLKOP = CLKI;
    assign CLKOS2 = c2;
    assign CLKOS3 = c3;
    assign CLKINTFB = 1'b0;
endmodule
// the gate: CE is taken while the clock is low
module DCCA (input wire CLKI, input wire CE, output wire CLKO);
    reg en = 1'b0;
    always @(negedge CLKI) en <= CE;
    assign CLKO = CLKI & en;
endmodule
module BB (input wire I, input wire T, output wire O, inout wire B);
    reg pin /*verilator public_flat_rw*/ = 1'b0;
    assign B = T ? 1'bz : I;
    assign O = pin;
endmodule
`default_nettype wire
