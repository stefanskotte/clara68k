// b64_dcache: the data cache, and the data port's way to the SDRAM.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md section 13 and docs/ADAPTER_ARCH.md section 6.
//
// Direct mapped, 1,024 lines of 16 bytes, over the SDRAM's own addresses (`la`
// is a long word's address in the SDRAM, byte address bits 24-2; a line is
// la[22:2], its index la[11:2], its tag la[22:12]).  The data is four memories
// of 4,096 bytes, one per byte of a long word, so that bytes can be written
// separately; the tags are one memory of 1,024 x 12 (valid and tag).
//
// RULE (docs/ADAPTER_ARCH.md 5.1 and 9.4): a block RAM's output goes into a
// register and nowhere else.  The data memories' output goes to `dc_qr`, the
// tag memory's to `dt_qr`; everything else starts from those registers.
//
// b64_ports.v says `start` while an access to the SDRAM waits at the data
// port; this module takes it when it can and says `ack_nx` one clock before
// the core's acknowledge.  Read data is either `rot` (the memory's register,
// its bytes turned so that the access's last byte is at the right end; the
// core ignores the bytes above the access's size) with `rsel`, or `ld_data`
// with `ld`, which b64_ports.v puts into its own data register.
//
// Reads (clocks counted from the core's request to its acknowledge):
//  - The line is among the recent ones (a table of 16, below): 3 clocks.
//    Request; the comparison, while the memory's output goes into its
//    register; acknowledge.
//  - Else the tag memory decides (its output is registered, then compared
//    into a register): 5 clocks for a hit.
//  - Else the line is read from the SDRAM in one burst that starts at the long
//    word wanted, which goes to the core at once; the port takes nothing new
//    until the burst is complete and the tag is written.
//  - An access over two long words (A8): the memories are addressed with the
//    first long word in the request's clock and with the second in the next, so
//    both tags and both long words come one clock apart out of one pass: 5
//    clocks if both are in one line, 6 if they are in two.  The tag memory
//    decides, not the recent lines.  If a line is missing it is filled, and the
//    pass starts again from the first long word (the two lines have different
//    indexes, so the second fill cannot remove the first line).
//
// Writes go into the SDRAM controller's write buffer in the clock of the
// request and are acknowledged in the next (one clock more for the second
// long word of a write over two).  Each long word written is an "operation"
// that passes three stages behind the request:
//    stage 1  the tag memory's output for its line arrives
//    stage 2  that tag, registered, is compared with the operation's
//    stage 3  if the line is in the cache, the bytes are written into it
// A write to a line that is not in the cache does not load it.  The
// instruction cache follows the same three stages to drop a line that is
// written (b64_icache.v).
//
// Pending writes and reads.  The memory's register shows a long word two
// clocks after its address, so a read decided in stage 4 or 5 of a write to
// the same long word would still see the old bytes.  A read therefore waits
// while a write is in stages 1 to 3, and while one in stage 4 or 5 has the
// same six low bits of the long word's address (the pending-write comparator).
// A read over two long words waits for every write in stages 1 to 4, whatever
// its address; its pass then starts again (S_XW), because the memories are
// already addressed with the second long word.  (Stage 5 is safe for both: that
// write was in the memory before the clock in which the first read was made.)  The
// core leaves a clock between two accesses, so in practice only a read of the
// long word just written waits.
//
// Why the cache cannot be stale: the SDRAM is written only through this
// module, every write that hits updates the line, a line is read from the
// SDRAM only when every write before it is in the memory (b64_sdram.v starts a
// read only when the write buffer is empty), and no write is taken while a
// line is being read.  A reset clears all tags (1,024 clocks; nothing is taken
// meanwhile), because a reset can cut a line fill short.
`default_nettype none

// one byte of the data cache: 4,096 x 8
module b64_ram8 (
    input  wire        clk,
    input  wire [11:0] ra,
    output reg  [7:0]  q,
    input  wire        we,
    input  wire [11:0] wa,
    input  wire [7:0]  d
);
    reg [7:0] mem [0:4095];
    always @(posedge clk) begin
        q <= mem[ra];
        if (we) mem[wa] <= d;
    end
endmodule

module b64_dcache (
    input  wire        clk,
    input  wire        rst,
    // the core's data port, as the core drives it
    input  wire [31:0] d_addr,
    input  wire [1:0]  d_size,
    input  wire        d_we,
    input  wire [31:0] d_wdata,
    input  wire [22:0] d_sda,            // the decoder's long word address in the SDRAM
    input  wire        start,            // an access to the SDRAM waits at the data port
`ifdef B64_MMU
    // the 68030 timing trial (docs/TRIAL_68030.md): the recent lines are kept by the core's own (logical) address
    input  wire        map_chg,          // the map of addresses changes: the recent lines are emptied
    input  wire        lany,             // an access of the core waits whose address is logical: the recent lines or nothing
    input  wire [31:8] c_hi,             // the core's address
    input  wire [2:0]  k_fc,             // ... and the function code that belongs to the key
    input  wire        x_ok, x_wok,      // the access may join the recent lines; and may be written through them
    output reg         lmiss,            // one clock: the recent lines did not answer the logical access
