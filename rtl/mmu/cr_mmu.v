// cr_mmu.v: the MMU block of the 68030 build (row A20 of docs/PLAN.md, session S4; docs/MMU_SPEC.md
// sections 2.1, 5 to 8 and 12).  Clean-room: written from docs/MMU_SPEC.md and its reference model
// (tools/mmu/mmu_model.py), which were written from the Motorola manuals and the owner's chip.
//
// It stands between the core's two memory ports (docs/INTERFACE.md) and the adapter's, which it meets
// in session S5.  The core's addresses are logical, the adapter's physical.  It holds
//   - the six registers (TC, CRP, SRP, TT0, TT1, MMUSR) and the configuration check;
//   - the transparent translation compare for each port;
//   - the translation cache: 512 entries in block RAM.  An entry's place is the 9 address bits above the
//     page offset with the two upper ones flipped by function code bits 2 and 0 (section 7, O-180;
//     `tlb_ix` is the one place that says which entry a function code and an address have);
//   - the table search (section 6.3), which reads and writes the tables over the adapter's data port;
//   - PFLUSH, PLOAD and PTEST, and the bus errors of section 9.1.
//
// Timing, as built (section 12.3):
//   - TC's E clear: both ports pass in the request's own clock, through one choice whose selects are
//     registers.  No clock is lost.
//   - TC's E set, the data port: function code 7 or a transparent match passes one clock later (the
//     compare is on flip-flops); an access through the translation cache passes two clocks later (the
//     block RAM is read in the request's first clock; its answer is late in the second, where it goes
//     only into registers: the address as for a hit and the compare in parts; the request leaves in
//     the third as an AND of registers); a miss starts the search a clock after that.
//   - A command is taken in the third clock of k_req (the check of a TC value has two clocks).
//   - TC's E set, the instruction port: the same, always from the block's own address register, and an
//     acknowledge reaches the core only for the address it showed in the clock before (`iok`).
//   - Every output to the adapter is a register or one choice between a register and the core's
//     register; every answer to the core is the adapter's through one gate.
//
// An access that crosses a page (5.2) is made as two accesses to the adapter, the second translated
// after the first is done; `cd_part` says with a bus error how many bytes were done.
//
// What the second probe answered (section 15) is marked "(Qn)" where it is built; "Q05", "Q13.1" are its cases.
`default_nettype none
`ifndef CR_ISIDE
`define CR_ISIDE 1
`endif

