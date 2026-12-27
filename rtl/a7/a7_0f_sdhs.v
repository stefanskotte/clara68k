// a7_0f_sdhs: bench test 0f (docs/SDHS_TEST.md; docs/PLAN.md, "A7, step by step"), the module alone on USB
// with an SD card in its socket: can the card be read at half the system clock (42.5 MHz), at which
// sampling points, and with how much room.  The card is started in SPI mode, asked for its high speed
// function, switched, and its first 16 MB are read at every sampling point and compared with the same
// sectors read at a quarter of the system clock.  Everything is said on the serial port.  IT READS ONLY:
// the SPI master's guard lets no writing, erasing or locking command through (rtl/a7/a7_sdhs_spi.v), and
// the program is fw/a7b/a7_0f_sdhs.c.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).
//
// Pins (syn/adapter/base64_revc.lpf, where the four data lines are sd_d[3:0]): sd_clk, whose level is also
// read back from the pin; sd_cmd is the card's data input; sd_d0 its data output; sd_d3 its chip select;
// sd_d1 and sd_d2 stay inputs with their pull-ups.  The oscillator, the LEDs, the serial output.  No pin of
// the carrier connector exists in this design.
`default_nettype none
module a7_0f_sdhs #(
    parameter         FW        = "fw/a7_0f_sdhs.hex",
    parameter integer BAUD      = 738,
    parameter [31:0]  CFG       = 32'd0,
    parameter integer SPI_FAULT = 0,
    parameter integer RST_BIT   = 17,
    parameter integer LOCK_BIT  = 16
) (
    input  wire clk_25m,
    inout  wire sd_clk,
    output wire sd_cmd,
    input  wire sd_d0, sd_d1, sd_d2,
    output wire sd_d3,
    output wire led_r, led_g, led_b,
    output wire uart_tx
);
    wire clk, ckb, ckc, sck, sck_pin;
    a7_clk85p #(.LOCK_BIT(LOCK_BIT)) u_clk (.clk_25m(clk_25m), .clk(clk), .ckb(ckb), .ckc(ckc));
    // the card's clock: always driven, and the pin's own level comes back through the input buffer
    BB u_ck (.I(sck), .T(1'b0), .O(sck_pin), .B(sd_clk));
    a7_sdhs_sys #(.FW(FW), .SPI_FAULT(SPI_FAULT), .BAUD(BAUD), .CFG(CFG), .RST_BIT(RST_BIT)) u_b (
        .clk(clk), .ckb(ckb), .ckc(ckc), .spi_sck(sck), .spi_mosi(sd_cmd), .spi_cs_n(sd_d3), .spi_miso(sd_d0),
        .spi_sck_pin(sck_pin), .led_r(led_r), .led_g(led_g), .led_b(led_b), .uart_tx(uart_tx));
    wire _unused = &{1'b0, sd_d1, sd_d2, 1'b0};
endmodule
`default_nettype wire
