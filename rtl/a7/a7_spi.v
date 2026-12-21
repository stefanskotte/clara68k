// a7_spi: the SPI master of the bench tests 0c (the configuration flash) and
// 0d (an SD card in SPI mode); docs/PLAN.md, "A7, step by step".  A throw-away
// test part: it is not the adapter's flash loader or SD interface.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).  SPI
// mode 0: the clock rests low, the output changes with the falling edge, the
// device takes it with the rising edge, the most significant bit goes first.
//
// It reads only.  THE GUARD decides, before a byte's first clock, whether the
// byte may go out; a byte it refuses is not sent at all, and `blocked` stays
// high until the next reset:
//   MODE 0 (flash): the first byte after chip select falls is the flash's
//       instruction.  Only $9F (identification), $03 (read) and $05, $35, $15
//       (the three status registers) are let through.  With chip select high
//       only $FF goes out.
//   MODE 1 (SD card): a byte that is not $FF and does not belong to a command
//       begun before must be a command's first byte, %01 and the index.  Let
//       through: 0, 8, 9, 10, 12, 13, 16, 17, 18, 55, 58, 59, and directly after
//       command 55 only 13, 41 and 51.  The five bytes behind it are the
//       command's.  No write, erase, lock or program command is on the list,
//       and a data token ($FE, $FC, $FD) is not a command's first byte.
//
// Registers (long words; ra is the register's number):
//   0 w  a byte to send; the byte that comes back is read here afterwards
//     r  bit 31: busy; bits 7-0: the last byte received
//   1 rw bit 0: chip select low; bit 1: the pins are driven (`oe`);
//        bits 15-8: H - 1, where H is the clocks of `clk` in half a period of
//        the SPI clock (H = 2: clk / 4); bits 19-16: S, the input is taken S
//        clocks of `clk` after the SPI clock's rising edge
//   2 w  send that many bytes of $FF, one after another
//     r  how many are left
//   3 r  CRC-16 (x^16 + x^12 + x^5 + 1, start 0) of every byte received since
//     w  the last write here
//   4 r  bit 0: busy; bit 1: the guard has refused a byte
//
// The input comes through one register (`miso` is meant for the pin's own
// flip-flop); with S = 0 the value taken is the pin's level at the clock edge
// that raises the SPI clock.
//
// FAULT is for the bench only (a must-fail run for each; 0 in every bitstream):
//   1 the guard lets everything through   2 the input is taken one bit late
//   3 the CRC's polynomial is wrong       4 the least significant bit goes first
//   5 chip select never goes low          6 a burst sends one byte too few
`default_nettype none
module a7_spi #(
    parameter integer MODE  = 0,
    parameter integer FAULT = 0
) (
    input  wire        clk, rst,
    input  wire        wr,               // a write to register ra, one clock
    input  wire [2:0]  ra,
    input  wire [31:0] wd,
    output reg  [31:0] rd,               // register ra, combinational
    output reg         sck,              // (no pad register asked for here: in test 0c it goes to USRMCLK, not to a pad)
    (* syn_useioff *) output reg mosi,
    (* syn_useioff *) output reg cs_n,
    output reg         oe,
    input  wire        miso,
    output reg         blocked
);
    reg         cs = 1'b0;
    reg  [7:0]  hm1 = 8'd127;            // H - 1
    reg  [3:0]  sdel = 4'd0;
    reg  [20:0] left = 21'd0;            // burst bytes still to start
    reg  [15:0] crc = 16'd0;
    reg  [7:0]  rx = 8'hFF;

    // one byte
    reg         run = 1'b0, ph = 1'b0;
    reg  [7:0]  hc = 8'd0;
    reg  [3:0]  bn = 4'd0;               // bits still to clock
    reg  [7:0]  txs = 8'hFF, rxs = 8'hFF;
    reg  [15:0] sdl = 16'd0;             // the sample strobe on its way
    reg  [3:0]  sn = 4'd0;               // samples still to take
    (* syn_useioff *) reg miso_q = 1'b1;
    wire        rise = run && hc == 8'd0 && !ph;
    wire        fall = run && hc == 8'd0 && ph;
    wire        busy = run || sn != 4'd0 || left != 21'd0;
    wire        take = sdl[FAULT == 2 ? sdel + 4'd2 * (hm1[3:0] + 4'd1) : sdel];

    // the guard
    reg         first = 1'b1;            // MODE 0: no byte yet since chip select fell
    reg  [2:0]  fcnt = 3'd0;             // MODE 1: bytes of the command still to come
    reg         acmd = 1'b0;             // MODE 1: the command before was 55
    wire [7:0]  tb = wr && ra == 3'd0 ? wd[7:0] : 8'hFF;
    wire [5:0]  ix = tb[5:0];
    wire        cmd_ok  = ix == 6'd0 || ix == 6'd8 || ix == 6'd9 || ix == 6'd10 || ix == 6'd12 || ix == 6'd13 ||
                          ix == 6'd16 || ix == 6'd17 || ix == 6'd18 || ix == 6'd55 || ix == 6'd58 || ix == 6'd59;
    wire        acmd_ok = ix == 6'd13 || ix == 6'd41 || ix == 6'd51;
    wire        fl_ok   = !cs ? tb == 8'hFF :
                          !first || tb == 8'h9F || tb == 8'h03 || tb == 8'h05 || tb == 8'h35 || tb == 8'h15;
    wire        sd_ok   = fcnt != 3'd0 || tb == 8'hFF || (tb[7:6] == 2'b01 && (acmd ? acmd_ok : cmd_ok));
    wire        ok      = FAULT == 1 || (MODE == 0 ? fl_ok : sd_ok);
    wire        w_byte  = wr && ra == 3'd0 && !busy;
    wire        w_burst = wr && ra == 3'd2 && !busy && wd[20:0] != 21'd0;
    wire        go_new  = (w_byte || w_burst) && ok;
    wire        go_next = !run && sn == 4'd0 && left != 21'd0;       // the next byte of a burst
    wire        start   = go_new || go_next;

    always @* case (ra)
        3'd0:    rd = {busy, 23'd0, rx};
        3'd1:    rd = {12'd0, sdel, hm1, 6'd0, oe, cs};
        3'd2:    rd = {11'd0, left};
        3'd3:    rd = {16'd0, crc};
        default: rd = {30'd0, blocked, busy};
    endcase

    wire [7:0] tx_new = go_next ? 8'hFF : tb;
    wire       crc_in = crc[15] ^ miso_q;
    initial begin sck = 1'b0; mosi = 1'b1; cs_n = 1'b1; oe = 1'b0; blocked = 1'b0; end
    always @(posedge clk) begin
        miso_q <= miso;
        sdl    <= {sdl[14:0], rise};
        cs_n   <= !(cs && FAULT != 5);
        if (wr && ra == 3'd1 && !busy) begin
            cs <= wd[0]; oe <= wd[1]; hm1 <= wd[15:8]; sdel <= wd[19:16];
            if (wd[0] && !cs) first <= 1'b1;
        end
        if (wr && ra == 3'd3) crc <= 16'd0;
        if ((w_byte || w_burst) && !ok) blocked <= 1'b1;
        if (go_new) begin
            if (MODE == 0) first <= 1'b0;
            else if (fcnt != 3'd0) fcnt <= fcnt - 3'd1;
            else if (tb != 8'hFF) begin fcnt <= 3'd5; acmd <= ix == 6'd55; end
        end
        if (w_burst && ok) left <= wd[20:0] - (FAULT == 6 ? 21'd2 : 21'd1);
        else if (go_next) left <= left - 21'd1;

        if (start) begin
            run <= 1'b1; ph <= 1'b0; hc <= hm1; bn <= 4'd8; sn <= 4'd8;
            txs <= FAULT == 4 ? {1'b1, tx_new[7:1]} : {tx_new[6:0], 1'b1};
            mosi <= FAULT == 4 ? tx_new[0] : tx_new[7];
        end else if (run) begin
            if (hc != 8'd0) hc <= hc - 8'd1;
            else begin
                hc <= hm1; ph <= !ph;
                if (!ph) sck <= 1'b1;
                else begin
                    sck <= 1'b0; bn <= bn - 4'd1;
                    if (bn == 4'd1) begin run <= 1'b0; mosi <= 1'b1; end
                    else begin
                        mosi <= FAULT == 4 ? txs[0] : txs[7];
                        txs  <= FAULT == 4 ? {1'b1, txs[7:1]} : {txs[6:0], 1'b1};
                    end
                end
            end
        end
        if (take && sn != 4'd0) begin
            rxs <= {rxs[6:0], miso_q};
            sn  <= sn - 4'd1;
            crc <= {crc[14:0], 1'b0} ^ (crc_in ? (FAULT == 3 ? 16'h1023 : 16'h1021) : 16'h0000);
            if (sn == 4'd1) rx <= {rxs[6:0], miso_q};
        end
        if (rst) begin
            cs <= 1'b0; oe <= 1'b0; run <= 1'b0; sn <= 4'd0; left <= 21'd0; sck <= 1'b0; mosi <= 1'b1;
            first <= 1'b1; fcnt <= 3'd0; acmd <= 1'b0; sdl <= 16'd0; hm1 <= 8'd127; sdel <= 4'd0;
        end
    end
    wire _unused = &{1'b0, fall, wd[31:21], 1'b0};
endmodule
`default_nettype wire
