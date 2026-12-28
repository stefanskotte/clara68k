// b64_sdspi: the SD card in the module's socket, in SPI mode, as a store of
// 512-byte sectors for the emulated ATA disk (b64_ide.v).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/IDE_SPEC.md section 7.  The card's commands, answers and tokens were
// written from general knowledge of the SD card's SPI mode and then checked
// against the SD Association's Physical Layer Simplified Specification 9.10
// (docs/LOG.md, 21 December 2026; the result is at the end of that section):
// one number changed, T_INIT.  The board is the next check (bench test 0d).
// The card's status is read after every write stream (CMD13; the specification's 7.2.4 and 7.3.2.3; the
// owner's answer to O-79, 21 December 2026).
//
// Pins: `sd_clk`; `sd_mosi` (the socket's CMD line); `sd_miso` (DAT0);
// `sd_cs_n` (DAT3).  All four have a register at the pad.  The clock idles
// low.  A bit takes four quarters, the clock high in the last two: `sd_mosi`
// changes one system clock after the bit's start (its pad register follows the
// shifter's top bit, so that nothing but the pad reads it and the router can
// put it at the pad: at least one system clock, 11.75 ns, before the rising
// edge and three after it), the card takes it at the rising edge in the
// middle and changes `sd_miso` after the falling edge at the bit's end; that
// is looked at in the last clock of the next bit, before its falling edge.  A quarter is 64 system clocks
// during the start-up (332 kHz at 12x) and one system clock afterwards
// (21.28 MHz).  The clock stops, low, whenever there is nothing to move.
// Above 14x (specification 3.2) a quarter is 2^QI = 128 clocks during the start-up (the card's limit is 400 kHz)
// and QF = 2 clocks afterwards (its limit in this mode is 25 MHz); a quarter's work is done in its last clock.
//
// Start-up, once after the FPGA is loaded (the Amiga's RESET does not repeat
// it): PWR clocks of nothing, 80 clocks with the card not selected, CMD0 (up to
// three times), CMD8, CMD55 and ACMD41 until the card is ready or T_INIT has
// passed, CMD58 (does the card count in blocks?), CMD16 for a card that counts
// in bytes, CMD9 (the size).  Then `starting` falls, with `present` and
// `sectors`, or without: no card, a card that does not answer as expected, or
// one with a size this design cannot use.
//
// Afterwards the disk asks for one thing at a time with `req` and `kind`, and
// gets `ack` for one clock, with `err`:
//   kind 0  read the sector `lba` into the buffer's sector `slot`.  The first
//           one opens a stream (CMD18); the next ones must follow in order and
//           only clock the next block out of the card.
//   kind 1  write the buffer's sector `slot` to the sector `lba`.  The first
//           one opens a stream (CMD25); `ack` comes when the card has taken the
//           block and is no longer busy.
//   kind 2  close the stream: CMD12 for a read (and for a write the card has
//           refused), the stop token for a write, then the wait while the card
//           is busy, and the card is let go.  After a write stream the card's
//           status is read (CMD13, two answer bytes): the card's answer to a
//           block only says that the block arrived, and what became of it
//           while the card programmed it is in the status alone.  `err` comes
//           with the `ack` when either byte is not zero, when the card does
//           not answer, or when the card was still busy after T_WR (the status
//           is not asked for then: a busy card's zeros would read as "good").
//           Reading the status also clears it in the card, so an error of one
//           write is not found by the next.
// `sess` says which stream is open (0 none, 1 read, 2 write).  The disk closes
// a stream before it opens another.  There is no checksum: the 16 bits behind
// a block are skipped on a read and sent as $FFFF on a write (specification 7).
`default_nettype none

module b64_sdspi #(
    parameter integer MS     = 85130,            // system clocks in a millisecond
    parameter integer QI     = 6,                // a quarter of a bit during the start-up: 2^QI clocks
    parameter integer QF     = 1,                // ... and afterwards: 1 or 2 clocks
    parameter integer PWR    = 2 * MS,           // before the first clock
    parameter integer T_INIT = 1500 * MS,        // ACMD41 is given up: a card may take a second, and the limit
                                                 // has to be more than that (the SD specification, 4.2.3, 6.4.1.1)
    parameter integer T_RD   = 200 * MS,         // a block's start token does not come
    parameter integer T_WR   = 1000 * MS         // the card stays busy
) (
    input  wire        clk,
    output reg         starting,
    output reg         present,
    output reg  [31:0] sectors,
    input  wire        req,
    input  wire [1:0]  kind,
    input  wire [31:0] lba,
    input  wire [1:0]  slot,
    output reg         ack,
    output reg         err,
    output reg  [1:0]  sess,
    // the sector buffer, by bytes (b64_ide.v holds it)
    output reg         bw,
    output wire [10:0] baddr,
    output reg  [7:0]  bwd,
    input  wire [7:0]  brd,              // the byte at baddr, two clocks after baddr at the latest
    // pins
    (* syn_useioff *) output reg sd_clk,
    (* syn_useioff *) output reg sd_mosi,
    (* syn_useioff *) output reg sd_cs_n,
    input  wire        sd_miso,
    // debug channel: {where the start-up stopped (5), last answer byte (8), read errors (4), write errors (4), time-outs (4)}
    output wire [24:0] dbg,
`ifdef B64_FAST
    input  wire [8:0]  fault             // as below, and [7] with QF 2: a quarter of one clock, [8] the start-up at full speed