`endif
    input  wire        any,              // (A9) an access waits there, wherever it goes: `start` without the address decoder
    output wire        ack_nx,           // acknowledge it in the next clock: an access taken earlier ...
    output wire        wr_ok,            // ... or a write (`start` with d_we) in this very clock, if there is one (A9)
    output reg         rsel,             // (in the clock of the acknowledge) the data is `rot`
    output wire [31:0] rot,
    output wire        ld,               // (with ack_nx) the data is ld_data
    output wire [31:0] ld_data,
    // the SDRAM controller's write buffer
    output reg         wb_push,
    output reg  [58:0] wb_din,
    input  wire        wb_room,
    // the read channel (b64_ports.v shares it between the two caches)
    output wire        rd_want,
    output wire [22:0] rd_addr,
    input  wire        rd_go,
    input  wire        rd_beat,
    input  wire        rd_done,
    input  wire [1:0]  rd_idx,
    input  wire [31:0] rd_data,
    // for the instruction cache: the tag read address and the write operations' stages
    output wire [9:0]  sn_ra,
    output wire        s1_v,
    output wire [20:0] s1_la,
    output reg         s2_v,
    output wire [20:0] s2_la,
    output reg         s3_v,
    output wire [20:0] s3_la,
    output wire        busy,             // a write is in stages 1 to 3, or the port is at work
    // test bench: events, and rules that can be taken away
    output wire        ev_fast, ev_hit, ev_fill, ev_upd,
    input  wire [4:0]  fault             // [0] reads do not wait for pending writes; [1] writes do not update the cache;
                                         // [2] a line fill leaves the line it replaces among the recent ones;
                                         // [3] the second line's tag is not looked at; [4] a read over two long words
                                         // does not wait for pending writes
);
    localparam [3:0] S_IDLE = 4'd0, S_WR2 = 4'd1, S_CHK = 4'd2, S_T1 = 4'd3, S_T2 = 4'd4, S_T3 = 4'd5, S_XW = 4'd6,
                     S_FW = 4'd7, S_FILL = 4'd8, S_FT = 4'd9;
    reg  [3:0]  st = S_IDLE;
    reg         flushing = 1'b1;
    reg  [9:0]  fl_cnt = 10'd0;
    initial begin wb_push = 1'b0; rsel = 1'b0; s2_v = 1'b0; s3_v = 1'b0; end

    // ---- the bytes of the access in its long word(s)
    wire [1:0]  d_nb1   = (d_size == 2'd0) ? 2'd0 : (d_size == 2'd1) ? 2'd1 : (d_size == 2'd3) ? 2'd2 : 2'd3;
    wire [2:0]  d_end   = {1'b0, d_addr[1:0]} + {1'b0, d_nb1};        // offset of the last byte, 0 to 6
    wire        d_cross = (d_size == 2'd2 && d_addr[1:0] != 2'd0) || (d_size == 2'd1 && d_addr[1:0] == 2'd3) ||
                          (d_size == 2'd3 && d_addr[1]);                 // = d_end[2], without the adder
    wire [31:0] d_wl    = (d_size == 2'd0) ? {d_wdata[7:0], 24'd0} : (d_size == 2'd1) ? {d_wdata[15:0], 16'd0} :
                          (d_size == 2'd3) ? {d_wdata[23:0], 8'd0} : d_wdata;
    wire [63:0] d_w64   = {d_wl, 32'd0} >> {d_addr[1:0], 3'b000};
    wire [3:0]  d_bm    = (d_size == 2'd0) ? 4'b1000 : (d_size == 2'd1) ? 4'b1100 : (d_size == 2'd3) ? 4'b1110 : 4'b1111;
    wire [7:0]  d_be8   = {d_bm, 4'b0000} >> d_addr[1:0];

    // ---- the access in progress
    reg  [22:0] sda0, sda1;               // its long word, and the next one
    reg  [2:0]  end_q;
    reg         cross_q, xl_q;            // over two long words; and those in two lines
    reg         pass2;                    // the second line of the two is being compared or filled
    reg         acked;
    reg         ours;                     // the access is to the SDRAM (valid in the clock after the request)
    reg         again;                    // (for the events only) the pass after a fill
    reg  [11:0] lw1;                      // the second long word's place in the cache
    reg  [3:0]  be1_q;                    // the second operation of a write over two long words
    reg  [31:0] w1_q;
    reg  [31:0] xa;                       // the first long word of a read over two
    wire [22:0] cur     = pass2 ? sda1 : sda0;

    // ---- the memories
    // They are addressed with the second long word of an access over two in the clock after the request
    // (S_WR2, S_CHK) and in S_T1.  This comes from registers only: the decision to take the access,
    // which comes through the address decoder, is not in it.
    wire        sec     = cross_q && (st == S_WR2 || st == S_CHK || st == S_T1);
    wire [11:0] dc_ra   = sec ? lw1 : d_addr[13:2];
    wire [9:0]  dt_ra   = sec ? lw1[11:2] : d_addr[13:4];
    assign sn_ra = dt_ra;
    wire [31:0] dc_q;
    reg  [31:0] dc_qr;
    reg  [3:0]  dc_we;
    reg  [11:0] dc_wa;
    reg  [31:0] dc_wd;
    genvar g;
    generate for (g = 0; g < 4; g = g + 1) begin : lane
        b64_ram8 u (.clk(clk), .ra(dc_ra), .q(dc_q[8*g +: 8]), .we(dc_we[g]), .wa(dc_wa), .d(dc_wd[8*g +: 8]));
    end endgenerate
    reg  [11:0] dt_mem [0:1023];
    reg  [11:0] dt_q, dt_qr;
    reg         dt_we;
    reg  [9:0]  dt_wa;
    reg  [11:0] dt_wd;
    always @(posedge clk) begin
        dt_q <= dt_mem[dt_ra];
        if (dt_we) dt_mem[dt_wa] <= dt_wd;
        dt_qr <= dt_q;
        dc_qr <= dc_q;
    end

    // ---- the write operations' stages: stage 1 is the write buffer's input register
    reg  [22:0] s2_a;
    reg  [3:0]  s2_be;
    reg  [31:0] s2_d;
    reg  [11:0] s3_a;
    reg  [3:0]  s3_be;
    reg  [31:0] s3_d;
    reg         s4_v = 1'b0, s5_v = 1'b0;
    reg  [5:0]  s4_l, s5_l;
    reg         wm;                       // (stage 3) the operation's line is in the cache
    assign s1_v  = wb_push;
    assign s1_la = wb_din[58:38];
    assign s2_la = s2_a[22:2];
    assign s3_la = {11'd0, s3_a[11:2]};
    always @(posedge clk) begin
        s2_v <= wb_push & ~rst; s2_a <= wb_din[58:36]; s2_be <= wb_din[35:32]; s2_d <= wb_din[31:0];
        s3_v <= s2_v & ~rst;    s3_a <= s2_a[11:0];    s3_be <= s2_be;         s3_d <= s2_d;
        s4_v <= s3_v & ~rst;    s4_l <= s3_a[5:0];
        s5_v <= s4_v & ~rst;    s5_l <= s4_l;
        wm   <= dt_qr == {1'b1, s2_a[22:12]};
    end
    wire        upd = s3_v && wm && !fault[1];

    // ---- the recent lines (A8): a table of 16 lines, in distributed RAM, addressed by the low bits of
    // the line.  It is read in the request's clock straight from the core's address register (those bits
    // are the same in the SDRAM), into a register; so one compare is left for the next clock, however
    // many lines there are.  An entry says "this line is in the cache".  A line can leave the cache only
    // when a fill puts another one with the same index there, which has the same entry: the fill's own
    // line overwrites it.
    localparam RB = 4;
`ifdef B64_MMU
    // (trial) An entry: may be written through, the function code, the core's address bits 31-8, the line in the
    // SDRAM (for a write).  The valid bits are flip-flops, so that a change of the map empties them in one clock.
    reg  [44:0] rl_mem [0:(1<<RB)-1];
    reg  [44:0] rl_q;
    reg  [15:0] rl_v = 16'd0;
    reg         rl_vq, lq, weq;
    reg  [23:0] la_q;
    reg  [2:0]  fc_q;
    reg         rl_we;
    reg  [RB-1:0] rl_wa;
    reg  [44:0] rl_wd;
    wire [20:0] hl      = (st == S_T2) ? sda0[22:2] : cur[22:2];
    wire [44:0] rl_rd = rl_mem[d_addr[3+RB:4]];
    always @(posedge clk) if (rl_we) rl_mem[rl_wa] <= rl_wd;
    wire        rhit = rl_vq && rl_q[43:17] == {fc_q, la_q};
    wire        lw_no = lq && weq && !(rl_q[44] && wb_room);     // a logical write that the entry cannot take
    initial lmiss = 1'b0;
