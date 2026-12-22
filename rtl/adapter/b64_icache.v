// b64_icache: the instruction port, with the instruction cache.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/INTERFACE.md, docs/ADAPTER_SPEC.md section 13 and docs/ADAPTER_ARCH.md
// section 5.
//
// A fetch is from the SDRAM (through the cache), from the Amiga bus (one
// access of the bus master, asked for through b64_ports.v) or from nowhere
// (zero).  The cache is direct mapped, 1,024 lines of 4 long words, over the
// SDRAM's own addresses (`sda` is a long word's address in the SDRAM; a line
// is sda[22:2], its index sda[11:2] = address bits 13-4, its tag sda[22:12]).
// Data: 4,096 x 32.  Tags: 1,024 x 12 (valid and tag), twice: the second copy
// is read with the data port's write address (the snoop).
//
// RULE (docs/ADAPTER_ARCH.md 5.1): a block RAM's output goes into a register
// and nowhere else; the data memory's output goes to the core's i_rdata
// through one 2-way choice.
//
// Hits (clocks from the request to the acknowledge):
//  - Fast, 2 clocks.  Four registers hold the addresses of the lines used most
//    recently, a fifth the line that follows the one last fetched from, if the
//    tag memory (looked up ahead of time) has it.  They are compared with the
//    core's address in the request's clock; the data memory is read in the same
//    clock.  The registers hold the core's addresses (bits 31-4), so they are
//    emptied whenever the map of addresses to the SDRAM changes: `map_chg` must
//    be high in the first clock of the new map (or before), and no fast hit is
//    given in a clock with `map_chg`.
//  - Ordinary, 5 clocks: the tag memory's output is registered, then compared
//    into a register, then the acknowledge.  The line joins the recent ones.
//  - Miss: the tag is marked invalid, the line is read from the SDRAM in one
//    burst that starts at the long word wanted.  Each long word goes into the
//    data memory, and to the core directly if the core is asking for it in
//    that clock (so straight-line code is fed 2 clocks apart).  The tag is
//    written when the burst is complete.  Fast hits in other lines are served
//    meanwhile.
//
// Coherence with data writes (the specification's 13.4: self-modifying code
// works without a cache clear).  The data cache passes each long word written
// to the SDRAM through three stages (b64_dcache.v); this module follows them:
//  - stage 1: recent-line and next-line registers with the write's index are
//    dropped; a line fill in progress for the write's line is "poisoned": its
//    tag is not written, the line stays out of the cache;
//  - stage 2: the snoop copy's tag, registered, is compared with the write's;
//  - stage 3: if equal, the tag is marked invalid.
//  While a write to the SDRAM is at the data port (seen through a register:
//  from the clock after its request's first) or in stages 1 to 3, and the four
//  low bits of its line index equal the fetch's, the fetch is not answered
//  from the cache and no look-up for it is started or completed (`wr_act`).
//  So a fetch whose address appears after the clock in which a write's request
//  appeared sees the write.  (A fetch asked for earlier may see the old word,
//  as the 68020's prefetch does.)
//
// The core's cache control port (docs/INTERFACE.md):
//   cache_clr   all tags invalid (1,024 clocks; fetches wait), always
//   cache_clre  the line with cache_caar's index invalid, always
//   cache_en    with `strict`: off means no hits and no fills; lines stay
//   cache_frz   with `strict`: hits, but a miss fills no line
//   Without `strict` (the default) enable and freeze are ignored.  A fetch
//   that may not hit or fill is one long word read from the SDRAM.
// A reset of the core clears the cache as cache_clr does.
//
// Rules kept for the core: i_ack and i_berr are registers; i_rdata is a block
// RAM's output or a register, through one 2-way choice; a fetch is
// acknowledged only if the core still shows its address; a request is taken
// as new whenever i_req is high and i_ack is not.
`default_nettype none

module b64_icache (
    input  wire        clk,
    input  wire        rst,
    // the core's instruction port
    input  wire        i_req,
    input  wire [31:2] i_addr,
    input  wire        i_super,
    output reg         i_ack,
    output wire [31:0] i_rdata,
    output reg         i_berr,
    // where the address belongs (b64_decode, combinational)
    input  wire        i_bus,
    input  wire        i_sd,
    input  wire [22:0] i_sda,
    // cache control
    input  wire        strict,
    input  wire        cache_en, cache_frz, cache_clr, cache_clre,
    input  wire [31:0] cache_caar,
    input  wire        map_chg,          // the map of addresses to the SDRAM changes
    // a fetch from the Amiga bus (b64_ports.v gives it to the bus master)
    output wire        bus_want,
    output wire [31:2] bus_addr,
    output wire        bus_super,
    input  wire        bus_done,
    input  wire        bus_berr,
    input  wire [31:0] bus_rdata,
    // the read channel to the SDRAM
    output wire        rd_want,
    output wire [22:0] rd_addr,
    output wire [1:0]  rd_n,
    input  wire        rd_go,
    input  wire        rd_beat,
    input  wire        rd_done,
    input  wire [1:0]  rd_idx,
    input  wire [31:0] rd_data,
    // the data port's writes
    input  wire        d_wlive,          // a write to the SDRAM is at the data port (a register)
    input  wire        d_wxl,            // ... and it may touch two lines
    input  wire [3:0]  d_widx,           // ... the four low bits of its line index
    input  wire [9:0]  sn_ra,            // the snoop copy's read address (the data cache's tag address)
    input  wire        s1_v,
    input  wire [20:0] s1_la,
    input  wire        s2_v,
    input  wire [20:0] s2_la,
    input  wire        s3_v,
    input  wire [20:0] s3_la,
    // test bench: events, and rules that can be taken away
    output wire        ev_fast, ev_hit, ev_fill, ev_one, ev_inv, ev_poi,
`ifdef B64_MMU
    // the 68030 timing trial (docs/TRIAL_68030.md)
    input  wire        mmu_act,          // something is translated: a fetch that the recent lines do not have asks the MMU
    input  wire [14:0] nmask,            // the bits of a line's number inside a page (all, while nothing is translated)
    output wire        xi_req,           // the translation of i_aq is wanted (until xi_done)
    output wire [31:2] xi_addr,
    output wire        xi_super,
    input  wire        xi_done, xi_berr, // one clock: here it is; or the fetch is refused
    input  wire        xi_same, xi_id,   // the page's index bits are the same in both addresses and it may be cached; the page is mapped onto itself
    input  wire [31:8] xi_pa,
    output wire [31:2] xi_pq,            // the fetch's physical address, and where it belongs (the decoder, from this register)
    input  wire        x_bus, x_sd,
    input  wire [22:0] x_sda,
