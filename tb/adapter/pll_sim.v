// Simulation stand-ins for the ECP5 cells of rtl/adapter/b64_clk.v: the PLL and the clock gate.
// Written for this project; behaviour from Lattice's ECP5 documentation.
// The bench (tb_adapter.cpp) is the PLL: it looks at CLKI, and drives `tb_clk` and `tb_lock`.
`default_nettype none
module EHXPLLL #(
    parameter PLLRST_ENA = "DISABLED", INTFB_WAKE = "DISABLED", STDBY_ENABLE = "DISABLED", DPHASE_SOURCE = "DISABLED",
    parameter OUTDIVIDER_MUXA = "DIVA", OUTDIVIDER_MUXB = "DIVB", OUTDIVIDER_MUXC = "DIVC", OUTDIVIDER_MUXD = "DIVD",
    parameter FEEDBK_PATH = "CLKOP", CLKOP_ENABLE = "ENABLED",
    parameter integer CLKI_DIV = 1, CLKFB_DIV = 1, CLKOP_DIV = 8, CLKOP_CPHASE = 0, CLKOP_FPHASE = 0
) (
    input  wire RST, STDBY, CLKI, CLKFB, PHASESEL0, PHASESEL1, PHASEDIR, PHASESTEP, PHASELOADREG, PLLWAKESYNC, ENCLKOP,
    output wire CLKOP, CLKINTFB, LOCK
);
    reg tb_clk = 1'b0, tb_lock = 1'b0;
    assign CLKOP = tb_clk;
    assign LOCK = tb_lock;
    assign CLKINTFB = 1'b0;
endmodule
// the gate: CE is taken while the clock is low
module DCCA (input wire CLKI, input wire CE, output wire CLKO);
    reg en = 1'b0;
    always @(negedge CLKI) en <= CE;
    assign CLKO = CLKI & en;
endmodule
`default_nettype wire