`else
    input  wire [6:0]  fault             // test bench only: [0] no shift for a byte-addressed card, [1] the two
`endif
                                         // checksum bytes not skipped, [2] busy not waited for, [3] no stop,
                                         // [4] the status is not read after a write, [5] what it says is not
                                         // looked at, [6] an error is reported after every write
);
    localparam [5:0] S_PWR = 6'd0, S_DUMMY = 6'd1, S_C0 = 6'd2, S_C8 = 6'd3, S_C8B = 6'd4, S_A55R = 6'd5, S_A41 = 6'd6,
                     S_C58 = 6'd7, S_C58B = 6'd8, S_C16 = 6'd9, S_C9 = 6'd10, S_C9T = 6'd11, S_C9D = 6'd12, S_C9C = 6'd13,
                     S_SZ0 = 6'd14, S_SZ1 = 6'd15, S_SZ2 = 6'd16, S_DEAD = 6'd17, S_IDLE = 6'd18,
                     S_RDR = 6'd19, S_RDT = 6'd20, S_RDD = 6'd21, S_RDC = 6'd22,
                     S_WRR = 6'd23, S_WRD = 6'd24, S_WRC1 = 6'd25, S_WRC2 = 6'd26, S_WRP = 6'd27, S_WRB = 6'd28,
                     S_CLB = 6'd29, S_CLF = 6'd30, S_CLG = 6'd31, S_CLW = 6'd32, S_CLE = 6'd33,
                     X_GAP1 = 6'd34, X_GAP2 = 6'd35, X_CMD = 6'd36, X_STUFF = 6'd37, X_R1 = 6'd38, S_CLS = 6'd39;
    localparam [47:0] CMD0 = 48'h40_00000000_95, CMD8 = 48'h48_000001AA_87, CMD55 = 48'h77_00000000_65,
                      ACMD41H = 48'h69_40000000_77, ACMD41 = 48'h69_00000000_E5, CMD58 = 48'h7A_00000000_FD,
                      CMD16 = 48'h50_00000200_FF, CMD9 = 48'h49_00000000_FF, CMD12 = 48'h4C_00000000_FF,
                      CMD13 = 48'h4D_00000000_FF;

    reg  [5:0]  st = S_PWR, ret = S_PWR, stop_at = S_PWR;
    reg         fast = 1'b0;             // the start-up is over: a quarter is one clock
`ifdef B64_FAST
    reg  [QI-1:0] pre = 0;
`else
    reg  [5:0]  pre = 6'd0;
