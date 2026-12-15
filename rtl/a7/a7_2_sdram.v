// a7_2_sdram: hardware step 2, the memory test with the module on the Base64 in
// the Amiga.  The same test as bench step 0b (rtl/a7/a7_memtest.v), but clocked
// as the full adapter is: 85.13 MHz made from the Amiga's 7M by the board (U1),
// which is the path that the capture edge must be confirmed on.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).
//
// Carrier pins: the clock is read; the five bus switch enables are driven high
// (the switches are off) and BG is driven high (no bus master is let in).
// Nothing else of the 68000 bus is a port of this design.
`default_nettype none
module a7_2_sdram #(
    parameter         SD_RD_EDGE = 0,
    parameter integer SD_INIT    = 17100,
    parameter integer BAUD       = 739,          // 85.13 MHz / 115,200
    parameter [31:0]  MEM_BYTES  = 32'h02000000,
    parameter integer RST_BIT    = 17,
    parameter integer WD_BIT     = 29
) (
    input  wire        clk_12x,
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
    wire clk = clk_12x;
    assign cpu_bg_n = 1'b1;
    assign cbt_oe_d0_7_n = 1'b1; assign cbt_oe_d8_15_n = 1'b1; assign cbt_oe_ctl_hi_n = 1'b1;
    assign cbt_oe_a8_17_n = 1'b1; assign cbt_oe_a1_7_n = 1'b1;

    ODDRX1F u_sdclk (.D0(1'b0), .D1(1'b1), .SCLK(clk), .RST(1'b0), .Q(sdram_clk));
    wire [15:0] dq_o;
    wire        dq_oe;
    a7_memtest #(.SD_RD_EDGE(SD_RD_EDGE), .SD_INIT(SD_INIT), .BAUD(BAUD), .ID(4'd2), .MEM_BYTES(MEM_BYTES), .RST_BIT(RST_BIT), .WD_BIT(WD_BIT)) u_mt (
        .clk(clk), .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_cke(sdram_cke),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .dq_o(dq_o), .dq_oe(dq_oe), .dq_i(sdram_dq), .led_r(led_r), .led_g(led_g), .led_b(led_b), .uart_tx(uart_tx));
    assign sdram_dq = dq_oe ? dq_o : 16'bz;
endmodule
`default_nettype wire
