// a7_0e_sdwrite: bench test 0e (docs/PLAN.md, "A7, step by step"), the module
// alone on USB with an SD card in its socket: THE WRITE TEST.  The card is
// started in SPI mode (docs/IDE_SPEC.md section 7), a block of four sectors far
// from the card's start is chosen, its old contents are kept, test patterns are
// written with commands 24 and 25 and read back, and the old contents are
// written back and verified.  The SPI master's guard (rtl/a7/a7_spi.v, MODE 2)
// lets writes through to those four sectors only and builds their addresses
// itself; no erasing or locking command passes.  The program is
// fw/a7b/a7_0e_sdwrite.c.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).
//
// Pins (syn/adapter/base64_revc.lpf, where the four data lines are sd_d[3:0]):
// sd_clk; sd_cmd is the card's data input; sd_d0 its data output; sd_d3 its chip
// select; sd_d1 and sd_d2 stay inputs with their pull-ups.  The oscillator, the LEDs, the serial output.  No
// pin of the carrier connector exists in this design.
`default_nettype none
module a7_0e_sdwrite #(
    parameter         FW        = "fw/a7_0e_sdwrite.hex",
    parameter integer BAUD      = 738,
    parameter [31:0]  CFG       = 32'd0,
    parameter integer SPI_FAULT = 0,
    parameter integer RST_BIT   = 17,
    parameter integer LOCK_BIT  = 16
) (
    input  wire       clk_25m,
    (* syn_useioff *) output wire sd_clk,       // (the clock's register into the pad too, like the other three)
    output wire sd_cmd,
    input  wire sd_d0, sd_d1, sd_d2,
    output wire sd_d3,
    output wire led_r, led_g, led_b,
    output wire uart_tx
);
    wire clk, oe;
    a7_clk85 #(.LOCK_BIT(LOCK_BIT)) u_clk (.clk_25m(clk_25m), .clk(clk));
    a7_bench #(.FW(FW), .SPI_MODE(2), .SPI_FAULT(SPI_FAULT), .BAUD(BAUD), .CFG(CFG), .RST_BIT(RST_BIT)) u_b (
        .clk(clk), .spi_sck(sd_clk), .spi_mosi(sd_cmd), .spi_cs_n(sd_d3), .spi_oe(oe), .spi_miso(sd_d0),
        .led_r(led_r), .led_g(led_g), .led_b(led_b), .uart_tx(uart_tx));
    wire _unused = &{1'b0, oe, sd_d1, sd_d2, 1'b0};
endmodule
`default_nettype wire