`else
    reg  [21-RB:0] rl_mem [0:(1<<RB)-1];  // valid, and the line's other bits
    reg  [21-RB:0] rl_q;
    reg         rl_we;
    reg  [RB-1:0] rl_wa;
    reg  [21-RB:0] rl_wd;
    wire [20:0] hl      = (st == S_T2) ? sda0[22:2] : cur[22:2];
    wire [21-RB:0] rl_rd = rl_mem[d_addr[3+RB:4]];
    always @(posedge clk) if (rl_we) rl_mem[rl_wa] <= rl_wd;
    wire        rhit = rl_q == {1'b1, sda0[22:2+RB]};
`endif
    reg         dt_mr;                    // the registered tag is the line's
    always @(posedge clk) dt_mr <= dt_qr == {1'b1, cur[22:12]};

    // ---- a read must not be decided on bytes that a pending write is about to change
    wire        wr123   = wb_push || s2_v || s3_v;
    wire        conf    = !fault[0] && (wr123 || (s4_v && s4_l == sda0[5:0]) || (s5_v && s5_l == sda0[5:0]));
    wire        conf_x  = !fault[0] && !fault[4] && (wr123 || s4_v);      // (a read over two long words)

    wire        can     = st == S_IDLE && !flushing;
    wire        take_w  = start && d_we && can && wb_room;
`ifdef B64_MMU
    wire        chk_hit = st == S_CHK && ours && !conf && rhit && !cross_q && !lw_no;
`else
    wire        chk_hit = st == S_CHK && ours && !conf && rhit && !cross_q;
`endif
    // a read over two long words is complete: the first one is in `xa`, the second in the memory's register
    wire        x_hit   = (st == S_T2 && dt_mr && cross_q && !xl_q) || (st == S_T3 && (dt_mr || fault[3]));
    wire        fill1   = st == S_FILL && rd_beat && !cross_q && !acked;   // the long word wanted comes first
    assign wr_ok   = can && wb_room && !d_cross;
    assign ack_nx  = (st == S_WR2 && ours) || chk_hit || (st == S_T2 && dt_mr && !cross_q) ||
                     fill1 || x_hit;
    assign ld      = fill1 || (st == S_T2 && cross_q) || st == S_T3;      // (more often than needed: only
                                                                          // the acknowledge makes it count)
    wire [63:0] r64 = cross_q ? {xa, dc_qr} : {rd_data, 32'd0};
    assign ld_data = r64 >> {~end_q, 3'b000};
    assign rot     = (end_q[1:0] == 2'd3) ? dc_qr :
                     (end_q[1:0] == 2'd2) ? {dc_qr[7:0],  dc_qr[31:8]}  :
                     (end_q[1:0] == 2'd1) ? {dc_qr[15:0], dc_qr[31:16]} : {dc_qr[23:0], dc_qr[31:24]};
    assign rd_want = st == S_FW;
    assign rd_addr = cur;
    assign busy    = st != S_IDLE || wb_push || s2_v || s3_v || flushing;
    assign ev_fast = chk_hit;
    assign ev_hit  = st == S_T2 && dt_mr && !again;
    assign ev_fill = st == S_FW && rd_go;
    assign ev_upd  = upd;

    // the memories' write ports: a line fill's long word, or a write operation's bytes; the tags:
    // the line just filled, or the clearing after a reset
    always @(*) begin
        if (st == S_FILL && rd_beat) begin dc_we = 4'b1111; dc_wa = {cur[11:2], rd_idx}; dc_wd = rd_data; end
        else begin dc_we = upd ? s3_be : 4'b0000; dc_wa = s3_a; dc_wd = s3_d; end
        if (flushing) begin dt_we = 1'b1; dt_wa = fl_cnt; dt_wd = 12'd0; end
        else begin dt_we = st == S_FT; dt_wa = cur[11:2]; dt_wd = {1'b1, cur[22:12]}; end
        // the recent lines: the line of an ordinary hit, or the line just filled
        // (in S_T2 `cur` may be the second line already; the hit is the first one's)
`ifdef B64_MMU
        rl_we = (((st == S_T2 || st == S_T3) && dt_mr) || (st == S_FT && !fault[2])) && x_ok;
        rl_wa = hl[RB-1:0];
        // (the second line of an access over two is the next one: its key is the next address if the lines'
        // low bits wrap)
        rl_wd = {x_wok, fc_q, (st != S_T2 && pass2 && hl[RB-1:0] == {RB{1'b0}}) ? la_q + 24'd1 : la_q, hl[20:RB]};
`else
        rl_we = flushing || ((st == S_T2 || st == S_T3) && dt_mr) || (st == S_FT && !fault[2]);
        rl_wa = flushing ? fl_cnt[RB-1:0] : hl[RB-1:0];
        rl_wd = {!flushing, hl[20:RB]};
`endif
    end

    always @(posedge clk) begin
        wb_push <= 1'b0;
`ifdef B64_MMU
        lmiss <= 1'b0;
        // the valid bits of the recent lines: the line of a hit or of a fill, if it may join; a fill that may not
        // takes the entry of the line it replaces away
        if (rl_we) rl_v[rl_wa] <= 1'b1;
        else if (st == S_FT && !fault[2]) rl_v[hl[RB-1:0]] <= 1'b0;
        if (map_chg || flushing) rl_v <= 16'd0;
`endif
        rsel <= chk_hit || (st == S_T2 && dt_mr && !cross_q);
        sda1 <= sda0 + 23'd1;
        if (flushing) begin fl_cnt <= fl_cnt + 10'd1; if (&fl_cnt) flushing <= 1'b0; end

        case (st)
        // (A7) The registers of the access are loaded in every idle clock, whether an access is taken or
        // not: nothing looks at them before the state has changed (wb_din: before wb_push is high).  So
        // the decision to take it, which comes through the address decoder, does not go to the enables
        // of some 150 flip-flops.  (end_q is still the old one in the clock of the acknowledge.)
        S_IDLE: begin
            wb_din <= {d_sda, d_be8[7:4], d_w64[63:32]};
            sda0 <= d_sda; be1_q <= d_be8[3:0]; w1_q <= d_w64[31:0]; lw1 <= d_addr[13:2] + 12'd1;
            end_q <= d_end; cross_q <= d_cross; xl_q <= d_cross && d_addr[3:2] == 2'b11;
            pass2 <= 1'b0; acked <= 1'b0; again <= 1'b0; rl_q <= rl_rd;
`ifdef B64_MMU
            rl_vq <= rl_v[d_addr[3+RB:4]]; la_q <= c_hi; fc_q <= k_fc; lq <= lany; weq <= d_we;
`endif
            if (take_w) wb_push <= 1'b1;
            // (A9) The state goes on for every access, and `ours` says in the next clock whether it is one
            // for this module; if not, the state comes back with nothing done.  So the address decoder is
            // not in front of the state either.  (No access is over in less than two clocks, so the
            // next one finds the state idle again.)
`ifdef B64_MMU
            ours <= start || lany;
            if (any && !flushing) begin
                if (!d_we || lany) st <= S_CHK;
                else if (wb_room && d_cross) st <= S_WR2;
            end
`else
            ours <= start;
            if (any && !flushing) begin
                if (!d_we) st <= S_CHK;
                else if (wb_room && d_cross) st <= S_WR2;
            end
`endif
        end
        S_WR2: begin                                             // the second long word of a write
            wb_push <= ours; wb_din <= {sda0 + 23'd1, be1_q, w1_q};
            st <= S_IDLE;
        end

        // every input of this choice is a register
        S_CHK:
            if (!ours) st <= S_IDLE;
`ifdef B64_MMU
            // (trial) a logical access: a recent line answers it (a write goes into the write buffer with the
            // entry's line), or the MMU is told
            else if (lq) begin
                if (chk_hit) begin
                    if (weq) begin wb_push <= 1'b1; wb_din[58:42] <= rl_q[16:0]; end
                end else lmiss <= 1'b1;
                st <= S_IDLE;
            end
`endif
            else if (cross_q) begin                                   // (the memories read the second long word now)
                st <= conf_x ? S_XW : S_T1;
            end else if (!conf) st <= rhit ? S_IDLE : S_T1;      // (a recent line: acknowledged with `rot`)
        // the pass of a read over two long words starts (again): the memories read the first one
        S_XW: if (!wr123 || fault[0]) st <= S_CHK;
        S_T1: begin                                              // the registered tag is compared in this clock
            xa <= dc_qr;                                         // (over two: the first long word, then the second tag)
            pass2 <= xl_q; st <= S_T2;
        end
        S_T2:
            if (!dt_mr) begin pass2 <= 1'b0; st <= S_FW; end
            else if (xl_q) st <= S_T3;
            else st <= S_IDLE;                                   // acknowledged with `rot`, or over two with ld_data
        S_T3: st <= (dt_mr || fault[3]) ? S_IDLE : S_FW;         // acknowledged with ld_data; or the second line's fill

        // a line fill: 4 long words, the one wanted first
        S_FW: if (rd_go) st <= S_FILL;
        S_FILL: begin
            if (rd_beat) acked <= 1'b1;
            if (rd_done) st <= S_FT;
        end
        S_FT: begin                                              // the tag is written in this clock
            pass2 <= 1'b0; again <= 1'b1;
            st <= cross_q ? S_XW : S_IDLE;
        end
        default: st <= S_IDLE;
        endcase

        if (rst) begin
            st <= S_IDLE; wb_push <= 1'b0; flushing <= 1'b1; fl_cnt <= 10'd0; rsel <= 1'b0;
`ifdef B64_MMU
            lmiss <= 1'b0; rl_v <= 16'd0;
`endif
        end
    end
endmodule
`default_nettype wire
