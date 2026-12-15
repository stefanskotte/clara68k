// Simulation stand-ins for the ECP5's PLL and clock gate (session A7).
// Written for this project; behaviour from Lattice's ECP5 documentation.
// The PLL's output here IS its input clock: the bench drives the oscillator
// pin at the rate the PLL would give.  LOCK comes after 100 clocks.
`default_nettype none
module EHXPLLL #(
    parameter PLLRST_ENA = "DISABLED", INTFB_WAKE = "DISABLED", STDBY_ENABLE = "DISABLED", DPHASE_SOURCE = "DISABLED",
    parameter OUTDIVIDER_MUXA = "DIVA", OUTDIVIDER_MUXB = "DIVB", OUTDIVIDER_MUXC = "DIVC", OUTDIVIDER_MUXD = "DIVD",
    parameter FEEDBK_PATH = "CLKOP", CLKOP_ENABLE = "ENABLED", CLKOS_ENABLE = "DISABLED",
    parameter integer CLKI_DIV = 1, CLKFB_DIV = 1, CLKOP_DIV = 8, CLKOP_CPHASE = 0, CLKOP_FPHASE = 0,
    parameter integer CLKOS_DIV = 8, CLKOS_CPHASE = 0, CLKOS_FPHASE = 0
) (
    input  wire RST, STDBY, CLKI, CLKFB, PHASESEL0, PHASESEL1, PHASEDIR, PHASESTEP, PHASELOADREG, PLLWAKESYNC, ENCLKOP, ENCLKOS,
    output wire CLKOP, CLKOS, CLKINTFB, LOCK
);
    reg [6:0] n = 7'd0;
    always @(posedge CLKI) if (n != 7'd100) n <= n + 7'd1;
    assign LOCK = n == 7'd100;
    assign CLKOS = CLKI;
    assign CLKOP = CLKI;
    assign CLKINTFB = 1'b0;
endmodule
// the gate: CE is taken while the clock is low
module DCCA (input wire CLKI, input wire CE, output wire CLKO);
    reg en = 1'b0;
    always @(negedge CLKI) en <= CE;
    assign CLKO = CLKI & en;
endmodule
`default_nettype wire
