// a7_clk85p: 85.00 MHz from the module's 25 MHz oscillator in three phases, for bench test 0f
// (docs/SDHS_TEST.md).  The PLL's settings and the gate are those of a7_clk85.v (bench tests 0c to 0e):
// oscillator 425 MHz, the feedback through CLKOP at 25 MHz, the system clock from CLKOS divided by 5.
// New here: CLKOS2 and CLKOS3, the same clock later by 7 and by 13 eighths of an oscillator period, which
// are 63 and 117 degrees of the 85 MHz clock (one eighth of 2.353 ns is 0.294 ns: 2.06 and 3.82 ns).
// With both edges of the three clocks a pin can be looked at six times in every system clock.
// All three go through a gate of their own, opened together, so that their ways to the logic are alike.
// Written from scratch for this project (clean-room rule in CLAUDE.md), the PLL's settings from Lattice's
// documentation (sysCLOCK guide TN1263, data sheet: output phase accuracy +-5 % of the period).
`default_nettype none
module a7_clk85p #(
    parameter integer LOCK_BIT = 16
) (
    input  wire clk_25m,
    output wire clk, ckb, ckc
);
    wire fb, p0, p1, p2, lock;
    (* FREQUENCY_PIN_CLKI="25" *) (* FREQUENCY_PIN_CLKOP="25" *) (* FREQUENCY_PIN_CLKOS="85" *)
    (* FREQUENCY_PIN_CLKOS2="85" *) (* FREQUENCY_PIN_CLKOS3="85" *)
    (* ICP_CURRENT="12" *) (* LPF_RESISTOR="8" *) (* MFG_ENABLE_FILTEROPAMP="1" *) (* MFG_GMCREF_SEL="2" *)
    EHXPLLL #(
        .PLLRST_ENA("DISABLED"), .INTFB_WAKE("DISABLED"), .STDBY_ENABLE("DISABLED"), .DPHASE_SOURCE("DISABLED"),
        .OUTDIVIDER_MUXA("DIVA"), .OUTDIVIDER_MUXB("DIVB"), .OUTDIVIDER_MUXC("DIVC"), .OUTDIVIDER_MUXD("DIVD"),
        .CLKI_DIV(1), .CLKFB_DIV(1), .FEEDBK_PATH("CLKOP"),
        .CLKOP_ENABLE("ENABLED"), .CLKOP_DIV(17), .CLKOP_CPHASE(16), .CLKOP_FPHASE(0),
        .CLKOS_ENABLE("ENABLED"), .CLKOS_DIV(5), .CLKOS_CPHASE(4), .CLKOS_FPHASE(0),
        .CLKOS2_ENABLE("ENABLED"), .CLKOS2_DIV(5), .CLKOS2_CPHASE(4), .CLKOS2_FPHASE(7),
        .CLKOS3_ENABLE("ENABLED"), .CLKOS3_DIV(5), .CLKOS3_CPHASE(5), .CLKOS3_FPHASE(5)
    ) u_pll (
        .RST(1'b0), .STDBY(1'b0), .CLKI(clk_25m), .CLKFB(fb), .CLKOP(fb), .CLKOS(p0), .CLKOS2(p1), .CLKOS3(p2),
        .CLKINTFB(),
        .PHASESEL0(1'b0), .PHASESEL1(1'b0), .PHASEDIR(1'b1), .PHASESTEP(1'b1), .PHASELOADREG(1'b1),
        .PLLWAKESYNC(1'b0), .ENCLKOP(1'b0), .ENCLKOS(1'b0), .ENCLKOS2(1'b0), .ENCLKOS3(1'b0), .LOCK(lock));
    reg [1:0]        l = 2'b00;
    reg [LOCK_BIT:0] n = 0;
    always @(posedge clk_25m) begin
        l <= {l[0], lock};
        if (!n[LOCK_BIT]) n <= l[1] ? n + 1'b1 : {(LOCK_BIT+1){1'b0}};
    end
    DCCA u_g0 (.CLKI(p0), .CE(n[LOCK_BIT]), .CLKO(clk));
    DCCA u_g1 (.CLKI(p1), .CE(n[LOCK_BIT]), .CLKO(ckb));
    DCCA u_g2 (.CLKI(p2), .CE(n[LOCK_BIT]), .CLKO(ckc));
endmodule
`default_nettype wire
