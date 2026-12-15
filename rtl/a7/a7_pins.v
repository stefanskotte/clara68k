// a7_pins: hardware step 1 (docs/PLAN.md, "A7, step by step"): the module on
// the Base64 in the Amiga, pins only.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).  The
// grid, E and the reset logic are the adapter's own modules, unchanged.
//
// What it drives: E; BG (always high); the five bus switch enables (always
// high: the switches are off); RESET and HALT low during the power-up hold and
// not at all afterwards; the SDRAM's clock, with the chip deselected; the LEDs
// and the serial pin.  The address, data, AS, UDS, LDS and R/W pins are not
// ports of this design, so they cannot be driven.  VMA and FC2-FC0 reach the
// socket through a switch that is always on: they are inputs with the FPGA's
// pull-up.  cfgout_n is not a port either.
//
// LEDs.  Green blinks while 7M is there and the grid is locked to it (one
// on-and-off is 2^23 clocks of 7M, 1.18 s).  Red: the grid had to be set again
// after it was locked.  Blue: off during the hold and during a reset; then
// steadily on if every line looks as an idle bus should, or else a number of
// flashes and a pause:
//   1 RESET low   2 HALT low   3 BERR low   4 BR low   5 BGACK low
//   6 DTACK low   7 VPA low    8 an IPL line low
//   9 CFGIN high (no jumper on J2 pins 2-3: the Base64 would never autoconfigure)
// The lowest number wins.  The lines are sampled at the start of each group.
// (1 and 2 are only ever seen in the serial line's X=: while RESET or HALT is low blue is off.)
`default_nettype none
module a7_pins #(
    parameter integer PWRUP_BIT = 25,    // as in b64_top.v
    parameter [3:0]   PHASE_OFS = 4'd3,
    parameter integer BAUD = 739,        // 85.13 MHz / 115,200
    parameter integer SEC7 = 7093790,    // clocks of 7M in a second
    parameter integer BL   = 21          // a quarter of a flash period is 2^(BL-1) clocks of 7M
) (
    input  wire        clk_12x, clk_7m,
    output wire        cpu_e, cpu_bg_n,
    input  wire        cpu_vma_n,
    input  wire [2:0]  cpu_fc,
    input  wire        cpu_dtack_n, cpu_vpa_n, cpu_berr_n, cpu_br_n, cpu_bgack_n,
    input  wire [2:0]  cpu_ipl_n,
    inout  wire        cpu_reset_n, cpu_halt_n,
    input  wire        cfgin_n,
    output wire        cbt_oe_d0_7_n, cbt_oe_d8_15_n, cbt_oe_ctl_hi_n, cbt_oe_a8_17_n, cbt_oe_a1_7_n,
    output wire        sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n,
    output wire        led_r, led_g, led_b,
    output wire        uart_tx
);
    wire clk = clk_12x;
    ODDRX1F u_sdclk (.D0(1'b0), .D1(1'b1), .SCLK(clk), .RST(1'b0), .Q(sdram_clk));
    assign sdram_cke = 1'b1; assign sdram_cs_n = 1'b1;
    assign sdram_ras_n = 1'b1; assign sdram_cas_n = 1'b1; assign sdram_we_n = 1'b1;
    assign cpu_bg_n = 1'b1;
    assign cbt_oe_d0_7_n = 1'b1; assign cbt_oe_d8_15_n = 1'b1; assign cbt_oe_ctl_hi_n = 1'b1;
    assign cbt_oe_a8_17_n = 1'b1; assign cbt_oe_a1_7_n = 1'b1;

    wire tick_r, locked, slipped, e_q;
    b64_grid #(.PHASE_OFS(PHASE_OFS)) u_grid (
        .clk(clk), .clk_7m(clk_7m), .tick_r(tick_r), .tick_f(), .tick_s(),
        .locked(locked), .slipped(slipped), .e_o(e_q), .e_vma(), .e_end());
    assign cpu_e = e_q;

    wire reset_drv, halt_drv, pwr_ok, core_rst;
    b64_reset #(.PWRUP_BIT(PWRUP_BIT)) u_reset (
        .clk(clk), .tick_r(tick_r), .reset_n_i(cpu_reset_n), .halt_n_i(cpu_halt_n),
        .reset_drv(reset_drv), .halt_drv(halt_drv), .core_reset_out(1'b0), .core_halted(1'b0),
        .bus_idle(1'b1), .pwr_ok(pwr_ok), .core_rst(core_rst), .amiga_rst(), .bus_hold(), .halt_hold(), .ri_active());
    assign cpu_reset_n = reset_drv ? 1'b0 : 1'bz;
    assign cpu_halt_n  = halt_drv  ? 1'b0 : 1'bz;

    // the lines, through two flip-flops
    localparam integer NS = 15;
    reg [NS-1:0] s0 = {NS{1'b1}}, s1 = {NS{1'b1}};
    always @(posedge clk) begin
        s0 <= {cpu_fc, cpu_vma_n, cfgin_n, cpu_ipl_n, cpu_vpa_n, cpu_dtack_n, cpu_bgack_n, cpu_br_n, cpu_berr_n, cpu_halt_n, cpu_reset_n};
        s1 <= s0;
    end
    wire [3:0] code_now = !s1[0] ? 4'd1 : !s1[1] ? 4'd2 : !s1[2] ? 4'd3 : !s1[3] ? 4'd4 : !s1[4] ? 4'd5 :
                          !s1[5] ? 4'd6 : !s1[6] ? 4'd7 : (s1[9:7] != 3'b111) ? 4'd8 : s1[10] ? 4'd9 : 4'd0;

    // green, and blue's flashes (counted in clocks of 7M, so they stop with it)
    reg [22:0]   blink = 23'd0;
    reg [BL-1:0] fl = 0;
    reg [3:0]    slot = 4'd0;            // flashes 1 to 9, then three empty places
    reg [3:0]    code = 4'd0;
    always @(posedge clk) if (tick_r && locked) begin
        blink <= blink + 23'd1;
        fl <= fl + 1'b1;
        if (&fl) begin
            if (slot == 4'd11) begin slot <= 4'd0; code <= code_now; end else slot <= slot + 4'd1;
        end
        if (core_rst) begin slot <= 4'd0; fl <= 0; code <= code_now; end
    end
    assign led_g = blink[22];
    assign led_r = slipped;
    assign led_b = !core_rst && (code == 4'd0 || (slot < code && !fl[BL-1]));

    // one serial line a second (seen only if the serial port can be used)
    reg [22:0] t7 = 23'd0;
    reg [15:0] secs = 16'd0;             // since the hold ended
    reg [7:0]  lost = 8'd0;              // times the lock was lost
    reg        lock_q = 1'b0, sending = 1'b0;
    reg [6:0]  ci = 7'd0;
    reg [NS-1:0] sn = 0;                 // the lines when the line of text was started
    reg        lk = 1'b0, sl = 1'b0;
    reg [3:0]  cd = 4'd0;
    // a timer of its own, so that a line comes also when 7M is missing
    reg [26:0] tc = 27'd0;
    wire       sec = tc == 12 * SEC7 - 1;
    always @(posedge clk) begin
        tc <= sec ? 27'd0 : tc + 27'd1;
        lock_q <= locked;
        if (lock_q && !locked) lost <= lost + 8'd1;
        if (sec && pwr_ok) secs <= secs + 16'd1;
    end
    localparam integer LEN = 122;
    wire [8*LEN-1:0] text = {"a7_1_pins s=#### lock=a lost=## slip=b RESET=c HALT=d BERR=e BR=f BGACK=g DTACK=h VPA=i IPL=jkl CFGIN=m VMA=n FC=opq X=r", 8'h0D, 8'h0A};
    function [7:0] hex(input [3:0] v); hex = v < 4'd10 ? 8'h30 + {4'd0, v} : 8'h37 + {4'd0, v}; endfunction
    function [7:0] bit_c(input v); bit_c = v ? 8'h31 : 8'h30; endfunction
    wire [7:0] raw = text[8*(LEN-1-ci) +: 8];
    reg  [7:0] ch;
    // (the place holders are single letters behind '=', or behind another place holder of the same group)
    reg        ph = 1'b0;                // the last character was '=' or a place holder
    always @* begin
        ch = raw;
        if (ph) case (raw)
            "a": ch = bit_c(lk);     "b": ch = bit_c(sl);     "c": ch = bit_c(sn[0]);  "d": ch = bit_c(sn[1]);
            "e": ch = bit_c(sn[2]);  "f": ch = bit_c(sn[3]);  "g": ch = bit_c(sn[4]);  "h": ch = bit_c(sn[5]);
            "i": ch = bit_c(sn[6]);  "j": ch = bit_c(sn[9]);  "k": ch = bit_c(sn[8]);  "l": ch = bit_c(sn[7]);
            "m": ch = bit_c(sn[10]); "n": ch = bit_c(sn[11]); "o": ch = bit_c(sn[14]); "p": ch = bit_c(sn[13]);
            "q": ch = bit_c(sn[12]); "r": ch = hex(cd);
            "#": ch = ci < 7'd20 ? hex(secs[4*(7'd15-ci) +: 4]) : hex(lost[4*(7'd30-ci) +: 4]);
            default: ch = raw;
        endcase
    end
    wire busy, go = sending && !busy;
    a7_uart_tx #(.DIV(BAUD)) u_tx (.clk(clk), .start(go), .data(ch), .busy(busy), .tx(uart_tx));
    always @(posedge clk) begin
        if (sec) begin sending <= 1'b1; ci <= 7'd0; ph <= 1'b0; sn <= s1; lk <= locked; sl <= slipped; cd <= code_now; end
        else if (go) begin
            ph <= raw == "=" || (ph && raw != " ");
            if (ci == LEN - 1) sending <= 1'b0; else ci <= ci + 7'd1;
        end
    end
endmodule
`default_nettype wire
