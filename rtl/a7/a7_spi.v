// a7_spi: the SPI master of the bench tests 0c (the configuration flash),
// 0d (an SD card in SPI mode) and 0e (the card write test); docs/PLAN.md, "A7, step by step".  A throw-away
// test part: it is not the adapter's flash loader or SD interface.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).  SPI
// mode 0: the clock rests low, the output changes with the falling edge, the
// device takes it with the rising edge, the most significant bit goes first.
//
// It reads only (MODE 0 and 1), or writes four sectors of a card (MODE 2).  THE GUARD decides, before a byte's first clock, whether the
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
//   MODE 2 (SD card, test 0e): everything of MODE 1, and writing to ONE BLOCK
//       OF FOUR SECTORS, the window.  The program gives the window's first
//       sector (register 5).  A write command (24 or 25) cannot be sent as
//       bytes: it is asked for in register 6 with the sector's place in the
//       window (0 to 3), and the hardware builds the command's address itself
//       from the window, so no address outside the window can be formed.  The
//       request is refused unless the window's first sector is 65,536 or more
//       and a multiple of 8, and the hardware has itself seen, in the card's
//       answer to command 58 since the last command 0, whether the card
//       counts in sectors or in bytes (a byte address is the sector times
//       512).  The program gives the command's check sum (it computes it for
//       the address it means: if that is not the hardware's, the card refuses
//       the command, check sums being on).  After the command a start token
//       is let through only when the hardware has seen the card's answer $00
//       to it; behind a token 514 bytes are free.  Behind command 24 one
//       token $FE; behind command 25 tokens $FC, counted, as many as sectors
//       are left in the window, then only the stop token $FD or command 12.
//       When a command's first byte is refused (outside a write), the five
//       bytes offered next are refused with it, whatever they are.
//       (The Simplified Specification 7.2.4, 7.3.3.)//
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
//   MODE 2 only:
//   5 rw the window's first sector
//   6 w  a write command: bit 16: command 25 (0: command 24); bits 9-8: the
//        sector's place in the window; bits 7-0: the command's last byte
//     r  bit 0: the window can be written to; bit 1: the hardware knows how
//        the card counts; bit 2: in sectors
//
// The input comes through one register (`miso` is meant for the pin's own
// flip-flop); with S = 0 the value taken is the pin's level at the clock edge
// that raises the SPI clock.
//
// FAULT is for the bench only (a must-fail run for each; 0 in every bitstream):
//   1 the guard lets everything through   2 the input is taken one bit late
//   3 the CRC's polynomial is wrong       4 the least significant bit goes first
//   5 chip select never goes low          6 a burst sends one byte too few
//   7 (MODE 2) a write command's address is one sector too high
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
    // The write as the logic uses it.  In MODE 2 it is taken one clock after the bus gave it (wr_q, ra_q, wd_q):
    // the guard's decision is deeper there, and straight from the core's address it was too long a path for
    // 85 MHz.  The status says "busy" in that clock too, so a program that writes a byte and then waits for
    // "not busy" sees no difference.  MODE 0 and MODE 1 are as they were.
    reg         wr_q = 1'b0;
    reg  [2:0]  ra_q = 3'd0;
    reg  [31:0] wd_q = 32'd0;
    always @(posedge clk) begin wr_q <= wr && !rst; ra_q <= ra; wd_q <= wd; end
    wire        w = MODE == 2 ? wr_q : wr;
    wire [2:0]  a = MODE == 2 ? ra_q : ra;
    wire [31:0] d = MODE == 2 ? wd_q : wd;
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
    wire        busy_r = busy || (MODE == 2 && wr_q);           // as the program reads it
    wire        take = sdl[FAULT == 2 ? sdel + 4'd2 * (hm1[3:0] + 4'd1) : sdel];

    // the guard
    reg         first = 1'b1;            // MODE 0: no byte yet since chip select fell
    reg  [2:0]  fcnt = 3'd0;             // MODE 1: bytes of the command still to come
    reg         acmd = 1'b0;             // MODE 1: the command before was 55
    wire [7:0]  tb = w && a == 3'd0 ? d[7:0] : 8'hFF;
    wire [5:0]  ix = tb[5:0];
    wire        cmd_ok  = ix == 6'd0 || ix == 6'd8 || ix == 6'd9 || ix == 6'd10 || ix == 6'd12 || ix == 6'd13 ||
                          ix == 6'd16 || ix == 6'd17 || ix == 6'd18 || ix == 6'd55 || ix == 6'd58 || ix == 6'd59;
    wire        acmd_ok = ix == 6'd13 || ix == 6'd41 || ix == 6'd51;
    wire        fl_ok   = !cs ? tb == 8'hFF :
                          !first || tb == 8'h9F || tb == 8'h03 || tb == 8'h05 || tb == 8'h35 || tb == 8'h15;
    wire        sd_ok   = fcnt != 3'd0 || tb == 8'hFF || (tb[7:6] == 2'b01 && (acmd ? acmd_ok : cmd_ok));
    wire        w_byte  = w && a == 3'd0 && !busy;
    wire        w_burst = w && a == 3'd2 && !busy && d[20:0] != 21'd0;
    // MODE 2: the window, what the hardware saw of the card, and where a write stands
    reg  [31:0] ws = 32'd0;              // the window's first sector
    reg         ccs_known = 1'b0, ccs = 1'b0;
    reg  [1:0]  wst = 2'd0;              // 0: commands; 1: behind command 24; 2: behind command 25
    reg         wr1 = 1'b0;              // the card has answered the write command with $00
    reg  [2:0]  wk = 3'd0;               // the next sector's place in the window (4: none left)
    reg  [9:0]  dcnt = 10'd0;            // bytes of a block still free
    reg  [1:0]  rcap = 2'd0;             // 1: a command's answer is awaited; 2: the byte behind command 58's answer
    reg         c58 = 1'b0, r1z = 1'b0;
    reg  [39:0] cq = 40'd0;              // a write command's five bytes behind the first
    reg  [2:0]  cn = 3'd0;
    wire        win_ok  = ws[31:16] != 16'd0 && ws[2:0] == 3'd0 && ccs_known && (ccs || ws[31:23] == 9'd0);
    wire        w_wcmd  = MODE == 2 && w && a == 3'd6 && !busy;
    wire        wc_ok   = win_ok && cs && fcnt == 3'd0 && wst == 2'd0 && dcnt == 10'd0 && !acmd;
    wire [31:0] wsec    = ws + {30'd0, d[9:8]} + (FAULT == 7 ? 32'd1 : 32'd0);
    wire [31:0] warg    = ccs ? wsec : {wsec[22:0], 9'd0};
    wire        tok1    = wst == 2'd1 && wr1 && tb == 8'hFE;
    wire        tokm    = wst == 2'd2 && wr1 && (tb == 8'hFD || (tb == 8'hFC && !wk[2]));
    wire        cmdb    = tb[7:6] == 2'b01 && (acmd ? acmd_ok : cmd_ok) && (wst != 2'd2 || ix == 6'd12);
    wire        sdw_ok  = w_burst ? dcnt == 10'd0 && fcnt == 3'd0 :
                          dcnt != 10'd0 || fcnt != 3'd0 || tb == 8'hFF || tok1 || tokm || cmdb;
    reg  [2:0]  rej = 3'd0;              // MODE 2: bytes of a refused command still to refuse
    wire        ok      = FAULT == 1 || (MODE == 0 ? fl_ok : MODE == 2 ? sdw_ok && rej == 3'd0 : sd_ok);
    wire        go_new  = ((w_byte || w_burst) && ok) || (w_wcmd && wc_ok);
    wire        go_next = !run && sn == 4'd0 && left != 21'd0;       // the next byte of a burst
    wire        start   = go_new || go_next;

    always @* case (ra)
        3'd0:    rd = {busy_r, 23'd0, rx};
        3'd1:    rd = {12'd0, sdel, hm1, 6'd0, oe, cs};
        3'd2:    rd = {11'd0, left};
        3'd3:    rd = {16'd0, crc};
        3'd5:    rd = MODE == 2 ? ws : {30'd0, blocked, busy_r};
        3'd6:    rd = MODE == 2 ? {29'd0, ccs, ccs_known, win_ok} : {30'd0, blocked, busy_r};
        default: rd = {30'd0, blocked, busy_r};
    endcase

    wire [7:0] tx_new = go_next ? (MODE == 2 && cn != 3'd0 ? cq[39:32] : 8'hFF) : w_wcmd ? {7'b0101100, d[16]} : tb;
    wire       rxdone = take && sn == 4'd1;
    wire [7:0] rxv    = {rxs[6:0], miso_q};
    wire       crc_in = crc[15] ^ miso_q;
    initial begin sck = 1'b0; mosi = 1'b1; cs_n = 1'b1; oe = 1'b0; blocked = 1'b0; end
    always @(posedge clk) begin
        miso_q <= miso;
        sdl    <= {sdl[14:0], rise};
        cs_n   <= !(cs && FAULT != 5);
        if (w && a == 3'd1 && !busy) begin
            cs <= d[0]; oe <= d[1]; hm1 <= d[15:8]; sdel <= d[19:16];
            if (d[0] && !cs) first <= 1'b1;
        end
        if (w && a == 3'd3) crc <= 16'd0;
        if ((w_byte || w_burst) && !ok) blocked <= 1'b1;
        if (w_wcmd && !wc_ok) blocked <= 1'b1;
        if (MODE == 2 && w_byte && !ok) rej <= rej != 3'd0 ? rej - 3'd1 : tb[7:6] == 2'b01 && wst == 2'd0 ? 3'd5 : 3'd0;
        if (MODE == 2 && w && a == 3'd5 && !busy && wst == 2'd0 && dcnt == 10'd0) ws <= d;
        if (MODE == 2 && rxdone) begin               // what the card answers, as the program sees it
            if (rcap == 2'd1 && !rxv[7]) begin
                r1z <= rxv == 8'h00; rcap <= c58 ? 2'd2 : 2'd0;
                if (wst != 2'd0 && rxv == 8'h00) wr1 <= 1'b1;
            end else if (rcap == 2'd2) begin
                if (r1z && rxv[7]) begin ccs_known <= 1'b1; ccs <= rxv[6]; end
                rcap <= 2'd0;
            end
        end
        if (go_new) begin
            if (MODE == 0) first <= 1'b0;
            else if (MODE == 2 && w_wcmd) begin      // the command goes out by itself, six bytes
                cq <= {warg, d[7:0]}; cn <= 3'd5;
                wst <= d[16] ? 2'd2 : 2'd1; wk <= {1'b0, d[9:8]}; wr1 <= 1'b0; c58 <= 1'b0; rcap <= 2'd1;
            end
            else if (MODE == 2 && w_burst) ;
            else if (MODE == 2 && dcnt != 10'd0) dcnt <= dcnt - 10'd1;
            else if (fcnt != 3'd0) begin
                fcnt <= fcnt - 3'd1;
                if (MODE == 2 && fcnt == 3'd1) rcap <= 2'd1;
            end
            else if (tb != 8'hFF) begin
                if (MODE == 2 && tb[7:6] != 2'b01) begin             // a token
                    if (tb == 8'hFD) wst <= 2'd0;
                    else begin dcnt <= 10'd514; if (wst == 2'd2) wk <= wk + 3'd1; else wst <= 2'd0; end
                end else begin
                    fcnt <= 3'd5; acmd <= ix == 6'd55;
                    if (MODE == 2) begin
                        wst <= 2'd0; rcap <= 2'd0; c58 <= ix == 6'd58 && !acmd;
                        if (ix == 6'd0) ccs_known <= 1'b0;
                    end
                end
            end
        end
        if (w_burst && ok) left <= d[20:0] - (FAULT == 6 ? 21'd2 : 21'd1);
        else if (w_wcmd && wc_ok) left <= 21'd5;
        else if (go_next) begin
            left <= left - 21'd1;
            if (cn != 3'd0) begin cq <= {cq[31:0], 8'hFF}; cn <= cn - 3'd1; end
        end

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
            ws <= 32'd0; ccs_known <= 1'b0; rej <= 3'd0; wst <= 2'd0; wr1 <= 1'b0; dcnt <= 10'd0; rcap <= 2'd0; cn <= 3'd0;
        end
    end
    wire _unused = &{1'b0, fall, d[31:21], r1z, 1'b0};
endmodule
`default_nettype wire
