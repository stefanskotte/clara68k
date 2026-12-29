// b64_ide: the IDE board (board 3): the 64 KB the driver sees, and the ATA disk
// behind its task file.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/IDE_SPEC.md sections 2 to 6, and checked against the reference model
// tb/ide/ide_model.c.  The task file's registers, the status and error bits
// and the commands are the ATA standard's (T13/1410D); what LIV2's lide.device
// does with them is described in docs/STUDY_IDE.md section 8.
//
// The data port.  `start` is high in the clock in which an access to the
// board is taken (b64_top.v); the address, the size and the write data stand
// until the acknowledge.  `ld` is high for one clock with the read data (also
// for a write), and the port acknowledges in the next clock.
//
// The port's inputs go behind registers first (the owner's answer to O-100,
// 22 December 2026; docs/IDE_SPEC.md section 2): `start`, the address, the
// size, the write flag and the write data are taken into 52 flip-flops in
// every clock, and everything below works from those, one clock after the
// port.  So nothing of the board's logic hangs on the core's address and size
// outputs in the clock of a request: in the fullest build that path was the
// slowest of one placement in eight.  The price is one clock for every access
// to the board, ROM or register.  The registers have no enable: the port holds
// its outputs until the acknowledge (docs/INTERFACE.md), so the copies stand
// for the whole access, and they are not looked at when none is running.  A
// `start` in a clock of the core's reset is not taken, as before.
//
// An access is one or two steps (specification 2):
//   a byte             one step: at an odd address the ROM's byte; at an even
//                      one the ROM's byte, the upper half of a register, or $FF
//   a word, even       one step
//   a long word, even  two steps, at the address and at the address + 2
//   anything else      (a word or long word at an odd address, three bytes:
//                      nothing of the driver's) one read of the ROM, as it lies
//                      in the SDRAM; a write does nothing
// A step in $1000-$1FFF is the disk's task file, in $2000-$2FFF the second
// channel, which is not there ($FFFF), elsewhere the ROM.  The ROM is in the
// SDRAM (b64_flash.v put it there): a step that reads it asks for one long
// word on `x_want`/`x_addr` and takes it from `x_data` at `x_beat`.
//
// The ROM until the first write (`rom_all`; specification 2, since 26 December
// 2026).  From RESET until the first step that writes inside $1000-$2FFF, a
// step that reads there reads the ROM as well: the driver ROM's loader reads
// the driver at even addresses from $2000 on, because the boot vector (8) is
// not one of the two values that make it read odd ones.  The step that ends
// the state is the driver's first access to the board, a byte written to a
// device register; that write is taken as any other.  Reads change nothing.
//
// The held read of the status register (specification 2, revision 7, 27 December
// 2026).  The driver reads the status 1,000 times for a block and then sleeps a
// millisecond in timer.device; on this processor its 1,000 reads were over long
// before the card had a block, so it slept once for every block.  While BSY is
// set, the step of a one-step read of the status (a byte at an even address or
// a word; drive 0, a card that has started) is therefore repeated until BSY
// ends, 1,023 times at most (`hcnt`); the answer is the status of the step's
// last clock.  Nothing else is held, and no access answers anything it would
// not have answered before: only later.
//
// The bound at the test speeds (revision 8, session B1, 28 December 2026; only
// in a build with B64_FAST).  1,023 clocks are 12.02 us at 12x and would be 6.56
// us at 22x: the driver's 1,000 reads would cover 6.6 ms in place of 12.3 ms,
// and a card that is busy for longer than that is sooner met.  The bound is a
// time, so the build gives it in clocks of its speed (`HOLD`: 1,364 at 16x,
// 1,705 at 20x, 1,876 at 22x: 12.02 us each) and the counter has the bits for
// it.  Without B64_FAST the text is the one of revision 7, so a 12x build is
// the same circuit as before.
//
// The disk.  Status: $80 while busy and nothing else with it; otherwise $50
// with DRQ ($08), ERR ($01) and DF ($20).  A flag changes in the clock of the
// step that causes it.  IDENTIFY DEVICE's words are made as they are read.
//
// The ring (specification 6, revision 9, session D2, 28 December 2026).  Two
// block RAMs, 2,048 words: eight sectors in a ring.  The host has one port
// (`hp`, the next word), the card's side (b64_sdspi.v, by bytes) the other
// (`cw`, the next sector); `ahead` is the number of whole sectors between them.
// A read: the card's side fetches while the ring has room and the command has
// sectors left, and DRQ is set when the host's next block is all there.  A
// write: DRQ is set when the ring has room for the next block, and a block
// belongs to the card's side when the host has given its last word.  So one
// side moves a block while the other moves the next.  The command state
// machine asks the card's side for one sector at a time (`sd_req`), and for the
// end of a stream.
//
// A write that fails.  The card refuses a sector: the command ends there, status
// $71 (DF, ERR), error $04.  The card takes every sector and its status, read
// when the stream is closed after the command's last block (b64_sdspi.v), says
// that one failed: the same $71 and $04, in the clock in which BSY ends.
//
// RESET (`amiga_rst`): the signature, no command, SET MULTIPLE MODE forgotten.
// A sector that is on its way to or from the card is finished; then the card's
// stream is closed.  A command that comes before that is done waits (BSY).
`default_nettype none
`ifndef CR_ISIDE
`define CR_ISIDE 1
`endif