module cr_mmu #(
    parameter SPEC_NOSEARCH = 1,    // a guessed fetch (ci_spec) that misses is answered as a bus error, not searched for (11.3)
    parameter FAST = 15,            // the faster form (12.5, S9): [0] the data cache answers a read of a page mapped onto itself
                                    //   from its recent lines, [1] the instruction cache a fetch; 0: the simple form of S5.
                                    //   (P1, 12.5.3) the last pages: [2] of the data port, [3] of the instruction port
    parameter LDN = 2,              // the last pages the data port keeps (12.5.3)
    parameter LIN = 2,              // ... and the instruction port
    parameter ISIDE = `CR_ISIDE     // (T2, 12.8) the instruction side's registers from short cones: 1 as built since
                                    //   revision 11, 0 the text of revision 10 (for the comparison of the two; the define
                                    //   CR_ISIDE=0 sets it everywhere)
) (
    input  wire        clk,
    input  wire        rst,
    // the core's instruction port (logical)
    input  wire        ci_req,
    input  wire [29:0] ci_addr,
    input  wire        ci_super,
    input  wire        ci_spec,
    output wire        ci_ack,
    output wire        ci_berr,
    // (T2, 12.8) for the instruction cache's compares: the block's address register, and which of the two
    // registers ai_addr is in this clock (1: the block's, 0: the core's ci_addr)
    output wire [29:0] ai_xa,
    output wire        ai_xs,
    output wire        ci_ok,       // (S5) the two parts of ci_ack and ci_berr beside ai_ack and ai_berr, for a core
    output wire        ci_flt,      // that joins them itself: ci_ack = ai_ack && ci_ok || ci_flt, and ci_berr likewise
    // the core's data port (logical)
    input  wire        cd_req,
    input  wire        cd_we,
    input  wire [31:0] cd_addr,
    input  wire [1:0]  cd_size,
    input  wire [31:0] cd_wdata,
    input  wire [2:0]  cd_fc,
    input  wire        cd_rmw,
    output wire        cd_ack,
    output wire        cd_berr,
    output wire [1:0]  cd_part,     // with cd_berr: bytes of the access already done (9.5)
    output wire [31:0] cd_rdata,
    output wire [31:8] cd_pdata,    // with cd_berr and cd_part != 0: the bytes already read, in their place in the whole value
    // the core's control port: the registers and the three instructions
    input  wire        k_req,       // a level, held with its operands until k_done, then low for a clock
    input  wire [2:0]  k_op,        // 0 PMOVE to a register, 1 PFLUSHA, 2 PFLUSH fc, 3 PFLUSH fc and address, 4 PLOAD, 5 PTEST
    input  wire [2:0]  k_reg,       // 0 TC, 1 MMUSR, 2 SRP, 3 CRP, 4 TT0, 5 TT1 (also for k_rdata, at any time)
    input  wire        k_fd,        // PMOVE: no flush
    input  wire        k_wr,        // PLOADW, PTESTW
    input  wire [2:0]  k_fc,        // the function code, already found by the core (the field of section 4)
    input  wire [2:0]  k_mask,      // PFLUSH's mask: used by the form with an address (section 7); held like k_fc until k_done
    input  wire [2:0]  k_level,     // PTEST's level
    input  wire [31:0] k_addr,      // the effective address
    input  wire [63:0] k_wdata,     // CRP, SRP: all 64 bits; TC, TT0, TT1: bits 63 to 32; MMUSR: bits 47 to 32
    output reg         k_done,      // one clock
    output reg         k_inv,       // with k_done of a PMOVE: the configuration exception
    output wire [63:0] k_rdata,     // the register k_reg, in the places of k_wdata
    output reg  [31:0] k_a,         // with k_done of a PTEST: the last descriptor's address (8.3)
    output reg         k_aw,        // with k_done of a PTEST: the address register is written with k_a (not at level 0, and
                                    //   not when the root pointer has type 0: the chip leaves the register alone, Q13.1)
    // the adapter's instruction port (physical)
    output wire        ai_req,
    output wire [29:0] ai_addr,
    output wire        ai_super,
    input  wire        ai_ack,
    input  wire        ai_berr,
    // the adapter's data port (physical)
    output wire        ad_req,
    output wire        ad_we,
    output wire [31:0] ad_addr,
    output wire [1:0]  ad_size,
    output wire [31:0] ad_wdata,
    output wire [2:0]  ad_fc,
    output wire        ad_rmw,
    output wire        ad_walk,     // the access is the search's own (a descriptor; function code 5, a long word)
    input  wire        ad_ack,
    input  wire        ad_berr,
    input  wire [31:0] ad_rdata,
    // the parts of the data port's choice, for an adapter that chooses behind its decoders (12.7)
    output wire        x_own,       // ad_addr[31:8] is the block's register, not the core's
    output wire        x_low,       // ad_addr[7:0] is the block's register, not the core's
    output wire [31:0] x_adr,       // the block's address register
    output reg         x_chg,       // one clock: the translation has changed (a register written, a flush, a load, a reset)
    output wire        tr_on,       // TC's E
    // the faster form (12.5): what the adapter's caches are told
    output wire        pd_req,      // the first clock of a read of the core that waits for its translation: the data cache
                                    //   may answer it from a recent line that is marked (ad_addr is the core's address then)
    output reg         pd_fl,       // the access at the adapter's data port is to a page mapped onto itself that this
                                    //   function code may read: its line may be marked (from the access's second clock on)
    output wire        pi_req,      // the same for a fetch (ai_addr is the core's address then)
    output wire        pi_fl,       // the fetch at the adapter's port is of such a page (always, while pi_req can be high)
    output wire        pi_en,       // pi_req without the core's request: from registers only, so early in the clock
    output wire        pd_go,       // (P1) the read that was shown with pd_req in the clock before is of one of the last
                                    //   pages (12.5.3): the data cache goes on with it as with a read of the 68020
    // (S9b, O-242) for an adapter that keeps registers of its own for the answers the core may see (12.7): the parts
    // of the gate on cd_ack and cd_berr, each from registers.  cd_nak: the adapter's acknowledge is not the core's
    // (a search's access, or the first part of an access in two).  ad_walk: its bus error is the search's.  cd_fnx:
    // the block's own bus error stands in the next clock.  The adapter's registers are then
    //   ack <= (its acknowledge of the next clock) && !cd_nak,   berr <= (its bus error of the next clock) && !ad_walk || cd_fnx
    // and equal cd_ack and cd_berr in every clock (cd_nak and ad_walk do not change in a clock before an answer).
    output wire        cd_nak,
    output wire        cd_fnx
);
    localparam [2:0] OP_REG = 3'd0, OP_FLA = 3'd1, OP_FLF = 3'd2, OP_FLE = 3'd3, OP_PLOAD = 3'd4, OP_PTEST = 3'd5;
    localparam [2:0] R_TC = 3'd0, R_MMUSR = 3'd1, R_SRP = 3'd2, R_CRP = 3'd3, R_TT0 = 3'd4, R_TT1 = 3'd5;

    // ---- the six registers (2.1) ---------------------------------------------------------------------------
    reg [31:0] tc    = 32'd0;
    reg [63:0] crp   = 64'd0;
    reg [63:0] srp   = 64'd0;
    reg [31:0] tt0   = 32'd0;
    reg [31:0] tt1   = 32'd0;
    reg [15:0] mmusr = 16'd0;
    wire       tc_e  = tc[31];
    assign tr_on = tc_e;
    assign k_rdata = k_reg == R_TC    ? {tc, 32'd0} :
                     k_reg == R_MMUSR ? {16'd0, mmusr, 32'd0} :
                     k_reg == R_SRP   ? srp :
                     k_reg == R_CRP   ? crp :
                     k_reg == R_TT0   ? {tt0, 32'd0} : {tt1, 32'd0};

    // the check of a value for TC (4.2): PS is 8 to 15 and PS + IS + the index fields up to the first zero is 32
    wire [31:0] tcv   = k_wdata[63:32] & 32'h83FFFFFF;
    // The sum has two clocks of its own: the fields in two halves, then the compare.  A command is taken in the
    // third clock of k_req (`k_rdy`), and the core holds its operands, so `tc_okr` is then the check of the value.
    reg  [5:0]  ts1 = 6'd0, ts2 = 6'd0;
    reg         tps = 1'b0, tc_okr = 1'b0, k_seen = 1'b0, k_rdy = 1'b0;
    wire        tc_ok = tps && ({1'b0, ts1} + {1'b0, ts2}) == 7'd32;
    always @(posedge clk) begin
        ts1 <= {2'd0, tcv[23:20]} + {2'd0, tcv[19:16]} + {2'd0, tcv[15:12]};
        ts2 <= tcv[15:12] == 4'd0 ? 6'd0 : {2'd0, tcv[11:8]}
             + (tcv[11:8]  == 4'd0 ? 6'd0 : {2'd0, tcv[7:4]}
             + (tcv[7:4]   == 4'd0 ? 6'd0 : {2'd0, tcv[3:0]}));
        tps <= tcv[23];
        tc_okr <= tc_ok;
        k_seen <= k_req; k_rdy <= k_req && k_seen;
    end

    // ---- the layout that TC names ----------------------------------------------------------------------------
    wire [3:0] t_is = tc[19:16], t_a = tc[15:12], t_b = tc[11:8], t_c = tc[7:4], t_d = tc[3:0];
    wire [2:0] ps3  = tc[22:20];            // the page size less 8 (a size below 8 passes no check and is taken as 8 more)
    // address bits 14 to 8 inside the page.  (T2, 12.8) With ISIDE they are seven flip-flops, written in the clock
    // that writes TC with the value's own PS field, so they are TC's in every clock; a check in simulation is below.
    function [6:0] pgm_of(input [2:0] p);
        pgm_of = {p > 3'd6, p > 3'd5, p > 3'd4, p > 3'd3, p > 3'd2, p > 3'd1, p > 3'd0};
    endfunction
    reg  [6:0] pgm_r = 7'd0;
    wire [6:0] pgm  = ISIDE != 0 ? pgm_r : pgm_of(ps3);
    wire [2:0] nlev = t_a == 4'd0 ? 3'd0 : t_b == 4'd0 ? 3'd1 : t_c == 4'd0 ? 3'd2 : t_d == 4'd0 ? 3'd3 : 3'd4;

    // ---- transparent translation (5.1) -----------------------------------------------------------------------
    function tt_m(input [31:0] t, input [2:0] fc, input [7:0] a, input we, input rmw);
        tt_m = t[15] && ((a ^ t[31:24]) & ~t[23:16]) == 8'd0 && ((fc ^ t[6:4]) & ~t[2:0]) == 3'd0
               && (t[8] || (!rmw && t[9] != we));
    endfunction
    // (T2, 12.8) What a transparent translation register says to a fetch, but for the address: E, the function code
    // (2 for the user, 6 for the supervisor) and the read/write field for a read.  Two flip-flops for each register,
    // written in the clocks that write the register, with the value it gets.
    function [1:0] tti_of(input [31:0] t);                                  // {supervisor, user}
        tti_of = {t[15] && ((3'd6 ^ t[6:4]) & ~t[2:0]) == 3'd0 && (t[8] || t[9]),
                  t[15] && ((3'd2 ^ t[6:4]) & ~t[2:0]) == 3'd0 && (t[8] || t[9])};
    endfunction
    function tt_a(input [31:0] t, input [7:0] a);
        tt_a = ((a ^ t[31:24]) & ~t[23:16]) == 8'd0;
    endfunction
    reg  [1:0] ti0 = 2'd0, ti1 = 2'd0;

    // ---- the translation cache (section 7) -------------------------------------------------------------------
    // Which entry a function code and an address have: the 9 address bits above the page offset, the two upper
    // ones flipped by function code bits 2 and 0 (O-180; the model's _ix).  So a page has four places, one each
    // for user data (1), user program (2), supervisor data (5) and supervisor program (6), and code and data of
    // one page do not take turns in one entry.  Function codes that differ only in bit 1 share a place, and so do
    // page X under one function code and page X + 128, + 256 or + 384 under another: the tag tells them apart.
    function [8:0] tlb_ix(input [2:0] fc, input [31:0] la, input [2:0] ps);
        case (ps)
            3'd0: tlb_ix = la[16:8];
            3'd1: tlb_ix = la[17:9];
            3'd2: tlb_ix = la[18:10];
            3'd3: tlb_ix = la[19:11];
            3'd4: tlb_ix = la[20:12];
            3'd5: tlb_ix = la[21:13];
            3'd6: tlb_ix = la[22:14];
            default: tlb_ix = la[23:15];
        endcase
        tlb_ix = tlb_ix ^ {fc[2], fc[0], 7'd0};
    endfunction

    // an entry: generation (4), function code (3), address bits 31 to 17 (15), B, WP, M, CI, physical bits 31 to 8 (24)
    reg  [49:0] tlb [0:511];
    // (S5, O-151) the memory's output has a register of its own: in the design the memory's answer came too late
    // in its clock for anything behind it, so a look-up has one clock more and `tlb_q` is what that register holds
    reg  [49:0] tlb_o;
    reg  [49:0] tlb_q;
    reg  [8:0]  tlb_ra;
    reg         tlb_we;
    reg  [8:0]  tlb_wa;
    reg  [49:0] tlb_wd;
    integer     ii;
    initial for (ii = 0; ii < 512; ii = ii + 1) tlb[ii] = 50'd0;
    always @(posedge clk) begin
        if (tlb_we) tlb[tlb_wa] <= tlb_wd;
        tlb_o <= tlb[tlb_ra];
        tlb_q <= tlb_o;
    end
    reg  [3:0]  gen = 4'd1;                 // an entry is valid when its generation is this one; 0 is never valid
    wire        q_v   = tlb_q[49:46] == gen;
    wire [2:0]  q_fc  = tlb_q[45:43];
    wire [14:0] q_tag = tlb_q[42:28];
    wire        q_b   = tlb_q[27];
    wire        q_wp  = tlb_q[26];
    wire        q_m   = tlb_q[25];
    wire [23:0] q_pp  = tlb_q[23:0];

    // ---- state ------------------------------------------------------------------------------------------------
    // (S9) Every state but S_IDLE has bit 5 set, and every state of the instruction port in which the adapter's address
    // is the block's has bit 3 set: "idle" and "the address is the block's" are one flip-flop each.
    localparam [5:0] S_IDLE = 6'd0, S_DLOOK = 6'd33, S_DOWN = 6'd34, S_D2 = 6'd35, S_DFLT = 6'd36, S_K1 = 6'd37, S_K2 = 6'd38,
                     S_KDONE = 6'd39, S_CLR = 6'd40, W_INIT = 6'd41, W_IS = 6'd42, W_PRE = 6'd43, W_ROOT = 6'd44,
                     W_ADDR = 6'd45, W_RD0 = 6'd46, W_A1 = 6'd47, W_RD1 = 6'd48, W_DESC = 6'd49, W_WB = 6'd50, W_FIN = 6'd51, S_DCHK = 6'd52, S_K3 = 6'd53, S_DRD = 6'd54, S_K1B = 6'd55;
    localparam [1:0] SRC_D = 2'd0, SRC_I = 2'd1, SRC_PLOAD = 2'd2, SRC_PTEST = 2'd3;
    localparam [3:0] I_IDLE = 4'd0, I_LOOK = 4'd1, I_OWN = 4'd9, I_WANT = 4'd3, I_WALKING = 4'd4, I_FLTP = 4'd5, I_FLT = 4'd6, I_CHK = 4'd8, I_RD = 4'd7;

    (* fsm_encoding = "none" *) reg [5:0]  m_st = S_CLR;
    wire       m_idle = !m_st[5];
    reg [8:0]  clr_cnt = 9'd0;
    reg        clr_k = 1'b0;                // the clearing loop was asked for by a command: answer it at the end
    reg        chg = 1'b0;                  // the command in hand changes the translation

    // the data port's choice
    reg        d_gate = 1'b1;               // the core's request passes as it is
    reg        x_req = 1'b0, x_ownr = 1'b0, x_lowr = 1'b0, x_walk = 1'b0, x_we = 1'b0, x_wsel = 1'b0, x_noack = 1'b0, x_dberr = 1'b0;
    reg [31:0] x_addr = 32'd0;
    reg [31:0] x_wdata = 32'd0;
    reg [1:0]  x_size = 2'd0;
    reg [1:0]  x_part = 2'd0;
    reg [3:1]  x_bs = 3'd0;
    reg [31:8] p1s = 24'd0;
    reg        split = 1'b0, p2 = 1'b0;
    // The translation cache's verdict.  The memory's output is late in its clock, so nothing depends on it but
    // the address registers' data inputs and the compare's parts below, each small enough for two levels of
    // logic and each a register.  The address and the choice are loaded as for a hit in every case, and the
    // request leaves in the next clock as `x_try && v_go` (`i_try && iv_go`).
    reg        x_try = 1'b0, i_try = 1'b0;
    reg        gA = 1'b0, gB = 1'b0, gP = 1'b0, gM = 1'b0, gCr = 1'b0, gC = 1'b0, gFl = 1'b0, rb = 1'b0, rwp = 1'b0, rm = 1'b0;
    reg        iA = 1'b0, iB = 1'b0, iCr = 1'b0, iC = 1'b0;

    // the address in hand: of a search, of a command, of an access's part
    reg [31:0] wla = 32'd0;
    reg [2:0]  wfc = 3'd0;
    reg        wwr = 1'b0, wrmw = 1'b0;
    reg [2:0]  level = 3'd0;
    reg        upd = 1'b0;
    reg [1:0]  src = 2'd0;
    reg [2:0]  kop = 3'd0;
    // PFLUSH with an address looks at the four places the page can have (one for each value of function code bits
    // 2 and 0): `fx` counts them and flips the two upper index bits, from the place of the instruction's own
    // function code on.  It is 0 at every other time.
    reg [1:0]  fx = 2'd0;

    // the search
    reg [31:0] sh = 32'd0, d0 = 32'd0, d1 = 32'd0, last = 32'd0, ea_r = 32'd0;
    reg [14:0] idx = 15'd0, idxr = 15'd0;
    reg [5:0]  pos = 6'd0;
    reg [2:0]  nx = 3'd0, n = 3'd0;
    reg [1:0]  lvl = 2'd0;
    reg        atfc = 1'b0, plong = 1'b0, tlong = 1'b0, ind = 1'b0, pg = 1'b0, rootpg = 1'b0, aftpg = 1'b0, stopl = 1'b0, mnew = 1'b0;
    reg        bB = 1'b0, bL = 1'b0, bI = 1'b0, wp = 1'b0, sv = 1'b0, m = 1'b0, ci = 1'b0;
    reg        fm = 1'b0;       // M of the entry of a failed search: bit 4 of the last descriptor fetched, 1 if none was (6.3)
    reg        r0 = 1'b0;       // the root pointer has type 0

    // the instruction port
    (* fsm_encoding = "none" *) reg [3:0]  i_st = I_IDLE;
    reg [29:0] il_addr = 30'd0, x_iaddr = 30'd0;
    reg        il_super = 1'b0, il_spec = 1'b0, x_ireq = 1'b0, x_iflt = 1'b0, iok = 1'b1;
    reg        i_fsp = 1'b0;                // the refusal on its way is of a guessed fetch without an entry, not of an entry with B
    // the faster form (12.5, S9)
    localparam F_D = (FAST & 1) != 0, F_I = (FAST & 2) != 0;
    localparam IS_X = ISIDE != 0 && F_I;    // (T2, 12.8; without F_I the block's address is at the adapter in every clock)
    reg        x_iid = 1'b0;                // the fetch at the adapter's port is of a page mapped onto itself
    reg        cw_q = 1'b0;                 // a write of the core was at the data port in the clock before
    reg        nopk = 1'b0;                 // a command is being carried out: the marks of the caches are not to be used
    // (P1) The last pages (12.5.3; form L of 12.5.1).  The block keeps, in flip-flops, the last pages whose
    // translation it has looked up and found mapped onto themselves: the page, the function code (data port) or the
    // supervisor bit (instruction port) that asked, and for data "a write has passed" (so the page is not protected
    // and its M is set).  An access of the core to one of them is let through as it is, as one that a transparent
    // translation register lets through: from its second clock, where the look-up's way takes it to the adapter in its
    // fourth.  A read that the data cache was shown in its first clock (pd_req) goes on there in the second with no
    // clock lost (pd_go).  Every one of them goes when the translation changes (where x_chg is made).
    localparam F_LD = (FAST & 4) != 0, F_LI = (FAST & 8) != 0;
    reg [26:0]    ld_k [0:LDN-1];           // the function code and the page's address bits 31 to 8
    reg [LDN-1:0] ld_v = {LDN{1'b0}}, ld_w = {LDN{1'b0}}, ld_hq = {LDN{1'b0}};
    reg [24:0]    li_k [0:LIN-1];           // the supervisor bit and the page's address bits 31 to 8
    reg [LIN-1:0] li_v = {LIN{1'b0}};
    reg [3:0]     ld_p = 4'd0, li_p = 4'd0; // the place that the next new page takes
    reg           lg = 1'b0;                // the core's access passes as one to such a page
    reg [LDN-1:0] ld_h;
    reg [LIN-1:0] li_h;
    integer       lx;
    always @* begin
        for (lx = 0; lx < LDN; lx = lx + 1)
            ld_h[lx] = ld_v[lx] && ld_k[lx][26:7] == {cd_fc, cd_addr[31:15]} && ((ld_k[lx][6:0] ^ cd_addr[14:8]) & ~pgm) == 7'd0;
        for (lx = 0; lx < LIN; lx = lx + 1)
            li_h[lx] = li_v[lx] && li_k[lx][24:7] == {ci_super, ci_addr[29:13]} && ((li_k[lx][6:0] ^ ci_addr[12:6]) & ~pgm) == 7'd0;
    end
    wire          x_idp  = x_addr[31:8] == wla[31:8];                       // the block's address is the logical one: mapped onto itself

    // ---- the data port, combinational -----------------------------------------------------------------------
    wire        d_fc7   = cd_fc == 3'd7;
    wire        tt_d    = tt_m(tt0, cd_fc, cd_addr[31:24], cd_we, cd_rmw) || tt_m(tt1, cd_fc, cd_addr[31:24], cd_we, cd_rmw);
    wire        tt_w    = tt_m(tt0, wfc, wla[31:24], wwr, wrmw) || tt_m(tt1, wfc, wla[31:24], wwr, wrmw);
    wire        d_ident = d_fc7 || tt_d;
    wire [2:0]  d_nb    = cd_size == 2'd0 ? 3'd1 : cd_size == 2'd1 ? 3'd2 : cd_size == 2'd2 ? 3'd4 : 3'd3;
    wire        d_lowx  = ({1'b0, cd_addr[1:0]} + d_nb) > 3'd4;            // the access leaves its long word
    wire        d_crossp = d_lowx && (&cd_addr[7:2]) && (&(cd_addr[14:8] | ~pgm));   // ... and its page
    wire        d_cross16 = d_lowx && (&cd_addr[23:2]);                      // ... and its 16 MB (a transparent register's unit)
    wire [2:0]  d_n1    = 3'd4 - {1'b0, cd_addr[1:0]};                       // bytes of the first part
    wire [2:0]  d_n2    = d_nb - d_n1;                                       // bytes of the second part, 1 to 3
    wire [31:0] d_la2   = {cd_addr[31:2] + 30'd1, 2'b00};                    // the second part's address
    function [1:0] szc(input [2:0] nb);
        szc = nb == 3'd1 ? 2'd0 : nb == 3'd2 ? 2'd1 : 2'd3;
    endfunction
    wire [31:0] d_wsh   = d_n2 == 3'd1 ? {8'd0, cd_wdata[31:8]} : d_n2 == 3'd2 ? {16'd0, cd_wdata[31:16]} : {24'd0, cd_wdata[31:24]};
    wire        d_new   = m_idle && !d_gate && cd_req && tc_e;              // the first clock of a request to be translated
    // (P1) one of the last pages, in one part, and a write only where a write has passed
    wire        ld_use  = F_LD && |(ld_h & ((cd_we || cd_rmw) ? ld_w : {LDN{1'b1}})) && !d_crossp;
    wire        li_use  = F_LI && |li_h && !nopk;                           // (not while a command is carried out: rule 7 of 12.5.2)

    // the compare with the address in hand, in registered parts: valid in the clock after the memory's answer
    wire        eq_p    = q_tag[2:0] == wla[19:17];
    wire        eq_f    = q_fc == wfc;
    wire        q_wpw   = wr_w && q_wp;                                     // a write to a protected page
    always @(posedge clk) begin
        gA  <= q_v && q_tag[14:11] == wla[31:28];
        gB  <= q_tag[10:3] == wla[27:20];
        gP  <= eq_p;
        gM  <= ((q_fc ^ wfc) & k_mask) == 3'd0;                             // PFLUSH with an address: the entry's function code is selected (8.2)
        gCr <= eq_p && eq_f;
        gC  <= eq_p && eq_f && !q_b && !q_wpw && !(wr_w && !q_m);           // 5.2 rule 5 (rules 1 and 4: a search)
        gFl <= q_b || q_wpw;                                                // rules 2 and 3
        rb  <= q_b; rwp <= q_wp; rm <= q_m;
    end
    wire        w_hit   = gA && gB && gCr;
    wire        w_pgeq  = gA && gB && gP;                                   // the same page, whatever the function code
    wire        w_fsel  = w_pgeq && gM;                                     // ... and a function code that PFLUSH's mask selects
    wire        v_go    = gA && gB && gC;
    wire        v_flt   = w_hit && gFl;
    wire [31:8] w_pa    = {q_pp[23:7], (wla[14:8] & pgm) | (q_pp[6:0] & ~pgm)};
    wire        wr_w    = wwr || wrmw;                                      // a read-modify-write counts as a write (5.2)

    // ---- the instruction port, combinational ----------------------------------------------------------------
    wire [2:0]  i_fc    = {ci_super, 2'b10};
    wire        tt_io   = tt_m(tt0, i_fc, ci_addr[29:22], 1'b0, 1'b0) || tt_m(tt1, i_fc, ci_addr[29:22], 1'b0, 1'b0);
    wire        tt_in   = ((ci_super ? ti0[1] : ti0[0]) && tt_a(tt0, ci_addr[29:22]))
                       || ((ci_super ? ti1[1] : ti1[0]) && tt_a(tt1, ci_addr[29:22]));
    wire        tt_i    = ISIDE != 0 ? tt_in : tt_io;
    wire        i_same  = ci_req && ci_addr == il_addr && ci_super == il_super;
    wire        eq_ip   = q_tag[2:0] == il_addr[17:15] && q_fc == {il_super, 2'b10};
    always @(posedge clk) begin
        iA  <= q_v && q_tag[14:11] == il_addr[29:26];
        iB  <= q_tag[10:3] == il_addr[25:18];
        iCr <= eq_ip;
        iC  <= eq_ip && !q_b;
    end
    wire        i_hit   = iA && iB && iCr;                                  // (as w_hit: in the clock after the answer)
    wire        iv_go   = iA && iB && iC;
    wire [29:6] i_pa    = {q_pp[23:7], (il_addr[12:6] & pgm) | (q_pp[6:0] & ~pgm)};
    wire        w_sel   = m_st == S_D2 || m_st == S_K1;
    wire        i_grant = !d_new && !w_sel && !tlb_we;
    // (S5) The order of a write and a later fetch.  The core runs on while a write waits, and without this block the
    // adapter sees the write no later than any fetch asked for after it (its caches then give the fetch the new
    // word: code that changes itself and runs on without a cache clear).  Here a write can wait for its look-up
    // or for a search of the tables while a fetch finds its translation at once, so a fetch does not start while
    // a write of the core is in the block and has not been shown to the adapter (`d_wpend`; one clock longer than
    // needed, which keeps the adapter's request out of it).  A fetch that was asked for before the write goes on:
    // without the block it could see the old word as well.
    wire        d_wpend = tc_e && cd_req && cd_we && !d_gate && !(x_req && !x_walk);

    always @* begin
        if (d_new)      tlb_ra = tlb_ix(cd_fc, cd_addr, ps3);
        else if (w_sel) tlb_ra = tlb_ix(wfc, wla, ps3) ^ {fx, 7'd0};
        else            tlb_ra = tlb_ix(i_fc, {ci_addr, 2'b00}, ps3);
    end

    // ---- the search, combinational ---------------------------------------------------------------------------
    wire [3:0]  w_nx   = nx == 3'd0 ? t_a : nx == 3'd1 ? t_b : nx == 3'd2 ? t_c : nx == 3'd3 ? t_d : 4'd0;
    wire [3:0]  amt    = m_st == W_IS ? t_is : w_nx;
    wire [46:0] shx    = {15'd0, sh} << amt;
    wire [14:0] idxn   = shx[46:32];                                        // the next level's index
    wire [31:0] shn    = shx[31:0];
    wire        islast = atfc ? nlev == 3'd0 : ({1'b0, lvl} + 3'd1) >= nlev;
    wire [1:0]  dt     = d0[1:0];
    wire        lim_ref = d0[31] ? idxr < d0[30:16] : idxr > d0[30:16];     // rule L (Q8)
    // (S9b) The two verdicts that W_DESC's choice of the next state and of a write-back's request waited for longest
    // are taken from registers there: "this is the last level" (from TC's fields, the level's number and FCL) and the
    // limit's compare of a long descriptor.  Their operands stand a clock or more before W_DESC: the level's number
    // and FCL change in W_ROOT and W_DESC, and W_ADDR and a read come before the next W_DESC; a long descriptor's
    // first word and the index are there before its second word is asked for.  (A short descriptor has no limit, and
    // W_ROOT has a verdict of its own, below.)  A check in simulation is below.
    reg         islast_q = 1'b0, lim_q = 1'b0;
    always @(posedge clk) begin islast_q <= islast; lim_q <= lim_ref; end
    // (S9c, O-251 form b) The root pointer's limit in W_ROOT.  The first index is made a second time, by a shifter of
    // its own straight from the logical address, into a register in every clock; the compare with the root's limit
    // is made on that register and goes into a second one, and W_ROOT takes its verdict from there.  The logical
    // address, the function code, TC and the two root pointers are loaded in S_IDLE or S_DOWN only, so they stand
    // from W_INIT on: the index's copy is the search's from W_IS on, d0 is the root's first word from W_IS on, and
    // the verdict is the search's in W_PRE already, a clock before W_ROOT looks at it.  No clock moves.  A check in
    // simulation is below.
    // The shifter gives what the two shifts of W_IS and W_PRE give with the shared one (left by IS, then TIA bits from
    // the top), as one shift for the 15 bits that are wanted: the index's lowest bit is the address's bit
    // 32 - IS - TIA, so the address goes right by that much, a step for each bit of the amount, and what lies above
    // the index's TIA bits is taken away.  (About 200 cells as the mapper builds it; the two plain shifts: about 480.)
    wire [4:0]  rs_s   = {1'b0, t_is} + {1'b0, t_a};                        // IS + TIA: 32 minus the index's lowest bit
    wire [4:0]  rs_r   = 5'd0 - rs_s;                                       // the shift to the right (32 for 0: no index then)
    reg  [29:0] rs1;
    reg  [21:0] rs2;
    reg  [17:0] rs3;
    reg  [15:0] rs4;
    reg  [14:0] rsx;
    integer     ri;
    always @* begin
        for (ri = 0; ri < 30; ri = ri + 1) rs1[ri] = rs_r[4] ? (ri < 16 && wla[ri < 16 ? ri + 16 : 0]) : wla[ri];
        for (ri = 0; ri < 22; ri = ri + 1) rs2[ri] = rs_r[3] ? rs1[ri + 8] : rs1[ri];
        for (ri = 0; ri < 18; ri = ri + 1) rs3[ri] = rs_r[2] ? rs2[ri + 4] : rs2[ri];
        for (ri = 0; ri < 16; ri = ri + 1) rs4[ri] = rs_r[1] ? rs3[ri + 2] : rs3[ri];
        for (ri = 0; ri < 15; ri = ri + 1) rsx[ri] = (rs_r[0] ? rs4[ri + 1] : rs4[ri]) && {28'd0, t_a} > ri;
    end
    reg  [14:0] ridx_q = 15'd0;
    reg         rlim_q = 1'b0;
    always @(posedge clk) begin
        ridx_q <= rsx;
        rlim_q <= d0[31] ? ridx_q < d0[30:16] : ridx_q > d0[30:16];
    end
    wire        wp_n   = wp || d0[2];
    wire        sv_n   = sv || (plong && d0[8] && !wfc[2]);
    wire [31:0] nd_pg  = d0 | 32'h8 | ((wr_w && !wp_n) ? 32'h10 : 32'h0);
    wire        lstop  = n >= level;                                        // PTEST's level is reached
    wire [31:0] dsel   = plong ? d1 : d0;
    // a table address is the descriptor's bits 31 to 4 (6.1, Q14); an indirect descriptor's address its bits 31 to 2
    wire [31:0] ea     = ind ? {dsel[31:2], 2'b00}
                             : {dsel[31:4], 4'b0000} + (tlong ? {14'd0, idx, 3'b000} : {15'd0, idx, 2'b00});
    reg  [31:0] lowm;
    integer     jj;
    always @* for (jj = 0; jj < 32; jj = jj + 1) lowm[jj] = rootpg || {26'd0, pos} > jj;
    // a page address is taken with its bits inside the page as zeros (Q15; a root of type page: Q14)
    wire [31:0] phys   = {dsel[31:15], dsel[14:8] & ~pgm, 8'd0} + (wla & lowm);
    wire        e_b    = bI || sv;                                          // the entry's B (6.4)
    wire [63:0] root   = (tc[25] && wfc[2]) ? srp : crp;

    always @* begin
        tlb_we = 1'b0;
        tlb_wa = tlb_ix(wfc, wla, ps3) ^ {fx, 7'd0};
        tlb_wd = {gen, wfc, wla[31:17], e_b, wp, e_b ? fm : m, ci, phys[31:8]};
        if (m_st == S_CLR) begin
            tlb_we = 1'b1;
            tlb_wa = clr_cnt;
            tlb_wd = 50'd0;
        end else if (m_st == S_K3 && kop == OP_FLE) begin
            tlb_we = w_fsel;
            tlb_wd = 50'd0;
        end else if (m_st == W_FIN)
            tlb_we = src != SRC_PTEST;                                      // PTEST makes no entry
    end

    // ---- the ports ------------------------------------------------------------------------------------------------
    assign ai_req   = tc_e ? (x_ireq || (i_try && iv_go)) : ci_req;
    // (S9) With the faster form the core's own address is at the adapter whenever the block has no request of its
    // own there, so that the instruction cache can answer it.  (With E just cleared the state may still be one of
    // the block's own for a clock: the address is then the core's, as the request is.)
    assign ai_xs    = F_I ? (i_st[3] && tc_e) : tc_e;
    assign ai_xa    = x_iaddr;
    assign ai_addr  = ai_xs ? x_iaddr : ci_addr;
    assign ai_super = ci_super;
    assign ci_ack   = (ai_ack && iok) || x_iflt;
    assign ci_berr  = (ai_berr && iok) || x_iflt;
    assign ci_ok    = iok;
    assign ci_flt   = x_iflt;

    // (S9g) The request at the adapter's data port, and the leave for the data cache to answer by itself, are made of
    // few registers each: both are on the way from the core's request into the data cache's state, which was the
    // longest path of three placements of sixteen.
    //   x_go: "the look-up has found the entry and it lets the access through" (x_try && v_go) as one register.  It is
    //   loaded in S_DLOOK, the clock in which x_try is set, with the whole compare that gA, gB and gC make in parts
    //   from the same registers (the memory's output register, wla, wfc, the write flags), so in S_DCHK it is the three
    //   parts' AND; in every other clock x_try is low and so is x_go.
    //   pd_a: "the block is idle, translating, its gate is closed and the translation has not just changed" as one
    //   register: what the sequencer below does to m_st, d_gate and x_chg, written once more for this one question
    //   (`pd_nx`; TC's E changes only with a command, which leaves S_IDLE, and with a reset).
    // A check in simulation compares both with the old expressions in every clock.
    reg         x_go = 1'b0, pd_a = 1'b0;
    reg         pd_nx;
    always @* case (m_st)
        S_IDLE:  pd_nx = cd_req ? (d_gate && (ad_ack || ad_berr)) : k_req ? !k_rdy : !(i_st == I_WANT && i_same);
        S_DLOOK: pd_nx = F_D && ad_ack && !d_gate;
        S_DOWN:  pd_nx = (ad_ack || ad_berr) && !(!ad_berr && split && !p2) && !d_gate;
        S_DFLT:  pd_nx = !d_gate;
        S_KDONE: pd_nx = !d_gate && !chg;
        S_CLR:   pd_nx = clr_cnt == 9'd511 && !clr_k && !d_gate;
        W_FIN:   pd_nx = src == SRC_I && !d_gate;
        S_DRD, S_D2, S_DCHK, S_K1, S_K1B, S_K2, S_K3, W_INIT, W_IS, W_PRE, W_ROOT, W_ADDR, W_RD0, W_A1, W_RD1, W_DESC, W_WB:
                 pd_nx = 1'b0;
        default: pd_nx = !d_gate;                                           // (no state: the sequencer goes to S_IDLE)
    endcase
    always @(posedge clk) begin
        x_go <= !rst && m_st == S_DLOOK && !(F_D && ad_ack)
                && q_v && q_tag[14:3] == wla[31:20] && eq_p && eq_f && !q_b && !q_wpw && !(wr_w && !q_m);
        pd_a <= !rst && tc_e && pd_nx;
    end
    assign ad_req   = (cd_req && d_gate) || x_req || x_go;
    assign ad_addr  = {x_ownr ? x_addr[31:8] : cd_addr[31:8], x_lowr ? x_addr[7:0] : cd_addr[7:0]};
    assign ad_we    = x_walk ? x_we : cd_we;
    assign ad_size  = x_ownr ? x_size : cd_size;
    assign ad_wdata = x_wsel ? x_wdata : cd_wdata;
    assign ad_fc    = x_walk ? 3'd5 : cd_fc;
    assign ad_rmw   = cd_rmw && !x_walk;
    assign ad_walk  = x_walk;
    assign cd_ack   = ad_ack && !x_noack;
    assign cd_berr  = (ad_berr && !x_walk) || x_dberr;
    assign cd_part  = x_part;
    assign cd_rdata = {x_bs[3] ? p1s[31:24] : ad_rdata[31:24], x_bs[2] ? p1s[23:16] : ad_rdata[23:16],
                       x_bs[1] ? p1s[15:8] : ad_rdata[15:8], ad_rdata[7:0]};
    assign cd_pdata = p1s;
    assign cd_nak   = x_noack;
    // (the two places of the sequencer below that raise x_dberr, as one equation)
    assign cd_fnx   = !rst && ((m_st == S_DCHK && !v_go && v_flt) || (m_st == W_FIN && src == SRC_D && (e_b || (wr_w && wp))));
`ifndef SYNTHESIS
    // (S9b; in simulation only) the search's registered verdicts are the ones of W_DESC's own clock
    always @(posedge clk) if (!rst && m_st == W_DESC && (islast_q !== islast || (plong && lim_q !== lim_ref))) begin
        $display("cr_mmu: the search's registered verdicts (last level %b, limit %b) are not the ones of this clock (%b, %b)",
                 islast_q, lim_q, islast, lim_ref);
        $stop;
    end
    // (S9c; in simulation only) the root's index from its own shifter and the root's registered verdict are the ones
    // of W_ROOT's own clock
    always @(posedge clk) if (!rst && m_st == W_ROOT && (ridx_q !== idxr || rlim_q !== lim_ref)) begin
        $display("cr_mmu: the root's own index and registered verdict (%h, %b) are not the ones of this clock (%h, %b)",
                 ridx_q, rlim_q, idxr, lim_ref);
        $stop;
    end
    // (and, in every clock, its shifter gives what the two plain shifts give)
    wire [46:0] rs_pl = {15'd0, wla << t_is} << t_a;
    always @(posedge clk) if (!rst && rsx !== rs_pl[46:32]) begin
        $display("cr_mmu: the root's own shifter gives %h where the two shifts give %h (address %h, IS %d, TIA %d)",
                 rsx, rs_pl[46:32], wla, t_is, t_a);
        $stop;
    end
    // (S9g; in simulation only) the two registers on the data request's way are the old expressions in every clock
    always @(posedge clk) if (x_go !== (x_try && v_go) || pd_a !== (m_idle && !d_gate && tc_e && !x_chg)) begin
        $display("cr_mmu: x_go (%b) is not x_try && v_go (%b), or pd_a (%b) is not idle, gate closed, E and no change (%b)",
                 x_go, x_try && v_go, pd_a, m_idle && !d_gate && tc_e && !x_chg);
        $stop;
    end
    // (T2, 12.8; in simulation only) the flip-flops that stand for a part of TC, TT0 and TT1 are those parts in every
    // clock, and the fetch's transparent verdict from them is the one from the registers
    always @(posedge clk) if (pgm_r !== pgm_of(ps3) || ti0 !== tti_of(tt0) || ti1 !== tti_of(tt1) || (!rst && tt_in !== tt_io)) begin
        $display("cr_mmu: the page mask's flip-flops (%b), a transparent register's fetch bits (%b %b) or the fetch's verdict (%b) are not the registers' (%b, %b %b, %b)",
                 pgm_r, ti0, ti1, tt_in, pgm_of(ps3), tti_of(tt0), tti_of(tt1), tt_io);
        $stop;
    end
    // (in simulation only: every bench stops in the clock in which the block's own bus error is not what cd_fnx said
    // in the clock before)
    reg         fnx_q = 1'b0;
    always @(posedge clk) begin
        fnx_q <= cd_fnx;
        if (!rst && fnx_q !== x_dberr) begin
            $display("cr_mmu: the block's bus error (%b) is not what cd_fnx said a clock before (%b)", x_dberr, fnx_q);
            $stop;
        end
    end
`endif
    assign x_own    = x_ownr;
    assign x_low    = x_lowr;
    assign x_adr    = x_addr;
    // (S9) What the caches may answer by themselves.  A read or a fetch of the core, in the first clock in which the
    // block sees it, is shown to the cache with the core's own address; the cache answers it if the line is one of its
    // recent lines and is marked for this address space, and the block then sees the acknowledge and drops its own
    // look-up, which has started beside it.  A line is marked when the block itself has brought an access to it and
    // the page is mapped onto itself (pd_fl, pi_fl); every mark goes with x_chg.
    //   - data: reads only, of function codes 1, 2, 5 and 6, and not in the clock of x_chg;
    //   - fetches: not from the second clock of a write of the core to its acknowledge (the write may still be inside
    //     the block, where the instruction cache does not see it: 12.3, the order of a write and a later fetch), and
    //     not from the clock after a command is taken to the clock of x_chg.
    assign pd_req   = F_D && pd_a && cd_req && !cd_we && !cd_rmw && (cd_fc[1] ^ cd_fc[0]);
    assign pi_en    = F_I && tc_e && i_st == I_IDLE && !cw_q && !nopk && !x_chg;
    assign pi_req   = pi_en && ci_req;
    assign pd_go    = lg;
    // (S9f, O-280, repair b) A mark belongs to the address space of the translation it came from.  The block's own
    // request stands at the adapter beside the core's supervisor bit, and that bit can change under it (MOVE to SR,
    // RTE, an exception: the block then drops the request in the next clock, but in this one it still stands).  So a
    // request of the block's own allows a mark only while the core's bit is the one it was looked up with.
    assign pi_fl    = F_I && tc_e && (!i_st[3] || (x_iid && ci_super == il_super));

    // ---- the sequencer ----------------------------------------------------------------------------------------------
    always @(posedge clk) begin
        k_done  <= 1'b0;
        x_chg   <= 1'b0;
        cw_q    <= cd_req && cd_we;
        pd_fl   <= F_D && x_ownr && !x_walk && src == SRC_D && !split && x_addr[31:8] == wla[31:8] && (wfc[1] ^ wfc[0]);

        // -- the instruction port (only with TC's E set; otherwise it is a wire) --
        if (!tc_e) begin
            i_st <= I_IDLE; x_ireq <= 1'b0; x_iflt <= 1'b0; iok <= 1'b1; i_try <= 1'b0;
        end else case (i_st)
            I_IDLE: begin
                // (S9) an acknowledge in the next clock can only be the instruction cache's own answer to the address
                // the core shows now (pi_req): it counts.  (In the first clock here after a request of the block's
                // own, `iok` is still low, and an answer to that request is dropped as before.)
                x_iflt <= 1'b0; iok <= F_I;
                // (T2, 12.8) The block's address register takes the core's address in every clock of this state: it
                // is at the adapter only in I_CHK and I_OWN, and the one way from here to I_OWN is the line below
                // that loaded it.  So what the transparent registers and the last pages say is no part of its path.
                if (IS_X) begin x_iaddr <= ci_addr; x_iid <= 1'b1; end
                if (ci_req && !(F_I && ai_ack)) begin           // (with ai_ack: the request the cache has just answered)
                    il_addr <= ci_addr; il_super <= ci_super; il_spec <= ci_spec;
                    if (d_wpend) ;                              // (a write of the core goes first)
                    else if (tt_i || li_use) begin x_iaddr <= ci_addr; x_iid <= 1'b1; x_ireq <= 1'b1; i_st <= I_OWN; end
                    else if (i_grant) i_st <= I_RD;
                end
            end
            I_RD: begin                                 // the memory's own output register
                iok <= 1'b0;
                i_st <= (i_same && !(F_I && ai_ack)) ? I_LOOK : I_IDLE;     // (ai_ack: the cache has answered the fetch)
            end
            I_LOOK: begin                               // the memory's answer: only into registers
                x_iaddr <= {i_pa, il_addr[5:0]};
                x_iid <= i_pa == il_addr[29:6];
                if (!i_same) i_st <= I_IDLE;
                else begin i_try <= 1'b1; i_st <= I_CHK; end
            end
            I_CHK: begin                                // with a hit the request is with the adapter in this clock
                i_try <= 1'b0;
                if (!i_same) i_st <= I_IDLE;
                else if (iv_go) begin
                    x_ireq <= 1'b1; iok <= 1'b1; i_st <= I_OWN;
                    if (F_LI && x_iid) begin                    // (P1) the page is mapped onto itself: one of the last pages now
                        li_k[li_p] <= {il_super, il_addr[29:6]}; li_v[li_p] <= 1'b1;
                        li_p <= li_p == LIN - 1 ? 4'd0 : li_p + 4'd1;
                    end
                end
                // (S5) a guess is refused only while it still is one: the core may have found it right since the
                // request was first seen, and then the fetch is the program's and its page is searched for
                else if (i_hit) begin i_fsp <= 1'b0; i_st <= I_FLTP; end
                else if (il_spec && ci_spec && SPEC_NOSEARCH != 0) begin i_fsp <= 1'b1; i_st <= I_FLTP; end
                else i_st <= I_WANT;
            end
            I_OWN: begin
                // an answer of the next clock is the core's only if it shows this address now; one answer ends the request
                if (!i_same || (ai_ack && iok)) begin x_ireq <= 1'b0; iok <= 1'b0; i_st <= I_IDLE; end
                else iok <= 1'b1;
            end
            I_WANT: if (!i_same) i_st <= I_IDLE;        // (the sequencer below takes it from here to I_WALKING)
            // until the search ends.  (T2, 12.8) The search's address is taken in every clock of it; its last clock
            // (W_FIN) is the one that counts, and the address is not at the adapter before I_OWN.
            I_WALKING: if (IS_X) x_iaddr <= phys[31:2];
            I_FLTP: if (!i_same) i_st <= I_IDLE;
                    else if (i_fsp && !ci_spec) i_st <= I_WANT;         // (the guess came true in this clock or the one before)
                    else begin x_iflt <= 1'b1; i_st <= I_FLT; end
            default: begin x_iflt <= 1'b0; i_st <= I_IDLE; end
        endcase

        // -- the data port, the commands and the search --
        case (m_st)
            S_IDLE: begin
                if (d_gate && cd_req) begin                         // the core's access is on its way as it is
                    if (ad_ack || ad_berr) begin d_gate <= !tc_e; lg <= 1'b0; end
                end else if (cd_req && !tc_e) begin
                    d_gate <= 1'b1;                                 // it waited for a search: now it passes
                end else if (cd_req) begin                          // d_new: the first clock of a request to be translated
                    p2 <= 1'b0; x_part <= 2'd0;
                    wla <= cd_addr; wfc <= cd_fc; wwr <= cd_we; wrmw <= cd_rmw;
                    src <= SRC_D; upd <= 1'b1; level <= 3'd7;
                    ld_hq <= ld_h;
                    if (d_ident && !(d_cross16 && !d_fc7)) begin
                        d_gate <= 1'b1;                             // function code 7, or transparent: as it is
                    end else if (ld_use && !d_ident) begin
                        d_gate <= 1'b1; lg <= 1'b1;                 // (P1) one of the last pages: as it is
                    end else begin
                        split <= d_ident ? d_cross16 : d_crossp;
                        if (d_ident) begin                          // transparent, and its second part in another 16 MB
                            x_addr <= cd_addr; x_ownr <= 1'b1; x_lowr <= 1'b0; x_req <= 1'b1;
                            x_size <= szc(d_n1); x_wsel <= 1'b1; x_wdata <= d_wsh; x_noack <= 1'b1; x_bs <= 3'd0;
                            m_st <= S_DOWN;
                        end else
                            m_st <= S_DRD;
                    end
                end else begin
                    d_gate <= !tc_e; lg <= 1'b0;
                    if (k_req && !k_rdy) begin
                        // (the operands' first two clocks)
                    end else if (k_req) begin
                        nopk <= 1'b1;
                        wla <= k_addr; wfc <= k_fc; wwr <= k_wr; wrmw <= 1'b0; kop <= k_op;
                        k_inv <= 1'b0;
                        chg <= !(k_op == OP_PTEST || (k_op == OP_REG && k_reg == R_MMUSR));
                        case (k_op)
                            OP_REG: begin
                                case (k_reg)
                                    R_TC: begin
                                        tc <= {tcv[31] && tc_okr, tcv[30:0]}; pgm_r <= pgm_of(tcv[22:20]);
                                        k_inv <= tcv[31] && !tc_okr;
                                        d_gate <= !(tcv[31] && tc_okr);
                                    end
                                    R_MMUSR: mmusr <= k_wdata[47:32] & 16'hEE47;
                                    R_SRP: begin srp <= k_wdata; k_inv <= k_wdata[33:32] == 2'd0; end
                                    R_CRP: begin crp <= k_wdata; k_inv <= k_wdata[33:32] == 2'd0; end
                                    R_TT0: begin tt0 <= k_wdata[63:32] & 32'hFFFF8777; ti0 <= tti_of(k_wdata[63:32] & 32'hFFFF8777); end
                                    R_TT1: begin tt1 <= k_wdata[63:32] & 32'hFFFF8777; ti1 <= tti_of(k_wdata[63:32] & 32'hFFFF8777); end
                                    default: ;
                                endcase
                                // the flush is made also when the configuration exception is taken (Q12)
                                if (k_reg != R_MMUSR && !k_fd) begin
                                    if (gen == 4'd15) begin clr_cnt <= 9'd0; clr_k <= 1'b1; m_st <= S_CLR; end
                                    else begin gen <= gen + 4'd1; k_done <= 1'b1; m_st <= S_KDONE; end
                                end else begin k_done <= 1'b1; m_st <= S_KDONE; end
                            end
                            OP_FLA, OP_FLF: begin                   // by function code: all entries (section 7, D-2)
                                if (gen == 4'd15) begin clr_cnt <= 9'd0; clr_k <= 1'b1; m_st <= S_CLR; end
                                else begin gen <= gen + 4'd1; k_done <= 1'b1; m_st <= S_KDONE; end
                            end
                            OP_FLE: m_st <= S_K1;                   // with an address: the page's four places in turn (`fx`)
                            OP_PLOAD: begin /* no look at TT0 and TT1 (Q17) */ src <= SRC_PLOAD; upd <= 1'b1; level <= 3'd7; d_gate <= 1'b0; m_st <= W_INIT; end
                            OP_PTEST: begin
                                src <= SRC_PTEST; upd <= 1'b0; level <= k_level;
                                if (k_level == 3'd0) m_st <= S_K1;
                                else begin d_gate <= 1'b0; m_st <= W_INIT; end
                            end
                            default: begin k_done <= 1'b1; m_st <= S_KDONE; end
                        endcase
                    end else if (tc_e && i_st == I_WANT && i_same) begin    // a search for the instruction port
                        wla <= {il_addr, 2'b00}; wfc <= {il_super, 2'b10}; wwr <= 1'b0; wrmw <= 1'b0;
                        src <= SRC_I; upd <= 1'b1; level <= 3'd7;
                        i_st <= I_WALKING;
                        d_gate <= 1'b0;
                        m_st <= W_INIT;
                    end
                end
            end

            // the translation cache's answer for the part in hand (wla, wfc)
            // (the memory's answer goes only into registers: the compare's parts, and the address as for a hit)
            S_DRD: m_st <= S_DLOOK;                                  // the memory's own output register
            S_DLOOK: if (F_D && ad_ack) m_st <= S_IDLE;                  // (S9) the data cache has answered the read by itself
            else begin
                x_addr <= {w_pa, wla[7:0]};
                x_ownr <= 1'b1; x_lowr <= p2; x_try <= 1'b1;
                x_size <= !split ? cd_size : p2 ? szc(d_n2) : szc(d_n1);
                x_wsel <= split && !p2; x_wdata <= d_wsh; x_noack <= split && !p2;
                x_bs <= p2 ? {1'b1, d_n2 <= 3'd2, d_n2 == 3'd1} : 3'd0;
                m_st <= S_DCHK;
            end
            // with a hit the request is with the adapter in this clock (x_try && v_go) and stays (x_req)
            S_DCHK: begin
                x_try <= 1'b0;
                if (v_go) begin
                    x_req <= 1'b1; m_st <= S_DOWN;
                    // (P1) the page is mapped onto itself, the access is in one part and of data or program space:
                    // one of the last pages now, or, if it is one already, one that a write has passed
                    if (F_LD && !split && x_idp && (wfc[1] ^ wfc[0])) begin
                        if (|ld_hq) ld_w <= ld_w | (ld_hq & {LDN{wr_w}});
                        else begin
                            ld_k[ld_p] <= {wfc, wla[31:8]}; ld_v[ld_p] <= 1'b1; ld_w[ld_p] <= wr_w;
                            ld_p <= ld_p == LDN - 1 ? 4'd0 : ld_p + 4'd1;
                        end
                    end
                end else begin
                    x_ownr <= 1'b0; x_lowr <= 1'b0; x_wsel <= 1'b0; x_noack <= 1'b0;
                    if (v_flt) begin x_dberr <= 1'b1; m_st <= S_DFLT; end
                    else m_st <= W_INIT;
                end
            end
            // the access, or a part of it, is with the adapter
            S_DOWN: if (ad_ack || ad_berr) begin
                x_req <= 1'b0; x_ownr <= 1'b0; x_lowr <= 1'b0; x_wsel <= 1'b0; x_noack <= 1'b0;
                if (!ad_berr && split && !p2) begin                 // the first part is done: now the second
                    p1s <= d_n2 == 3'd1 ? ad_rdata[23:0] : d_n2 == 3'd2 ? {ad_rdata[15:0], 8'd0} : {ad_rdata[7:0], 16'd0};
                    p2 <= 1'b1; x_part <= d_n1[1:0];
                    wla <= d_la2;
                    m_st <= S_D2;
                end else begin
                    x_part <= 2'd0; x_bs <= 3'd0;
                    m_st <= S_IDLE;
                end
            end
            S_D2: begin
                if (tt_w) begin
                    x_addr <= wla; x_ownr <= 1'b1; x_lowr <= 1'b1; x_req <= 1'b1; x_size <= szc(d_n2);
                    x_bs <= {1'b1, d_n2 <= 3'd2, d_n2 == 3'd1};
                    m_st <= S_DOWN;
                end else
                    m_st <= S_DRD;
            end
            S_DFLT: begin x_dberr <= 1'b0; x_part <= 2'd0; x_bs <= 3'd0; m_st <= S_IDLE; end

            // PTEST of level 0: one look.  PFLUSH with an address: four, one for each place the page can have; at
            // each the entry is removed if it is of that page and its function code is one the mask selects
            S_K1: m_st <= S_K1B;
            S_K1B: m_st <= S_K2;                                    // (the memory's own output register)
            S_K2: m_st <= S_K3;                                     // (the compare's parts are registered)
            S_K3: begin
                if (kop == OP_PTEST) begin                          // 8.3 (an entry with B: B, I and its M; not W)
                    mmusr <= {w_hit && rb, 3'b000, w_hit && !rb && rwp, !w_hit || rb, w_hit && rm, 2'b00, tt_w, 6'd0};
                    k_a <= 32'd0; k_aw <= 1'b0;
                end
                if (kop == OP_FLE && fx != 2'd3) begin              // the next of the four places
                    fx <= fx + 2'd1;
                    m_st <= S_K1;
                end else begin fx <= 2'd0; k_done <= 1'b1; m_st <= S_KDONE; end
            end
            S_KDONE: begin
                x_chg <= chg; nopk <= 1'b0;
                if (chg) begin ld_v <= {LDN{1'b0}}; li_v <= {LIN{1'b0}}; end    // (P1) the last pages go with the marks
                if (tc_e) begin i_st <= I_IDLE; x_ireq <= 1'b0; x_iflt <= 1'b0; iok <= 1'b0; i_try <= 1'b0; end  // no fetch goes on with what was
                m_st <= S_IDLE;
            end
            S_CLR: begin
                clr_cnt <= clr_cnt + 9'd1;
                if (clr_cnt == 9'd511) begin
                    gen <= 4'd1;
                    clr_k <= 1'b0;
                    if (clr_k) begin k_done <= 1'b1; m_st <= S_KDONE; end
                    else m_st <= S_IDLE;
                end
            end

            // ---- the table search (6.3) ----
            W_INIT: begin
                sh <= wla; d0 <= root[63:32]; d1 <= root[31:0]; plong <= 1'b1;
                n <= 3'd0; last <= 32'd0; nx <= 3'd0; lvl <= 2'd0;
                atfc <= 1'b0; ind <= 1'b0; pg <= 1'b0; rootpg <= 1'b0;
                bB <= 1'b0; bL <= 1'b0; bI <= 1'b0; wp <= 1'b0; sv <= 1'b0; m <= 1'b0; ci <= 1'b0;
                fm <= 1'b1; r0 <= 1'b0;
                x_walk <= 1'b1; x_ownr <= 1'b1; x_lowr <= 1'b1; x_wsel <= 1'b1; x_noack <= 1'b1;
                m_st <= W_IS;
            end
            W_IS:  begin sh <= shn; pos <= 6'd32 - {2'd0, t_is}; m_st <= W_PRE; end
            W_PRE: begin idxr <= idxn; m_st <= W_ROOT; end
            W_ROOT: begin
                if (dt == 2'd0) begin bI <= 1'b1; r0 <= 1'b1; m_st <= W_FIN; end        // (Q13.1)
                else if (dt == 2'd1) begin                                              // the root is a page
                    if (rlim_q) begin bL <= 1'b1; bI <= 1'b1; end
                    else begin pg <= 1'b1; rootpg <= 1'b1; m <= 1'b1; end
                    m_st <= W_FIN;
                end else begin
                    tlong <= dt == 2'd3;
                    last <= {29'd0, wfc};                                               // what PTEST gives when no descriptor is fetched (Q05)
                    if (tc[24]) begin atfc <= 1'b1; idx <= {12'd0, wfc}; m_st <= W_ADDR; end   // FCL: no limit
                    else if (rlim_q) begin bL <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end
                    else begin
                        idx <= idxr; sh <= shn; pos <= pos - {2'd0, amt}; lvl <= nx[1:0]; nx <= nx + 3'd1;
                        m_st <= W_ADDR;
                    end
                end
            end
            W_ADDR: begin
                x_addr <= ea; ea_r <= ea; x_req <= 1'b1; x_we <= 1'b0; x_size <= 2'd2;
                idxr <= idxn;
                m_st <= W_RD0;
            end
            W_RD0: if (ad_berr) begin x_req <= 1'b0; bB <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end
                   else if (ad_ack) begin
                       x_req <= 1'b0; d0 <= ad_rdata; plong <= tlong;
                       if (tlong) m_st <= W_A1;
                       else begin n <= n + 3'd1; last <= ea_r; m_st <= W_DESC; end
                   end
            W_A1:  begin x_addr <= x_addr + 32'd4; x_req <= 1'b1; m_st <= W_RD1; end
            W_RD1: if (ad_berr) begin x_req <= 1'b0; bB <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end
                   else if (ad_ack) begin x_req <= 1'b0; d1 <= ad_rdata; n <= n + 3'd1; last <= ea_r; m_st <= W_DESC; end
            W_DESC: begin
                fm <= d0[4];
                // (S9) The address and the value of a descriptor's write-back, and the next level's registers, are
                // loaded whatever the verdict is: they are used only where the verdict lets the search go on (a
                // write-back asks with x_req; W_ADDR and W_FIN load the address again), and so the limit's compare
                // (lim_ref) is no part of their paths.
                x_addr <= last; x_wdata <= dt == 2'd1 ? nd_pg : (d0 | 32'h8);
                if (dt == 2'd0 || (ind && dt != 2'd1)) begin                            // invalid; or an indirection that leads to no page
                    bI <= 1'b1; m_st <= W_FIN;
                end else if (dt[1] && islast_q && !ind) begin                             // an indirect descriptor: never written
                    if (lstop) m_st <= W_FIN;
                    else begin ind <= 1'b1; tlong <= dt == 2'd3; m_st <= W_ADDR; end
                end else begin
                    wp <= wp_n; sv <= sv_n;
                    if (dt == 2'd1) begin                                               // a page descriptor ends the search
                        if (!islast_q && plong && lim_q) begin bL <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end
                        else begin
                            pg <= 1'b1; ci <= d0[6];
                            if (!sv_n && upd && nd_pg != d0) begin
                                x_we <= 1'b1; x_req <= 1'b1;
                                aftpg <= 1'b1; mnew <= nd_pg[4];
                                m_st <= W_WB;
                            end else begin m <= d0[4]; m_st <= W_FIN; end
                        end
                    end else begin                                                      // a table descriptor
                        idx <= idxr; sh <= shn; tlong <= dt == 2'd3; stopl <= lstop;    // (used only if not refused)
                        if (plong && lim_q) begin bL <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end   // refused: not marked used
                        else begin
                            pos <= pos - {2'd0, amt}; lvl <= nx[1:0]; nx <= nx + 3'd1; atfc <= 1'b0;
                            if (!sv_n && upd && !d0[3]) begin
                                x_we <= 1'b1; x_req <= 1'b1;
                                aftpg <= 1'b0;
                                m_st <= W_WB;
                            end else m_st <= lstop ? W_FIN : W_ADDR;
                        end
                    end
                end
            end
            W_WB: if (ad_berr) begin x_req <= 1'b0; x_we <= 1'b0; bB <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end
                  else if (ad_ack) begin
                      x_req <= 1'b0; x_we <= 1'b0;
                      if (aftpg) begin m <= mnew; m_st <= W_FIN; end
                      else m_st <= stopl ? W_FIN : W_ADDR;
                  end
            W_FIN: begin                                            // (the entry is written in this clock)
                x_walk <= 1'b0; x_ownr <= 1'b0; x_lowr <= 1'b0; x_wsel <= 1'b0; x_noack <= 1'b0;
                case (src)
                    SRC_D: begin
                        if (e_b || (wr_w && wp)) begin x_dberr <= 1'b1; m_st <= S_DFLT; end
                        else begin
                            x_addr <= phys;
                            x_ownr <= 1'b1; x_lowr <= p2; x_req <= 1'b1;
                            x_size <= !split ? cd_size : p2 ? szc(d_n2) : szc(d_n1);
                            x_wsel <= split && !p2; x_wdata <= d_wsh; x_noack <= split && !p2;
                            x_bs <= p2 ? {1'b1, d_n2 <= 3'd2, d_n2 == 3'd1} : 3'd0;
                            m_st <= S_DOWN;
                        end
                    end
                    SRC_I: begin
                        if (i_st == I_WALKING) begin
                            if (e_b) begin i_fsp <= 1'b0; i_st <= I_FLTP; end
                            else begin if (!IS_X) x_iaddr <= phys[31:2]; x_iid <= 1'b0; x_ireq <= 1'b1; iok <= 1'b0; i_st <= I_OWN; end
                        end
                        m_st <= S_IDLE;
                    end
                    SRC_PLOAD: begin k_done <= 1'b1; m_st <= S_KDONE; end
                    default: begin                                  // PTEST of levels 1 to 7 (T is 0: Q17)
                        mmusr <= r0 ? 16'd0 : {bB, bL, sv, 1'b0, wp, bI, m, 6'd0, n};
                        k_a <= last;                                // the function code when no descriptor was fetched (Q05)
                        k_aw <= !r0;
                        k_done <= 1'b1; m_st <= S_KDONE;
                    end
                endcase
            end
            default: m_st <= S_IDLE;
        endcase

        if (rst) begin
            // E of TC, TT0 and TT1 cleared, the translation cache emptied (2.1, 11.6, D-9); nothing else of the six
            tc[31] <= 1'b0; tt0[15] <= 1'b0; tt1[15] <= 1'b0; ti0 <= 2'd0; ti1 <= 2'd0;
            m_st <= S_CLR; clr_cnt <= 9'd0; clr_k <= 1'b0;
            d_gate <= 1'b1;
            x_req <= 1'b0; x_ownr <= 1'b0; x_lowr <= 1'b0; x_walk <= 1'b0; x_we <= 1'b0; x_wsel <= 1'b0; x_noack <= 1'b0;
            x_dberr <= 1'b0; x_part <= 2'd0; x_bs <= 3'd0; x_try <= 1'b0; fx <= 2'd0;
            i_st <= I_IDLE; x_ireq <= 1'b0; x_iflt <= 1'b0; iok <= 1'b1; i_try <= 1'b0;
            k_done <= 1'b0; x_chg <= 1'b1; nopk <= 1'b0;
            ld_v <= {LDN{1'b0}}; li_v <= {LIN{1'b0}}; lg <= 1'b0;
        end
    end

    wire _unused = &{1'b0, tlb_q[24], pg, 1'b0};
`ifdef TB_EQV
`include "cr_mmu_eqv.vh"         // (T2; tb/eqv/gen.py) revision 10's module beside this one, every output compared in every clock
`endif
endmodule
`ifdef TB_EQV
`include "cr_mmu_old.v"
`endif
`default_nettype wire
