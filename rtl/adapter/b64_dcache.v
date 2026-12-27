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
// The cache switch (C1; docs/ADAPTER_SPEC.md 13.5 and 13.3).  `on` and `frz` are two registers of b64_ports.v, made
// there from CACR's bits; an access keeps what they said in the clock before its request (`offq`, `frzq`).
//  - Off: a read gives no hit and fills nothing.  The entry of the recent lines goes into its register as "not
//    there", so the 3-clock hit's compare fails without one more term behind it; from S_CHK the read goes
//    straight to the SDRAM for one long word (`rd_n` 0), which goes to the core at once.  A read over two long
//    words takes each of its two through the memories' register `dc_qr` (the first goes on to `xa` in S_T1), so
//    the path from there to the core is the one of a hit.  Nothing is written: not the memory, not the tags,
//    not the recent lines.
//  - Frozen: hits as always.  At the first tag that is not the access's, the read starts again as one with the
//    cache off.
//  - Writes are as always in both: into the write buffer, and into the line if the cache holds it.  That is why
//    a cache that is switched on again is never stale; it is not emptied.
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
    output wire [1:0]  rd_n,             // (C1) long words less one: a line, or one long word past the cache
    input  wire        rd_go,
    input  wire        rd_beat,
    input  wire        rd_done,
    input  wire [1:0]  rd_idx,
    input  wire [31:0] rd_data,
    input  wire        on, frz,          // (C1) the cache switch, from registers
    // for the instruction cache: the tag read address and the write operations' stages
    output wire [9:0]  sn_ra,
    output wire        s1_v,
    output wire [20:0] s1_la,
    output reg         s2_v,
    output wire [20:0] s2_la,
    output reg         s3_v,
    output wire [20:0] s3_la,
    output wire        busy,             // a write is in stages 1 to 3, or the port is at work
`ifdef CR68030
    // (the 68030's faster form of translation, docs/MMU_SPEC.md 12.5; the MMU block gives all four)
    input  wire        pk,               // with `any`: a read that the block has not translated yet (d_addr is the core's
                                         // address): answer it only from a recent line that is marked, else leave it
    input  wire [1:0]  pk_sp,            // the access's address space: function code bits 2 and 0
    input  wire        pk_fl,            // (from the second clock of an access) its line may be marked for that space
    input  wire        pk_clr,           // every mark goes
    input  wire        pk_go,            // (P1) the read shown with `pk` in the clock before is of a page that the block
                                         // knows to be mapped onto itself: go on with it as with any read
`endif
    // test bench: events, and rules that can be taken away
    output wire        ev_fast, ev_hit, ev_fill, ev_upd, ev_one,
    input  wire [4:0]  fault,            // [0] reads do not wait for pending writes; [1] writes do not update the cache;
                                         // [2] a line fill leaves the line it replaces among the recent ones;
                                         // [3] the second line's tag is not looked at; [4] a read over two long words
                                         // does not wait for pending writes
    input  wire [5:0]  fault_c           // (C1) [0] the switch is ignored: always on; [1] a write does not update the
                                         // cache while it is off; [2] a read past the cache writes its long word into
                                         // the memory; [3] ... and its line into the tags and the recent lines;
                                         // [4] freeze is ignored; [5] the second long word of a read past the cache
                                         // is taken from the memory's register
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
    reg         offq = 1'b0, frzq = 1'b0; // (C1) the access is one with the cache off; ... with the cache frozen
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
        // (C1) a read past the cache: the long word from the SDRAM lands in the memories' register, in front of
        // which nothing waits for it; a read over two long words takes both from here, as it does from the memory
        dc_qr <= (offq && rd_beat && !fault_c[5]) ? rd_data : dc_q;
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
    wire        upd = s3_v && wm && !fault[1] && !(fault_c[1] && !on);

    // ---- the recent lines (A8): a table of 16 lines, in distributed RAM, addressed by the low bits of
    // the line.  It is read in the request's clock straight from the core's address register (those bits
    // are the same in the SDRAM), into a register; so one compare is left for the next clock, however
    // many lines there are.  An entry says "this line is in the cache".  A line can leave the cache only
    // when a fill puts another one with the same index there, which has the same entry: the fill's own
    // line overwrites it.
    localparam RB = 4;