`endif
    input  wire [6:0]  fault             // [0] no snoop  [1] cache_clr ignored  [2] strict mode ignored
                                         // [3] a poisoned fill is kept  [4] hits are not held during a write
                                         // [5] cache_clre ignored  [6] a write does not stop the next line's look-up
);
    localparam [3:0] I_IDLE = 4'd0, I_TAG = 4'd1, I_T2 = 4'd2, I_NXT = 4'd3, I_FW = 4'd4, I_FILL = 4'd5, I_FT = 4'd6,
                     I_RW = 4'd7, I_R1 = 4'd8, I_BUS = 4'd9, I_ZERO = 4'd10, I_CLR = 4'd11, I_CLRE = 4'd12, I_XB = 4'd13;
    reg  [3:0]  ist = I_CLR;
    reg  [31:2] i_aq;                    // the fetch the state machine works on
    reg         i_sq;
    reg  [22:0] i_sdq;
    reg  [31:0] ib_data;                 // data that does not come from the data memory
    reg         ib_sel = 1'b0;
    reg         fw_t;                    // (fill) the old tag is marked invalid
    reg         poi;                     // (fill) a write to the line came meanwhile
    reg         norec;                   // the map changed under this fetch: it is not answered (the core's request is
                                         // taken again with the new map) and its line does not join the recent ones
    reg         clr_pend = 1'b0, clre_pend = 1'b0;
    reg  [9:0]  clr_cnt = 10'd0, clre_idx;
    initial begin i_ack = 1'b0; i_berr = 1'b0; end

    // ---- the memories
    reg  [31:0] ic_mem [0:4095];
    reg  [31:0] ic_q;
    wire        ic_we = ist == I_FILL && rd_beat;
`ifdef B64_MMU
    // (trial) xl: the fetch waits for its translation.  xl2: the clock in which the decoder has the physical address.
    // xq: the fetch in progress is a translated one.  xdi: ... of a page whose index bits differ: the memories are
    // then addressed with the physical ones.
    reg         xl = 1'b0, xl2 = 1'b0, xq = 1'b0, xdi = 1'b0, xq_ok, xq_id, i_kq;
    reg  [31:2] i_pq;
    wire        i_ks = i_super;
    wire        xok  = !xq || xq_ok;
    wire        xid  = !xq || xq_id;
    assign xi_req = xl && !xl2;
    assign xi_addr = i_aq;
    assign xi_super = i_sq;
    assign xi_pq = i_pq;
    always @(posedge clk) begin
        ic_q <= ic_mem[{xdi ? i_sdq[11:6] : i_addr[13:8], i_addr[7:2]}];
        if (ic_we) ic_mem[{i_sdq[11:2], rd_idx}] <= rd_data;
    end
