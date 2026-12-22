// b64_mmu: a STAND-IN for a 68030's memory management unit, for the timing trial of docs/TRIAL_68030.md
// (step 3 of docs/STUDY_68030.md 8.2).  THROWN AWAY: it is on the branch a20-trial only.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from docs/STUDY_68030.md sections 2.4,
// 2.4.1, 4.2, 4.3 and 4.4, which are this project's own description of the MC68030 User's Manual's section 9.
//
// What it is for: to put logic of a real MMU's size and connections between the core's ports and the adapter's
// decoder and caches, so that place and route shows what such a block does to the clock.  It has the six
// registers, the transparent translation compare, a translation cache of 512 entries in block RAM with a
// generation number, and the table search as one state machine (root, function code level, up to four index
// levels, limits, short and long descriptors, early termination, indirection, used and modified bits written
// back, PLOAD and PTEST), which reads and writes the tables through the data port.
//
// What it is not: verified.  Nothing here was compared with the manual case by case or with the chip's answers
// (docs/spec/mmu-chip.md); an access over a page boundary is translated as its first byte's page; the
// configuration exception is only a flag.  With nothing translated (TC's E clear, both TT registers off, as
// after a reset) the block does nothing: it is then only read by the regressions' clocks as a load.
//
// The registers are reached by the trial's hook (b64_top.v): a data access with function code 4 at $FCxxxxxx,
// the register chosen by address bits 5-2.  0 TC, 1 TT0, 2 TT1, 3 MMUSR, 4 and 5 CRP, 6 and 7 SRP, 8 the
// address of a command, 9 the command (bits 31-28: 1 PFLUSHA, 2 PFLUSH of one address, 3 PLOADR, 4 PLOADW,
// 5 PTESTR, 6 PTESTW; bits 10-8 PTEST's level; bits 2-0 the function code), 10 PTEST's descriptor address.
`default_nettype none

module b64_mmu (
    input  wire        clk,
    input  wire        rst,
    // the registers (the trial's hook)
    input  wire        reg_wr_i,
    input  wire [3:0]  reg_sel,
    input  wire [31:0] reg_wd_i,
    output reg  [31:0] reg_rd,
    // the core's data port, as the core drives it
    input  wire        c_req, c_we, c_rmw,
    input  wire [31:0] c_addr,
    input  wire [2:0]  c_fc,
    // the data cache's recent lines did not answer the core's access (one clock); the port's answers
    input  wire        lmiss,
    input  wire        p_ack, p_berr,
    input  wire [31:0] p_rdata,
    // the choice in front of the data port (b64_top.v)
    output reg         m_own,            // the address at the port is m_addr
    output reg         m_desc,           // ... and the access is the search's own (a descriptor), not the core's
    output reg         m_req_r,
    output reg  [31:0] m_addr,
    output reg         m_we,
    output reg  [31:0] m_wdata,
    output reg         c_en,             // nothing is translated: the core's accesses go to the port as they are
    output wire        lgc,              // the core's address is logical and the MMU does not hold the port
    output reg         ack_blk,          // the port's acknowledge is not the core's
    output reg         m_cberr,          // one clock: the core's access is refused
    output reg         x_ok, x_wok,      // the access at the port may join the recent lines; may be written through them
    // the instruction cache's fetches
    input  wire        xi_req,
    input  wire [31:2] xi_addr,
    input  wire        xi_super,
    output reg         xi_done, xi_berr,
    output reg  [31:8] xi_pa,
    output reg         xi_same, xi_id,
    // state for the caches
    output reg         mmu_act,          // something is translated
    output reg         mmu_chg,          // one clock: the translation changes (the recent lines are emptied)
    output reg  [14:0] nmask             // the bits of a line's number that are inside a page
);
    // ---- the registers.  (remedy 1 of the trial) What is written comes out of a register: the write is done a clock
    // after it is asked for, so the core's write data does not go through the configuration check in its own clock.
    reg         reg_wr = 1'b0;
    reg  [31:0] reg_wd;
    reg  [3:0]  reg_ws;
    always @(posedge clk) begin reg_wr <= reg_wr_i; reg_wd <= reg_wd_i; reg_ws <= reg_sel; end
    reg  [31:0] tc = 32'd0, tt0 = 32'd0, tt1 = 32'd0, cmd_a, res_a;
    reg  [63:0] crp, srp;
    reg  [15:0] mmusr;
    reg  [31:0] cmd;
    reg         cmd_pend = 1'b0, clr_pend = 1'b0, cfg_bad = 1'b0;
    reg  [3:0]  atc_gen = 4'd0;
    wire [3:0]  ps   = tc[23:20];
    wire [3:0]  isf  = tc[19:16];
    wire        fcl  = tc[24], sre = tc[25];
    // the configuration check: page size, initial shift and the index fields up to the first zero add up to 32
    // (in three clocks after the write: two halves of the sum, the sum, then E is set)
    reg  [5:0]  cf_s1, cf_s2;
    reg         cf_bad;
    always @(posedge clk) begin
        cf_s1 <= {2'd0, tc[23:20]} + {2'd0, tc[19:16]} + {2'd0, tc[15:12]};
        cf_s2 <= ((tc[15:12] != 4'd0) ? {2'd0, tc[11:8]} : 6'd0) +
                 ((tc[15:12] != 4'd0 && tc[11:8] != 4'd0) ? {2'd0, tc[7:4]} : 6'd0) +
                 ((tc[15:12] != 4'd0 && tc[11:8] != 4'd0 && tc[7:4] != 4'd0) ? {2'd0, tc[3:0]} : 6'd0);
        cf_bad <= (cf_s1 + cf_s2) != 6'd32 || !tc[23];
    end
    reg  [2:0]  tc_chk = 3'd0;           // TC was written with E set: checked, then E is set
    reg  [6:0]  pmask;                   // address bits 14-8 that are inside a page

    // ---- the request in hand
    localparam [1:0] K_D = 2'd0, K_I = 2'd1, K_PL = 2'd2, K_PT = 2'd3;
    reg  [1:0]  rq_k;
    reg  [31:0] rq_la;
    reg  [2:0]  rq_fc, rq_lvl;
    reg         rq_w;
    reg         d_pend = 1'b0;           // the core's data access waits for the MMU
    assign lgc = mmu_act && !d_pend && !m_own && !lmiss;

    // ---- transparent translation: two registers, base and mask of the top address byte and of the function code
    function tt_hit(input [31:0] tt);
        tt_hit = tt[15] && ((rq_la[31:24] ^ tt[31:24]) & ~tt[23:16]) == 8'd0 && ((rq_fc ^ tt[6:4]) & ~tt[2:0]) == 3'd0 &&
                 (tt[8] || (rq_k != K_D) || (!c_rmw && tt[9] == !rq_w));
    endfunction
    wire        tt_m  = tt_hit(tt0) || tt_hit(tt1);
    wire        tt_ci = (tt_hit(tt0) && tt0[10]) || (tt_hit(tt1) && tt1[10]);

    // ---- the translation cache: 512 entries, one per index, in block RAM; its output goes into a register and
    // nowhere else.  An entry: valid, generation, function code, logical page (address bits 31-8), physical page,
    // B (the search failed), CI, WP, M.
    reg  [59:0] atc [0:511];
    reg  [59:0] atc_q, atc_qr;
    reg         atc_we;
    reg  [8:0]  atc_wa;
    reg  [59:0] atc_wd;
    reg  [8:0]  clr_cnt = 9'd0;
    wire [23:0] la_pg  = rq_la[31:8] >> ps[2:0];            // the page's number, whatever the page size
    wire [8:0]  atc_ix = la_pg[8:0] ^ {rq_fc[0], rq_fc[2], 7'd0};   // program and data, user and supervisor: not the same entry
    always @(posedge clk) begin
        atc_q  <= atc[atc_ix];
        atc_qr <= atc_q;
        if (atc_we) atc[atc_wa] <= atc_wd;
    end
    reg         a_hit;
    always @(posedge clk)
        a_hit <= atc_qr[59] && atc_qr[58:55] == atc_gen && atc_qr[54:52] == rq_fc &&
                 ((atc_qr[51:28] ^ rq_la[31:8]) & ~{17'd0, pmask}) == 24'd0;

    // ---- the search's data path
    reg  [31:0] s_la;                    // the logical address's bits not used yet, at the top
    reg  [14:0] idx, lim;                // the index of this level; the limit that applies to it
    reg         lu, haslim;
    reg  [31:0] ta;                      // the table's address
    reg  [1:0]  dt;                      // its descriptors: 2 short, 3 long
    reg  [31:0] da;                      // the address of the descriptor in hand
    reg  [31:0] d0, d1;                  // the descriptor
    reg  [23:0] pg;                      // the page's address, bits 31-8
    reg  [31:0] pa;                      // the physical address found
    reg  [5:0]  used;                    // address bits used up by the initial shift and the index fields
    reg  [1:0]  lv;
    reg  [2:0]  n;                       // descriptors fetched
    reg         acc_wp, acc_s, pg_ci, pg_m, f_inv, f_lim, f_berr, wbp, etp, rootp, ind, fcd, pgd;
    wire [3:0]  ti_cur = (lv == 2'd0) ? tc[15:12] : (lv == 2'd1) ? tc[11:8] : (lv == 2'd2) ? tc[7:4] : tc[3:0];
    wire [3:0]  ti_nxt = (lv == 2'd0) ? tc[11:8] : (lv == 2'd1) ? tc[7:4] : (lv == 2'd2) ? tc[3:0] : 4'd0;
    wire        last   = ti_nxt == 4'd0;
    wire        sviol  = acc_s && !rq_fc[2];
    wire [46:0] sh_in  = {15'd0, s_la};
    wire [3:0]  sh_n   = (st == S_ROOT) ? isf : ti_cur;
    wire [46:0] sh_out = ((st == S_ROOT) ? {15'd0, rq_la} : sh_in) << sh_n;
    wire        dlong  = dt == 2'd3;
    wire [31:0] lowmask = (used[5]) ? 32'd0 : (32'hFFFFFFFF >> used[4:0]);
    wire [31:0] ad_s   = {ta[31:4], 4'd0} + (dlong ? {14'd0, idx, 3'd0} : {15'd0, idx, 2'd0});   // a descriptor's address
    wire [31:0] ad_p   = {pg, 8'd0} + (rq_la & lowmask);                                         // the page's
    wire        lim_no = haslim && (lu ? idx < lim : idx > lim);
    wire [63:0] root   = (sre && rq_fc[2]) ? srp : crp;

    // ---- the state machine
    localparam [5:0] M_IDLE = 6'd0, M_TT = 6'd1, M_A1 = 6'd2, M_A2 = 6'd3, M_A3 = 6'd4, M_A4 = 6'd5, M_GO = 6'd6,
                     M_WAIT = 6'd7, M_FLT = 6'd8, M_END = 6'd9, M_CLR = 6'd10, M_FL1 = 6'd11, M_CMD = 6'd12,
                     S_ROOT = 6'd16, S_FC = 6'd17, S_SH = 6'd18, S_LIM = 6'd19, S_AD = 6'd20, S_RD1 = 6'd21,
                     S_RD1W = 6'd22, S_RD2 = 6'd23, S_RD2W = 6'd24, S_EV = 6'd25, S_WB = 6'd26, S_WBW = 6'd27,
                     S_IND = 6'd28, S_FIN = 6'd29, S_ATW = 6'd30, S_PGC = 6'd31;
    reg  [5:0]  st = M_IDLE;
    wire        ptest  = rq_k == K_PT;
    wire        need_u = !d0[3];
    wire        need_m = rq_w && !d0[4] && !acc_wp && !d0[2];
    initial begin
        m_own = 1'b0; m_desc = 1'b0; m_req_r = 1'b0; c_en = 1'b1; ack_blk = 1'b0; m_cberr = 1'b0; x_ok = 1'b1; x_wok = 1'b1;
        xi_done = 1'b0; xi_berr = 1'b0; mmu_act = 1'b0; mmu_chg = 1'b0; nmask = 15'h7FFF;
    end

    always @(*) begin
        atc_we = 1'b0; atc_wa = atc_ix; atc_wd = 60'd0;
        if (st == M_CLR) begin atc_we = 1'b1; atc_wa = clr_cnt; end
        else if (st == M_FL1) atc_we = 1'b1;
        else if (st == S_ATW && !ptest) begin
            atc_we = 1'b1;
            atc_wd = {1'b1, atc_gen, rq_fc, rq_la[31:8], pa[31:8], f_inv | f_lim | f_berr | sviol, pg_ci, acc_wp, pg_m};
        end
    end

    always @(posedge clk) begin
        m_cberr <= 1'b0; xi_done <= 1'b0; xi_berr <= 1'b0;
        c_en <= !mmu_act && !cmd_pend && (st == M_IDLE || st == M_CLR);
        if (lmiss) d_pend <= 1'b1;
        if (!mmu_act && st == M_IDLE) begin x_ok <= 1'b1; x_wok <= 1'b1; end

        case (st)
        M_IDLE: begin
            acc_wp <= 1'b0; acc_s <= 1'b0; pg_ci <= 1'b0; pg_m <= 1'b0; f_inv <= 1'b0; f_lim <= 1'b0; f_berr <= 1'b0;
            if (clr_pend) begin clr_cnt <= 9'd0; st <= M_CLR; end
            else if (cmd_pend) st <= M_CMD;
            else if (d_pend && mmu_act) begin
                rq_k <= K_D; rq_la <= c_addr; rq_fc <= c_fc; rq_w <= c_we | c_rmw; st <= M_TT;
            end else if (xi_req && mmu_act) begin
                rq_k <= K_I; rq_la <= {xi_addr, 2'b00}; rq_fc <= {xi_super, 2'b10}; rq_w <= 1'b0; st <= M_TT;
            end
        end
        M_CMD: begin
            rq_la <= cmd_a; rq_fc <= cmd[2:0]; rq_lvl <= cmd[10:8];
            rq_w <= cmd[31:28] == 4'd4 || cmd[31:28] == 4'd6;
            rq_k <= (cmd[31:28] >= 4'd5) ? K_PT : K_PL;
            st <= (cmd[31:28] == 4'd2) ? M_FL1 : (cmd[31:28] == 4'd5 || cmd[31:28] == 4'd6) && cmd[10:8] == 3'd0 ? M_TT : S_ROOT;
        end
        // transparent, CPU space, or nothing switched on: the address as it is
        M_TT:
            if (tt_m || rq_fc == 3'b111 || !tc[31]) begin
                pa <= rq_la; pg_ci <= tt_ci; pg_m <= 1'b1; st <= ptest ? S_ATW : M_GO;
            end else st <= M_A1;
        M_A1: st <= M_A2;                                        // the block RAM is read
        M_A2: st <= M_A3;                                        // its output is registered
        M_A3: st <= M_A4;                                        // ... and compared
        M_A4:
            if (ptest) begin                                     // level 0: what the entry holds
                f_inv <= !a_hit || atc_qr[3]; f_berr <= a_hit && atc_qr[3]; acc_wp <= atc_qr[1]; pg_m <= atc_qr[0];
                st <= S_ATW;
            end else if (a_hit && (atc_qr[3] || (rq_w && atc_qr[1]))) st <= M_FLT;
            else if (a_hit && !(rq_w && !atc_qr[0])) begin
                pa <= {atc_qr[27:11], (atc_qr[10:4] & ~pmask) | (rq_la[14:8] & pmask), rq_la[7:0]};
                pg_ci <= atc_qr[2]; acc_wp <= atc_qr[1]; pg_m <= atc_qr[0];
                st <= M_GO;
            end else st <= S_ROOT;
        M_GO: begin
            xi_pa <= pa[31:8]; xi_same <= pa[13:8] == rq_la[13:8] && !pg_ci; xi_id <= pa[31:8] == rq_la[31:8];
            if (rq_k == K_I) begin xi_done <= 1'b1; st <= M_END; end
            else begin
                m_addr <= {pa[31:8], c_addr[7:0]}; m_own <= 1'b1; m_desc <= 1'b0; ack_blk <= 1'b0; m_req_r <= 1'b1;
                x_ok <= pa[13:8] == rq_la[13:8] && !pg_ci; x_wok <= !acc_wp && pg_m;
                st <= M_WAIT;
            end
        end
        M_WAIT: if (p_ack || p_berr) begin m_req_r <= 1'b0; m_own <= 1'b0; d_pend <= 1'b0; st <= M_END; end
        M_FLT: begin
            if (rq_k == K_D) begin m_cberr <= 1'b1; d_pend <= 1'b0; end
            else if (rq_k == K_I) begin xi_done <= 1'b1; xi_berr <= 1'b1; end
            st <= M_END;
        end
        M_END: st <= M_IDLE;
        M_CLR: begin clr_cnt <= clr_cnt + 9'd1; if (&clr_cnt) st <= M_IDLE; end
        M_FL1: st <= M_END;

        // ------------------------------------------------------------------ the table search
        S_ROOT: begin
            s_la <= sh_out[31:0]; used <= {2'd0, isf};
            ta <= root[31:0]; lim <= root[62:48]; lu <= root[63]; haslim <= !fcl; dt <= root[33:32];
            lv <= 2'd0; n <= 3'd0; wbp <= 1'b0; etp <= 1'b0; ind <= 1'b0; pgd <= 1'b0; fcd <= 1'b0;
            rootp <= root[33:32] == 2'd1; pg <= root[31:8];
            if (root[33:32] == 2'd1) begin haslim <= 1'b1; pg_m <= 1'b1; st <= S_SH; end   // a root of type page: its limit is checked
            else st <= fcl ? S_FC : S_SH;
        end
        S_FC: begin idx <= {12'd0, rq_fc}; fcd <= 1'b1; st <= S_AD; end
        S_SH: begin {idx, s_la} <= sh_out; used <= used + {2'd0, ti_cur}; st <= S_LIM; end
        S_LIM:
            if (lim_no) begin f_lim <= 1'b1; st <= S_FIN; end
            else if (rootp) st <= S_FIN;
            else if (etp) st <= ((need_u || need_m) && !sviol && !ptest) ? S_WB : S_FIN;
            else st <= wbp ? S_WB : S_AD;
        S_AD: begin da <= ad_s; st <= S_RD1; end
        S_RD1: begin
            m_addr <= da; m_own <= 1'b1; m_desc <= 1'b1; ack_blk <= 1'b1; m_we <= 1'b0; m_req_r <= 1'b1; x_ok <= 1'b0;
            st <= S_RD1W;
        end
        S_RD1W: if (p_ack || p_berr) begin
            m_req_r <= 1'b0; d0 <= p_rdata; n <= n + 3'd1;
            if (p_berr) begin f_berr <= 1'b1; st <= S_FIN; end
            else st <= dlong ? S_RD2 : S_EV;
        end
        S_RD2: begin m_addr <= da + 32'd4; m_req_r <= 1'b1; st <= S_RD2W; end
        S_RD2W: if (p_ack || p_berr) begin
            m_req_r <= 1'b0; d1 <= p_rdata;
            if (p_berr) begin f_berr <= 1'b1; st <= S_FIN; end
            else st <= S_EV;
        end
        S_EV: begin
            m_own <= 1'b0; m_desc <= 1'b0; ack_blk <= 1'b0;
            case (d0[1:0])
            2'd0: begin f_inv <= 1'b1; st <= S_FIN; end
            2'd1: begin                                          // a page descriptor
                acc_wp <= acc_wp | d0[2]; if (dlong) acc_s <= acc_s | d0[8];
                pg_ci <= d0[6]; pg_m <= d0[4] | need_m; pg <= dlong ? d1[31:8] : d0[31:8]; pgd <= 1'b1;
                if (!last && !fcd && !ind && dlong) begin        // early: a long one's limit is for the next index
                    lim <= d0[30:16]; lu <= d0[31]; haslim <= 1'b1; etp <= 1'b1; lv <= lv + 2'd1; st <= S_SH;
                end else st <= S_PGC;
            end
            default:
                if (ptest && n == rq_lvl) st <= S_FIN;
                else if (ind) begin f_inv <= 1'b1; st <= S_FIN; end
                else if (last && !fcd) st <= S_IND;
                else begin                                       // a table descriptor
                    acc_wp <= acc_wp | d0[2]; if (dlong) acc_s <= acc_s | d0[8];
                    lim <= d0[30:16]; lu <= d0[31]; haslim <= dlong;
                    ta <= dlong ? d1 : d0; dt <= d0[1:0];
                    wbp <= need_u && !ptest;
                    if (!fcd) lv <= lv + 2'd1;
                    fcd <= 1'b0;
                    st <= S_SH;
                end
            endcase
        end
        S_PGC: st <= ((need_u || need_m) && !sviol && !ptest) ? S_WB : S_FIN;
        S_IND: begin ta <= dlong ? d1 : d0; dt <= d0[1:0]; idx <= 15'd0; ind <= 1'b1; st <= S_AD; end
        // the used bit (and the modified bit) written into the descriptor in hand
        S_WB:
            if (sviol) begin wbp <= 1'b0; st <= pgd ? S_FIN : S_AD; end
            else begin
                m_addr <= da; m_wdata <= d0 | 32'h8 | ((pgd && need_m) ? 32'h10 : 32'h0);
                m_own <= 1'b1; m_desc <= 1'b1; ack_blk <= 1'b1; m_we <= 1'b1; m_req_r <= 1'b1; x_ok <= 1'b0;
                st <= S_WBW;
            end
        S_WBW: if (p_ack || p_berr) begin
            m_req_r <= 1'b0; wbp <= 1'b0;
            st <= pgd ? S_FIN : S_AD;
        end
        S_FIN: begin
            m_own <= 1'b0; m_desc <= 1'b0; ack_blk <= 1'b0;
            pa <= ad_p; st <= S_ATW;
        end
        S_ATW:                                                   // the entry is written in this clock (not by PTEST)
            if (rq_k == K_PL || ptest) st <= M_END;
            else st <= (f_inv || f_lim || f_berr || sviol || (rq_w && acc_wp)) ? M_FLT : M_GO;
        default: st <= M_IDLE;
        endcase

        if (rst) begin
            st <= M_IDLE; m_own <= 1'b0; m_desc <= 1'b0; m_req_r <= 1'b0; ack_blk <= 1'b0; d_pend <= 1'b0;
            c_en <= 1'b1; x_ok <= 1'b1; x_wok <= 1'b1;
        end
    end

`ifdef A20_DBG
    always @(posedge clk) begin
        if (st == S_EV) $display("mmu ev k=%d la=%h da=%h d0=%h lv=%d", rq_k, rq_la, da, d0, lv);
        if (st == M_GO) $display("mmu go k=%d la=%h pa=%h fc=%d w=%d", rq_k, rq_la, pa, rq_fc, rq_w);
        if (st == M_FLT) $display("mmu FLT k=%d la=%h inv=%d lim=%d berr=%d sv=%d wp=%d", rq_k, rq_la, f_inv, f_lim, f_berr, sviol, acc_wp);
        if (st == M_WAIT && (p_ack || p_berr)) $display("mmu data done ack=%d berr=%d rd=%h", p_ack, p_berr, p_rdata);
        if (lmiss) $display("mmu lmiss a=%h we=%d", c_addr, c_we);
    end
