// a7_0h_sd4: bench test 0h, an SD card READ in its own mode (not SPI) with one
// data line and with four, on the module alone (session D2, 29 December 2026;
// docs/STUDY_IDE.md 9.8 and 9.9).  THE TEST NEVER WRITES TO THE CARD: the four
// data lines are inputs of this design and nothing else, and the only commands
// it sends are 0, 8, 55, 41, 2, 3, 7, 16, 6 (the bus width, and the switch to
// high speed), 17, 18 and 12.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// general knowledge of the SD card's own bus (the command line with its 48-bit
// frames and CRC-7, a start bit, the data and a CRC-16 on every data line).  It
// shares nothing with the disk of the Amiga design (rtl/adapter/b64_sdspi.v is
// SPI mode); it is a measuring instrument, not a part of that design.
//
// What it asks: the Amiga design reads a card at 42.5 MHz on one line, and the
// board's figures say that the card's own pauses, not the clock, are most of
// the time.  Would four lines help?  Only if the card pauses less in this mode
// than in SPI mode.  So the test reads the card's first STREAMS * SLEN sectors
// four times, as streams of SLEN sectors (CMD18, ended by CMD12):
//     1   one line,   21.25 MHz
//     2   four lines, 21.25 MHz
//     3   four lines, 42.5 MHz     (after the switch to high speed, CMD6; if
//     4   one line,   42.5 MHz      the card refuses it the clock is tried all
//                                   the same, as the Amiga design does)
// and for each it counts, in microseconds: the whole time, the time waiting
// for the first block of a stream (from the end of the command), the time
// waiting for each later block (from the end of the block before), the time
// in which data moved (start bit to end bit), the longest single wait; and
// the blocks whose check sum was wrong (every line has its own CRC-16, all are
// checked) and the commands whose answer was missing or wrong.
//
// The sampling point.  The five inputs are taken at the pads on both edges of
// the system clock (IDDRX1F), so a bit of 4 clocks has 8 points and a bit of 2
// clocks has 4.  Before each of the four parts every point is tried with two
// single blocks (CMD17, sector 0), and the middle of the first longest row of
// right points is used; a row must be 2 points or more.  The frames are found
// by their start bits, so a point is a phase inside a bit and no more.
//
// The serial line (115,200 baud, 8N1), repeated for ever once the test has
// ended; the first line and one line for each part that ran:
//     0h res=R at=SS hs=H ccs=C n=NNNNN np=P
//     0h w=W f=FF pt=MMMMMMMM/P kb=KKKKK er=EEEEE ce=EEEEE us=UUUUUUUU fw=UUUUUUUU nw=UUUUUUUU dt=UUUUUUUU mx=UUUUUU
// res: 1 all four parts ran and nothing was wrong; 2 it ended, but a check sum
// or an answer was wrong somewhere or the fast clock found no row of points;
// 3 no answer to CMD8 (no card, a card of the first standard, or a card that
// an earlier test left in SPI mode: pull the USB plug); 4 the card did not get
// ready; 5 no row of sampling points at 21 MHz; 6 a block did not come in half
// a second; 7 a command of the start-up failed.  at: the step at which it
// stopped (0 at the end).  hs: the card switched to high speed.  ccs: the card
// counts in sectors.  n: sectors read in each part.  np: parts that ran.
// w, f: lines and MHz.  pt: the points that read right (the leftmost digit is
// point 7) and the one used.  kb: KB/s over the whole part.  er: blocks with a
// wrong check sum.  ce: commands with a missing or wrong answer.  us, fw, nw,
// dt, mx: the times above, in microseconds, decimal.
//
// The lights: blue while it runs; green at res=1, green blinking at res=2; red
// at res 3 and above.
//
// FAULT (deliberate faults for the bench): 1 the check sum of data line 2 is
// not looked at; 2 the time in which data moves is counted as waiting too;
// 4 the first point of the row is used, not its middle.
`default_nettype none
module a7_sd4 #(
    parameter integer US      = 85,        // system clocks in a microsecond
    parameter integer PWR_MS  = 250,       // the wait after the start
    parameter integer A41_US  = 10000,     // between two questions "are you ready"
    parameter integer STREAMS = 64,        // streams in a part
    parameter integer SLEN    = 256,       // sectors in a stream
    parameter integer SWAIT   = 2000,      // microseconds after a block of the search
    parameter integer FWAIT   = 20000,     // ... the longest wait for such a block
    parameter integer BWAIT   = 500000,    // the longest wait for a block of a part
    parameter integer BAUD    = 738,
    parameter integer GAP     = 26,
    parameter integer FAULT   = 0
) (
    input  wire       clk,
    output reg        sd_clk = 1'b0,
    output reg        cmd_o  = 1'b1,       // the command line: the level driven ...
    output reg        cmd_t  = 1'b1,       // ... and 1: not driven
    input  wire       cmd_i,
    input  wire [3:0] dat_i,               // the four data lines: inputs only
    output wire       led_r, led_g, led_b,
    output wire       uart_tx,
    output reg  [3:0] res = 4'd0
);
    // ---- the pads' input registers: q0 the pin at a rising edge, q1 at the falling edge after it ----
    wire       cq0, cq1;
    wire [3:0] dq0, dq1;
    IDDRX1F u_ic (.D(cmd_i), .SCLK(clk), .RST(1'b0), .Q0(cq0), .Q1(cq1));
    genvar g;
    generate for (g = 0; g < 4; g = g + 1) begin : gd
        IDDRX1F u_id (.D(dat_i[g]), .SCLK(clk), .RST(1'b0), .Q0(dq0[g]), .Q1(dq1[g]));
    end endgenerate

    // ---- the card's clock: a bit of 512, 4 or 2 system clocks ----
    // (the start-up at 166 kHz, and its answers taken late in the bit: until it has its address the card only
    // pulls the command line down, and what pulls it up may be no more than the FPGA's own weak pull-up)
    reg  [1:0] rate = 2'd0, rate_w = 2'd0;          // 0 the start-up, 1 21.25 MHz, 2 42.5 MHz
    wire [9:0] nbm1 = rate == 2'd0 ? 10'd511 : rate == 2'd1 ? 10'd3 : 10'd1;
    wire [9:0] nh   = rate == 2'd0 ? 10'd256 : rate == 2'd1 ? 10'd2 : 10'd1;
    reg  [9:0] ph = 10'd0;
    wire       wrap = ph == nbm1;
    wire [9:0] phn  = wrap ? 10'd0 : ph + 10'd1;
    wire       txs  = phn == nh;                    // at this clock edge the card's clock falls: the command line changes with it
    reg  [2:0] phi = 3'd0;                          // the sampling point, in half clocks from the bit's start
    wire [9:0] sph = rate == 2'd0 ? 10'd240 : {8'd0, phi[2:1]};
    wire       sp1 = rate != 2'd0 && phi[0];
    reg        rxs = 1'b0, rc = 1'b1;
    reg  [3:0] rd = 4'hF;
    always @(posedge clk) begin
        ph <= phn;
        if (wrap) rate <= rate_w;
        sd_clk <= phn < nh;
        rxs <= ph == sph;
        if (ph == sph) begin rc <= sp1 ? cq1 : cq0; rd <= sp1 ? dq1 : dq0; end
    end
    reg [1:0] own = 2'd0;                           // the command line is this design's, or was two clocks ago
    always @(posedge clk) own <= {own[0], !cmd_t};
    wire      mine = !cmd_t || own != 2'd0;

    reg [6:0] usc = 7'd0;
    wire      ust = usc == US - 1;
    always @(posedge clk) usc <= ust ? 7'd0 : usc + 7'd1;

    function [6:0] crc7(input [6:0] c, input b);
        crc7 = {c[5:0], 1'b0} ^ ((c[6] ^ b) ? 7'h09 : 7'h00);
    endfunction
    function [15:0] crc16(input [15:0] c, input b);
        crc16 = {c[14:0], 1'b0} ^ ((c[15] ^ b) ? 16'h1021 : 16'h0000);
    endfunction

    // ---- a command and its answer ----
    localparam C_IDLE = 3'd0, C_TX = 3'd1, C_TXE = 3'd2, C_WAIT = 3'd3, C_RX = 3'd4, C_GAP = 3'd5;
    reg  [2:0]  cs = C_IDLE;
    reg         c_go = 1'b0;                        // from the test: send c_idx, c_arg; the answer: c_rt 0 none, 1 48 bits, 2 136 bits
    reg  [5:0]  c_idx = 6'd0;
    reg  [31:0] c_arg = 32'd0;
    reg  [1:0]  c_rt = 2'd0;
    reg         c_chk = 1'b0;                       // the answer has a CRC-7 to check
    reg  [39:0] csh = 40'd0, r40 = 40'd0;           // r40: the answer's first 40 bits
    reg  [6:0]  ccrc = 7'd0;
    reg  [7:0]  cn = 8'd0;
    reg         c_done = 1'b0, c_txend = 1'b0, c_to = 1'b0, c_bad = 1'b0;
    always @(posedge clk) begin
        c_done <= 1'b0; c_txend <= 1'b0;
        case (cs)
        C_IDLE: if (c_go) begin csh <= {2'b01, c_idx, c_arg}; ccrc <= 7'd0; cn <= 8'd47; c_to <= 1'b0; c_bad <= 1'b0; cs <= C_TX; end
        C_TX: if (txs) begin
            cmd_t <= 1'b0;
            if (cn >= 8'd8) begin cmd_o <= csh[39]; csh <= {csh[38:0], 1'b0}; ccrc <= crc7(ccrc, csh[39]); end
            else if (cn >= 8'd1) begin cmd_o <= ccrc[6]; ccrc <= {ccrc[5:0], 1'b0}; end
            else cmd_o <= 1'b1;
            if (cn == 8'd0) cs <= C_TXE; else cn <= cn - 8'd1;
        end
        C_TXE: if (txs) begin
            cmd_t <= 1'b1; c_txend <= 1'b1; ccrc <= 7'd0;
            if (c_rt == 2'd0) begin cn <= 8'd8; cs <= C_GAP; end else begin cn <= 8'd0; cs <= C_WAIT; end
        end
        C_WAIT: if (rxs && !mine) begin
            if (!rc) begin cs <= C_RX; cn <= 8'd1; r40 <= {r40[38:0], 1'b0}; end
            else if (cn == 8'd255) begin c_to <= 1'b1; cn <= 8'd8; cs <= C_GAP; end
            else cn <= cn + 8'd1;
        end
        C_RX: if (rxs) begin
            if (cn < 8'd40) begin r40 <= {r40[38:0], rc}; ccrc <= crc7(ccrc, rc); end
            else if (cn < 8'd47) begin if (c_chk && rc != ccrc[6]) c_bad <= 1'b1; ccrc <= {ccrc[5:0], 1'b0}; end
            if (cn == (c_rt == 2'd2 ? 8'd135 : 8'd47)) begin cn <= 8'd8; cs <= C_GAP; end else cn <= cn + 8'd1;
        end
        C_GAP: if (txs) begin if (cn == 8'd0) begin c_done <= 1'b1; cs <= C_IDLE; end else cn <= cn - 8'd1; end
        default: cs <= C_IDLE;
        endcase
    end

    // ---- a block on the data lines ----
    localparam D_IDLE = 3'd0, D_WAIT = 3'd1, D_DATA = 3'd2, D_CRC = 3'd3, D_END = 3'd4;
    reg  [2:0]  ds = D_IDLE;
    reg         d_arm = 1'b0, d_abort = 1'b0;       // from the test
    reg  [12:0] d_len = 13'd0;                      // the block's bits on a line
    reg         w4 = 1'b0;                          // four lines
    reg  [12:0] dn = 13'd0;
    reg  [5:0]  dk = 6'd0;
    reg  [15:0] dc0 = 16'd0, dc1 = 16'd0, dc2 = 16'd0, dc3 = 16'd0;
    reg  [3:0]  nib33 = 4'd0;                       // of the switch's answer: the function that was taken
    reg         d_done = 1'b0, d_ok = 1'b0;
    wire        d_start = ds == D_WAIT && rxs && !rd[0];
    always @(posedge clk) begin
        d_done <= 1'b0;
        case (ds)
        D_IDLE: if (d_arm) ds <= D_WAIT;
        D_WAIT: if (d_start) begin ds <= D_DATA; dn <= d_len - 13'd1; dk <= 6'd0; dc0 <= 16'd0; dc1 <= 16'd0; dc2 <= 16'd0; dc3 <= 16'd0; end
        D_DATA, D_CRC: if (rxs) begin
            dc0 <= crc16(dc0, rd[0]); dc1 <= crc16(dc1, rd[1]); dc2 <= crc16(dc2, rd[2]); dc3 <= crc16(dc3, rd[3]);
            if (ds == D_DATA) begin if (dk == 6'd33) nib33 <= rd; if (dk != 6'd63) dk <= dk + 6'd1; end
            if (dn == 13'd0) begin if (ds == D_DATA) begin ds <= D_CRC; dn <= 13'd15; end else ds <= D_END; end
            else dn <= dn - 13'd1;
        end
        D_END: if (rxs) begin
            d_ok <= dc0 == 16'd0 && (!w4 || (dc1 == 16'd0 && (dc2 == 16'd0 || (FAULT & 1) != 0) && dc3 == 16'd0));
            d_done <= 1'b1; ds <= D_IDLE;
        end
        default: ds <= D_IDLE;
        endcase
        if (d_abort) ds <= D_IDLE;
    end
    wire d_moving = ds == D_DATA || ds == D_CRC || ds == D_END;

    // ---- the test ----
    localparam S_PWR = 6'd1,  S_C0 = 6'd2,  S_C8 = 6'd3,  S_C55 = 6'd4, S_A41 = 6'd5, S_A41W = 6'd6, S_C2 = 6'd7, S_C3 = 6'd8,
               S_C7 = 6'd9,   S_C7W = 6'd10, S_C16 = 6'd11, S_W55 = 6'd12, S_W6 = 6'd13, S_HS = 6'd14, S_HSW = 6'd15,
               S_SR0 = 6'd16, S_SRC = 6'd17, S_SRW = 6'd18, S_SRP = 6'd19, S_SRQ = 6'd20,
               S_M0 = 6'd21,  S_MC = 6'd22,  S_MB = 6'd23,  S_MS = 6'd24,  S_DIV = 6'd25, S_FMT = 6'd26, S_NEXT = 6'd27,
               S_FIN = 6'd28, S_FMTH = 6'd29, S_DONE = 6'd0;
    localparam [39:0] KBU = 40'd500000 * STREAMS * SLEN;     // KB/s = KBU / microseconds
    localparam [15:0] NSEC = STREAMS * SLEN;
    reg  [5:0]  st = S_PWR, at = 6'd0;
    reg         e = 1'b1;                           // the first clock of a state
    reg  [19:0] tm = 20'd0;                         // microseconds still to wait
    reg  [7:0]  tries = 8'd0;
    reg         ccs = 1'b0, hs = 1'b0, anyerr = 1'b0, cfin = 1'b0, dfin = 1'b0, good = 1'b0, att = 1'b0, meas = 1'b0;
    reg  [15:0] rca = 16'd0;
    reg  [1:0]  pi = 2'd0;                          // the part: 0 to 3
    reg  [2:0]  np = 3'd0;                          // parts that ran
    reg  [7:0]  mask = 8'd0;
    reg  [3:0]  ps = 4'd0, pl = 4'd0, bl = 4'd0;
    reg  [2:0]  bs = 3'd0;
    reg  [15:0] sidx = 16'd0, bidx = 16'd0, er = 16'd0, ce = 16'd0;
    reg  [31:0] addr = 32'd0, tot = 32'd0, fw = 32'd0, nw = 32'd0, dt = 32'd0;
    reg  [19:0] bw = 20'd0, mx = 20'd0;
    reg  [16:0] kb = 17'd0;
    reg  [39:0] dnum = 40'd0;
    reg  [32:0] drem = 33'd0;
    reg  [5:0]  dcnt = 6'd0;
    wire [3:0]  blm = bl - 4'd1;                    // the row's middle: its start and half of (its length less one)
    wire        fast_w = rate_w == 2'd2;
    wire [2:0]  nm = fast_w ? 3'd3 : 3'd7;          // the points of a bit, less one
    wire [3:0]  npt = fast_w ? 4'd4 : 4'd8;
    wire [32:0] dsh = {drem[31:0], dnum[39]};
    wire        dge = dsh >= {1'b0, tot};
    reg         f_go = 1'b0, f_hdr = 1'b0;          // the text: write a line
    wire        f_done;

    always @(posedge clk) begin
        c_go <= 1'b0; d_arm <= 1'b0; d_abort <= 1'b0; e <= 1'b0; f_go <= 1'b0;
        if (ust && tm != 20'd0) tm <= tm - 20'd1;
        if (ust && meas) tot <= tot + 32'd1;
        if (ust && st == S_MB) begin
            if (ds == D_WAIT || (d_moving && (FAULT & 2) != 0)) begin
                if (bidx == 16'd0) fw <= fw + 32'd1; else nw <= nw + 32'd1;
            end
            if (ds == D_WAIT && bw != 20'hFFFFF) bw <= bw + 20'd1;
            if (d_moving) dt <= dt + 32'd1;
        end
        if (d_arm) bw <= 20'd0;
        if (st == S_MB && d_start && bw > mx) mx <= bw;
        case (st)
        S_PWR:  if (e) tm <= PWR_MS * 1000; else if (tm == 20'd0) begin st <= S_C0; e <= 1'b1; end
        S_C0:   if (e) begin c_idx <= 6'd0; c_arg <= 32'd0; c_rt <= 2'd0; c_chk <= 1'b0; c_go <= 1'b1; end
                else if (c_done) begin st <= S_C8; e <= 1'b1; end
        S_C8:   if (e) begin c_idx <= 6'd8; c_arg <= 32'h000001AA; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; end
                else if (c_done) begin
                    if (c_to) begin res <= 4'd3; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else if (c_bad || r40[11:0] != 12'h1AA) begin res <= 4'd7; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else begin tries <= 8'd0; st <= S_C55; e <= 1'b1; end
                end
        S_C55:  if (e) begin c_idx <= 6'd55; c_arg <= 32'd0; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; end
                else if (c_done) begin
                    if (c_to || c_bad) begin res <= 4'd7; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else begin st <= S_A41; e <= 1'b1; end
                end
        S_A41:  if (e) begin c_idx <= 6'd41; c_arg <= 32'h40FF8000; c_rt <= 2'd1; c_chk <= 1'b0; c_go <= 1'b1; end
                else if (c_done) begin
                    if (c_to) begin res <= 4'd7; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else if (r40[31]) begin ccs <= r40[30]; st <= S_C2; e <= 1'b1; end
                    else if (tries == 8'd255) begin res <= 4'd4; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else begin tries <= tries + 8'd1; st <= S_A41W; e <= 1'b1; end
                end
        S_A41W: if (e) tm <= A41_US; else if (tm == 20'd0) begin st <= S_C55; e <= 1'b1; end
        S_C2:   if (e) begin c_idx <= 6'd2; c_arg <= 32'd0; c_rt <= 2'd2; c_chk <= 1'b0; c_go <= 1'b1; end
                else if (c_done) begin
                    if (c_to) begin res <= 4'd7; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else begin st <= S_C3; e <= 1'b1; end
                end
        S_C3:   if (e) begin c_idx <= 6'd3; c_arg <= 32'd0; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; end
                else if (c_done) begin
                    if (c_to || c_bad) begin res <= 4'd7; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else begin rca <= r40[31:16]; st <= S_C7; e <= 1'b1; end
                end
        S_C7:   if (e) begin c_idx <= 6'd7; c_arg <= {rca, 16'd0}; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; end
                else if (c_done) begin
                    if (c_to || c_bad) begin res <= 4'd7; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else begin st <= S_C16; e <= 1'b1; end
                end
        S_C16:  if (e) begin c_idx <= 6'd16; c_arg <= 32'd512; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; end
                else if (c_done) begin
                    if (c_to || c_bad) begin res <= 4'd7; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else begin rate_w <= 2'd1; st <= S_C7W; e <= 1'b1; end
                end
        // from here on 21.25 MHz; the first commands at a new clock are the search's own, because no point is known yet
        S_C7W:  if (e) tm <= 20'd1000; else if (tm == 20'd0) begin pi <= 2'd0; w4 <= 1'b0; st <= S_SR0; e <= 1'b1; end
        // the bus width: before parts 1 and 3
        S_W55:  if (e) begin c_idx <= 6'd55; c_arg <= {rca, 16'd0}; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; end
                else if (c_done) begin
                    if (c_to || c_bad) begin res <= 4'd7; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else begin st <= S_W6; e <= 1'b1; end
                end
        S_W6:   if (e) begin c_idx <= 6'd6; c_arg <= pi == 2'd0 ? 32'd2 : 32'd0; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; end
                else if (c_done) begin
                    if (c_to || c_bad) begin res <= 4'd7; at <= st; st <= S_FMTH; e <= 1'b1; end
                    else begin w4 <= pi == 2'd0; pi <= pi + 2'd1; st <= S_SR0; e <= 1'b1; end
                end
        // the switch to high speed: before part 2; its answer is a block of 512 bits
        S_HS:   if (e) begin c_idx <= 6'd6; c_arg <= 32'h80FFFFF1; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; tm <= 20'd100000; d_len <= 13'd128; hs <= 1'b0; end
                else begin
                    if (c_txend) d_arm <= 1'b1;
                    if ((c_done && c_to) || tm == 20'd0) begin d_abort <= 1'b1; st <= S_HSW; e <= 1'b1; end
                    else if (d_done) begin hs <= d_ok && nib33 == 4'd1; st <= S_HSW; e <= 1'b1; end
                end
        S_HSW:  if (e) tm <= 20'd1000; else if (tm == 20'd0) begin rate_w <= 2'd2; pi <= 2'd2; st <= S_SR0; e <= 1'b1; end
        // the search for the sampling point
        S_SR0:  begin phi <= 3'd0; mask <= 8'd0; att <= 1'b0; good <= 1'b1; d_len <= w4 ? 13'd1024 : 13'd4096; st <= S_SRC; e <= 1'b1; end
        S_SRC:  if (e) begin c_idx <= 6'd17; c_arg <= 32'd0; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; tm <= FWAIT; cfin <= 1'b0; dfin <= 1'b0; end
                else begin
                    if (c_txend) d_arm <= 1'b1;
                    if (c_done) begin cfin <= 1'b1; if (c_to || c_bad) good <= 1'b0; end
                    if (d_done) begin dfin <= 1'b1; if (!d_ok) good <= 1'b0; end
                    if (cfin && dfin) begin st <= S_SRW; e <= 1'b1; end
                    else if (tm == 20'd0) begin good <= 1'b0; d_abort <= 1'b1; st <= S_SRW; e <= 1'b1; end
                end
        S_SRW:  if (e) tm <= SWAIT;
                else if (tm == 20'd0 && cs == C_IDLE) begin
                    if (!att) begin att <= 1'b1; st <= S_SRC; e <= 1'b1; end
                    else begin
                        mask[phi] <= good; att <= 1'b0; good <= 1'b1;
                        if (phi == nm) begin st <= S_SRP; e <= 1'b1; end
                        else begin phi <= phi + 3'd1; st <= S_SRC; e <= 1'b1; end
                    end
                end
        S_SRP:  if (e) begin ps <= 4'd0; pl <= 4'd0; bl <= 4'd0; bs <= 3'd0; end
                else if (pl < npt && mask[(ps[2:0] + pl[2:0]) & nm]) pl <= pl + 4'd1;
                else begin
                    if (pl > bl && (!mask[(ps[2:0] - 3'd1) & nm] || pl == npt)) begin bl <= pl; bs <= ps[2:0]; end
                    pl <= 4'd0;
                    if (ps == npt - 4'd1) begin st <= S_SRQ; e <= 1'b1; end else ps <= ps + 4'd1;
                end
        S_SRQ:  if (bl >= 4'd2) begin
                    phi <= (FAULT & 4) != 0 ? bs : (bs + blm[3:1]) & nm;
                    st <= S_M0; e <= 1'b1;
                end
                else if (!fast_w) begin res <= 4'd5; at <= st; st <= S_FMTH; e <= 1'b1; end
                else begin anyerr <= 1'b1; st <= S_FIN; e <= 1'b1; end
        // a part
        S_M0:   begin tot <= 32'd0; fw <= 32'd0; nw <= 32'd0; dt <= 32'd0; mx <= 20'd0; er <= 16'd0; ce <= 16'd0; sidx <= 16'd0; addr <= 32'd0; meas <= 1'b1; st <= S_MC; e <= 1'b1; end
        S_MC:   if (e) begin c_idx <= 6'd18; c_arg <= addr; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; bidx <= 16'd0; end
                else if (c_txend) begin d_arm <= 1'b1; st <= S_MB; e <= 1'b1; end
        S_MB:   begin
                    if (c_done && (c_to || c_bad) && ce != 16'hFFFF) ce <= ce + 16'd1;
                    if (d_done) begin
                        if (!d_ok && er != 16'hFFFF) er <= er + 16'd1;
                        if (bidx == SLEN - 1) begin st <= S_MS; e <= 1'b1; end
                        else begin bidx <= bidx + 16'd1; d_arm <= 1'b1; end
                    end
                    else if (bw >= BWAIT) begin d_abort <= 1'b1; meas <= 1'b0; res <= 4'd6; at <= st; st <= S_FMTH; e <= 1'b1; end
                end
        S_MS:   if (e) begin c_idx <= 6'd12; c_arg <= 32'd0; c_rt <= 2'd1; c_chk <= 1'b1; c_go <= 1'b1; end
                else if (c_done) begin
                    if ((c_to || c_bad) && ce != 16'hFFFF) ce <= ce + 16'd1;
                    if (sidx == STREAMS - 1) begin meas <= 1'b0; st <= S_DIV; e <= 1'b1; end
                    else begin sidx <= sidx + 16'd1; addr <= addr + (ccs ? SLEN : SLEN * 512); st <= S_MC; e <= 1'b1; end
                end
        S_DIV:  if (e) begin dnum <= KBU; drem <= 33'd0; dcnt <= 6'd40; kb <= 17'd0; end
                else if (dcnt != 6'd0) begin
                    drem <= dge ? dsh - {1'b0, tot} : dsh; dnum <= {dnum[38:0], dge};
                    dcnt <= dcnt - 6'd1;
                end
                else begin kb <= dnum[39:17] != 23'd0 ? 17'd99999 : dnum[16:0] > 17'd99999 ? 17'd99999 : dnum[16:0]; st <= S_FMT; e <= 1'b1; end
        S_FMT:  if (e) begin f_go <= 1'b1; f_hdr <= 1'b0; if (er != 16'd0 || ce != 16'd0) anyerr <= 1'b1; end
                else if (f_done) begin np <= {1'b0, pi} + 3'd1; st <= S_NEXT; e <= 1'b1; end
        S_NEXT: begin
                    e <= 1'b1;
                    case (pi)
                    2'd0: st <= S_W55;
                    2'd1: st <= S_HS;
                    2'd2: st <= S_W55;
                    default: st <= S_FIN;
                    endcase
                end
        S_FIN:  begin res <= (np == 3'd4 && !anyerr) ? 4'd1 : 4'd2; at <= 6'd0; st <= S_FMTH; e <= 1'b1; end
        S_FMTH: if (e) begin f_go <= 1'b1; f_hdr <= 1'b1; end
                else if (f_done) begin st <= S_DONE; e <= 1'b1; end
        default: ;
        endcase
    end

    // ---- the text: a line is written into a RAM when its numbers are there ----
    //                          A    BB    C     D   EEEEE    F
    localparam [8*40-1:0] TH = "0h res=A at=BB hs=C ccs=D n=EEEEE np=F\r\n";
    //                          A   BB    CCCCCCCC D    EEEEE    FFFFF    GGGGG    HHHHHHHH    IIIIIIII    JJJJJJJJ    KKKKKKKK    LLLLLL
    localparam [8*112-1:0] TP = "0h w=A f=BB pt=CCCCCCCC/D kb=EEEEE er=FFFFF ce=GGGGG us=HHHHHHHH fw=IIIIIIII nw=JJJJJJJJ dt=KKKKKKKK mx=LLLLLL\r\n";
    reg  [7:0]  txt [0:1023];
    reg  [6:0]  fi = 7'd0;                          // the place in the line
    reg  [2:0]  fs = 3'd0;                          // 0 idle, 1 the template's character, 2 what it is, 3 a number's value, 4 its digits
    reg  [31:0] fv = 32'd0;
    reg  [3:0]  fd = 4'd0;                          // the digit being made
    reg  [7:0]  fprev = 8'd0;
    reg         f_we = 1'b0, f_fin = 1'b0;
    reg  [9:0]  f_wa = 10'd0;
    reg  [7:0]  f_wd = 8'd0;
    assign f_done = f_fin;
    localparam [6:0] LH = 7'd40, LP = 7'd112;
    wire [6:0]  flen = f_hdr ? LH : LP;
    function [7:0] tchar(input [6:0] i);            // the template's character at place i
        reg [6:0] k;
        begin
            if (f_hdr) begin k = LH - 7'd1 - (i >= LH ? LH - 7'd1 : i); tchar = TH[8 * k +: 8]; end
            else begin k = LP - 7'd1 - (i >= LP ? LP - 7'd1 : i); tchar = TP[8 * k +: 8]; end
        end
    endfunction
    wire [7:0]  tch0 = tchar(fi);
    // the letters that follow the present one in the same field (the field's width less one, at its first letter)
    reg  [2:0] frem;
    integer    fj;
    always @* begin
        frem = 3'd0;
        for (fj = 1; fj < 8; fj = fj + 1)
            if ({1'b0, fi} + fj < {25'd0, flen} && tchar(fi + fj[6:0]) == tch0 && {29'd0, frem} == fj - 1)
                frem = fj[2:0];
    end
    reg  [7:0]  tch = 8'd0;                         // the template's character, a clock after its place
    reg  [2:0]  trem = 3'd0;
    wire        isfld = tch >= "A" && tch <= "L";
    wire        isbin = !f_hdr && tch == "C";
    function [31:0] p10(input [2:0] k);
        case (k)
        3'd0: p10 = 32'd1; 3'd1: p10 = 32'd10; 3'd2: p10 = 32'd100; 3'd3: p10 = 32'd1000;
        3'd4: p10 = 32'd10000; 3'd5: p10 = 32'd100000; 3'd6: p10 = 32'd1000000; default: p10 = 32'd10000000;
        endcase
    endfunction
    // a field's value
    reg  [31:0] fsel;
    always @* begin
        fsel = 32'd0;
        if (f_hdr) case (tch)
            "A": fsel = {28'd0, res};
            "B": fsel = {26'd0, at};
            "C": fsel = {31'd0, hs};
            "D": fsel = {31'd0, ccs};
            "E": fsel = {16'd0, NSEC};
            default: fsel = {29'd0, np};
        endcase
        else case (tch)
            "A": fsel = w4 ? 32'd4 : 32'd1;
            "B": fsel = rate_w == 2'd2 ? 32'd42 : 32'd21;
            "C": fsel = {24'd0, mask};
            "D": fsel = {29'd0, phi};
            "E": fsel = {15'd0, kb};
            "F": fsel = {16'd0, er};
            "G": fsel = {16'd0, ce};
            "H": fsel = tot;
            "I": fsel = fw;
            "J": fsel = nw;
            "K": fsel = dt;
            default: fsel = {12'd0, mx};
        endcase
    end
    reg  [2:0] fk = 3'd0;                           // the digit's place: 10^fk, or bit fk
    wire [9:0] fbase = f_hdr ? 10'd0 : {{1'b0, pi} + 3'd1, 7'd0};
    // (a number that does not fit its places shows 9s: the digit's count stops at 9 and the rest is dropped)
    always @(posedge clk) begin
        f_we <= 1'b0; f_fin <= 1'b0;
        case (fs)
        3'd0: if (f_go) begin fi <= 7'd0; fprev <= 8'd0; fs <= 3'd1; end
        3'd1: begin tch <= tch0; trem <= frem; fs <= 3'd2; end
        3'd2: if (fi == flen) begin f_fin <= 1'b1; fs <= 3'd0; end
              else if (isfld) fs <= tch != fprev ? 3'd3 : 3'd4;
              else begin f_we <= 1'b1; f_wa <= fbase + {3'd0, fi}; f_wd <= tch; fi <= fi + 7'd1; fprev <= tch; fs <= 3'd1; end
        3'd3: begin fv <= fsel; fk <= trem; fd <= 4'd0; fprev <= tch; fs <= 3'd4; end
        3'd4: if (isbin) begin f_we <= 1'b1; f_wa <= fbase + {3'd0, fi}; f_wd <= fv[fk] ? "1" : "0"; fi <= fi + 7'd1; fk <= fk - 3'd1; fs <= 3'd1; end
              else if (fv >= p10(fk)) begin fv <= fv - p10(fk); if (fd != 4'd9) fd <= fd + 4'd1; end
              else begin f_we <= 1'b1; f_wa <= fbase + {3'd0, fi}; f_wd <= 8'h30 + {4'd0, fd}; fi <= fi + 7'd1; fd <= 4'd0; fk <= fk - 3'd1; fs <= 3'd1; end
        default: fs <= 3'd0;
        endcase
    end
    reg  [9:0] ra = 10'd0;
    reg  [7:0] rq0 = 8'd0, rq = 8'd0;               // (a register after the block RAM's own: its output is slow)
    always @(posedge clk) begin
        if (f_we) txt[f_wa] <= f_wd;
        rq0 <= txt[ra];
        rq <= rq0;
    end

    // ---- the serial line and the lights ----
    reg  [GAP:0] gap = 0;
    reg  [2:0]   sl = 3'd0;                         // the line being sent
    reg  [6:0]   si = 7'd0;
    reg  [2:0]   ss = 3'd0;                         // 0 between two rounds, 1 address, 2 and 5 the RAM, 3 send, 4 wait
    reg          go = 1'b0;
    wire         ubusy;
    always @(posedge clk) begin
        gap <= gap + 1'b1;
        go <= 1'b0;
        case (ss)
        3'd0: if (gap == 0 && st == S_DONE) begin sl <= 3'd0; si <= 7'd0; ss <= 3'd1; end
        3'd1: begin ra <= {sl, si}; ss <= 3'd2; end
        3'd2: ss <= 3'd5;
        3'd5: ss <= 3'd3;
        3'd3: if (!ubusy && !go) begin go <= 1'b1; ss <= 3'd4; end
        3'd4: if (!ubusy && !go) begin
                  if (rq == 8'h0A) begin
                      if (sl == np) ss <= 3'd0; else begin sl <= sl + 3'd1; si <= 7'd0; ss <= 3'd1; end
                  end
                  else begin si <= si + 7'd1; ss <= 3'd1; end
              end
        default: ss <= 3'd0;
        endcase
    end
    a7_uart_tx #(.DIV(BAUD)) u_tx (.clk(clk), .start(go), .data(rq), .busy(ubusy), .tx(uart_tx));
    assign led_b = res == 4'd0;
    assign led_g = res == 4'd1 || (res == 4'd2 && gap[GAP - 1]);
    assign led_r = res >= 4'd3;
endmodule

module a7_0h_sd4 #(
    parameter integer LOCK_BIT = 16
) (
    input  wire clk_25m,
    output wire sd_clk,
    inout  wire sd_cmd,
    input  wire sd_d0, sd_d1, sd_d2, sd_d3,
    output wire led_r, led_g, led_b,
    output wire uart_tx
);
    wire clk, cmd_o, cmd_t, cmd_i;
    wire [3:0] res;
    a7_clk85 #(.LOCK_BIT(LOCK_BIT)) u_clk (.clk_25m(clk_25m), .clk(clk));
    BB u_cmd (.I(cmd_o), .T(cmd_t), .O(cmd_i), .B(sd_cmd));
    a7_sd4 u_t (.clk(clk), .sd_clk(sd_clk), .cmd_o(cmd_o), .cmd_t(cmd_t), .cmd_i(cmd_i), .dat_i({sd_d3, sd_d2, sd_d1, sd_d0}),
        .led_r(led_r), .led_g(led_g), .led_b(led_b), .uart_tx(uart_tx), .res(res));
    wire _unused = &{1'b0, res, 1'b0};
endmodule
`default_nettype wire
