// a7_clk85: 85.00 MHz from the module's 25 MHz oscillator, for the bench tests
// 0c and 0d.  The PLL's settings and the gate are those of a7_0_sdram.v (step
// 0b, passed on the module): oscillator 425 MHz, divided by 5.  No clock
// leaves before the PLL has been locked for 2^LOCK_BIT clocks of 25 MHz.
// Written from scratch for this project (clean-room rule in CLAUDE.md), the
// PLL's settings from Lattice's documentation (sysCLOCK guide, data sheet).
`default_nettype none
module a7_clk85 #(
    parameter integer LOCK_BIT = 16
) (
    input  wire clk_25m,
    output wire clk
);
    wire fb, clk_pll, lock;
    (* FREQUENCY_PIN_CLKI="25" *) (* FREQUENCY_PIN_CLKOP="25" *) (* FREQUENCY_PIN_CLKOS="85" *)
    (* ICP_CURRENT="12" *) (* LPF_RESISTOR="8" *) (* MFG_ENABLE_FILTEROPAMP="1" *) (* MFG_GMCREF_SEL="2" *)
    EHXPLLL #(
        .PLLRST_ENA("DISABLED"), .INTFB_WAKE("DISABLED"), .STDBY_ENABLE("DISABLED"), .DPHASE_SOURCE("DISABLED"),
        .OUTDIVIDER_MUXA("DIVA"), .OUTDIVIDER_MUXB("DIVB"), .OUTDIVIDER_MUXC("DIVC"), .OUTDIVIDER_MUXD("DIVD"),
        .CLKI_DIV(1), .CLKFB_DIV(1), .FEEDBK_PATH("CLKOP"),
        .CLKOP_ENABLE("ENABLED"), .CLKOP_DIV(17), .CLKOP_CPHASE(16), .CLKOP_FPHASE(0),
        .CLKOS_ENABLE("ENABLED"), .CLKOS_DIV(5), .CLKOS_CPHASE(4), .CLKOS_FPHASE(0)
    ) u_pll (
        .RST(1'b0), .STDBY(1'b0), .CLKI(clk_25m), .CLKFB(fb), .CLKOP(fb), .CLKOS(clk_pll), .CLKINTFB(),
        .PHASESEL0(1'b0), .PHASESEL1(1'b0), .PHASEDIR(1'b1), .PHASESTEP(1'b1), .PHASELOADREG(1'b1),
        .PLLWAKESYNC(1'b0), .ENCLKOP(1'b0), .ENCLKOS(1'b0), .LOCK(lock));
    reg [1:0]        l = 2'b00;
    reg [LOCK_BIT:0] n = 0;
    always @(posedge clk_25m) begin
        l <= {l[0], lock};
        if (!n[LOCK_BIT]) n <= l[1] ? n + 1'b1 : {(LOCK_BIT+1){1'b0}};
    end
    DCCA u_gate (.CLKI(clk_pll), .CE(n[LOCK_BIT]), .CLKO(clk));
endmodule
`default_nettype wire