`else
    always @(posedge clk) begin
        ic_q <= ic_mem[i_addr[13:2]];
        if (ic_we) ic_mem[{i_aq[13:4], rd_idx}] <= rd_data;
    end
`endif
    assign i_rdata = ib_sel ? ib_data : ic_q;

    reg  [11:0] it_mem [0:1023];
    reg  [11:0] it_snp [0:1023];
    reg  [11:0] it_q, it_qr, is_q, is_qr;
    wire [9:0]  it_ra;
    reg         it_we;
    reg  [9:0]  it_wa;
    reg  [11:0] it_wd;
    always @(posedge clk) begin
        it_q <= it_mem[it_ra];
        is_q <= it_snp[sn_ra];
        if (it_we) begin it_mem[it_wa] <= it_wd; it_snp[it_wa] <= it_wd; end
        it_qr <= it_q;
        is_qr <= is_q;
    end

    // ---- recent lines, and the next line
    wire [27:0] i_la = i_addr[31:4];
    reg  [27:0] im_la [0:3];
    reg  [3:0]  im_v = 4'd0;
    reg  [1:0]  im_next = 2'd0;
    reg  [27:0] in_la;
    reg         in_v = 1'b0;
`ifdef B64_MMU
    // (remedy 1 of the trial) The address space is not a bit of the compare: each line has "for both spaces" (it was
    // noted with nothing translated) and its space, and i_super meets them beside the address compare, not before it.
    reg  [3:0]  im_s, im_a, im_id;       // the address space of each line; for both; its look-ahead is allowed
    reg         in_s, in_a, in_id, nx_s, nx_ps, add_s, add_id;
    reg  [4:0]  hitq;                    // which line the fast hit was (the clock after it)
    wire [3:0]  im_sp  = im_v & (im_a | ~(im_s ^ {4{i_super}}));
    wire [3:0]  im_hit = {im_sp[3] && im_la[3] == i_la, im_sp[2] && im_la[2] == i_la,
                          im_sp[1] && im_la[1] == i_la, im_sp[0] && im_la[0] == i_la};
`else
    wire [3:0]  im_hit = {im_v[3] && im_la[3] == i_la, im_v[2] && im_la[2] == i_la,
                          im_v[1] && im_la[1] == i_la, im_v[0] && im_la[0] == i_la};