`endif
    // ---- the registers' writes and read-back
    always @(posedge clk) begin
        mmu_chg <= 1'b0;
        if (reg_wr) case (reg_ws)
            4'd0: begin tc <= {6'd0, reg_wd[25:0]}; tc_chk <= {2'd0, reg_wd[31]}; cfg_bad <= 1'b0; end
            4'd1: tt0 <= reg_wd & 32'hFFFF8777;
            4'd2: tt1 <= reg_wd & 32'hFFFF8777;
            4'd3: mmusr <= reg_wd[15:0] & 16'hEE47;
            4'd4: crp[63:32] <= reg_wd;
            4'd5: crp[31:0]  <= reg_wd;
            4'd6: srp[63:32] <= reg_wd;
            4'd7: srp[31:0]  <= reg_wd;
            4'd8: cmd_a <= reg_wd;
            4'd9: begin cmd <= reg_wd; cmd_pend <= reg_wd[31:28] != 4'd1; end
            default: ;
        endcase
        // a write to TC, a TT register or a root pointer, and PFLUSHA: every translation is forgotten
        if (reg_wr && (reg_ws < 4'd3 || (reg_ws >= 4'd4 && reg_ws < 4'd8) || (reg_ws == 4'd9 && reg_wd[31:28] == 4'd1))) begin
            mmu_chg <= 1'b1; atc_gen <= atc_gen + 4'd1;
            if (&atc_gen) clr_pend <= 1'b1;
        end
        if (tc_chk != 3'd0 && !reg_wr) tc_chk <= {tc_chk[1:0], 1'b0};
        if (tc_chk[2] && !reg_wr) begin tc[31] <= !cf_bad; cfg_bad <= cf_bad; mmu_chg <= 1'b1; end
        mmu_act <= tc[31] | tt0[15] | tt1[15];
        pmask   <= (7'd1 << ps[2:0]) - 7'd1;
        nmask   <= (tc[31] | tt0[15] | tt1[15]) ? {4'd0, (7'd1 << ps[2:0]) - 7'd1, 4'hF} : 15'h7FFF;
        case (reg_sel)
            4'd0: reg_rd <= tc;     4'd1: reg_rd <= tt0;        4'd2: reg_rd <= tt1;
            4'd3: reg_rd <= {cfg_bad, 15'd0, mmusr};
            4'd4: reg_rd <= crp[63:32]; 4'd5: reg_rd <= crp[31:0];
            4'd6: reg_rd <= srp[63:32]; 4'd7: reg_rd <= srp[31:0];
            4'd8: reg_rd <= cmd_a;  default: reg_rd <= res_a;
        endcase
        if (st == M_CMD) cmd_pend <= 1'b0;
        if (st == M_CLR) clr_pend <= 1'b0;
        if (st == S_ATW && rq_k == K_PT) begin
            mmusr <= {f_berr, f_lim, sviol, 1'b0, acc_wp, f_inv | f_lim | f_berr, pg_m, 6'd0, n};
            res_a <= da;
        end
        if (rst) begin tc[31] <= 1'b0; tt0[15] <= 1'b0; tt1[15] <= 1'b0; cmd_pend <= 1'b0; mmu_chg <= 1'b1; end
    end

endmodule
`default_nettype wire