`ifdef CR68030
    // The 68030's faster form (docs/MMU_SPEC.md 12.5).  An entry has a mark: "the block has brought a read to this
    // line, its page is mapped onto itself, and the address space `sp` may read it".  A read that the block has
    // not translated yet (`pk`) is answered from a marked entry of its own space exactly as a read from a recent
    // line is (the address is the same before and after translation, so the memories and the decoder have the
    // right one), and is left alone otherwise: the state goes back and the block brings the access itself.  The
    // marks are flip-flops, because all of them go when the translation changes (pk_clr); the space is in the table.
    localparam RLX = 2;
    reg  [15:0] rl_pk = 16'd0;
    reg         pkq = 1'b0, pk_ok, pkfq, ren = 1'b0, rgo = 1'b0;
    reg  [1:0]  spq;
`define B64_RLH 21-RB+RLX
`else
`define B64_RLH 21-RB
`endif
    reg  [`B64_RLH:0] rl_mem [0:(1<<RB)-1];  // (the space,) valid, and the line's other bits
    reg  [`B64_RLH:0] rl_q;
    reg         rl_we;
    reg  [RB-1:0] rl_wa;
    reg  [`B64_RLH:0] rl_wd;
    wire [20:0] hl      = (st == S_T2) ? sda0[22:2] : cur[22:2];
    wire [`B64_RLH:0] rl_rd = rl_mem[d_addr[3+RB:4]];
    always @(posedge clk) if (rl_we) rl_mem[rl_wa] <= rl_wd;
`ifdef CR68030
    wire        rhit = rl_q[21-RB:0] == {1'b1, sda0[22:2+RB]};
`else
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
`ifdef CR68030
    wire        chk_hit = st == S_CHK && ours && !conf && rhit && !cross_q && (!pkq || pk_ok || pk_go);
`else
    wire        chk_hit = st == S_CHK && ours && !conf && rhit && !cross_q;
`endif
    // a read over two long words is complete: the first one is in `xa`, the second in the memory's register
    // ((C1) past the cache: S_T3 is the clock behind the second long word's arrival)
    wire        x_hit   = (st == S_T2 && dt_mr && cross_q && !xl_q) || (st == S_T3 && (dt_mr || offq || fault[3]));
    wire        fill1   = st == S_FILL && rd_beat && !cross_q && !acked;   // the long word wanted comes first
    wire        keep    = !offq || fault_c[3];                             // the line read is put into the cache
    assign wr_ok   = can && wb_room && !d_cross;
    assign ack_nx  = (st == S_WR2 && ours) || chk_hit || (st == S_T2 && dt_mr && !cross_q) ||
                     fill1 || x_hit;
    assign ld      = fill1 || (st == S_T2 && cross_q) || st == S_T3;  // (more often than needed: only
                                                                          // the acknowledge makes it count)
    wire [63:0] r64 = cross_q ? {xa, dc_qr} : {rd_data, 32'd0};
    assign ld_data = r64 >> {~end_q, 3'b000};
    assign rot     = (end_q[1:0] == 2'd3) ? dc_qr :
                     (end_q[1:0] == 2'd2) ? {dc_qr[7:0],  dc_qr[31:8]}  :
                     (end_q[1:0] == 2'd1) ? {dc_qr[15:0], dc_qr[31:16]} : {dc_qr[23:0], dc_qr[31:24]};
    assign rd_want = st == S_FW;
    assign rd_addr = cur;
    assign rd_n    = offq ? 2'd0 : 2'd3;
    assign ev_one  = st == S_FW && rd_go && offq;
    assign busy    = st != S_IDLE || wb_push || s2_v || s3_v || flushing;
    assign ev_fast = chk_hit;
    assign ev_hit  = st == S_T2 && dt_mr && !again;
    assign ev_fill = st == S_FW && rd_go && !offq;
    assign ev_upd  = upd;

    // the memories' write ports: a line fill's long word, or a write operation's bytes; the tags:
    // the line just filled, or the clearing after a reset
    always @(*) begin
        if (st == S_FILL && rd_beat && (!offq || fault_c[2])) begin dc_we = 4'b1111; dc_wa = {cur[11:2], rd_idx}; dc_wd = rd_data; end
        else begin dc_we = upd ? s3_be : 4'b0000; dc_wa = s3_a; dc_wd = s3_d; end
        if (flushing) begin dt_we = 1'b1; dt_wa = fl_cnt; dt_wd = 12'd0; end
        else begin dt_we = st == S_FT && keep; dt_wa = cur[11:2]; dt_wd = {1'b1, cur[22:12]}; end
        // the recent lines: the line of an ordinary hit, or the line just filled
        // (in S_T2 `cur` may be the second line already; the hit is the first one's)
`ifdef CR68030
        // (and the line of a read from a recent line that the block has brought, in the clock of its acknowledge:
        // the entry gets its mark, or the mark of another space, without waiting to leave the table and come back)
        rl_we = flushing || ((st == S_T2 || st == S_T3) && dt_mr && keep) || (st == S_FT && !fault[2] && keep) || (ren && (pk_fl || rgo));
        rl_wa = flushing ? fl_cnt[RB-1:0] : hl[RB-1:0];
        rl_wd = {spq, !flushing, hl[20:RB]};
`else
        rl_we = flushing || ((st == S_T2 || st == S_T3) && dt_mr && keep) || (st == S_FT && !fault[2] && keep);
        rl_wa = flushing ? fl_cnt[RB-1:0] : hl[RB-1:0];
        rl_wd = {!flushing, hl[20:RB]};
`endif
    end
`ifdef CR68030
    always @(posedge clk) begin
        ren <= chk_hit && !(pkq && pk_ok); rgo <= pk_go;         // (P1: a read of one of the block's last pages marks too)
        if (st == S_IDLE) begin
            pkq <= pk; spq <= pk_sp;
            pk_ok <= rl_pk[d_addr[3+RB:4]] && rl_rd[21-RB+RLX:22-RB] == pk_sp;
        end
        if (st == S_CHK) pkfq <= pk_fl || pk_go;
        if (rl_we) rl_pk[rl_wa] <= !flushing && (ren ? (pk_fl || rgo) : pkfq);
        if (pk_clr || rst) rl_pk <= 16'd0;
    end
`endif

    always @(posedge clk) begin
        wb_push <= 1'b0;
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
            // (C1) the switch, as the access finds it.  Off: the recent line is "not there" in its register, so
            // the hit's compare (rhit, in front of the acknowledge) has no term more.
            offq <= !on && !fault_c[0]; frzq <= frz && !fault_c[4] && !fault_c[0];
            if (!on && !fault_c[0]) rl_q[21-RB] <= 1'b0;
            if (take_w) wb_push <= 1'b1;
            // (A9) The state goes on for every access, and `ours` says in the next clock whether it is one
            // for this module; if not, the state comes back with nothing done.  So the address decoder is
            // not in front of the state either.  (No access is over in less than two clocks, so the
            // next one finds the state idle again.)
            ours <= start;
            if (any && !flushing) begin
                if (!d_we) st <= S_CHK;
                else if (wb_room && d_cross) st <= S_WR2;
            end
        end
        S_WR2: begin                                             // the second long word of a write
            wb_push <= ours; wb_din <= {sda0 + 23'd1, be1_q, w1_q};
            st <= S_IDLE;
        end

        // every input of this choice is a register
        S_CHK:
            if (!ours) st <= S_IDLE;
`ifdef CR68030
            else if (pkq && !pk_go) st <= S_IDLE;                // answered in this clock (chk_hit), or left to the block
`endif
            else if (offq) st <= S_FW;                           // (C1) off: one long word from the SDRAM
            else if (cross_q) begin                                   // (the memories read the second long word now)
                st <= conf_x ? S_XW : S_T1;
            end else if (!conf) st <= rhit ? S_IDLE : S_T1;      // (a recent line: acknowledged with `rot`)
        // the pass of a read over two long words starts (again): the memories read the first one
        S_XW: if (!wr123 || fault[0]) st <= S_CHK;
        S_T1: begin                                              // the registered tag is compared in this clock
            xa <= dc_qr;                                         // (over two: the first long word, then the second tag)
            pass2 <= xl_q || offq; st <= offq ? S_FW : S_T2;     // ((C1) past the cache: the second long word is asked for)
        end
        // (C1) frozen: a line that is missing is not filled; the whole read is made past the cache
        S_T2:
            if (!dt_mr) begin pass2 <= 1'b0; offq <= frzq; st <= S_FW; end
            else if (xl_q) st <= S_T3;
            else st <= S_IDLE;                                   // acknowledged with `rot`, or over two with ld_data
        S_T3:                                                    // acknowledged with ld_data; or the second line's fill
            if (dt_mr || offq || fault[3]) st <= S_IDLE;
            else begin st <= S_FW; if (frzq) begin offq <= 1'b1; pass2 <= 1'b0; end end

        // a line fill: 4 long words, the one wanted first
        S_FW: if (rd_go) st <= S_FILL;
        S_FILL: begin
            if (rd_beat) acked <= 1'b1;
            if (rd_done) st <= S_FT;
            // (C1) past the cache: the one long word has come (acknowledged by fill1).  Over two: it is in dc_qr in
            // the next clock; S_T1 moves the first to `xa` and asks for the second, S_T3 acknowledges both.
            if (offq && rd_beat) st <= cross_q ? (pass2 ? S_T3 : S_T1) : (fault_c[3] ? S_FT : S_IDLE);
        end
        S_FT: begin                                              // the tag is written in this clock
            pass2 <= 1'b0; again <= 1'b1;
            st <= cross_q ? S_XW : S_IDLE;
        end
        default: st <= S_IDLE;
        endcase

        if (rst) begin
            st <= S_IDLE; wb_push <= 1'b0; flushing <= 1'b1; fl_cnt <= 10'd0; rsel <= 1'b0;
        end
    end
endmodule
`default_nettype wire