`endif
    reg  [1:0]  p = 2'd0;                // the quarter
    reg  [2:0]  bn = 3'd0;               // the bit
    reg         ba = 1'b0;               // a byte is moving
    reg  [7:0]  txs = 8'hFF, rxs = 8'hFF;
    reg  [7:0]  brd_q;                   // the buffer's byte, registered: the block RAM's output is slow
    (* syn_useioff *) reg miso_q;
    reg  [27:0] tmo = PWR[27:0];               // counts down to zero
    reg  [47:0] cmd;
    reg  [2:0]  cc;
    reg  [3:0]  rc;
    reg         c_stuff = 1'b0;
    reg  [7:0]  r1 = 8'hFF;
    reg  [1:0]  tries = 2'd0;
    reg  [3:0]  cnt = 4'd0;
    reg  [9:0]  bi = 10'd0;              // byte in the sector
    reg         v2 = 1'b0, ccs = 1'b0, chk = 1'b0, wfail = 1'b0;
    reg  [1:0]  csdv;
    reg  [47:0] csd;                     // bytes 5 to 10 of the CSD register
    reg  [32:0] sz;
    reg  [3:0]  sh;
    reg  [1:0]  slot_q;
    reg  [3:0]  n_rd = 4'd0, n_wr = 4'd0, n_to = 4'd0;
    initial begin starting = 1'b1; present = 1'b0; sectors = 32'd0; ack = 1'b0; err = 1'b0; sess = 2'd0; bw = 1'b0;
                  sd_clk = 1'b0; sd_mosi = 1'b1; sd_cs_n = 1'b1; end

`ifdef B64_FAST
    wire        tick;
    generate if (QF == 1) begin : g_q1
        assign tick = fast || pre == {QI{1'b0}};
    end else begin : g_q2
        assign tick = fast ? (!pre[0] || fault[7]) : (pre == {QI{1'b0}} || fault[8]);
    end endgenerate
`else
    wire        tick = fast || pre == 6'd0;
`endif
    wire [7:0]  rx   = {rxs[6:0], miso_q};
    wire        bend = ba && tick && p == 2'd3 && bn == 3'd7;       // the byte's last quarter ends: rx is the byte
    wire [31:0] arg  = (ccs || fault[0]) ? lba : {lba[22:0], 9'd0};
    wire [3:0]  bl   = csd[43:40];                                   // CSD version 1: the block length,
    wire [12:0] cs1  = {1'b0, csd[33:32], csd[31:24], csd[23:22]} + 13'd1;       // ... the size,
    wire [2:0]  mu   = {csd[9:8], csd[7]};                           // ... and its multiplier
    wire [22:0] cs2  = {1'b0, csd[29:24], csd[23:16], csd[15:8]} + 23'd1;        // version 2: the size in 512 KB
    assign baddr = {slot_q, bi[8:0]};
    assign dbg   = {stop_at[4:0], r1, n_rd, n_wr, n_to};

    always @(posedge clk) begin
        miso_q <= sd_miso;
        brd_q <= brd;
        sd_mosi <= txs[7];                                        // the bit that is moving, one clock after the bit's start
`ifdef B64_FAST
        pre <= pre + {{(QI-1){1'b0}}, 1'b1};
`else
        pre <= pre + 6'd1;
`endif
        ack <= 1'b0; bw <= 1'b0;
        if (tmo != 28'd0) tmo <= tmo - 28'd1;
        if (tick) sd_clk <= ba && (p == 2'd1 || p == 2'd2);       // high in the bit's last two quarters
        if (!ba) begin p <= 2'd0; bn <= 3'd0; end
        else if (tick) begin
            p <= p + 2'd1;
            if (p == 2'd3) begin
                rxs <= rx; bn <= bn + 3'd1;
                txs <= {txs[6:0], 1'b1};
            end
        end

        if (!ba) begin
            case (st)
            S_PWR: if (tmo == 28'd0) begin send(8'hFF); cnt <= 4'd9; st <= S_DUMMY; end
            // the card's size: (C_SIZE + 1) shifted
            S_SZ1: begin
                if (csdv == 2'd0 && bl >= 4'd9) begin sz <= {20'd0, cs1}; sh <= {1'b0, mu} + bl - 4'd7; st <= S_SZ2; end
                else if (csdv == 2'd1)          begin sz <= {10'd0, cs2}; sh <= 4'd10; st <= S_SZ2; end
                else dead;
            end
            S_SZ2: begin
                if (sh != 4'd0) begin sz <= {sz[31:0], 1'b0}; sh <= sh - 4'd1; end
                else if (sz[32] || sz[31:0] == 32'd0) dead;
                else begin sectors <= sz[31:0]; present <= 1'b1; starting <= 1'b0; fast <= 1'b1; st <= S_IDLE; end
            end
            S_IDLE: if (req && !ack) begin
                err <= 1'b0; bi <= 10'd0; slot_q <= slot;
                case (kind)
                2'd0: begin
                    tmo <= T_RD[27:0];
                    if (sess == 2'd0) call({8'h52, arg, 8'hFF}, 1'b1, 1'b0, S_RDR);
                    else begin send(8'hFF); st <= S_RDT; end
                end
                2'd1: begin
                    tmo <= T_WR[27:0];
                    if (sess == 2'd0) call({8'h59, arg, 8'hFF}, 1'b1, 1'b0, S_WRR);
                    else begin send(8'hFC); st <= S_WRD; end
                end
                default: begin
                    tmo <= T_WR[27:0];
                    if (sess == 2'd0) ack <= 1'b1;
                    else if (fault[3]) begin sd_cs_n <= 1'b1; sess <= 2'd0; wfail <= 1'b0; ack <= 1'b1; end
                    else if (sess == 2'd1 || wfail) call(CMD12, 1'b0, 1'b1, S_CLB);
                    else begin send(8'hFD); st <= S_CLF; end
                end
                endcase
            end
            default: ;
            endcase
        end else if (bend) begin
            ba <= 1'b0;                                              // (unless the state sends another byte)
            case (st)
            // ------------------------------------------------ a command and its first answer byte
            X_GAP1: begin sd_cs_n <= 1'b0; send(8'hFF); st <= X_GAP2; end
            X_GAP2: begin send(cmd[47:40]); cmd <= {cmd[39:0], 8'hFF}; cc <= 3'd0; st <= X_CMD; end
            X_CMD: begin
                cc <= cc + 3'd1; rc <= 4'd0;
                if (cc == 3'd5) begin send(8'hFF); st <= c_stuff ? X_STUFF : X_R1; end
                else begin send(cmd[47:40]); cmd <= {cmd[39:0], 8'hFF}; end
            end
            X_STUFF: begin send(8'hFF); st <= X_R1; end
            // (the state that follows sees the byte after the answer)
            X_R1: begin
                rc <= rc + 4'd1; send(8'hFF);
                if (!rx[7]) begin r1 <= rx; st <= ret; end
                else if (rc == 4'd15) begin r1 <= 8'hFF; st <= ret; end
            end
            // ------------------------------------------------ the start-up
            S_DUMMY: begin
                cnt <= cnt - 4'd1;
                if (cnt == 4'd0) call(CMD0, 1'b1, 1'b0, S_C0); else send(8'hFF);
            end
            S_C0: begin
                tries <= tries + 2'd1;
                if (r1 == 8'h01) call(CMD8, 1'b1, 1'b0, S_C8);
                else if (tries == 2'd2) dead;
                else call(CMD0, 1'b1, 1'b0, S_C0);
            end
            S_C8: begin
                tmo <= T_INIT[27:0];
                if (r1[7]) dead;
                else if (r1[2]) begin v2 <= 1'b0; call(CMD55, 1'b1, 1'b0, S_A55R); end       // a card of the first version
                else begin v2 <= 1'b1; cnt <= 4'd2; send(8'hFF); st <= S_C8B; end
            end
            S_C8B: begin                                             // the last two of the four bytes must come back
                cnt <= cnt - 4'd1;
                if (cnt == 4'd1) chk <= rx[3:0] == 4'h1;
                if (cnt != 4'd0) send(8'hFF);
                else if (chk && rx == 8'hAA) call(CMD55, 1'b1, 1'b0, S_A55R);
                else dead;
            end
            S_A55R: if (r1[7:1] != 7'd0) dead; else call(v2 ? ACMD41H : ACMD41, 1'b1, 1'b0, S_A41);
            S_A41: begin
                if (r1 == 8'h00) call(CMD58, 1'b1, 1'b0, S_C58);
                else if (r1 != 8'h01 || tmo == 28'd0) dead;
                else call(CMD55, 1'b1, 1'b0, S_A55R);
            end
            S_C58: begin                                             // rx: the first byte of the OCR register
                if (r1 != 8'h00) begin ccs <= 1'b0; call(CMD16, 1'b1, 1'b0, S_C16); end
                else begin ccs <= rx[6] && v2; cnt <= 4'd2; send(8'hFF); st <= S_C58B; end
            end
            S_C58B: begin
                cnt <= cnt - 4'd1;
                if (cnt != 4'd0) send(8'hFF);
                else if (ccs) call(CMD9, 1'b1, 1'b0, S_C9);
                else call(CMD16, 1'b1, 1'b0, S_C16);
            end
            S_C16: if (r1 != 8'h00) dead; else call(CMD9, 1'b1, 1'b0, S_C9);
            S_C9: begin
                tmo <= T_RD[27:0]; cnt <= 4'd0;
                if (r1 != 8'h00) dead;
                else begin send(8'hFF); st <= rx == 8'hFE ? S_C9D : S_C9T; end
            end
            S_C9T: begin
                cnt <= 4'd0;
                if (rx == 8'hFE) begin send(8'hFF); st <= S_C9D; end
                else if (rx != 8'hFF || tmo == 28'd0) dead;
                else send(8'hFF);
            end
            S_C9D: begin                                             // the register's 16 bytes
                cnt <= cnt + 4'd1; send(8'hFF);
                if (cnt == 4'd0) csdv <= rx[7:6];
                if (cnt >= 4'd5 && cnt <= 4'd10) csd <= {csd[39:0], rx};
                if (cnt == 4'd15) st <= S_C9C;
            end
            S_C9C: begin                                             // its two checksum bytes; then the card is let go
                cnt <= cnt + 4'd1; send(8'hFF);
                if (cnt == 4'd1) begin sd_cs_n <= 1'b1; st <= S_SZ0; end
            end
            S_SZ0: st <= S_SZ1;
            // ------------------------------------------------ a sector from the card
            S_RDR: begin
                if (r1 != 8'h00) begin sd_cs_n <= 1'b1; n_rd <= n_rd + {3'd0, n_rd != 4'd15}; err <= 1'b1; ack <= 1'b1; st <= S_IDLE; end
                else begin sess <= 2'd1; token; end
            end
            S_RDT: token;
            S_RDD: begin
                bw <= 1'b1; bwd <= rx;
                if (bi[8:0] == 9'd511) begin
                    if (fault[1]) begin ack <= 1'b1; st <= S_IDLE; end
                    else begin send(8'hFF); cnt <= 4'd0; st <= S_RDC; end
                end else send(8'hFF);
            end
            S_RDC: begin
                cnt <= 4'd1;
                if (cnt == 4'd0) send(8'hFF); else begin ack <= 1'b1; st <= S_IDLE; end
            end
            // ------------------------------------------------ a sector to the card
            S_WRR: begin
                if (r1 != 8'h00) begin sd_cs_n <= 1'b1; n_wr <= n_wr + {3'd0, n_wr != 4'd15}; err <= 1'b1; ack <= 1'b1; st <= S_IDLE; end
                else begin sess <= 2'd2; send(8'hFC); st <= S_WRD; end
            end
            S_WRD: begin
                bi <= bi + 10'd1;
                if (bi == 10'd512) begin send(8'hFF); st <= S_WRC1; end
                else send(brd_q);
            end
            S_WRC1: begin send(8'hFF); cnt <= 4'd0; st <= S_WRP; end
            // the card's answer to the block: xxx0sss1, sss 010 if it was taken
            S_WRP: begin
                cnt <= cnt + 4'd1; send(8'hFF);
                if (!rx[4] && rx[0]) begin
                    if (rx[3:1] != 3'b010) begin wfail <= 1'b1; err <= 1'b1; n_wr <= n_wr + {3'd0, n_wr != 4'd15}; end
                    st <= S_WRB;
                end else if (cnt == 4'd8) begin wfail <= 1'b1; err <= 1'b1; n_to <= n_to + {3'd0, n_to != 4'd15}; st <= S_WRB; end
            end
            S_WRB: begin                                             // the card holds its output low while it is busy
                if (rx != 8'h00 || fault[2]) begin ack <= 1'b1; st <= S_IDLE; end
                else if (tmo == 28'd0) begin wfail <= 1'b1; err <= 1'b1; n_to <= n_to + {3'd0, n_to != 4'd15}; ack <= 1'b1; st <= S_IDLE; end
                else send(8'hFF);
            end
            // ------------------------------------------------ the end of a stream
            S_CLB: begin send(8'hFF); st <= S_CLW; end
            S_CLF: begin send(8'hFF); st <= S_CLG; end
            S_CLG: begin send(8'hFF); st <= S_CLW; end
            // the card is no longer busy.  After a write stream: its status (the gap lets the card go first)
            S_CLW: begin
                if (rx != 8'h00) begin
                    if (sess == 2'd2 && !fault[4]) call(CMD13, 1'b1, 1'b0, S_CLS);
                    else begin send(8'hFF); sd_cs_n <= 1'b1; st <= S_CLE; end
                end else if (tmo == 28'd0) begin                     // still busy: the write did not end
                    send(8'hFF); sd_cs_n <= 1'b1; st <= S_CLE;
                    if (sess == 2'd2) begin err <= 1'b1; n_to <= n_to + {3'd0, n_to != 4'd15}; end
                end else send(8'hFF);
            end
            // r1 and rx: the two bytes of the status.  Anything but zeros: the write failed (counted once: a
            // write the card refused was counted when it refused)
            S_CLS: begin
                send(8'hFF); sd_cs_n <= 1'b1; st <= S_CLE;
                if (((r1 != 8'h00 || rx != 8'h00) && !fault[5]) || fault[6]) begin
                    err <= 1'b1;
                    if (!wfail) begin if (r1[7]) n_to <= n_to + {3'd0, n_to != 4'd15}; else n_wr <= n_wr + {3'd0, n_wr != 4'd15}; end
                end
            end
            S_CLE: begin sess <= 2'd0; wfail <= 1'b0; ack <= 1'b1; st <= S_IDLE; end
            default: ;
            endcase
        end
        if (bw) bi <= bi + 10'd1;                                    // (after the byte is in the buffer)
    end

    task send(input [7:0] b); begin txs <= b; ba <= 1'b1; end endtask

    // a command: (with `gap`) a byte with the card let go and a byte with it selected, the six bytes,
    // (with `stuff`) a byte that is not looked at, then up to 16 bytes for the answer
    task call(input [47:0] c, input gap, input stuff, input [5:0] back); begin
        c_stuff <= stuff; ret <= back;
        if (gap) begin sd_cs_n <= 1'b1; cmd <= c; send(8'hFF); st <= X_GAP1; end
        else begin send(c[47:40]); cmd <= {c[39:0], 8'hFF}; cc <= 3'd0; st <= X_CMD; end
    end endtask

    task dead; begin sd_cs_n <= 1'b1; present <= 1'b0; starting <= 1'b0; stop_at <= st; st <= S_DEAD; end endtask

    // waiting for a block: $FF means not yet, $FE is its start, anything else is the card's error
    task token; begin
        if (rx == 8'hFE) begin send(8'hFF); st <= S_RDD; end
        else if (rx != 8'hFF || tmo == 28'd0) begin
            if (rx == 8'hFF) n_to <= n_to + {3'd0, n_to != 4'd15}; else n_rd <= n_rd + {3'd0, n_rd != 4'd15};
            err <= 1'b1; ack <= 1'b1; st <= S_IDLE;
        end else begin send(8'hFF); st <= S_RDT; end
    end endtask
    wire _unused = &{1'b0, csd[47:44], csd[39:34], csd[6:0], 1'b0};
endmodule
`default_nettype wire
