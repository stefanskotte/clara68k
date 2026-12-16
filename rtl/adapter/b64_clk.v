// b64_clk: the system clock at MUL times 7M (14 or 16), from the board's 12x clock.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md section 3.1 and Lattice's documentation (sysCLOCK guide,
// data sheet).
//
// One of the ECP5's PLLs makes the clock.  Its reference must stand in a known
// place against 7M, or the new clock would come up in one of six phases.  So the
// reference is not the 12x clock divided inside the PLL, where nobody knows which
// edge the divider starts with, but a divider here, a register that follows the
// 12x grid: 2 x 7M, 14.19 MHz, rising at grid steps REF_STEP and REF_STEP + 6.
// The PLL multiplies it by MUL / 2; one edge of the new clock in every MUL / 2
// stands on an edge of the reference, after every lock the same one.
//
// `m7` is 7M again, from the same counter: it rises with the reference at step
// REF_STEP, once in 12.  The rest of the adapter samples it in place of the pin
// (b64_grid.v), so its grid is as fixed against 7M as the 12x grid is.
//
// The counter is set once, when the 12x grid has been locked for 256 clocks, and
// then runs free: a disturbance of the 7M pin cannot move the PLL's reference.
// The new clock is let through (a DCCA gate) after LOCK has been high for
// 2^LOCK_BIT clocks of 12x, and then stays: the SDRAM controller has no reset and
// must never see a clock that is not steady.
`default_nettype none

module b64_clk #(
    parameter integer MUL = 14,
    parameter [3:0]   OFS12 = 4'd3,      // PHASE_OFS of the 12x grid (b64_grid.v)
    parameter integer REF_STEP = 4,      // 0 to 5: moves the new clock against 7M (specification 3.1)
    parameter integer LOCK_BIT = 16
) (
    input  wire clk_12x, clk_7m,         // pins
    output wire clk,
    output reg  m7,                      // changes with clk_12x
    output wire slip12                   // the 12x grid has slipped (stays set; changes with clk_12x)
);
    wire tick_r, locked;
    b64_grid #(.PHASE_OFS(OFS12)) u_g12 (
        .clk(clk_12x), .clk_7m(clk_7m), .tick_r(tick_r), .tick_f(), .tick_s(),
        .locked(locked), .slipped(slip12), .e_o(), .e_vma(), .e_end());

    // c is n in the clock after grid step n
    reg [8:0] settle = 9'd0;
    reg       run = 1'b0, ref14 = 1'b0;
    reg [3:0] c = 4'd0;
    initial m7 = 1'b0;
    localparam [3:0] S0 = (REF_STEP == 0) ? 4'd11 : REF_STEP - 1;          // the clock before the step
    always @(posedge clk_12x) begin
        if (!locked) settle <= 9'd0; else if (!settle[8]) settle <= settle + 9'd1;
        if (!run) begin
            c <= 4'd0;
            if (settle[8] && tick_r) run <= 1'b1;                          // this edge is step 0
        end else c <= (c == 4'd11) ? 4'd0 : c + 4'd1;
        if (run) begin
            if (c == S0)                  begin ref14 <= 1'b1; m7 <= 1'b1; end
            if (c == (S0 + 4'd3) % 12)    ref14 <= 1'b0;
            if (c == (S0 + 4'd6) % 12)    begin ref14 <= 1'b1; m7 <= 1'b0; end
            if (c == (S0 + 4'd9) % 12)    ref14 <= 1'b0;
        end
    end

    // oscillator 6 x MUL x 7M: 595.9 MHz at 14x, 681.0 at 16x (400 to 800); phase detector at 14.19 (10 or more)
    wire clk_pll, lock;
    (* ICP_CURRENT="12" *) (* LPF_RESISTOR="8" *) (* MFG_ENABLE_FILTEROPAMP="1" *) (* MFG_GMCREF_SEL="2" *)
    EHXPLLL #(
        .PLLRST_ENA("DISABLED"), .INTFB_WAKE("DISABLED"), .STDBY_ENABLE("DISABLED"), .DPHASE_SOURCE("DISABLED"),
        .OUTDIVIDER_MUXA("DIVA"), .OUTDIVIDER_MUXB("DIVB"), .OUTDIVIDER_MUXC("DIVC"), .OUTDIVIDER_MUXD("DIVD"),
        .CLKI_DIV(1), .CLKFB_DIV(MUL / 2), .FEEDBK_PATH("CLKOP"),
        .CLKOP_ENABLE("ENABLED"), .CLKOP_DIV(6), .CLKOP_CPHASE(5), .CLKOP_FPHASE(0)
    ) u_pll (
        .RST(1'b0), .STDBY(1'b0), .CLKI(ref14), .CLKFB(clk_pll), .CLKOP(clk_pll), .CLKINTFB(),
        .PHASESEL0(1'b0), .PHASESEL1(1'b0), .PHASEDIR(1'b1), .PHASESTEP(1'b1), .PHASELOADREG(1'b1),
        .PLLWAKESYNC(1'b0), .ENCLKOP(1'b0), .LOCK(lock));

    reg [1:0]        l = 2'b00;
    reg [LOCK_BIT:0] n = 0;
    always @(posedge clk_12x) begin
        l <= {l[0], lock && run};
        if (!n[LOCK_BIT]) n <= l[1] ? n + 1'b1 : {(LOCK_BIT+1){1'b0}};
    end
    DCCA u_gate (.CLKI(clk_pll), .CE(n[LOCK_BIT]), .CLKO(clk));
endmodule
`default_nettype wire