`endif

    // The look-up of the next line (A8: 3 clocks).  It starts with every acknowledge of a fetch from
    // the cache, and the line can be hit in the third clock after that one:
    //   nxv1  (the clock of the acknowledge) the tag memory is read
    //   nxv2  the tag arrives
    //   nxv3  the tag, registered, is compared into in_m; the line's address goes into in_la
    //   nxv4  in_m says whether in_la is in the cache, until in_v has taken it over
    // nx_pre and nx_psl follow the core's address in every clock.  In the clock before an acknowledge
    // the core shows the acknowledged fetch's line, so nothing of the hit's decision goes to the
    // enables of these registers.
    reg  [27:0] nx_pre;                  // the line after the one the core showed in the clock before
    reg  [20:0] nx_psl;                  // ... and the line it showed, in the SDRAM
    reg  [27:0] nx_la;                   // the line looked up (from nxv2 on)
    reg  [11:0] nx_tag;
    reg         nx_okr, in_ok;
    reg         nxv1 = 1'b0, nxv2 = 1'b0, nxv3 = 1'b0, nxv4 = 1'b0;
    reg         it_m, in_m, is_m;
    wire        in_ve  = in_v || (nxv4 && in_m && in_ok);
`ifdef B64_MMU
    wire        in_hit = in_ve && (in_a || in_s == i_super) && in_la == i_la;
    assign it_ra = nxv1 ? nx_pre[9:0] : xl2 ? x_sda[11:2] : i_addr[13:4];   // (the look-ahead first: xl2 waits for it)
    wire        nx_idk = nxv1 && hitq != 5'd0 && (hitq & {in_id, im_id}) == 5'd0;   // the line hit was not mapped onto itself: no look-ahead
