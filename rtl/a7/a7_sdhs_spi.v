// a7_sdhs_spi: the SPI master of bench test 0f (docs/SDHS_TEST.md; docs/PLAN.md, "A7, step by step"): an SD
// card read at half the system clock.  A throw-away test part: it is not the adapter's SD interface.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), after this project's own a7_spi.v.
// SPI mode 0: the clock rests low, the output changes with the falling edge, the card takes it with the
// rising edge, the most significant bit goes first.  The three outputs are registers at the pins.
//
// THE SAMPLING POINT.  The card's data line is taken six times in every system clock, by six flip-flops on
// three clocks of the same rate (clk, and ckb and ckc 63 and 117 degrees behind it) and both their edges:
//     phase p:   0      1       2       3       4       5
//     degrees:   0     63     117     180     243     297
//     ns:        0   2.06    3.82    5.88    7.94    9.71       (at 85.00 MHz)
// The receiver uses one of them: point 6 * S + p is the level S system clocks and phase p after the clock
// edge at which the card clock's pin register goes high for that bit.  With SLIP the bit taken there is
// counted as the NEXT bit of the byte, which is the same as a point one whole bit earlier; so a point can be
// set from one bit before the rising edge to several bits after it.  The same six-fold sampling looks at
// the card clock's own pin (SRC = 1): what comes back then is the clock as the FPGA's input sees it.
// (a7_sdhs_samp, at the end of this file, has the flip-flops and how their values reach `clk`.)
//
// THE GUARD.  This master only reads.  Before a byte's first clock the guard decides whether it may go out:
//   - with chip select high: only $FF;
//   - a byte that is not $FF and does not belong to a command begun before must be a command's first byte,
//     %01 and the index.  Let through: 0, 6, 8, 9, 10, 12, 13, 16, 17, 18, 55, 58, 59, and directly after
//     command 55 only 13, 41 and 51.  The five bytes behind it are the command's;
//   - command 6 (switch function) only with the argument $00FFFFF1 or $80FFFFF1: the question and the
//     order for function 1 of group 1 (high speed), every other group left as it is;
//   - a burst (bytes of $FF sent by the hardware) only between commands;
//   - chip select may not be raised inside a command's six bytes (the card would begin to count anew and
//     the guard would not).
// No write, erase, lock or program command is on the list, and a data token is not a command's first byte.
// WHEN THE GUARD REFUSES ANYTHING it sends nothing, raises chip select, and sends nothing more until the
// FPGA is loaded again: `blocked` stays high, register 7 says which rule.
//
// Registers (long words; ra is the register's number):
//   0 w  a byte to send; the byte that comes back is read here afterwards
//     r  bit 31: busy; bits 7-0: the last byte received
//   1 rw bit 0: chip select low; bit 4: SRC; bit 5: SLIP; bits 15-8: H - 1, where H is the clocks of
//        `clk` in half a period of the card clock (H = 1: clk / 2); bits 18-16: S; bits 22-20: p (0 to 5)
//   2 w  send bits 20-0 bytes of $FF, one after another; bit 31: these bytes go into the second check sum
//     r  how many are left
//   3 r  CRC-16 (x^16 + x^12 + x^5 + 1, start 0) of every bit received since
//     w  the last write here
//   4 r  bit 0: busy; bit 1: the guard has refused something
//   5 r  the second check sum: CRC-32 (polynomial $04C11DB7, start 0, no reflection) of the marked bursts
//     w  since the last write here, which also clears register 6
//   6 r  how many times a bit of the marked bursts differed from the bit before it
//   7 r  the guard's reason: 0 none; 1 not an allowed command; 2 command 6 with another argument;
//        3 chip select raised inside a command; 4 a byte other than $FF with chip select high; 5 a burst
//        inside a command
//
// FAULT is for the bench only (a must-fail run for each; 0 in every bitstream):
//   1 the guard lets everything through      2 the data is taken one phase later than asked for
//   3 the CRC-16's polynomial is wrong       4 SLIP is ignored
//   5 the second check sum leaves out bit 0 of every byte
//   6 the guard does not look at command 6's argument
//   7 the guard lets chip select rise inside a command
`default_nettype none
module a7_sdhs_spi #(
    parameter integer FAULT = 0
) (
    input  wire        clk, ckb, ckc, rst,
    input  wire        wr,               // a write to register ra, one clock
    input  wire [2:0]  ra,
    input  wire [31:0] wd,
    output reg  [31:0] rd,               // register ra, combinational
    (* syn_useioff *) output reg sck,
    (* syn_useioff *) output reg mosi,
    (* syn_useioff *) output reg cs_n,
    input  wire        miso,             // the card's data output, from the pin
    input  wire        sck_pin,          // the card clock's pin, read back
    output reg         blocked
);
    // the write is taken one clock after the bus gave it; the status says "busy" in that clock too
    reg         wr_q = 1'b0;
    reg  [2:0]  a = 3'd0;
    reg  [31:0] d = 32'd0;
    always @(posedge clk) begin wr_q <= wr && !rst; a <= ra; d <= wd; end
    wire        w = wr_q;

    reg         cs = 1'b0, src = 1'b0, slip = 1'b0;
    reg  [7:0]  hm1 = 8'd127;            // H - 1
    reg  [2:0]  sdel = 3'd0, ph_sel = 3'd0;
    reg  [20:0] left = 21'd0;            // burst bytes still to start
    reg         hsh = 1'b0;              // the burst is marked
    reg  [15:0] crc = 16'd0;
    reg  [31:0] h32 = 32'd0, trans = 32'd0;
    reg  [7:0]  rx = 8'hFF;
    reg  [2:0]  why = 3'd0;

    // ---- the six-fold sampling of both pins
    wire [5:0]  vd, vc;
    a7_sdhs_samp u_sd (.clk(clk), .ckb(ckb), .ckc(ckc), .d(miso),    .v(vd));
    a7_sdhs_samp u_sc (.clk(clk), .ckb(ckb), .ckc(ckc), .d(sck_pin), .v(vc));
    wire [2:0]  psel = FAULT == 2 ? (ph_sel == 3'd5 ? 3'd0 : ph_sel + 3'd1) : ph_sel;
    wire [5:0]  vs   = src ? vc : vd;
    wire        bit_now = vs[psel];      // (p is 0 to 5; 6 and 7 read as 0)

    // ---- one byte
    reg         run = 1'b0, ph = 1'b0;
    reg  [7:0]  hc = 8'd0;
    reg  [3:0]  bn = 4'd0;               // bits still to clock
    reg  [7:0]  txs = 8'hFF;
    reg  [8:0]  rxs = 9'h1FF;
    reg  [9:0]  sdl = 10'd0;             // the sample strobe on its way
    reg  [2:0]  tc = 3'd0;               // the bit of the byte that the next strobe takes
    reg         last = 1'b1;
    wire        rise = run && hc == 8'd0 && !ph;
    wire        busy = run || left != 21'd0 || sdl != 10'd0;
    wire        busy_r = busy || wr_q;
    // the pin register goes high at the clock edge after `rise`; the six samples of the system clock that
    // begins S clocks later are in `vs` two clocks after their own clock began
    wire        take = sdl[{1'b0, sdel} + 4'd2];
    wire        use_slip = slip && FAULT != 4;
    wire        bit_in = use_slip ? rxs[0] : bit_now;        // the bit that belongs to place tc of the byte

    // ---- the guard
    reg  [2:0]  fcnt = 3'd0;             // bytes of the command still to come
    reg         acmd = 1'b0;             // the command before was 55
    reg         c6 = 1'b0;               // the command is 6
    wire [7:0]  tb = d[7:0];
    wire [5:0]  ix = tb[5:0];
    wire        cmd_ok  = ix == 6'd0 || ix == 6'd6 || ix == 6'd8 || ix == 6'd9 || ix == 6'd10 || ix == 6'd12 ||
                          ix == 6'd13 || ix == 6'd16 || ix == 6'd17 || ix == 6'd18 || ix == 6'd55 || ix == 6'd58 ||
                          ix == 6'd59;
    wire        acmd_ok = ix == 6'd13 || ix == 6'd41 || ix == 6'd51;
    wire        first_ok = tb == 8'hFF || (tb[7:6] == 2'b01 && (acmd ? acmd_ok : cmd_ok));
    wire        arg6_ok = fcnt == 3'd5 ? tb == 8'h00 || tb == 8'h80 : fcnt == 3'd4 || fcnt == 3'd3 ? tb == 8'hFF :
                          fcnt == 3'd2 ? tb == 8'hF1 : 1'b1;
    wire        w_byte  = w && a == 3'd0 && !busy && !blocked;
    wire        w_burst = w && a == 3'd2 && !busy && !blocked && d[20:0] != 21'd0;
    wire        w_ctl   = w && a == 3'd1 && !busy && !blocked;
    wire        off     = FAULT == 1;
    wire        byte_ok = off || (!cs ? tb == 8'hFF : fcnt != 3'd0 ? !c6 || arg6_ok || FAULT == 6 : first_ok);
    wire        burst_ok = off || fcnt == 3'd0;
    wire        ctl_ok  = off || FAULT == 7 || !(cs && !d[0] && fcnt != 3'd0);
    wire        refuse  = (w_byte && !byte_ok) || (w_burst && !burst_ok) || (w_ctl && !ctl_ok);
    wire [2:0]  reason  = w_ctl ? 3'd3 : w_burst ? 3'd5 : !cs ? 3'd4 : fcnt != 3'd0 ? 3'd2 : 3'd1;
    wire        go_new  = (w_byte && byte_ok) || (w_burst && burst_ok);
    wire        go_next = !run && left != 21'd0;             // the next byte of a burst
    wire        start   = go_new || go_next;

    always @* case (ra)
        3'd0:    rd = {busy_r, 23'd0, rx};
        3'd1:    rd = {9'd0, ph_sel, 1'b0, sdel, hm1, 2'd0, slip, src, 3'd0, cs};
        3'd2:    rd = {11'd0, left};
        3'd3:    rd = {16'd0, crc};
        3'd5:    rd = h32;
        3'd6:    rd = trans;
        3'd7:    rd = {29'd0, why};
        default: rd = {30'd0, blocked, busy_r};
    endcase

    wire [7:0] tx_new = w_byte ? tb : 8'hFF;
    wire       crc_in = crc[15] ^ bit_in;
    wire       h_in   = h32[31] ^ (bit_in && !(FAULT == 5 && tc == 3'd7));
    initial begin sck = 1'b0; mosi = 1'b1; cs_n = 1'b1; blocked = 1'b0; end
    always @(posedge clk) begin
        sdl  <= {sdl[8:0], rise};
        cs_n <= !cs;
        if (w_ctl && ctl_ok) begin
            cs <= d[0]; src <= d[4]; slip <= d[5]; hm1 <= d[15:8]; sdel <= d[18:16]; ph_sel <= d[22:20];
        end
        if (w && a == 3'd3) crc <= 16'd0;
        if (w && a == 3'd5) begin h32 <= 32'd0; trans <= 32'd0; end
        if (refuse) begin blocked <= 1'b1; cs <= 1'b0; why <= reason; end
        if (go_new && w_byte && cs) begin
            if (fcnt != 3'd0) fcnt <= fcnt - 3'd1;
            else if (tb != 8'hFF) begin fcnt <= 3'd5; acmd <= ix == 6'd55; c6 <= ix == 6'd6; end
        end
        if (w_burst && burst_ok) begin left <= d[20:0] - 21'd1; hsh <= d[31]; end
        else if (go_next) left <= left - 21'd1;
        if (!busy && !(w_burst && burst_ok)) hsh <= 1'b0;

        if (start) begin
            run <= 1'b1; ph <= 1'b0; hc <= hm1; bn <= 4'd8;
            txs <= {tx_new[6:0], 1'b1};
            mosi <= tx_new[7];
        end else if (run) begin
            if (hc != 8'd0) hc <= hc - 8'd1;
            else begin
                hc <= hm1; ph <= !ph;
                if (!ph) sck <= 1'b1;
                else begin
                    sck <= 1'b0; bn <= bn - 4'd1;
                    if (bn == 4'd1) begin run <= 1'b0; mosi <= 1'b1; end
                    else begin mosi <= txs[7]; txs <= {txs[6:0], 1'b1}; end
                end
            end
        end
        if (take) begin
            rxs  <= {rxs[7:0], bit_now};
            tc   <= tc + 3'd1;
            last <= bit_in;
            crc  <= {crc[14:0], 1'b0} ^ (crc_in ? (FAULT == 3 ? 16'h1023 : 16'h1021) : 16'h0000);
            if (hsh) begin
                h32 <= {h32[30:0], 1'b0} ^ (h_in ? 32'h04C11DB7 : 32'd0);
                if (bit_in != last) trans <= trans + 32'd1;
            end
            if (tc == 3'd7) rx <= use_slip ? rxs[7:0] : {rxs[6:0], bit_now};
        end
        if (rst) begin
            cs <= 1'b0; run <= 1'b0; left <= 21'd0; sck <= 1'b0; mosi <= 1'b1; sdl <= 10'd0; tc <= 3'd0;
            fcnt <= 3'd0; acmd <= 1'b0; c6 <= 1'b0; hm1 <= 8'd127; sdel <= 3'd0; ph_sel <= 3'd0; src <= 1'b0;
            slip <= 1'b0; hsh <= 1'b0;
        end
    end
    wire _unused = &{1'b0, d[30:23], d[19], rxs[8], 1'b0};
endmodule

// The six flip-flops that take one pin's level at the six phases of a system clock, and the way of their
// values to `clk`.  After the rising edge of `clk` that begins system clock c + 2, v[p] is the pin's level
// at phase p of system clock c.
//   phases 0 to 3 (0, 63, 117, 180 degrees) are taken over by the next rising edge of clk, 360 to 180
//   degrees later; phases 4 and 5 (243, 297) first by the next FALLING edge of clk, 297 and 243 degrees
//   later, and from there by the rising edge, half a clock later.  No hand-over has less than half a
//   system clock (5.88 ns) for one wire from one flip-flop to the next.
// The first flip-flop of each phase is the only one that sees the pin; it may go wrong for a moment when the
// pin changes at its edge, and the second one, at least half a clock later, takes its settled value.
module a7_sdhs_samp (
    input  wire       clk, ckb, ckc,
    input  wire       d,
    output reg  [5:0] v
);
    (* keep *) reg a0 = 1'b1, a1 = 1'b1, a2 = 1'b1, a3 = 1'b1, a4 = 1'b1, a5 = 1'b1;
    (* keep *) reg m4 = 1'b1, m5 = 1'b1;
    reg [3:0] b = 4'hF;
    initial v = 6'h3F;
    always @(posedge clk) a0 <= d;
    always @(posedge ckb) a1 <= d;
    always @(posedge ckc) a2 <= d;
    always @(negedge clk) a3 <= d;
    always @(negedge ckb) a4 <= d;
    always @(negedge ckc) a5 <= d;
    always @(negedge clk) begin m4 <= a4; m5 <= a5; end
    always @(posedge clk) begin
        b <= {a3, a2, a1, a0};
        v <= {m5, m4, b};
    end
endmodule
`default_nettype wire
