// a7_0c_flash: bench test 0c (docs/PLAN.md, "A7, step by step"), the module
// alone on USB.  After configuration the FPGA reads its own configuration
// flash and says on the serial port what it finds: the flash's identification,
// what lies at $100000 (lide.rom, docs/IDE_SPEC.md section 9) and at $110000 (a
// test pattern of tools/ide/mkflash.py), and at which clock rates and sample
// points the reading works.  It reads only: the SPI master's guard lets no
// other instruction through than identification, read and status
// (rtl/a7/a7_spi.v), and the program is fw/a7b/a7_0c_flash.c.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).  The
// flash's pins and the USRMCLK block from Lattice's documentation (the pin
// list of the package; the sysCONFIG guide, "customized SPI port in user
// mode": the three data pins are ordinary pins after configuration, the clock
// pin is reached through USRMCLK, whose tristate input must not be a
// constant).
//
// Between its readings the design drives none of the four flash pins, so that
// the module's programmer can write the flash while this design runs.
//
// Pins: the oscillator, the flash's chip select, data in and data out, the
// LEDs, the serial output; the flash's clock through USRMCLK.  No pin of the
// carrier connector exists in this design.
`default_nettype none
module a7_0c_flash #(
    parameter         FW        = "fw/a7_0c_flash.hex",
    parameter integer BAUD      = 738,
    parameter [31:0]  CFG       = 32'd0,
    parameter integer SPI_FAULT = 0,
    parameter integer RST_BIT   = 17,
    parameter integer LOCK_BIT  = 16
) (
    input  wire clk_25m,
    inout  wire flash_cs_n,
    inout  wire flash_mosi,
    input  wire flash_miso,
    output wire led_r, led_g, led_b,
    output wire uart_tx
);
    wire clk, sck, mosi, cs_n, oe;
    a7_clk85 #(.LOCK_BIT(LOCK_BIT)) u_clk (.clk_25m(clk_25m), .clk(clk));
    a7_bench #(.FW(FW), .SPI_MODE(0), .SPI_FAULT(SPI_FAULT), .BAUD(BAUD), .CFG(CFG), .RST_BIT(RST_BIT)) u_b (
        .clk(clk), .spi_sck(sck), .spi_mosi(mosi), .spi_cs_n(cs_n), .spi_oe(oe), .spi_miso(flash_miso),
        .led_r(led_r), .led_g(led_g), .led_b(led_b), .uart_tx(uart_tx));
    reg ts = 1'b1;
    always @(posedge clk) ts <= !oe;
    assign flash_cs_n = ts ? 1'bz : cs_n;
    assign flash_mosi = ts ? 1'bz : mosi;
    (* keep *) USRMCLK u_mclk (.USRMCLKI(sck), .USRMCLKTS(ts));
endmodule
`default_nettype wire