`else
    wire        in_hit = in_ve && in_la == i_la;
    assign it_ra = nxv1 ? nx_pre[9:0] : i_addr[13:4];
`endif
    always @(posedge clk) begin
        it_m <= it_qr == {1'b1, i_sdq[22:12]};
        in_m <= it_qr == nx_tag;
        is_m <= is_qr == {1'b1, s2_la[20:10]};
    end

    // ---- the modes
    wire        hits_on  = !(strict && !cache_en) || fault[2];
    wire        fills_on = !(strict && (!cache_en || cache_frz)) || fault[2];
    wire        clr_p    = cache_clr && !fault[1];
    wire        clre_p   = cache_clre && !fault[5];
    wire        i_hold   = clr_pend || clre_pend || clr_p || clre_p || ist == I_CLR || ist == I_CLRE;

`ifdef B64_MMU
    wire [9:0]  drop_idx = (ist == I_CLRE) ? clre_idx : i_sdq[11:2];
`else
    wire [9:0]  drop_idx = (ist == I_CLRE) ? clre_idx : i_aq[13:4];
`endif
    //   // a line that a fill replaces, or a cleared entry
    wire        drop_now = ((ist == I_FW || ist == I_FILL) && !fw_t) || ist == I_CLRE;
    // ---- a write that the cache has not yet followed
    wire        wr_act_i = !fault[4] && !fault[0] &&
                           ((d_wlive && (d_wxl || d_widx == i_addr[7:4])) || (s1_v && s1_la[3:0] == i_addr[7:4]) ||
                            (s2_v && s2_la[3:0] == i_addr[7:4]) || (s3_v && s3_la[3:0] == i_addr[7:4]));
    wire        wr_act_p = (s1_v && s1_la[3:0] == nx_pre[3:0]) || (s2_v && s2_la[3:0] == nx_pre[3:0]) ||
                           (s3_v && s3_la[3:0] == nx_pre[3:0]);             // (the look-up in nxv1)
    wire        wr_act_n = (s1_v && s1_la[3:0] == nx_la[3:0]) || (s2_v && s2_la[3:0] == nx_la[3:0]) ||
                           (s3_v && s3_la[3:0] == nx_la[3:0]);              // (the one in nxv2 or nxv3: both can run)
    wire        poi_now  = s1_v && s1_la == i_sdq[22:2];
    wire        poi_live = d_wlive && (d_wxl || d_widx == i_aq[7:4]);
    // A write asked for in the very clock that a fill writes its tag: the snoop copy was read with
    // the old tag, and the registered live term comes a clock late.  The line is then remembered
    // for one clock and the snoop is told that it matched.
    reg         ftq = 1'b0, ftf2 = 1'b0, ftf3 = 1'b0;
    reg  [20:0] ftq_la;
    wire        sn_wr    = s3_v && (is_m || ftf3) && !fault[0];

    wire        i_fast   = i_req && !i_ack && !i_hold && hits_on && !wr_act_i && !map_chg && (|im_hit || in_hit);
    wire        aq_line  = i_la == i_aq[31:4] && !norec;
    wire        i_live   = i_req && !i_ack && aq_line && i_addr[3:2] == i_aq[3:2] && !map_chg;
    wire        ft_ok    = (!poi && !poi_now && !poi_live) || fault[3];
    // a long word of the burst goes to the core directly only while no write has reached the line
    // since the burst began (the burst does not hold that write)
    wire        i_beat   = ist == I_FILL && rd_beat && i_req && !i_ack && aq_line && i_addr[3:2] == rd_idx && !map_chg &&
                           ((!poi && !poi_now && !wr_act_i) || fault[3]);
    wire        r1_ok    = (!poi && !poi_now && !wr_act_i) || fault[3];
    // A look-up is given up if a write to its line may be on its way, if any tag is written, at a clear
    // and at a change of the map (nxv1 to nxv3; from nxv4 on in_la holds the line, and what drops a line
    // from in_la below drops this one); and in nxv2 if the look-up of another line starts (it replaces
    // nx_tag before the compare).
    wire        nx_chg   = nxv1 && nx_pre != nx_la;
    wire        nx_killp = ((wr_act_p || it_we) && !fault[6]) || clr_p || map_chg;
    wire        nx_kill  = ((wr_act_n || it_we) && !fault[6]) || clr_p || map_chg;

`ifdef B64_MMU
    assign bus_want  = ist == I_BUS && !xl;
    assign bus_addr  = xq ? i_pq : i_aq;
    assign bus_super = i_sq;
    assign rd_want   = (ist == I_FW || ist == I_RW) && !xl;
`else
    assign bus_want  = ist == I_BUS;
    assign bus_addr  = i_aq;
    assign bus_super = i_sq;
    assign rd_want   = ist == I_FW || ist == I_RW;
`endif
    assign rd_addr   = i_sdq;
    assign rd_n      = (ist == I_RW) ? 2'd0 : 2'd3;
    assign ev_fast   = i_fast;
    assign ev_hit    = ist == I_NXT && i_live && !wr_act_i && !i_hold && it_m && hits_on;
    assign ev_fill   = ist == I_FW && rd_go;
    assign ev_one    = ist == I_RW && rd_go;
    assign ev_inv    = sn_wr;
    assign ev_poi    = ist == I_FT && !ft_ok;
    always @(posedge clk) begin
        ftq    <= ist == I_FT && ft_ok && !sn_wr && !rst;
        ftq_la <= i_sdq[22:2];
        ftf2   <= ftq && s1_v && s1_la == ftq_la;
        ftf3   <= ftf2;
    end

    // the tags' write port: the snoop first, then the state machine
    always @(*) begin
`ifdef B64_MMU
        it_we = 1'b0; it_wa = i_sdq[11:2]; it_wd = 12'd0;
`else
        it_we = 1'b0; it_wa = i_aq[13:4]; it_wd = 12'd0;
`endif
        if (sn_wr) begin it_we = 1'b1; it_wa = s3_la[9:0]; end
        else if ((ist == I_FW || ist == I_FILL) && !fw_t) it_we = 1'b1;
        else if (ist == I_FT && ft_ok) begin it_we = 1'b1; it_wd = {1'b1, i_sdq[22:12]}; end
        else if (ist == I_CLR) begin it_we = 1'b1; it_wa = clr_cnt; end
        else if (ist == I_CLRE) begin it_we = 1'b1; it_wa = clre_idx; end
    end

    // (A7) A line joins the recent ones after a fast hit in the next line and after an ordinary hit.
    // The hit's decision is late in the clock, and the recent lines are 112 flip-flops whose own
    // compares it comes from: so the line is written one clock later, in the clock of the
    // acknowledge, in which no fetch is looked up.  add_no: the place the line goes to was dropped by
    // a write's index in the clock of the hit (it then stays empty, as it always did), or a reset came.  A fill may end in the
    // same clock: its line takes the place after.
    reg         add_q = 1'b0, add_no;
    reg  [27:0] add_la;
`ifdef B64_MMU
    wire        add_f  = ist == I_FT && (!ft_ok || !sn_wr) && ft_ok && !norec && xok;
    wire        add_n  = (i_fast && in_hit && !(|im_hit) && !drop_now && !add_f) ||
                         (ist == I_NXT && i_live && !wr_act_i && !i_hold && it_m && hits_on && xok);
`else
    wire        add_f  = ist == I_FT && (!ft_ok || !sn_wr) && ft_ok && !norec;
    wire        add_n  = (i_fast && in_hit && !(|im_hit) && !drop_now && !add_f) ||
                         (ist == I_NXT && i_live && !wr_act_i && !i_hold && it_m && hits_on);
`endif
    wire [1:0]  im_nxq = im_next + {1'b0, add_q};

    // The acknowledge (A9: one equation.  Spread over the states below it was the longest chain of
    // lookups in the adapter.)  What the states ask for comes from registers and the memories' side; it
    // meets the six compares of the core's address last.
    wire        ak_line  = (ist == I_NXT && !wr_act_i && !i_hold && it_m && hits_on) || (ist == I_R1 && rd_beat && r1_ok) ||
`ifdef B64_MMU
                           (ist == I_BUS && bus_done) || (ist == I_ZERO && !xl) || ist == I_XB;
`else
                           (ist == I_BUS && bus_done) || ist == I_ZERO;                    // the long word of i_aq
`endif
    wire        ak_beat  = ist == I_FILL && rd_beat && r1_ok;                              // the long word of the burst
    wire        ak_aq    = (ak_line && i_addr[3:2] == i_aq[3:2]) || (ak_beat && i_addr[3:2] == rd_idx);
    wire        ak_fast  = !i_hold && hits_on && !wr_act_i;
    wire        ack_nx   = i_req && !i_ack && !map_chg && ((ak_fast && (|im_hit || in_hit)) || (aq_line && ak_aq));

    integer k;
    always @(posedge clk) begin
        i_ack <= ack_nx; i_berr <= 1'b0; ib_sel <= 1'b0;

        // ---- the next line's look-up: tag read, registered, compared, noted
        nxv1 <= 1'b0;
`ifdef B64_MMU
        nxv2 <= nxv1 && !nx_killp && !nx_idk;
        hitq <= i_fast ? {in_hit, im_hit} : 5'd0;
`else
        nxv2 <= nxv1 && !nx_killp;
`endif
        nxv3 <= nxv2 && !nx_kill && !nx_chg;
        nxv4 <= nxv3 && !nx_kill;
        nx_pre <= i_la + 28'd1; nx_psl <= i_sda[22:2];
`ifdef B64_MMU
        nx_ps <= i_ks;
        if (nxv1) begin
            nx_la <= nx_pre; nx_tag <= {1'b1, nx_psl[20:10] + {10'd0, &nx_psl[9:0]}}; nx_okr <= (nx_pre[14:0] & nmask) != 15'd0;
            nx_s <= nx_ps;
        end
        if (nxv4) in_v <= in_m && in_ok;
        if (nxv3 && !nx_kill) begin in_la <= nx_la; in_ok <= nx_okr; in_v <= 1'b0; in_s <= nx_s; in_a <= !mmu_act; in_id <= 1'b1; end

        // ---- fast hits
        if (i_fast) begin
            nxv1 <= 1'b1;
`else
        if (nxv1) begin
            nx_la <= nx_pre; nx_tag <= {1'b1, nx_psl[20:10] + {10'd0, &nx_psl[9:0]}}; nx_okr <= nx_pre[14:0] != 15'd0;
        end
        if (nxv4) in_v <= in_m && in_ok;
        if (nxv3 && !nx_kill) begin in_la <= nx_la; in_ok <= nx_okr; in_v <= 1'b0; end

        // ---- fast hits
        if (i_fast) begin
            nxv1 <= 1'b1;
`endif
            if (in_hit && !(|im_hit) && !drop_now) in_v <= 1'b0;     // the line joins the recent ones: add_q
        end

        // ---- the state machine
        if ((ist == I_FW || ist == I_FILL) && !sn_wr) fw_t <= 1'b1;
        if ((ist == I_FW || ist == I_FILL || ist == I_FT || ist == I_RW || ist == I_R1) && poi_now) poi <= 1'b1;
`ifdef B64_MMU
        // (trial) A fetch that waits for its translation: the state stays where the logical address sent it and does
        // nothing there; with the physical address it is set again.
        if (xl && ist != I_IDLE) begin
`ifdef A20_DBG
            if (xl2) $display("ic xl2 aq=%h pq=%h sd=%d bus=%d sda=%h live=%d ok=%d ist=%d", {i_aq,2'b00}, {i_pq,2'b00}, x_sd, x_bus, x_sda, i_live, xq_ok, ist);
`endif
            if (xl2 && nxv1) ;                                   // the tag memory is busy with the look-ahead
            else if (xl2) begin
                i_sdq <= x_sda; xl <= 1'b0; xl2 <= 1'b0; xq <= 1'b1; xdi <= !xq_ok;
                if (!i_live) ist <= I_IDLE;
                else if (x_sd) ist <= hits_on ? I_TAG : I_RW;
                else ist <= x_bus ? I_BUS : I_ZERO;
            end else if (xi_done) begin
                i_pq <= {xi_pa, i_aq[7:2]}; xq_ok <= xi_same; xq_id <= xi_id;
                if (xi_berr) begin ist <= I_XB; xl <= 1'b0; end
                else xl2 <= 1'b1;
            end
        end else
`endif
        case (ist)
        I_IDLE: begin
            if (clr_pend) begin clr_pend <= 1'b0; clr_cnt <= 10'd0; ist <= I_CLR; end
            else if (clre_pend) ist <= I_CLRE;
            // (Also in the clock of a fast hit: its acknowledge ends the look-up in the next clock.
            // So the address compares of the fast hit are not on the way to these registers'
            // enables.  nxv1: the tag memory is busy.)
            else if (i_req && !i_ack && !wr_act_i && !clr_p && !clre_p && !nxv1) begin
                i_aq <= i_addr; i_sq <= i_super; i_sdq <= i_sda; norec <= 1'b0; poi <= 1'b0;
`ifdef B64_MMU
                xl <= mmu_act; xq <= 1'b0; xdi <= 1'b0; i_kq <= i_ks;
`endif
                if (i_sd)       ist <= hits_on ? I_TAG : I_RW;
                else            ist <= i_bus ? I_BUS : I_ZERO;
            end
        end
        // the tag memory's output is registered in I_TAG and compared in I_T2.  A write that
        // reaches this line's index meanwhile sends the fetch back to the start.
        I_TAG: ist <= (i_live && !wr_act_i) ? I_T2 : I_IDLE;
        I_T2:  ist <= (i_live && !wr_act_i) ? I_NXT : I_IDLE;
        I_NXT: begin
            if (!i_live || wr_act_i || i_hold) ist <= I_IDLE;    // (i_hold: a clear waits; it goes first)
            else if (it_m && hits_on) begin                      // an ordinary hit
`ifdef B64_MMU
                nxv1 <= xid;
`else
                nxv1 <= 1'b1;
`endif
                ist <= I_IDLE;                                   // (the line joins the recent ones: add_q)
            end else if (fills_on && !it_m) begin fw_t <= 1'b0; poi <= 1'b0; ist <= I_FW; end
            else begin poi <= 1'b0; ist <= I_RW; end
        end
        // a line fill
        I_FW: if (rd_go) ist <= I_FILL;
        I_FILL: begin
            if (rd_beat) ib_data <= rd_data;                     // (whether the core takes it or not: only
            if (i_beat) begin                                    // the acknowledge depends on its address)
                ib_sel <= 1'b1;
`ifdef B64_MMU
                nxv1 <= xid;
`else
                nxv1 <= 1'b1;
`endif
            end
            if (rd_done) ist <= I_FT;
        end
        I_FT: if (!ft_ok || !sn_wr) begin                        // the tag is written in this clock, if the fill is good
            ist <= I_IDLE;
        end
        // one long word from the SDRAM, past the cache
        I_RW: if (rd_go) ist <= I_R1;
        // (the read does not hold a write that came after it was asked for: then the fetch starts again)
        // (These three only ever raise the acknowledge: a fast hit for another address may be
        // acknowledged in the same clock.)
        I_R1: if (rd_beat) begin
            ib_data <= rd_data;
            if (i_live && r1_ok) ib_sel <= 1'b1;
            ist <= I_IDLE;
        end
        I_BUS: if (bus_done) begin
            ib_data <= bus_rdata;
            if (i_live) begin ib_sel <= 1'b1; i_berr <= bus_berr; end
            ist <= I_IDLE;
        end
        I_ZERO: begin
            ib_data <= 32'd0;
            if (i_live) ib_sel <= 1'b1;
            ist <= I_IDLE;
        end
`ifdef B64_MMU
        I_XB: begin                                              // the MMU refuses the fetch: a bus error
            ib_data <= 32'd0;
            if (i_live) begin ib_sel <= 1'b1; i_berr <= 1'b1; end
            ist <= I_IDLE;
        end
`endif
        // clearing: all tags, or one
        I_CLR: if (!sn_wr) begin
            clr_cnt <= clr_cnt + 10'd1;
            if (&clr_cnt) ist <= I_IDLE;
        end
        I_CLRE: if (!sn_wr) begin clre_pend <= 1'b0; ist <= I_IDLE; end
        default: ist <= I_IDLE;
        endcase

        // ---- the line of a hit joins the recent ones (see add_q), and the line just filled
        add_q  <= add_n;
        add_la <= i_la;
`ifdef B64_MMU
        add_s  <= i_ks; add_id <= (ist != I_NXT) || xid;
        if (add_f) begin im_s[im_nxq] <= i_kq; im_a[im_nxq] <= !mmu_act; im_id[im_nxq] <= xid; end
        if (add_q) begin im_s[im_next] <= add_s; im_a[im_next] <= !mmu_act; im_id[im_next] <= add_id; end
`endif
        add_no <= rst || (s1_v && !fault[0] && im_la[im_next][9:0] == s1_la[9:0]);
        if (add_f) begin im_la[im_nxq] <= i_aq[31:4]; im_v[im_nxq] <= 1'b1; end
        im_next <= im_nxq + {1'b0, add_f};

        // ---- registers that must go (after the additions above, so that going wins)
        // a write's index (stage 1), the line a fill replaces, a cleared entry
        if (s1_v && !fault[0]) begin
            for (k = 0; k < 4; k = k + 1) if (im_la[k][9:0] == s1_la[9:0]) im_v[k] <= 1'b0;
            if (in_la[9:0] == s1_la[9:0]) in_v <= 1'b0;
        end
        // (A tag is also marked invalid by a write, whose index went in stage 1, and by the clear
        // of all, which empties the registers.  The two cases here start from registers.)
        if (drop_now) begin
            for (k = 0; k < 4; k = k + 1) if (im_la[k][9:0] == drop_idx) im_v[k] <= 1'b0;
            if (in_la[9:0] == drop_idx) in_v <= 1'b0;
        end
        // (the line that joins in this clock: its own index is compared, not the old one's)
        if (add_q) begin
            im_la[im_next] <= add_la;
            im_v[im_next]  <= !add_no && !(s1_v && !fault[0] && s1_la[9:0] == add_la[9:0]) && !(drop_now && drop_idx == add_la[9:0]);
        end
        // (a fill that was in progress when the clear came may have added its line since: the
        // registers are emptied through the whole clearing loop as well)
        if (clr_p || ist == I_CLR) begin im_v <= 4'd0; in_v <= 1'b0; end
        if (clr_p) clr_pend <= 1'b1;
        if (clre_p) begin clre_pend <= 1'b1; clre_idx <= cache_caar[13:4]; end
        if (map_chg) begin im_v <= 4'd0; in_v <= 1'b0; norec <= 1'b1; end
        if (rst) begin
            ist <= I_CLR; clr_cnt <= 10'd0; clr_pend <= 1'b0; clre_pend <= 1'b0; im_v <= 4'd0; in_v <= 1'b0;
            nxv1 <= 1'b0; nxv2 <= 1'b0; nxv3 <= 1'b0; nxv4 <= 1'b0; i_ack <= 1'b0; ib_sel <= 1'b0;
`ifdef B64_MMU
            xl <= 1'b0; xl2 <= 1'b0; xq <= 1'b0; xdi <= 1'b0;
`endif
        end
    end
endmodule
`default_nettype wire
