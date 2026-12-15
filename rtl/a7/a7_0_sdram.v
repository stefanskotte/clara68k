// a7_0_sdram: bench step 0b, the memory test with the module alone on USB.
// The clock comes from the module's 25 MHz oscillator through one of the
// ECP5's PLLs: 25 MHz in, oscillator 425 MHz, divided by 5: 85.00 MHz.  (The
// board's 85.13 MHz cannot be made from 25 MHz inside the PLL's limits, phase
// detector at 10 MHz or more and oscillator 400 to 800 MHz; 85.00 is the
// nearest, 0.15 % slower.)
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), the
// PLL's settings from Lattice's documentation (sysCLOCK guide, data sheet).
//
// Nothing of the design sees a clock before the PLL has been locked for
// 2^LOCK_BIT clocks of 25 MHz (2.6 ms): the SDRAM controller has no reset and
// starts its power-up sequence with its first clock.
//
// Pins: the oscillator, the SDRAM, the LEDs, the serial output.  No pin of the
// carrier connector exists in this design.
`default_nettype none
module a7_0_sdram #(
    parameter         SD_RD_EDGE = 0,
    parameter integer SD_INIT    = 17100,
    parameter integer BAUD       = 738,          // 85.00 MHz / 115,200
    parameter [31:0]  MEM_BYTES  = 32'h02000000,
    parameter integer RST_BIT    = 17,
    parameter integer WD_BIT     = 29,
    parameter integer LOCK_BIT   = 16
) (
    input  wire        clk_25m,
    output wire [12:0] sdram_a,
    output wire [1:0]  sdram_ba,
    inout  wire [15:0] sdram_dq,
    output wire [1:0]  sdram_dqm,
    output wire        sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n,
    output wire        led_r, led_g, led_b,
    output wire        uart_tx
);
    wire fb, clk_pll, clk, lock;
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
    // (once open, the gate stays open: a lock lost later shows as errors of the test, not as a restart)
    DCCA u_gate (.CLKI(clk_pll), .CE(n[LOCK_BIT]), .CLKO(clk));

    ODDRX1F u_sdclk (.D0(1'b0), .D1(1'b1), .SCLK(clk), .RST(1'b0), .Q(sdram_clk));
    wire [15:0] dq_o;
    wire        dq_oe;
    a7_memtest #(.SD_RD_EDGE(SD_RD_EDGE), .SD_INIT(SD_INIT), .BAUD(BAUD), .ID(4'd0), .MEM_BYTES(MEM_BYTES), .RST_BIT(RST_BIT), .WD_BIT(WD_BIT)) u_mt (
        .clk(clk), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_cke(sdram_cke),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .dq_o(dq_o), .dq_oe(dq_oe), .dq_i(sdram_dq), .led_r(led_r), .led_g(led_g), .led_b(led_b), .uart_tx(uart_tx));
    assign sdram_dq = dq_oe ? dq_o : 16'bz;
endmodule
`default_nettype wire