`ifdef B64_FAST
module b64_ide #(
    parameter integer HOLD = 1023,       // the most clocks a read of the status is held (b64_top.v: 12.02 us at every speed)
    parameter integer RA = 0             // 1: the read stream stays open and the card's side reads ahead (revision 12)
) (
`else
module b64_ide #(
    parameter integer RA = 0
) (
`endif
    input  wire        clk,
    input  wire        amiga_rst,        // the RESET line is low
    input  wire        core_rst,
    // the data port
    input  wire        p_start,
    input  wire [15:0] p_addr,
    input  wire [1:0]  p_size,           // 0 byte, 1 word, 2 long word, 3 three bytes
    input  wire        p_we,
    input  wire [31:0] p_wdata,
    output reg         ld,
    output reg  [31:0] ld_data,
    // the ROM in the SDRAM
    output reg         x_want,
    output wire [13:0] x_addr,           // the long word, inside the ROM's 64 KB
    input  wire        x_beat,
    input  wire [31:0] x_data,
    // the card (b64_sdspi.v)
    input  wire        sd_starting,
    input  wire        sd_present,
    input  wire [31:0] sd_sectors,
    output reg         sd_req,
    output reg  [1:0]  sd_kind,
    output wire [31:0] sd_lba,
    output wire [2:0]  sd_slot,
    input  wire        sd_ack,
    input  wire        sd_err,
    input  wire [1:0]  sd_sess,
    input  wire        cb_we,
    input  wire [11:0] cb_addr,
    input  wire [7:0]  cb_wd,
    output wire [7:0]  cb_rd,
    // debug channel: the last command
    output wire [7:0]  dbg,
    // (for a bench) the card's side has nothing more to do until the host moves
    output wire        rest,
    input  wire [13:1] fault,            // test bench only (tb/ide/README.md); zero in a real build
    input  wire [31:23] fault_q,         // ... the same, for the input registers (23, 24) and for the ROM until the
                                         // first write: 25 it is never shown, 26 a write does not end it, 27 RESET
                                         // does not bring it back; and for the held read of the status: 28 it is
                                         // not held, 29 the hold has no end but BSY's, 30 the answer is the status
                                         // of the step's first clock, 31 every read of the task file is held
    input  wire [3:0]  fault_r           // ... and for the ring: 0 in a read the card's side waits until the host has
                                         // emptied the ring (one buffer, as before revision 9), 1 the same in a
                                         // write, 2 DRQ comes a sector before the block is complete, 3 DRQ comes in
                                         // a write without room for the block
    , input  wire [2:0]  fault_a         // ... and for reading ahead (revision 12): 0 a read counts as the next one
                                         // when the low 16 bits of its address fit, 1 the card's end does not stop
                                         // it, 2 an error while reading ahead is shown to the host
);
    // ------------------------------------------------------------ the data port, behind registers
    // (the names without `p_` are what the board works from: one clock after the port)
    reg         q_start = 1'b0;
    reg  [15:0] q_addr = 16'd0;
    reg  [1:0]  q_size = 2'd0;
    reg         q_we = 1'b0;
    reg  [31:0] q_wdata = 32'd0;
    always @(posedge clk) begin
        q_start <= p_start && (!core_rst || fault_q[24]);
        q_addr <= p_addr; q_size <= p_size; q_we <= p_we; q_wdata <= p_wdata;
    end
    wire        start   = fault_q[23] ? p_start : q_start;
    wire [15:0] d_addr  = fault_q[23] ? p_addr  : q_addr;
    wire [1:0]  d_size  = fault_q[23] ? p_size  : q_size;
    wire        d_we    = fault_q[23] ? p_we    : q_we;
    wire [31:0] d_wdata = fault_q[23] ? p_wdata : q_wdata;

    // ------------------------------------------------------------ the disk's state
    reg  [7:0]  feat = 8'd0, cnt = 8'h01, cnt_p = 8'd0, dev = 8'd0, error = 8'h01, cmd = 8'd0;
    reg  [7:0]  lba0 = 8'h01, lba1 = 8'd0, lba2 = 8'd0, lba0_p = 8'd0, lba1_p = 8'd0, lba2_p = 8'd0;
    reg         bsy = 1'b0, drq = 1'b0, erf = 1'b0, df = 1'b0;
    reg  [2:0]  mult = 3'd0;             // SET MULTIPLE MODE's count: 0, 1, 2 or 4
    reg         cmd_pend = 1'b0;         // a command was written and has not started
    reg         dir_in = 1'b0;           // DRQ: words go to the host
    reg         ident = 1'b0;            // ... and they are IDENTIFY DEVICE's
    reg         more = 1'b0;             // sectors are left after this block
    reg         fin_bsy = 1'b0;          // BSY ends when the card's stream is closed
    reg  [10:0] hp = 11'd0;              // the ring's next word for the host
    reg  [2:0]  bs = 3'd0;               // sectors of the host's block that are not finished
    reg  [16:0] left = 17'd0;            // sectors the host has not moved, this block's included
    reg  [31:0] cur = 32'd0;             // the card's next sector
    reg  [2:0]  blk = 3'd1, nblk = 3'd0; // sectors in a block of this command; in this block
    reg  [2:0]  cw = 3'd0;               // the ring's next sector for the card
    reg  [3:0]  ahead = 4'd0;            // whole sectors in the ring: fetched and not taken (a read), given and not sent (a write)
    reg         cerr = 1'b0;             // the card's side has reported an error in this command
    assign dbg = cmd;

    // the card's size and the geometry made from it (specification 5): cylinders = sectors / 1008, at most 16,383,
    // at least 1, by taking 1008 away until less is left
    reg         geo = 1'b0, geo_run = 1'b0;
    reg  [13:0] cyl = 14'd0;
    reg  [24:0] rem = 25'd0;
    wire        starting = sd_starting || !geo;
    wire        present  = sd_present;
    wire        rem_ge   = rem[24:10] != 15'd0 || rem[9:4] == 6'b111111;       // 1008 or more is left
    wire [31:0] l28      = sd_sectors[31:28] != 4'd0 ? 32'h0FFF_FFFF : sd_sectors;

    // ------------------------------------------------------------ the ring: 2,048 words, the upper and the lower bytes
    // each in a block RAM of their own; the host's port by words, the card's by bytes
    (* no_rw_check *) reg  [7:0]  rh [0:2047];     // (what one port reads from a word the other writes in the same
    (* no_rw_check *) reg  [7:0]  rl [0:2047];     //  clock is not used: `ahead` keeps the two sides apart)
    reg  [15:0] rq;                      // the word at hp
    reg  [15:0] rq2;                     // ... once more for the host: the block RAM's output is slow (5.8 ns)
    reg  [1:0]  dv = 2'd0;               // DRQ one and two clocks ago: rq2 is the word at hp when both are set
    reg  [15:0] cq;                      // the word at the card's place
    reg         c_lo;                    // which half the card reads
    wire        h_wr;                    // the host writes the word at hp
    wire [15:0] h_wd;
    wire        c_wh = cb_we && (cb_addr[0] == fault[1]);            // a sector's first byte is the upper byte of its first word
    wire        c_wl = cb_we && (cb_addr[0] != fault[1]);
    always @(posedge clk) begin
        if (h_wr) rh[hp] <= h_wd[15:8];
        rq[15:8] <= rh[hp];
    end
    always @(posedge clk) begin
        if (h_wr) rl[hp] <= h_wd[7:0];
        rq[7:0] <= rl[hp];
    end
    always @(posedge clk) begin
        if (c_wh) rh[cb_addr[11:1]] <= cb_wd;
        cq[15:8] <= rh[cb_addr[11:1]];
    end
    always @(posedge clk) begin
        if (c_wl) rl[cb_addr[11:1]] <= cb_wd;
        cq[7:0] <= rl[cb_addr[11:1]];
    end
    always @(posedge clk) begin
        rq2 <= rq; dv <= {dv[0], drq};
        c_lo <= cb_addr[0];
    end
    assign cb_rd = c_lo ? cq[7:0] : cq[15:8];

    // IDENTIFY DEVICE's word at hp, as ATA numbers its bits
    reg  [15:0] idv, idq;
    always @(*) begin
        case (hp[7:0])
        8'd0:   idv = 16'h0040;
        8'd1:   idv = {2'b00, cyl};
        8'd3:   idv = 16'd16;
        8'd6:   idv = 16'd63;
        8'd10:  idv = "B6";  8'd11: idv = "4S";  8'd12: idv = "D0";  8'd13: idv = "01";
        8'd23:  idv = "1.";  8'd24: idv = "0 ";
        8'd27:  idv = "Ba";  8'd28: idv = "se";  8'd29: idv = "64";  8'd30: idv = " S";
        8'd31:  idv = "D ";  8'd32: idv = "ca";  8'd33: idv = "rd";
        8'd47:  idv = 16'h8004;
        8'd49:  idv = 16'h0200;
        8'd59:  idv = mult != 3'd0 ? {8'h01, 5'd0, mult} : 16'd0;
        8'd60:  idv = fault[8] ? l28[31:16] : l28[15:0];
        8'd61:  idv = fault[8] ? l28[15:0] : l28[31:16];
        8'd80:  idv = 16'h0040;
        8'd83:  idv = 16'h4400;
        8'd84, 8'd87: idv = 16'h4000;
        8'd86:  idv = 16'h0400;
        8'd100: idv = sd_sectors[15:0];
        8'd101: idv = sd_sectors[31:16];
        default: idv = ((hp[7:0] >= 8'd14 && hp[7:0] <= 8'd19) || hp[7:0] == 8'd25 || hp[7:0] == 8'd26 ||
                        (hp[7:0] >= 8'd34 && hp[7:0] <= 8'd46)) ? "  " : 16'd0;
        endcase
    end
    always @(posedge clk) idq <= {idv[7:0], idv[15:8]};

    // ------------------------------------------------------------ an access, in steps
    localparam [2:0] H_IDLE = 3'd0, H_STEP = 3'd1, H_ROM = 3'd2, H_GAP = 3'd3, H_END = 3'd4, H_GAP2 = 3'd5;
    reg  [2:0]  hs = H_IDLE;
    reg  [15:0] oa;                      // the step's address
    reg         second;                  // the second step of a long word
    reg         rom_all = 1'b1;          // the ROM answers every read: from RESET until the first write to a register
    reg  [31:0] res;
    wire        a_byte = d_size == 2'd0;
    wire        a_raw  = (d_addr[0] && !a_byte) || d_size == 2'd3;
    wire        lo_lane = a_byte && oa[0] && !fault[4];              // a byte at an odd address
    wire        in_tf  = oa[15:12] == 4'h1, in_ch2 = oa[15:12] == 4'h2;
    wire        s_rom  = a_raw || lo_lane || !(in_tf || in_ch2) ||   // this step reads the ROM
                         (rom_all && !d_we && !fault_q[25]);
    wire [2:0]  rn     = oa[11:9];
    wire        drv1   = dev[4] && !fault[6];
    wire [7:0]  status = (bsy || starting) ? {4'h8, fault[12], 3'd0} : {2'b01, df, 1'b1, drq, 2'b00, erf};
    wire [15:0] dword  = ident ? idq : rq2;
    wire        d_ok   = drq && (&dv);
    // what the task file gives
    reg  [15:0] tf;
    always @(*) begin
        if (!present && !starting) tf = 16'hFFFF;
        else if (rn == 3'd6) tf = {dev, 8'hFF};
        else if (drv1) tf = rn == 3'd0 ? 16'h0000 : {rn == 3'd7 ? 8'h01 : rn == 3'd1 ? 8'h04 : 8'h00, 8'hFF};
        else case (rn)
            3'd0: tf = (d_ok && dir_in) ? dword : 16'h0000;
            3'd1: tf = {error, 8'hFF};
            3'd2: tf = {cnt, 8'hFF};
            3'd3: tf = {lba0, 8'hFF};
            3'd4: tf = {lba1, 8'hFF};
            3'd5: tf = {lba2, 8'hFF};
            default: tf = {status, 8'hFF};
        endcase
    end
    wire [15:0] s_word = in_ch2 ? 16'hFFFF : tf;
    wire [15:0] w_word = a_byte ? {d_wdata[7:0], 8'hFF} : (d_size == 2'd2 && !second) ? d_wdata[31:16] : d_wdata[15:0];
    wire        s_reg  = hs == H_STEP && !s_rom && in_tf;             // a step at the task file, in this clock
    // the step of a read of the status is repeated while the disk is busy (looked at only where !s_rom, so a byte
    // at an odd address and the ROM's time are not here; a long word's two steps are never held)
`ifdef B64_FAST
    localparam integer HW = $clog2(HOLD + 1);
    reg  [HW-1:0] hcnt = {HW{1'b0}};     // how often this access's step has been repeated
    wire        s_hold = in_tf && !d_we && ((rn == 3'd7 && d_size != 2'd2) || fault_q[31]) &&
                         present && !starting && !drv1 && bsy && !(hcnt == HOLD[HW-1:0] && !fault_q[29]) && !fault_q[28];
`else
    reg  [9:0]  hcnt = 10'd0;            // how often this access's step has been repeated
    wire        s_hold = in_tf && !d_we && ((rn == 3'd7 && d_size != 2'd2) || fault_q[31]) &&
                         present && !starting && !drv1 && bsy && !(&hcnt && !fault_q[29]) && !fault_q[28];
`endif
    wire        d_step = s_reg && rn == 3'd0 && present && !drv1 && drq && !starting;
    wire        d_rd   = d_step && !d_we && dir_in && d_ok;          // a word leaves the buffer
    wire        d_wrw  = d_step && d_we && !dir_in;                  // a word comes
    wire        d_last = &hp[7:0] && (bs == 3'd1 || (fault[11] && d_wrw));   // the block's last word
    wire        c_wrt  = s_reg && d_we && rn == 3'd7 && present && !starting && !drv1 && !bsy && !drq;
    assign h_wr = d_wrw;
    assign h_wd = w_word;
    assign x_addr = oa[15:2];
    wire [7:0]  x_byte = oa[1:0] == 2'd0 ? x_data[31:24] : oa[1:0] == 2'd1 ? x_data[23:16] :
                         oa[1:0] == 2'd2 ? x_data[15:8] : x_data[7:0];
    wire [15:0] x_word = oa[1] ? x_data[15:0] : x_data[31:16];

    // ------------------------------------------------------------ the command
    localparam [3:0] C_IDLE = 4'd0, C_DEC = 4'd1, C_RW1 = 4'd2, C_RW2 = 4'd3, C_RUN = 4'd4, C_RA = 4'd5,
                     C_CLOSE = 4'd9, C_RSTW = 4'd10, C_CLW = 4'd11;
    // Reading ahead (revision 12, session S4; specification 6).  When the host has taken a read command's last
    // block, the card's stream stays open (C_RA) and the card's side goes on fetching the sectors that follow into
    // the ring, eight at most and never past the card's end.  A read command that begins at the sector after the
    // last one the host took goes on from the ring (`ra_keep`: its decoding leaves the ring, the card's place and
    // the stream as they are).  Every other command, and RESET, first lets a sector that is on its way finish
    // (C_RSTW), then the stream is closed (C_CLOSE) and only then is the command decoded: what the ring held is
    // forgotten, so nothing read ahead can be older than a write.  An error while reading ahead ends the reading
    // ahead and is not shown: the command that wants that sector reads it again.
    localparam  RA_ON = RA != 0;
    reg         ra_keep = 1'b0;          // the command that is being decoded goes on from the ring
    reg         at_end = 1'b0;           // the card's next sector is past its last
    reg         ack_d = 1'b0;            // (at_end is a clock behind the card's place)
    wire        ra_r28 = cmd == 8'h20 || cmd == 8'h21 || (cmd == 8'hC4 && mult != 3'd0);
    wire        ra_r48 = cmd == 8'h24 || (cmd == 8'h29 && mult != 3'd0);
    wire [47:0] ra_l   = ra_r48 ? {lba2_p, lba1_p, lba0_p, lba2, lba1, lba0} : {20'd0, dev[3:0], lba2, lba1, lba0};
    reg  [3:0]  cs = C_IDLE;
    reg         c_wr_n, c_ext, c_ver;    // the read or write command: a write, 48 bits, verify only
    reg         hi_nz;
    reg  [33:0] c_end;
    wire        ra_hit = RA_ON && (ra_r28 || ra_r48) && dev[6] && (fault_a[0] ? ra_l[15:0] == c_end[15:0] : ra_l == {14'd0, c_end});
    wire [47:0] lba48 = c_ext ? {lba2_p, lba1_p, fault[9] ? 8'd0 : lba0_p, lba2, lba1, lba0} : {20'd0, dev[3:0], lba2, lba1, lba0};
    wire [16:0] n_sec = c_ext ? {{cnt_p, cnt} == 16'd0, cnt_p, cnt} : {8'd0, cnt == 8'd0 && !fault[5], cnt[7:1], cnt[0] || (fault[5] && cnt == 8'd0)};
    // sectors in the host's next block.  (T2, revision 11; docs/IDE_SPEC.md 2.1) It is a register: the compare of
    // `left` went on through the ring's sums into the states of the command and was the longest path of the board.
    //   n_aft  what n_now will be when the host has moved this block: from `left - nblk`, in every clock.  `left`,
    //          `nblk` and `blk` stand for at least the 255 accesses of a block before its last word, so n_aft is that
    //          value in the clock of the last word.
    //   n_q    takes n_aft in the clock that takes the block away from `left` (the one write of `left` that can be
    //          followed by a clock of C_RUN), and the compare of `left` in every other clock.  n_now is used in
    //          C_RUN only; every other write of `left` is followed by a clock of another state (C_RW2, C_CLOSE,
    //          C_IDLE, C_RSTW), in which n_q catches up.  A check in simulation is below.
    localparam  NQ = `CR_ISIDE;
    wire [2:0]  n_now_c = left < {14'd0, blk} ? left[2:0] : blk;
    wire [16:0] l_aft = left - {14'd0, nblk};
    reg  [2:0]  n_aft = 3'd0, n_q = 3'd0;
    wire        l_step = (d_rd || d_wrw) && !(fault[2] && second) && d_last && !fault[3];   // `left` loses this block
    always @(posedge clk) begin
        n_aft <= l_aft < {14'd0, blk} ? l_aft[2:0] : blk;
        n_q   <= l_step ? n_aft : n_now_c;
    end
    wire [2:0]  n_now = NQ != 0 ? n_q : n_now_c;
`ifndef SYNTHESIS
    always @(posedge clk) if (cs == C_RUN && n_q !== n_now_c) begin
        $display("b64_ide: the registered count of the next block (%d) is not the compare's (%d) (left %d, blk %d)", n_q, n_now_c, left, blk);
        $stop;
    end
`endif
    wire        run   = cs == C_RUN;
    wire        c_ok  = run && sd_req && sd_ack && !sd_err;           // the card's side has moved a sector
    wire        b_end = run && (d_rd || d_wrw) && d_last && !ident && !fault[3];      // the host has moved a block
    wire [3:0]  a_up  = c_wr_n ? (b_end ? {1'b0, nblk} : 4'd0) : {3'd0, c_ok};
    wire [3:0]  a_dn  = c_wr_n ? {3'd0, c_ok} : (b_end ? {1'b0, nblk} : 4'd0);
    wire        r_rdy = ahead + {3'd0, fault_r[2]} >= {1'b0, n_now};  // (a read) the host's next block is all in the ring
    wire [4:0]  w_sum = {1'b0, ahead} + {2'd0, n_now};
    wire        w_rdy = w_sum <= (fault_r[3] ? 5'd12 : 5'd8);        // (a write) the ring has room for the host's next block
    wire        ra_stop = ahead == 4'd8 || at_end;                    // reading ahead has nothing to do
    assign rest    = !sd_req && (cs == C_RA ? (ra_stop || cerr) :
                                 (!run || cerr || (c_wr_n ? ahead == 4'd0 : RA_ON ? ra_stop : (ahead == 4'd8 || left == {13'd0, ahead}))));
    assign sd_lba  = cur;
    assign sd_slot = cw;

    initial begin ld = 1'b0; x_want = 1'b0; sd_req = 1'b0; sd_kind = 2'd0; end

    always @(posedge clk) begin
        ld <= 1'b0;

        // ---- the geometry, once the card's size is known
        if (!sd_starting && !geo) begin
            geo_run <= 1'b1;
            if (!geo_run) rem <= sd_sectors[24:0];
            else if (!present) geo <= 1'b1;
            else if (sd_sectors[31:25] != 7'd0) begin cyl <= 14'd16383; geo <= 1'b1; end
            else if (rem_ge && cyl != 14'd16383) begin cyl <= cyl + 14'd1; rem <= rem - 25'd1008; end
            else begin
                geo <= 1'b1;
                if (cyl == 14'd0) cyl <= 14'd1;
            end
        end

        at_end <= cur == sd_sectors && !fault_a[1];
        ack_d  <= sd_req && sd_ack;

        // ---- the command's state machine
        case (cs)
        C_IDLE: if (cmd_pend && !(ident && drq)) begin cmd_pend <= 1'b0; cs <= C_DEC; end
        C_DEC: begin
            ra_take;
            c_wr_n <= 1'b0; c_ext <= 1'b0; c_ver <= 1'b0; blk <= 3'd1; cs <= C_RW1;
            case (cmd)
            8'hEC: begin ident <= 1'b1; dir_in <= 1'b1; more <= 1'b0; left <= 17'd0; nblk <= 3'd0; hp <= 11'd0; bs <= 3'd1;
                         bsy <= 1'b0; drq <= 1'b1; cs <= C_IDLE; end
            8'hC6: begin
                if (cnt == 8'd0 || cnt == 8'd1 || cnt == 8'd2 || cnt == 8'd4) begin mult <= cnt[2:0]; good; end
                else abort;
            end
            8'h20, 8'h21: ;
            8'h30, 8'h31: c_wr_n <= 1'b1;
            8'hC4: blk <= fault[7] ? {2'd0, mult != 3'd0} : mult;
            8'hC5: begin c_wr_n <= 1'b1; blk <= mult; end
            8'h24: c_ext <= 1'b1;
            8'h34: begin c_ext <= 1'b1; c_wr_n <= 1'b1; end
            8'h29: begin c_ext <= 1'b1; blk <= mult; end
            8'h39: begin c_ext <= 1'b1; c_wr_n <= 1'b1; blk <= mult; end
            8'h40, 8'h41: c_ver <= 1'b1;
            8'h42: begin c_ver <= 1'b1; c_ext <= 1'b1; end
            8'hEF: if (feat == 8'h03 && (cnt <= 8'h01 || (cnt >= 8'h08 && cnt <= 8'h0C))) good; else abort;
            8'hE5: begin cnt <= 8'hFF; good; end
            8'h90: begin signature; good; end
            8'h10, 8'h70, 8'h91, 8'hE0, 8'hE1, 8'hE2, 8'hE3, 8'hE6, 8'hE7, 8'hEA: good;
            default: abort;
            endcase
        end
        // a read, a write or a verify: the range, once
        C_RW1: begin
            hi_nz <= lba48[47:33] != 15'd0;
            c_end <= {1'b0, lba48[32:0]} + {17'd0, n_sec};
            left <= n_sec;
            if (ra_keep) ra_take;
            else begin cur <= lba48[31:0]; hp <= 11'd0; cw <= 3'd0; ahead <= 4'd0; cerr <= 1'b0; end
`ifndef SYNTHESIS
            if (!ra_keep && (sd_sess != 2'd0 || sd_req)) begin $display("b64_ide: a command begins and the card's stream is open"); $stop; end
`endif
            if (!dev[6] || blk == 3'd0) begin abort; if (ra_keep) cs <= C_RSTW; end else cs <= C_RW2;
        end
        C_RW2: begin
            ra_take; ra_keep <= 1'b0;
            if (hi_nz || c_end > {2'b00, sd_sectors} + {33'd0, fault[10]}) begin
                bsy <= 1'b0; erf <= 1'b1; error <= 8'h10; cs <= ra_keep ? C_RSTW : C_IDLE;
            end else if (c_ver) good;
            else cs <= C_RUN;
        end
        // the command runs: the card's side and the host each move their sectors through the ring
        C_RUN: begin
            ahead <= ahead + a_up - a_dn;
            // the card's side: a sector at a time
            if (sd_req) begin
                if (sd_ack) begin
                    sd_req <= 1'b0;
                    if (sd_err) cerr <= 1'b1;
                    else begin cw <= cw + 3'd1; cur <= cur + 32'd1; end
                end
            end else if (!cerr) begin
                if (!c_wr_n) begin
                    if (ahead != 4'd8 && (RA_ON ? (!at_end && !ack_d) : left != {13'd0, ahead}) && !(fault_r[0] && (drq || r_rdy))) begin sd_req <= 1'b1; sd_kind <= 2'd0; end
                end else if (ahead != 4'd0) begin sd_req <= 1'b1; sd_kind <= 2'd1; end
            end
            // the host: its next block, the command's end, or the card's error
            if (!c_wr_n) begin
                if (drq) ;
                else if (left == 17'd0) cs <= (RA_ON && !cerr) ? C_RA : C_CLOSE;
                else if (r_rdy) begin
                    bsy <= 1'b0; drq <= 1'b1; dir_in <= 1'b1; ident <= 1'b0; nblk <= n_now; bs <= n_now; more <= left != {14'd0, n_now};
                end else if (cerr && !sd_req) begin
                    bsy <= 1'b0; erf <= 1'b1; error <= 8'h40; left <= 17'd0; cs <= C_CLOSE;
                end
            end else begin
                if (cerr) begin                                      // a sector the card did not take: the command ends here
                    if (!sd_req) begin bsy <= 1'b1; drq <= 1'b0; erf <= 1'b1; df <= 1'b1; error <= 8'h04; fin_bsy <= 1'b1; cs <= C_CLOSE; end
                end else if (drq) ;
                else if (left == 17'd0) begin
                    if (ahead == 4'd0 && !sd_req) begin fin_bsy <= 1'b1; cs <= C_CLOSE; end       // BSY until the card has it all
                end else if (w_rdy && !(fault_r[1] && (ahead != 4'd0 || sd_req))) begin
                    bsy <= 1'b0; drq <= 1'b1; dir_in <= 1'b0; ident <= 1'b0; nblk <= n_now; bs <= n_now;
                end
            end
        end
        // the read command is over and its stream stays open: the card's side reads ahead until a command comes
        C_RA: begin
            ra_take;
            if (cerr) begin
                if (!sd_req) cs <= C_CLOSE;
                if (fault_a[2]) begin erf <= 1'b1; error <= 8'h40; end
            end else if (cmd_pend) begin
                if (ra_hit) begin cmd_pend <= 1'b0; ra_keep <= 1'b1; cs <= C_DEC; end
                else cs <= C_RSTW;
            end else if (!sd_req && !ra_stop && !ack_d) begin sd_req <= 1'b1; sd_kind <= 2'd0; end
        end
        // the card's stream is closed (in the background, but for the end of a write)
        C_CLOSE: begin
            if (sd_sess == 2'd0) begin
                if (fin_bsy) begin bsy <= 1'b0; fin_bsy <= 1'b0; end
                cs <= C_IDLE;
            end else begin sd_req <= 1'b1; sd_kind <= 2'd2; cs <= C_CLW; end
        end
        // (the card's status after a write, read when its stream is closed: a write that failed there ends the
        // command as a write the card refused does, DF and ERR, while BSY is still set.  Not after RESET and
        // not for a command that has ended with its error already: fin_bsy is clear then)
        C_CLW: if (sd_ack) begin
            sd_req <= 1'b0; cs <= C_CLOSE;
            if (sd_err && fin_bsy) begin erf <= 1'b1; df <= 1'b1; error <= 8'h04; end
        end
        // after RESET: a sector on its way is finished first
        C_RSTW: if (sd_ack || !sd_req) begin sd_req <= 1'b0; cs <= C_CLOSE; end
        default: cs <= C_IDLE;
        endcase

        // ---- an access
        case (hs)
        H_IDLE: begin
`ifdef B64_FAST
            hcnt <= {HW{1'b0}};
`else
            hcnt <= 10'd0;
`endif
            if (start) begin oa <= {d_addr[15:1], d_addr[0] && (d_size == 2'd0)}; second <= 1'b0; hs <= H_STEP; end
        end
        H_STEP: begin
            if (s_rom) begin
                if (d_we) hs <= H_GAP;
                else begin x_want <= 1'b1; hs <= H_ROM; end
            end else begin
`ifdef B64_FAST
                if (s_hold) hcnt <= hcnt + 1'b1;                     // the status, and the disk is busy: this step once more
`else
                if (s_hold) hcnt <= hcnt + 10'd1;                    // the status, and the disk is busy: this step once more
`endif
                else hs <= H_GAP;
                if (d_we && !fault_q[26]) rom_all <= 1'b0;           // a write to a register of either channel: the registers from now on
`ifdef B64_FAST
                if (!(fault_q[30] && |hcnt))
`else
                if (!(fault_q[30] && hcnt != 10'd0))
`endif
                    res <= a_byte ? {24'd0, s_word[15:8]} : {res[15:0], (fault[2] && second) ? res[15:0] : s_word};
                // the data register: a word leaves or comes; the last one ends DRQ
                if ((d_rd || d_wrw) && !(fault[2] && second)) begin
                    hp <= hp + 11'd1;
                    if (&hp[7:0]) bs <= bs - 3'd1;
                    if (d_last && !fault[3]) begin
                        drq <= 1'b0; left <= left - {14'd0, nblk};
                        if (more || d_wrw) bsy <= 1'b1;
                    end
                end
                // the other registers
                if (s_reg && d_we) case (rn)
                    3'd1: feat <= w_word[15:8];
                    3'd2: begin cnt_p <= cnt; cnt <= w_word[15:8]; end
                    3'd3: begin lba0_p <= lba0; lba0 <= w_word[15:8]; end
                    3'd4: begin lba1_p <= lba1; lba1 <= w_word[15:8]; end
                    3'd5: begin lba2_p <= lba2; lba2 <= w_word[15:8]; end
                    3'd6: dev <= w_word[15:8];
                    default: ;
                endcase
                if (c_wrt) begin cmd <= w_word[15:8]; cmd_pend <= 1'b1; bsy <= 1'b1; erf <= 1'b0; df <= 1'b0; error <= 8'd0; end
            end
        end
        H_ROM: if (x_beat) begin
            x_want <= 1'b0; hs <= H_GAP;
            res <= a_raw ? x_data : a_byte ? {24'd0, x_byte} : {res[15:0], x_word};
        end
        // (two clocks between two steps: the buffer's next word comes out of the block RAM, then into rq2)
        H_GAP: begin
            if (d_size == 2'd2 && !a_raw && !second) begin second <= 1'b1; oa <= oa + 16'd2; hs <= H_GAP2; end
            else hs <= H_END;
        end
        H_GAP2: hs <= H_STEP;
        H_END: begin ld <= 1'b1; ld_data <= res; hs <= H_IDLE; end
        default: hs <= H_IDLE;
        endcase
        if (core_rst) begin hs <= H_IDLE; x_want <= 1'b0; ld <= 1'b0; end

        if (amiga_rst) begin
            signature;
            bsy <= 1'b0; drq <= 1'b0; erf <= 1'b0; df <= 1'b0; mult <= 3'd0; cmd_pend <= 1'b0; fin_bsy <= 1'b0; ident <= 1'b0;
            more <= 1'b0; left <= 17'd0; ahead <= 4'd0; cerr <= 1'b0; ra_keep <= 1'b0;
            if (!fault_q[27]) rom_all <= 1'b1;
            if (fault[13]) begin cs <= C_IDLE; sd_req <= 1'b0; end
            else if (cs != C_IDLE && cs != C_CLOSE && cs != C_CLW && cs != C_RSTW) cs <= C_RSTW;
        end
    end

    task signature; begin
        error <= 8'h01; cnt <= 8'h01; lba0 <= 8'h01; lba1 <= 8'd0; lba2 <= 8'd0; dev <= 8'd0;
        cnt_p <= 8'd0; lba0_p <= 8'd0; lba1_p <= 8'd0; lba2_p <= 8'd0; feat <= 8'd0;
    end endtask
    task good; begin bsy <= 1'b0; cs <= C_IDLE; end endtask
    // a sector that was asked for while reading ahead arrives
    task ra_take; begin
        if (sd_req && sd_ack) begin
            sd_req <= 1'b0;
            if (sd_err) cerr <= 1'b1;
            else begin cw <= cw + 3'd1; cur <= cur + 32'd1; ahead <= ahead + 4'd1; end
        end
    end endtask
    task abort; begin
        bsy <= 1'b0; erf <= 1'b1; error <= 8'h04; cs <= C_IDLE;
    end endtask
`ifdef TB_EQV
`include "b64_ide_eqv.vh"         // (T2; tb/eqv/gen.py) revision 10's module beside this one, every output compared in every clock
`endif
endmodule
`ifdef TB_EQV
`include "b64_ide_old.v"
`endif
`default_nettype wire
