// fast_sdram: the SDRAM memory test at a test speed (16x, 20x or 22x of 7M; session F1), with the module on
// the Base64 in the Amiga.  It is step 2's test (rtl/a7/a7_2_sdram.v, rtl/a7/a7_memtest.v: the core, both
// caches and the SDRAM controller as the adapter has them, a test program in a block RAM) on the clock that
// the adapter has at that speed: the board's 12x clock, the 12x grid locked to 7M, the reference for the PLL
// and the PLL itself are rtl/adapter/b64_clk.v, unchanged.  So the file tests the PLL's settings, the SDRAM
// controller's waits for the speed and the edge at which the read data are taken, before a file with the
// processor on the Amiga's bus is loaded.  The owner runs it first (docs/ADAPTER_SPEC.md 12.5).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).  Built with the define B64_FAST.
//
// Carrier pins: the two clocks are read; the five bus switch enables are driven high (the switches are
// off) and BG is driven high (no bus master is let in).  Nothing else of the 68000 bus is a port.
//
// What it shows: the serial line (115,200 baud) has the program's lines, the first with the file's name
// (fast_sdram_16x_rise and so on); green after a pass without errors, red after an error or when the
// processor has stopped; blue changes while the program is alive.  With no clock from the PLL (no lock, or
// 7M missing) nothing is sent and no LED changes.
`default_nettype none
module fast_sdram #(
    parameter integer MUL        = 16,
    parameter         SD_RD_EDGE = 1,                        // 0 falling, 1 rising, 2 falling a clock later
    parameter integer SD_INIT    = 1425 * MUL,             // 200 us
    parameter integer SD_REF     = (160 * MUL) / 3,        // 7.52 us
    parameter integer SD_TRP     = 3,
    parameter integer SD_TRCD    = 3,
    parameter integer SD_TRC     = (MUL == 16) ? 7 : (MUL == 20) ? 9 : 10,
    parameter integer SD_TWRX    = (MUL >= 20) ? 1 : 0,
    parameter integer BAUD       = (MUL == 16) ? 985 : (MUL == 20) ? 1232 : 1355,   // clocks per bit at 115,200 baud
    parameter [31:0]  MEM_BYTES  = 32'h02000000,
    parameter integer RST_BIT    = 18,                     // the core's reset: 2^18 clocks, 1.7 ms at 22x
    parameter integer WD_BIT     = 30,                     // the watchdog: 6.9 s at 22x
    parameter integer LOCK_BIT   = 16
) (
    input  wire        clk_12x, clk_7m,
    output wire        cpu_bg_n,
    output wire        cbt_oe_d0_7_n, cbt_oe_d8_15_n, cbt_oe_ctl_hi_n, cbt_oe_a8_17_n, cbt_oe_a1_7_n,
    output wire [12:0] sdram_a,
    output wire [1:0]  sdram_ba,
    inout  wire [15:0] sdram_dq,
    output wire [1:0]  sdram_dqm,
    output wire        sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n,
    output wire        led_r, led_g, led_b,
    output wire        uart_tx
);
    assign cpu_bg_n = 1'b1;
    assign cbt_oe_d0_7_n = 1'b1; assign cbt_oe_d8_15_n = 1'b1; assign cbt_oe_ctl_hi_n = 1'b1;
    assign cbt_oe_a8_17_n = 1'b1; assign cbt_oe_a1_7_n = 1'b1;

    // the clock as b64_top.v makes it at this speed (the grid's settings do not matter here: no bus)
    wire clk, m7, slip12;
    b64_clk #(.MUL(MUL), .OFS12(4'd1), .REF_STEP(5), .M7_DLY(0), .LOCK_BIT(LOCK_BIT)) u_clk (
        .clk_12x(clk_12x), .clk_7m(clk_7m), .clk(clk), .m7(m7), .slip12(slip12));

    ODDRX1F u_sdclk (.D0(1'b0), .D1(1'b1), .SCLK(clk), .RST(1'b0), .Q(sdram_clk));
    wire [15:0] dq_o;
    wire        dq_oe;
    wire [15:0] dq_t, dq_in;
    localparam [3:0] SPD = (MUL == 16) ? 4'd6 : (MUL == 20) ? 4'd7 : 4'd8;
    a7_memtest #(.SD_RD_EDGE(SD_RD_EDGE), .SD_INIT(SD_INIT), .BAUD(BAUD), .ID(SPD), .MEM_BYTES(MEM_BYTES), .RST_BIT(RST_BIT), .WD_BIT(WD_BIT),
                 .BLUE_BIT(25), .SD_CL(3), .SD_REF(SD_REF), .SD_TRP(SD_TRP), .SD_TRCD(SD_TRCD), .SD_TRC(SD_TRC), .SD_TWRX(SD_TWRX)) u_mt (
        .clk(clk), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_cke(sdram_cke),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .dq_o(dq_o), .dq_oe(dq_oe), .dq_t(dq_t), .dq_i(dq_in), .led_r(led_r), .led_g(led_g), .led_b(led_b), .uart_tx(uart_tx));
    genvar gi;
    generate for (gi = 0; gi < 16; gi = gi + 1) begin : g_dq
        // the pin's buffer itself, so that nothing stands between each pin's three registers (out, enable, in) and the pin
        BB u_bb (.I(dq_o[gi]), .T(dq_t[gi]), .O(dq_in[gi]), .B(sdram_dq[gi]));
    end endgenerate
    wire _unused = &{1'b0, m7, slip12, dq_oe};
endmodule
`default_nettype wire
