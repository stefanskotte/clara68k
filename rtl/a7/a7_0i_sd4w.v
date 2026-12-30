// a7_0i_sd4w: bench test 0i (docs/PLAN.md row A28, session S4), the module
// alone on USB with an SD card in its socket: THE CARD WRITTEN IN ITS OWN MODE
// WITH FOUR DATA LINES.  The card's side of the disk as it is in the design
// from revision 12 (rtl/adapter/b64_sdc.v, the same file) starts the card in
// its own mode, takes four lines if the card has them, searches the sampling
// point, and is then driven by the small machine below in the disk's place
// (bench test 0g's machine):
//   1. eight sectors in the middle of the card are read and kept;
//   2. ROUNDS times: eight sectors of a pattern that differs every round are
//      written there in one stream, the buffer is filled with the pattern's
//      inverse, the eight sectors are read back and compared byte by byte;
//   3. the kept sectors are written back, read again and compared.
// Every block goes with a CRC-16 on each line and the card checks them; a
// block that arrives wrong is refused, and b64_sdc.v then steps back (the
// fast clock once more, then the slow clock, then one line) and sends it
// again.  The test says how many sectors went at the fast clock with four
// lines, in which round the fast clock was given up (if it was), how many
// bytes came back different, and the mode the card's side ended in.
//
// The serial line (115,200 baud), about once a second:
//   0i res=R n=NNNN wf=WWWW bad=BBBB fb=FFFF d=DDDD s=SSSSSSSS
// res: 0 running, 1 PASS (every sector was written at the fast clock with four
// lines and came back right), 2 the data is right but not every write was at
// the fast clock with four lines (wf, fb and d say more), 3 no card or a card
// under 32 sectors, 4 the first read failed (nothing was written), 5 a write
// failed, 6 a read back failed, 7 bytes came back different, 8 THE OLD
// CONTENTS COULD NOT BE WRITTEN BACK, 9 they were written back and read back
// different.
// n: rounds done; wf: sectors written while the fast clock and four lines were
// in use; bad: bytes that differed; fb: the round (from 1) in which the fast
// clock was given up, 0 if never; d: b64_sdc.v's debug word (bit 15 the card's
// own mode, 14 four lines, 13 four lines given up after the start-up, 12 a
// second try is under way, 11 the fast clock in use, 10 the card has switched
// to high speed, 9 the fast clock given up, 7 to 3 the sampling point, 2 to 0
// a read error, a write error, a time-out); s: the card's sectors.
// LEDs: blue flickers while the card works; green on: res 1; green blinking:
// res 2; red on: res 3 to 9.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).
`default_nettype none
module a7_sd4w #(
    parameter integer MS     = 85000,            // system clocks in a millisecond
    parameter integer ROUNDS = 1024,
    parameter integer BAUD   = 738,
    parameter integer GAP    = 26,               // a line every 2^GAP clocks
    parameter integer FAULT  = 0                 // test bench: 1 one byte of every round's pattern is written
                                                 // inverted, 2 the old contents are not written back, 4 the
                                                 // buffer is not filled with the inverse before the read back
                                                 // and the read back is left out
) (
    input  wire        clk,
    output wire        sd_clk, cmd_o, cmd_t,
    input  wire        cmd_i,
    output wire [3:0]  dat_o, dat_t,
    input  wire [3:0]  dat_i,
    output wire        led_r, led_g, led_b,
    output wire        uart_tx,
    // for the test bench
    output reg  [3:0]  res,
    output reg  [15:0] rnd, wfs, bad, fbr,
    output wire [15:0] dbg
);
    // ---- the card's side, as in the design ----
    wire        starting, present, ack, err, bw;
    wire [31:0] sectors;
    wire [1:0]  sess;
    wire [11:0] baddr;
    wire [7:0]  bwd, brd;
    reg         req = 1'b0;
    reg  [1:0]  kind = 2'd0;
    reg  [31:0] lba = 32'd0;
    reg  [2:0]  slot = 3'd0;
    b64_sdc #(.MS(MS), .NS(4), .WFAST(1), .OWN(1)) u_sdc (
        .clk(clk), .starting(starting), .present(present), .sectors(sectors),
        .req(req), .kind(kind), .lba(lba), .slot(slot), .ack(ack), .err(err), .sess(sess),
        .bw(bw), .baddr(baddr), .bwd(bwd), .brd(brd),
        .sd_clk(sd_clk), .cmd_o(cmd_o), .cmd_t(cmd_t), .cmd_i(cmd_i), .dat_o(dat_o), .dat_t(dat_t), .dat_i(dat_i),
        .dbg(dbg), .fault(18'd0));

    // ---- two buffers of eight sectors: the work buffer and the kept sectors ----
    (* ram_style = "block" *) reg [7:0] mw [0:4095];
    (* ram_style = "block" *) reg [7:0] mk [0:4095];
    reg  [7:0]  qw = 8'd0, qk = 8'd0, qw2 = 8'd0, qk2 = 8'd0;       // a block RAM's output is slow: a second register
    reg         sv = 1'b0;                       // the card's side works on the kept sectors
    reg         twe = 1'b0;
    reg  [11:0] ta = 12'd0;
    reg  [7:0]  twd = 8'd0;
    wire [11:0] ma = req ? baddr : ta;
    always @(posedge clk) begin
        if (req ? (bw && !sv) : twe) mw[ma] <= req ? bwd : twd;
        if (req && bw && sv) mk[ma] <= bwd;
        qw <= mw[ma];
        qk <= mk[ma];
        qw2 <= qw; qk2 <= qk;
    end
    assign brd = sv ? qk2 : qw2;                 // two clocks after the address

    // ---- the pattern: a 32-bit shift generator, a byte a step, started from the round's number ----
    reg  [31:0] px = 32'd1;
    wire [31:0] p1 = px ^ (px << 13);
    wire [31:0] p2 = p1 ^ (p1 >> 17);
    wire [31:0] pn = p2 ^ (p2 << 5);
    wire [31:0] seed = 32'h9E3779B9 ^ {16'd0, rnd};

    // ---- the machine ----
    localparam [3:0] S_START = 4'd0, S_KEEP = 4'd1, S_FILL = 4'd2, S_WR = 4'd3, S_INV = 4'd4, S_RD = 4'd5,
                     S_CMP = 4'd6, S_BACK = 4'd7, S_VRD = 4'd8, S_VCMP = 4'd9, S_DONE = 4'd10;
    reg  [3:0]  st = S_START;
    reg  [31:0] base = 32'd0;
    reg  [3:0]  xi = 4'd0;                       // the sector of a transfer; 8: the stream's end
    reg         xerr = 1'b0, xw = 1'b0;          // a transfer: something failed; one idle clock
    reg  [12:0] bi = 13'd0;                      // the byte of a fill or a comparison
    reg  [1:0]  cph = 2'd0;
    reg  [7:0]  pb = 8'd0;                       // the pattern's byte for the comparison
    reg         ne = 1'b0, lastb = 1'b0;         // the byte differs; it is the last one
    reg         vbad = 1'b0;                     // the kept sectors came back different
    reg  [3:0]  fres = 4'd0;                     // the first thing that failed in the rounds
    wire        card = st == S_KEEP || st == S_WR || st == S_RD || st == S_BACK || st == S_VRD;
    wire [1:0]  ckind = (st == S_WR || st == S_BACK) ? 2'd1 : 2'd0;
    wire        xend = req && ack && kind == 2'd2;                 // the stream is closed
    // the fast clock is in use, in the card's own mode, with four lines
    wire        wfast = dbg[15] && dbg[14] && dbg[11];
    initial begin res = 4'd0; rnd = 16'd0; wfs = 16'd0; bad = 16'd0; fbr = 16'd0; end

    always @(posedge clk) begin
        twe <= 1'b0;
        // a transfer: eight sectors, then the end of the stream; after an error the end at once
        if (card) begin
            if (req) begin
                if (ack) begin
                    req <= 1'b0; xw <= 1'b1;
                    if (err) xerr <= 1'b1;
                    if (kind == 2'd1 && !err && wfast && st == S_WR && wfs != 16'hFFFF) wfs <= wfs + 16'd1;
                    xi <= (err && kind != 2'd2) ? 4'd8 : xi + 4'd1;
                end
            end else if (xw) xw <= 1'b0;
            else if (xi <= 4'd8) begin
                req <= 1'b1; kind <= xi == 4'd8 ? 2'd2 : ckind; slot <= xi[2:0]; lba <= base + {28'd0, xi};
            end
        end
        if (dbg[9] && fbr == 16'd0 && st != S_START) fbr <= rnd + 16'd1;
        case (st)
        S_START: if (!starting) begin
            base <= {1'b0, sectors[31:4], 3'd0};
            xi <= 4'd0; xerr <= 1'b0; sv <= 1'b1;
            if (!present || sectors < 32'd32) begin res <= 4'd3; st <= S_DONE; end
            else st <= S_KEEP;
        end
        S_KEEP: if (xend) begin
            sv <= 1'b0;
            if (err || xerr) begin res <= 4'd4; st <= S_DONE; end
            else begin px <= seed; bi <= 13'd0; st <= S_FILL; end
        end
        S_FILL, S_INV: begin                     // a byte a clock; S_INV writes the inverse
            if (!bi[12]) begin
                twe <= 1'b1; ta <= bi[11:0];
                twd <= (st == S_INV || (FAULT & 1 && bi[11:0] == 12'd1234)) ? ~pn[7:0] : pn[7:0];
                px <= pn; bi <= bi + 13'd1;
            end else if (!twe) begin
                xi <= 4'd0; xerr <= 1'b0; px <= seed; bi <= 13'd0;
                st <= st == S_FILL ? S_WR : S_RD;
            end
        end
        S_WR: if (xend) begin
            if (err || xerr) begin fres <= 4'd5; st <= S_BACK; xi <= 4'd0; xerr <= 1'b0; sv <= 1'b1; end
            else if (FAULT & 4) begin px <= seed; bi <= 13'd0; st <= S_CMP; end
            else begin px <= seed; bi <= 13'd0; st <= S_INV; end
        end
        S_RD: if (xend) begin
            if (err || xerr) begin fres <= 4'd6; st <= S_BACK; xi <= 4'd0; xerr <= 1'b0; sv <= 1'b1; end
            else begin px <= seed; bi <= 13'd0; st <= S_CMP; end
        end
        default: ;
        endcase
        // a comparison: four clocks a byte (the address; the RAM, and the pattern's byte; are they the same; the
        // verdict)
        if (st == S_CMP || st == S_VCMP) begin
            cph <= cph + 2'd1;
            if (cph == 2'd0) ta <= bi[11:0];
            if (cph == 2'd1) begin pb <= pn[7:0]; px <= pn; end
            if (cph == 2'd2) begin ne <= st == S_CMP ? qw != pb : qw != qk; lastb <= bi == 13'd4095; bi <= bi + 13'd1; end
            if (cph == 2'd3) begin
                if (ne) begin
                    if (st == S_CMP) begin if (bad != 16'hFFFF) bad <= bad + 16'd1; end
                    else vbad <= 1'b1;
                end
                if (lastb) begin
                    if (st == S_VCMP) begin res <= (vbad || ne) ? 4'd9 : fres != 4'd0 ? fres : wfs == ROUNDS * 8 ? 4'd1 : 4'd2; st <= S_DONE; end
                    else begin
                        rnd <= rnd + 16'd1;
                        if (bad != 16'd0 || ne) begin fres <= 4'd7; st <= S_BACK; xi <= 4'd0; xerr <= 1'b0; sv <= 1'b1; end
                        else if (rnd + 16'd1 == ROUNDS) begin st <= S_BACK; xi <= 4'd0; xerr <= 1'b0; sv <= 1'b1; end
                        else begin px <= 32'h9E3779B9 ^ {16'd0, rnd + 16'd1}; bi <= 13'd0; st <= S_FILL; end
                    end
                end
            end
        end
        if (st == S_BACK) begin
            if (FAULT & 2) begin req <= 1'b0; sv <= 1'b0; xi <= 4'd0; xerr <= 1'b0; st <= S_VRD; end
            else if (xend) begin
                sv <= 1'b0; xi <= 4'd0; xerr <= 1'b0;
                if (err || xerr) begin res <= 4'd8; st <= S_DONE; end
                else st <= S_VRD;
            end
        end
        if (st == S_VRD && xend) begin
            if (err || xerr) begin res <= 4'd8; st <= S_DONE; end
            else begin bi <= 13'd0; cph <= 2'd0; st <= S_VCMP; end
        end
    end

    // ---- the serial line and the lights ----
    reg  [GAP:0] gap = 0;
    reg  [5:0]   ci = 6'd63;
    reg          go = 1'b0, sent = 1'b0;
    wire         ubusy;
    function [7:0] hx(input [3:0] n); hx = n < 4'd10 ? 8'h30 + {4'd0, n} : 8'h37 + {4'd0, n}; endfunction
    reg  [7:0]   ch;
    always @* case (ci)
        6'd0: ch = "0";  6'd1: ch = "i";  6'd2: ch = " ";  6'd3: ch = "r";  6'd4: ch = "e";  6'd5: ch = "s";  6'd6: ch = "=";
        6'd7: ch = hx(res);
        6'd8: ch = " ";  6'd9: ch = "n";  6'd10: ch = "=";
        6'd11: ch = hx(rnd[15:12]); 6'd12: ch = hx(rnd[11:8]); 6'd13: ch = hx(rnd[7:4]); 6'd14: ch = hx(rnd[3:0]);
        6'd15: ch = " "; 6'd16: ch = "w"; 6'd17: ch = "f"; 6'd18: ch = "=";
        6'd19: ch = hx(wfs[15:12]); 6'd20: ch = hx(wfs[11:8]); 6'd21: ch = hx(wfs[7:4]); 6'd22: ch = hx(wfs[3:0]);
        6'd23: ch = " "; 6'd24: ch = "b"; 6'd25: ch = "a"; 6'd26: ch = "d"; 6'd27: ch = "=";
        6'd28: ch = hx(bad[15:12]); 6'd29: ch = hx(bad[11:8]); 6'd30: ch = hx(bad[7:4]); 6'd31: ch = hx(bad[3:0]);
        6'd32: ch = " "; 6'd33: ch = "f"; 6'd34: ch = "b"; 6'd35: ch = "=";
        6'd36: ch = hx(fbr[15:12]); 6'd37: ch = hx(fbr[11:8]); 6'd38: ch = hx(fbr[7:4]); 6'd39: ch = hx(fbr[3:0]);
        6'd40: ch = " "; 6'd41: ch = "d"; 6'd42: ch = "=";
        6'd43: ch = hx(dbg[15:12]); 6'd44: ch = hx(dbg[11:8]); 6'd45: ch = hx(dbg[7:4]); 6'd46: ch = hx(dbg[3:0]);
        6'd47: ch = " "; 6'd48: ch = "s"; 6'd49: ch = "=";
        6'd50: ch = hx(sectors[31:28]); 6'd51: ch = hx(sectors[27:24]); 6'd52: ch = hx(sectors[23:20]); 6'd53: ch = hx(sectors[19:16]);
        6'd54: ch = hx(sectors[15:12]); 6'd55: ch = hx(sectors[11:8]); 6'd56: ch = hx(sectors[7:4]); 6'd57: ch = hx(sectors[3:0]);
        6'd58: ch = 8'h0D;
        default: ch = 8'h0A;
    endcase
    always @(posedge clk) begin
        gap <= gap + 1'b1;
        go <= 1'b0;
        if (ci == 6'd63) begin if (gap == 0) ci <= 6'd0; end
        else if (!ubusy && !go) begin
            if (sent) begin sent <= 1'b0; ci <= ci == 6'd59 ? 6'd63 : ci + 6'd1; end
            else begin go <= 1'b1; sent <= 1'b1; end
        end
    end
    a7_uart_tx #(.DIV(BAUD)) u_tx (.clk(clk), .start(go), .data(ch), .busy(ubusy), .tx(uart_tx));
    assign led_b = req;
    assign led_g = res == 4'd1 || (res == 4'd2 && gap[GAP - 1]);
    assign led_r = res >= 4'd3;
    wire _unused = &{1'b0, sess, 1'b0};
endmodule

module a7_0i_sd4w #(
    parameter integer ROUNDS   = 1024,
    parameter integer LOCK_BIT = 16
) (
    input  wire clk_25m,
    output wire sd_clk,
    inout  wire sd_cmd,
    inout  wire [3:0] sd_d,
    output wire led_r, led_g, led_b,
    output wire uart_tx
);
    wire clk;
    wire [3:0] res; wire [15:0] rnd, wfs, bad, fbr; wire [15:0] dbg;
    wire cmd_o, cmd_t, cmd_i; wire [3:0] dat_o, dat_t, dat_i;
    a7_clk85 #(.LOCK_BIT(LOCK_BIT)) u_clk (.clk_25m(clk_25m), .clk(clk));
    a7_sd4w #(.ROUNDS(ROUNDS)) u_t (.clk(clk), .sd_clk(sd_clk), .cmd_o(cmd_o), .cmd_t(cmd_t), .cmd_i(cmd_i),
        .dat_o(dat_o), .dat_t(dat_t), .dat_i(dat_i),
        .led_r(led_r), .led_g(led_g), .led_b(led_b), .uart_tx(uart_tx),
        .res(res), .rnd(rnd), .wfs(wfs), .bad(bad), .fbr(fbr), .dbg(dbg));
    // the pads, as in the design (b64_top.v)
    BB u_cmd (.I(cmd_o), .T(cmd_t), .O(cmd_i), .B(sd_cmd));
    genvar gi;
    generate for (gi = 0; gi < 4; gi = gi + 1) begin : g_d
        BB u_d (.I(dat_o[gi]), .T(dat_t[gi]), .O(dat_i[gi]), .B(sd_d[gi]));
    end endgenerate
    wire _unused = &{1'b0, res, rnd, wfs, bad, fbr, dbg, 1'b0};
endmodule
`default_nettype wire
