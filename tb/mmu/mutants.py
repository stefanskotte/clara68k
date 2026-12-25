#!/usr/bin/env python3
"""tb/mmu/mutants.py: the must-fail runs of the MMU block's unit bench (docs/MMU_SPEC.md 13.2; session S4).

rtl/mmu/cr_mmu.v with one rule broken at a time, as tb/mutants.sh does for the core: a text of the file (it must
be there exactly once) is replaced (since S9g a copy can replace several texts: a rule that the source makes in two places), the bench is built from the changed file, and the vectors or the traffic
test must notice.  The names are the rules of tools/mmu/mmu_model.py where the block has the rule; the rules of
the ports and of the sequencing, which the model does not have, are named x_*.

From the repository root:  python3 tb/mmu/mutants.py [-j N] [name-pattern]      (exit status 1 if one is not noticed)
                           python3 tb/mmu/mutants.py --random [--dir build/DIR] [-j N] [name-pattern]
                               the same copies under the traffic test's random part alone (tb_mmu -r), four runs each
"""
import concurrent.futures
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = open(os.path.join(ROOT, 'rtl/mmu/cr_mmu.v')).read()
VEC = ['tests/mmu/vec/chip.vec', 'tests/mmu/vec/directed.vec', 'tests/mmu/vec/random.vec']
WB = "x_addr <= last; x_wdata <= d0 | 32'h8; x_we <= 1'b1; x_req <= 1'b1; aftpg <= 1'b0;"
IND = "else begin ind <= 1'b1; tlong <= dt == 2'd3; m_st <= W_ADDR; end"
FLUSH = "if (k_reg != R_MMUSR && !k_fd) begin"
TTRW = "(t[8] || (!rmw && t[9] != we))"
MBIT = "((wr_w && !wp_n) ? 32'h10 : 32'h0)"
FLA = ("OP_FLA, OP_FLF: begin                   // by function code: all entries (section 7, D-2)\n"
       "                                if (gen == 4'd15) begin clr_cnt <= 9'd0; clr_k <= 1'b1; m_st <= S_CLR; end\n"
       "                                else begin gen <= gen + 4'd1; k_done <= 1'b1; m_st <= S_KDONE; end")
FLA = FLA[FLA.index('if (gen'):]
LIM = "d0[31] ? idxr < d0[30:16] : idxr > d0[30:16]"

M = [   # name, the text, its replacement
    # the registers
    ('tc_keep', "k_wdata[63:32] & 32'h83FFFFFF", "k_wdata[63:32]"),
    ('tt_keep', "R_TT0: tt0 <= k_wdata[63:32] & 32'hFFFF8777;", "R_TT0: tt0 <= k_wdata[63:32];"),
    ('mmusr_keep', "k_wdata[47:32] & 16'hEE47", "k_wdata[47:32]"),
    ('rp_keeps_all', "R_CRP: begin crp <= k_wdata;", "R_CRP: begin crp <= k_wdata & 64'hFFFF0003FFFFFFF0;"),
    ('tc_check_needs_e', "k_inv <= tcv[31] && !tc_okr;", "k_inv <= !tc_okr;"),
    ('tc_ps_checked', "tps <= tcv[23];", "tps <= 1'b1;"),
    ('tc_sum_32', "wire        tc_ok = tps && ({1'b0, ts1} + {1'b0, ts2}) == 7'd32;", "wire        tc_ok = tps;"),
    ('tc_sum_stops', "(tcv[11:8]  == 4'd0 ? 6'd0 :", "(1'b0 ? 6'd0 :"),
    ('cfg_clears_e', "tc <= {tcv[31] && tc_okr, tcv[30:0]};", "tc <= tcv;"),
    ('rp_dt0_exception', "R_CRP: begin crp <= k_wdata; k_inv <= k_wdata[33:32] == 2'd0; end", "R_CRP: begin crp <= k_wdata; end"),
    ('rp_dt0_loaded', "R_CRP: begin crp <= k_wdata;", "R_CRP: begin if (k_wdata[33:32] != 2'd0) crp <= k_wdata;"),
    ('flush_on_pmove', FLUSH, "if (1'b0) begin"),
    ('fd_no_flush', FLUSH, "if (k_reg != R_MMUSR) begin"),
    ('mmusr_no_flush', FLUSH, "if (!k_fd) begin"),
    ('reset_e', "tc[31] <= 1'b0; tt0[15] <= 1'b0; tt1[15] <= 1'b0;", "tt0[15] <= 1'b0; tt1[15] <= 1'b0;"),
    ('reset_tt_e', "tc[31] <= 1'b0; tt0[15] <= 1'b0; tt1[15] <= 1'b0;", "tc[31] <= 1'b0;"),
    ('reset_empties', "m_st <= S_CLR; clr_cnt <= 9'd0; clr_k <= 1'b0;\n            d_gate", "m_st <= S_IDLE;\n            d_gate"),
    # transparent translation, and what is not translated
    ('tt_e', "tt_m = t[15] && ", "tt_m = "),
    ('tt_addr_mask', "((a ^ t[31:24]) & ~t[23:16])", "(a ^ t[31:24])"),
    ('tt_fc', "((fc ^ t[6:4]) & ~t[2:0]) == 3'd0", "1'b1"),
    ('tt_fc_mask', "((fc ^ t[6:4]) & ~t[2:0])", "(fc ^ t[6:4])"),
    ('tt_rw', TTRW, "(t[8] || !rmw)"),
    ('tt_rmw_needs_rwm', TTRW, "(t[8] || t[9] != we)"),
    ('fc7_untranslated', "wire        d_fc7   = cd_fc == 3'd7;", "wire        d_fc7   = 1'b0;"),
    ('e_clear_identity', "wire       tc_e  = tc[31];", "wire       tc_e  = 1'b1;"),
    # the search
    ('sre', "(tc[25] && wfc[2]) ? srp : crp", "crp"),
    ('fcl', "if (tc[24]) begin atfc", "if (1'b0) begin atfc"),
    ('root_limit', "else if (rlim_q) begin bL", "else if (1'b0) begin bL"),
    ('fcl_no_root_limit', "if (tc[24]) begin atfc", "if (tc[24] && !lim_ref) begin atfc"),
    ('rootpage_limit', "if (rlim_q) begin bL <= 1'b1; bI <= 1'b1; end", "if (1'b0) begin bL <= 1'b1; bI <= 1'b1; end"),
    ('rootpage_limit_fcl', "if (rlim_q) begin bL <= 1'b1; bI <= 1'b1; end", "if (rlim_q && !tc[24]) begin bL <= 1'b1; bI <= 1'b1; end"),
    ('rootpage_m', "pg <= 1'b1; rootpg <= 1'b1; m <= 1'b1;", "pg <= 1'b1; rootpg <= 1'b1;"),
    ('rootpage_low_bits', "wire [31:0] phys   = {dsel[31:15], dsel[14:8] & ~pgm, 8'd0}", "wire [31:0] phys   = (rootpg ? dsel : {dsel[31:15], dsel[14:8] & ~pgm, 8'd0})"),
    ('limit_before_u', "if (plong && lim_q) begin bL <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end",
     "if (plong && lim_q) begin bL <= 1'b1; bI <= 1'b1; if (!sv_n && upd && !d0[3]) begin " + WB + " stopl <= 1'b1; m_st <= W_WB; end else m_st <= W_FIN; end"),
    ('limit_lower', LIM, "d0[31] ? 1'b0 : idxr > d0[30:16]"),
    ('limit_upper', LIM, "d0[31] ? idxr < d0[30:16] : 1'b0"),
    ('et_limit', "if (!islast_q && plong && lim_q) begin", "if (1'b0) begin"),
    # (S9b) the two verdicts W_DESC takes from registers: each must be the one of W_DESC's own clock (the bench stops on the block's check)
    ('x_islast_prev_level', "islast_q <= islast;", "if (m_st == W_DESC) islast_q <= islast;"),
    ('x_lim_before_word', "lim_q <= lim_ref;", "if (m_st == W_RD0) lim_q <= lim_ref;"),
    # (S9c) the root's verdict in W_ROOT comes from a register, made from an index of a shifter of its own: the index must be the
    # search's own first index, and the verdict the one of W_ROOT's own clock (the bench stops on the block's check)
    ('x_ridx_no_is', "wire [4:0]  rs_s   = {1'b0, t_is} + {1'b0, t_a};", "wire [4:0]  rs_s   = {1'b0, t_a};"),
    ('x_ridx_second_field', "wire [4:0]  rs_s   = {1'b0, t_is} + {1'b0, t_a};", "wire [4:0]  rs_s   = {1'b0, t_is} + {1'b0, t_b};"),
    ('x_ridx_step_of_8', "rs2[ri] = rs_r[3] ? rs1[ri + 8] : rs1[ri];", "rs2[ri] = rs_r[3] ? rs1[ri + 4] : rs1[ri];"),
    ('x_ridx_no_mask', "(rs_r[0] ? rs4[ri + 1] : rs4[ri]) && {28'd0, t_a} > ri;", "(rs_r[0] ? rs4[ri + 1] : rs4[ri]);"),
    ('x_ridx_before_address', "ridx_q <= rsx;", "if (m_st == S_IDLE) ridx_q <= rsx;"),
    ('x_rlim_shared_index', "rlim_q <= d0[31] ? ridx_q < d0[30:16] : ridx_q > d0[30:16];", "rlim_q <= d0[31] ? idxr < d0[30:16] : idxr > d0[30:16];"),
    ('x_rlim_before_root', "rlim_q <= d0[31] ? ridx_q", "if (m_st == W_INIT) rlim_q <= d0[31] ? ridx_q"),
    ('x_rlim_lower_only', "rlim_q <= d0[31] ? ridx_q < d0[30:16] : ridx_q > d0[30:16];", "rlim_q <= d0[31] && ridx_q < d0[30:16];"),
    ('x_root_table_descriptor_verdict', "else if (rlim_q) begin bL <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end", "else if (lim_q) begin bL <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end"),
    ('x_root_page_descriptor_verdict', "if (rlim_q) begin bL <= 1'b1; bI <= 1'b1; end", "if (lim_q) begin bL <= 1'b1; bI <= 1'b1; end"),
    ('et_add', "+ (wla & lowm);", "| (wla & lowm);"),
    ('indirect_one', "(ind && dt != 2'd1)", "(1'b0)"),
    ('indirect_unwritten', IND, "else begin ind <= 1'b1; tlong <= dt == 2'd3; if (upd && !sv && !d0[3]) begin " + WB + " stopl <= 1'b0; m_st <= W_WB; end else m_st <= W_ADDR; end"),
    ('indirect_format', IND, "else begin ind <= 1'b1; tlong <= plong; m_st <= W_ADDR; end"),
    ('indirect_low_bits', "ind ? {dsel[31:2], 2'b00}", "ind ? {dsel[31:4], 4'b0000}"),
    ('table_address_bits', ": {dsel[31:4], 4'b0000} + (tlong", ": {dsel[31:3], 3'b000} + (tlong"),
    ('u_written', "if (!sv_n && upd && !d0[3]) begin", "if (1'b0) begin"),
    ('u_written_page', "d0 | 32'h8 | (", "d0 | ("),
    ('m_written', MBIT, "32'h0"),
    ('wp_no_m', MBIT, "(wr_w ? 32'h10 : 32'h0)"),
    ('read_no_m', MBIT, "(!wp_n ? 32'h10 : 32'h0)"),
    ('wp_tables', "wire        wp_n   = wp || d0[2];", "wire        wp_n   = wp || (d0[2] && dt == 2'd1);"),
    ('s_long', "wire        sv_n   = sv || (plong && d0[8] && !wfc[2]);", "wire        sv_n   = sv;"),
    ('s_short_has_none', "wire        sv_n   = sv || (plong && d0[8] && !wfc[2]);", "wire        sv_n   = sv || (d0[8] && !wfc[2]);"),
    ('s_no_write', "if (!sv_n && upd && nd_pg != d0) begin", "if (upd && nd_pg != d0) begin"),
    ('s_runs_to_end', "wp <= wp_n; sv <= sv_n;", "wp <= wp_n; sv <= sv_n; if (sv_n && !sv) begin bI <= 1'b1; m_st <= W_FIN; end else"),
    ('s_entry_b', "wire        e_b    = bI || sv;", "wire        e_b    = bI;"),
    ('n_fetches', "else begin n <= n + 3'd1; last <= ea_r; m_st <= W_DESC; end", "else begin n <= n + (ind ? 3'd0 : 3'd1); last <= ea_r; m_st <= W_DESC; end"),
    ('last_descriptor', "d1 <= ad_rdata; n <= n + 3'd1; last <= ea_r;", "d1 <= ad_rdata; n <= n + 3'd1; last <= x_addr;"),
    ('ptest_no_write', "src <= SRC_PTEST; upd <= 1'b0;", "src <= SRC_PTEST; upd <= 1'b1;"),
    ('ptest_level', "wire        lstop  = n >= level;", "wire        lstop  = 1'b0;"),
    ('search_e_clear', "if (dt == 2'd0) begin bI", "if (dt == 2'd0 || !tc_e) begin bI"),
    ('search_berr', "W_RD0: if (ad_berr) begin x_req <= 1'b0; bB <= 1'b1; bI <= 1'b1; m_st <= W_FIN; end", "W_RD0: if (ad_berr) begin x_req <= 1'b0; bI <= 1'b1; m_st <= W_FIN; end"),
    ('page_size', "wire [6:0] pgm  = {", "wire [6:0] pgm  = 7'h7F | {"),
    # the translation cache
    ('ptest_no_entry', "tlb_we = src != SRC_PTEST;", "tlb_we = 1'b1;"),
    ('pload_entry', "tlb_we = src != SRC_PTEST;", "tlb_we = src != SRC_PTEST && src != SRC_PLOAD;"),
    ('pload_mmusr', "SRC_PLOAD: begin k_done", "SRC_PLOAD: begin mmusr <= {bB, bL, sv, 1'b0, wp, bI, m, 6'd0, n}; k_done"),
    ('key_fc', "wire        eq_f    = q_fc == wfc;", "wire        eq_f    = 1'b1;"),
    ('key_all_bits', "gA  <= q_v && q_tag[14:11] == wla[31:28];", "gA  <= q_v;"),
    ('key_page', "tlb_ix = la[16:8];", "tlb_ix = {5'd0, la[19:16]};"),
    ('b_stays', "gFl <= q_b || q_wpw;", "gFl <= q_wpw;"),
    ('wp_stays', "gFl <= q_b || q_wpw;", "gFl <= q_b;"),
    ('wp_faults_write', "wire        q_wpw   = wr_w && q_wp;", "wire        q_wpw   = 1'b0;"),
    # (S9g: the verdict is made in two places since then, gC and x_go; the copy breaks both, so that the vectors and not the block's check notice it)
    ('m_second_search', ("gC  <= eq_p && eq_f && !q_b && !q_wpw && !(wr_w && !q_m);", " && !q_b && !q_wpw && !(wr_w && !q_m);\n        pd_a"),
                        ("gC  <= eq_p && eq_f && !q_b && !q_wpw;", " && !q_b && !q_wpw;\n        pd_a")),
    ('pflush_ea_page', "tlb_we = w_fsel;", "tlb_we = gM;"),
    ('x_pflush_ea_all', "tlb_we = w_fsel;", "tlb_we = 1'b1;"),
    # the function code in the index, and PFLUSH with an address at the page's four places (O-180)
    ('ix_fc', "        tlb_ix = tlb_ix ^ {fc[2], fc[0], 7'd0};\n", ""),
    ('x_ix_fc_bit2', "tlb_ix = tlb_ix ^ {fc[2], fc[0], 7'd0};", "tlb_ix = tlb_ix ^ {1'b0, fc[0], 7'd0};"),
    ('x_ix_fc_bit0', "tlb_ix = tlb_ix ^ {fc[2], fc[0], 7'd0};", "tlb_ix = tlb_ix ^ {fc[2], 1'b0, 7'd0};"),
    ('x_ix_fc_bit1', "tlb_ix = tlb_ix ^ {fc[2], fc[0], 7'd0};", "tlb_ix = tlb_ix ^ {fc[2], fc[1], 7'd0};"),
    ('x_ix_fc_data', "tlb_ra = tlb_ix(cd_fc, cd_addr, ps3);", "tlb_ra = tlb_ix(3'd0, cd_addr, ps3);"),
    ('x_ix_fc_part', "else if (w_sel) tlb_ra = tlb_ix(wfc, wla, ps3) ^ {fx, 7'd0};", "else if (w_sel) tlb_ra = tlb_ix(3'd0, wla, ps3) ^ {fx, 7'd0};"),
    ('x_ix_fc_fetch', "tlb_ra = tlb_ix(i_fc, {ci_addr, 2'b00}, ps3);", "tlb_ra = tlb_ix(3'd0, {ci_addr, 2'b00}, ps3);"),
    ('x_ix_fc_write', "        tlb_wa = tlb_ix(wfc, wla, ps3) ^ {fx, 7'd0};", "        tlb_wa = tlb_ix(3'd0, wla, ps3) ^ {fx, 7'd0};"),
    ('pflush_ea_sel', "wire        w_fsel  = w_pgeq && gM;", "wire        w_fsel  = w_pgeq;"),
    ('pflush_mask_ones', "gM  <= ((q_fc ^ wfc) & k_mask) == 3'd0;", "gM  <= ((q_fc ^ wfc) & ~k_mask) == 3'd0;"),
    ('pflush_ea_places', "if (kop == OP_FLE && fx != 2'd3) begin", "if (1'b0) begin"),
    ('x_fle_two_places', "fx <= fx + 2'd1;", "fx <= 2'd3;"),
    ('x_fle_last_place', "if (kop == OP_FLE && fx != 2'd3) begin", "if (kop == OP_FLE && fx != 2'd2) begin"),
    ('x_fle_bit0_places', "fx <= fx + 2'd1;", "fx <= fx + 2'd2;"),
    ('x_fle_read_place', "else if (w_sel) tlb_ra = tlb_ix(wfc, wla, ps3) ^ {fx, 7'd0};", "else if (w_sel) tlb_ra = tlb_ix(wfc, wla, ps3);"),
    ('x_fle_write_place', "        tlb_wa = tlb_ix(wfc, wla, ps3) ^ {fx, 7'd0};", "        tlb_wa = tlb_ix(wfc, wla, ps3);"),
    ('x_fle_fx_left', "end else begin fx <= 2'd0; k_done <= 1'b1; m_st <= S_KDONE; end", "end else begin k_done <= 1'b1; m_st <= S_KDONE; end"),
    ('pflush_all', "OP_FLA, OP_FLF: begin", "OP_FLA: begin"),
    ('generation', "wire        q_v   = tlb_q[49:46] == gen;", "wire        q_v   = tlb_q[49:46] != 4'd0;"),
    ('pt0_t', "rm, 2'b00, tt_w, 6'd0};", "rm, 2'b00, 1'b0, 6'd0};"),
    ('pt0_i', "!w_hit || rb, w_hit", "w_hit && rb, w_hit"),
    ('pt0_wm', "w_hit && !rb && rwp, !w_hit", "1'b0, !w_hit"),
    ('pt0_m_with_b', "w_hit && rm, 2'b00", "w_hit && !rb && rm, 2'b00"),
    # what the second probe settled (22 December 2026)
    ('dt0_ptest_zero', "mmusr <= r0 ? 16'd0 : {bB", "mmusr <= 1'b0 ? 16'd0 : {bB"),
    ('x_dt0_not_written', "k_aw <= !r0;", "k_aw <= 1'b1;"),
    ('x_aw_level0', "k_a <= 32'd0; k_aw <= 1'b0;", "k_a <= 32'd0; k_aw <= 1'b1;"),
    ('ptest_a_fc', "last <= {29'd0, wfc};", "last <= 32'd0;"),
    ('fail_m_none', "fm <= 1'b1; r0 <= 1'b0;", "fm <= 1'b0; r0 <= 1'b0;"),
    ('fail_m_bit4', "fm <= d0[4];", "fm <= 1'b0;"),
    ('x_fail_m_last', "fm <= d0[4];", ";"),
    ('x_fail_m_entry', "e_b ? fm : m, ci", "m, ci"),
    # accesses
    ('rmw_as_write', "wire        wr_w    = wwr || wrmw;", "wire        wr_w    = wwr;"),
    ('cross_first_done', "split <= d_ident ? d_cross16 : d_crossp;", "split <= 1'b0;"),
    ('cross_fault_addr', "p2 <= 1'b1; x_part <= d_n1[1:0];", "p2 <= 1'b1; x_part <= 2'd0;"),
    ('cross_bytes_read', "x_bs[2] ? p1s[23:16] : ad_rdata[23:16]", "ad_rdata[23:16]"),
    # the ports and the sequencing (the traffic test)
    ('x_iok', "assign ci_ack   = (ai_ack && iok) || x_iflt;", "assign ci_ack   = ai_ack || x_iflt;"),
    ('x_i_same', "if (!i_same || (ai_ack && iok)) begin x_ireq", "if (ai_ack && iok) begin x_ireq"),
    # (S9d) the supervisor bit is a part of a fetch's address: the traffic test no longer takes an acknowledge in the clock
    # after the bit alone has changed as the new request's (O-260), and its directed part holds that the new request is
    # not answered with the translation of the other function code
    ('x_i_same_super', "wire        i_same  = ci_req && ci_addr == il_addr && ci_super == il_super;", "wire        i_same  = ci_req && ci_addr == il_addr;"),
    ('x_kill', "if (tc_e) begin i_st <= I_IDLE; x_ireq <= 1'b0; x_iflt <= 1'b0; iok <= 1'b0; i_try <= 1'b0; end  // no fetch", "if (1'b0) begin end  // no fetch"),
    ('x_i_grant', "wire        i_grant = !d_new && !w_sel && !tlb_we;", "wire        i_grant = 1'b1;"),
    ('x_gate_at_e', "d_gate <= !(tcv[31] && tc_okr);", ";"),
    # (S9g: the request is the register x_go since then; the copy loads it without the verdict and takes the verdict out of the block's check too)
    ('x_try_verdict', ("\n                && q_v && q_tag[14:3] == wla[31:20] && eq_p && eq_f && !q_b && !q_wpw && !(wr_w && !q_m);", "if (x_go !== (x_try && v_go) || pd_a"),
                      (";", "if (x_go !== x_try || pd_a")),
    ('x_k_second_clock', "if (k_req && !k_rdy) begin", "if (1'b0) begin"),
    ('x_noack', "assign cd_ack   = ad_ack && !x_noack;", "assign cd_ack   = ad_ack;"),
    ('x_walk_berr', "assign cd_berr  = (ad_berr && !x_walk) || x_dberr;", "assign cd_berr  = ad_berr || x_dberr;"),
    ('x_cross16', "if (d_ident && !(d_cross16 && !d_fc7)) begin", "if (d_ident) begin"),
    ('x_spec', "else if (il_spec && ci_spec && SPEC_NOSEARCH != 0) begin i_fsp <= 1'b1; i_st <= I_FLTP; end", ""),
    ('x_spec_came_true', "else if (i_fsp && !ci_spec) i_st <= I_WANT;", ""),
    # (S8, O-188) a removal that does not remove: for the traffic test's random part, which has a model of the entries
    ('x_fla_nothing', FLA, "begin k_done <= 1'b1; m_st <= S_KDONE; end"),
    ('x_wrap_no_clear', FLA, "begin gen <= gen == 4'd15 ? 4'd1 : gen + 4'd1; k_done <= 1'b1; m_st <= S_KDONE; end"),
    ('x_fle_nothing', "tlb_we = w_fsel;", "tlb_we = 1'b0;"),
    ('x_pload_keeps', "tlb_we = src != SRC_PTEST;", "tlb_we = src != SRC_PTEST && !(src == SRC_PLOAD && tlb_q[49:46] == gen);"),
    ('x_i_fault', "if (e_b) begin i_fsp <= 1'b0; i_st <= I_FLTP; end", "if (1'b0) begin i_fsp <= 1'b0; i_st <= I_FLTP; end"),
    # (S9) the faster form (docs/MMU_SPEC.md 12.5.2): the traffic test with the caches' answers (tb_mmu -p)
    ('p_mark_any_page_d', "!split && x_addr[31:8] == wla[31:8] && (wfc[1] ^ wfc[0]);", "!split && (wfc[1] ^ wfc[0]);"),
    ('p_mark_any_page_i', "x_iid <= i_pa == il_addr[29:6];", "x_iid <= 1'b1;"),
    ('p_mark_two_pages', "src == SRC_D && !split && x_addr", "src == SRC_D && x_addr"),
    ('p_mark_any_fc', "wla[31:8] && (wfc[1] ^ wfc[0]);", "wla[31:8];"),
    ('p_peek_any_fc', "!cd_rmw && (cd_fc[1] ^ cd_fc[0]);\n    assign pi_en", "!cd_rmw;\n    assign pi_en"),
    ('p_peek_write', "F_D && pd_a && cd_req && !cd_we && !cd_rmw", "F_D && pd_a && cd_req && !cd_rmw"),
    # (S9g: "not in the clock of a change" is a part of the register pd_a since then; the copy takes it out there and out of the block's check)
    ('p_peek_at_change', ("S_KDONE: pd_nx = !d_gate && !chg;", "pd_a !== (m_idle && !d_gate && tc_e && !x_chg)) begin"),
                         ("S_KDONE: pd_nx = !d_gate;", "pd_a !== (m_idle && !d_gate && tc_e)) begin")),
    ('p_peek_in_command', "nopk <= 1'b1;", ";"),
    ('p_peek_beside_write', "i_st == I_IDLE && !cw_q && !nopk", "i_st == I_IDLE && !nopk"),
    ('p_no_change_told', "x_chg <= chg; nopk <= 1'b0;", "nopk <= 1'b0;"),
    ('p_e_clear_address', "(F_I ? (i_st[3] && tc_e) : tc_e)", "(F_I ? i_st[3] : tc_e)"),
    ('p_read_twice', "S_DLOOK: if (F_D && ad_ack) m_st <= S_IDLE;", "S_DLOOK: if (1'b0) m_st <= S_IDLE;"),
    # (S9d, O-260) an entry lost where the cache answers by itself: the traffic test's model of the entries no longer
    # takes such an answer as proof of an entry, and must still notice an entry that was certain before it and is gone
    # (S9f, O-280 and O-283) under the traffic whose mapping depends on the supervisor bit (-p -u):
    # the repair of O-280 taken out: a mark is allowed whatever the core's supervisor bit is in that clock
    ('pu_mark_space', "assign pi_fl    = F_I && tc_e && (!i_st[3] || (x_iid && ci_super == il_super));", "assign pi_fl    = F_I && tc_e && (!i_st[3] || x_iid);"),
    # x_i_same_super again: the random part alone now notices it (python3 tb/mmu/mutants.py --random pu_), which it could not (O-270)
    ('pu_i_same_super', "wire        i_same  = ci_req && ci_addr == il_addr && ci_super == il_super;", "wire        i_same  = ci_req && ci_addr == il_addr;"),
    # SRE ignored: the supervisor's fetches and accesses go by the user's tree
    ('pu_sre_off', "(tc[25] && wfc[2]) ? srp : crp", "crp"),
    # an untranslated fetch is shown to the instruction cache in the clock of a change of the translation as well
    ('pu_peek_at_change_i', "i_st == I_IDLE && !cw_q && !nopk && !x_chg;", "i_st == I_IDLE && !cw_q && !nopk;"),
    # (S9g) the two registers on the data request's way (x_go: the look-up's verdict; pd_a: idle, gate closed, E, no change):
    # each must be the old expression in every clock (the bench stops on the block's check), in the traffic with the caches' answers
    ('p_go_without_m', " && !q_b && !q_wpw && !(wr_w && !q_m);\n        pd_a", " && !q_b && !q_wpw;\n        pd_a"),
    ('p_go_other_function_code', "&& q_v && q_tag[14:3] == wla[31:20] && eq_p && eq_f && !q_b", "&& q_v && q_tag[14:3] == wla[31:20] && eq_p && !q_b"),
    ('p_go_after_cache_answer', "x_go <= !rst && m_st == S_DLOOK && !(F_D && ad_ack)", "x_go <= !rst && m_st == S_DLOOK"),
    ('p_pda_split_first_half', "S_DOWN:  pd_nx = (ad_ack || ad_berr) && !(!ad_berr && split && !p2) && !d_gate;", "S_DOWN:  pd_nx = (ad_ack || ad_berr) && !d_gate;"),
    ('p_pda_after_data_search', "W_FIN:   pd_nx = src == SRC_I && !d_gate;", "W_FIN:   pd_nx = !d_gate;"),
    ('p_pda_command_waits', "k_req ? !k_rdy : !(i_st == I_WANT && i_same);", "k_req ? 1'b1 : !(i_st == I_WANT && i_same);"),
    ('p_pda_fetch_search', "k_req ? !k_rdy : !(i_st == I_WANT && i_same);", "k_req ? !k_rdy : 1'b1;"),
    ('p_pda_without_e', "pd_a <= !rst && tc_e && pd_nx;", "pd_a <= !rst && pd_nx;"),
    ('p_cache_read_drops_entry', "        end else if (m_st == W_FIN)\n", "        end else if (m_st == S_DLOOK && F_D && ad_ack) begin\n            tlb_we = 1'b1;\n            tlb_wd = 50'd0;\n        end else if (m_st == W_FIN)\n"),
    ('p_cache_fetch_drops_entries', "i_st <= (i_same && !(F_I && ai_ack)) ? I_LOOK : I_IDLE;", "i_st <= (i_same && !(F_I && ai_ack)) ? I_LOOK : I_IDLE; if (F_I && ai_ack) gen <= gen == 4'd15 ? 4'd1 : gen + 4'd1;"),
]


def changed(m):
    """the block's source with the copy's change: one text and its replacement, or (S9g) several of each; None if a text is not there exactly once"""
    olds, news = (m[1], m[2]) if isinstance(m[1], tuple) else ((m[1],), (m[2],))
    text = SRC
    for old, new in zip(olds, news):
        if SRC.count(old) != 1:
            return None
        text = text.replace(old, new)
    return text


def one(m):
    name = m[0]
    text = changed(m)
    if text is None:
        return name, 'TEXT NOT FOUND ONCE', False
    d = os.path.join(ROOT, 'build/mmu/mut', name)
    os.makedirs(d, exist_ok=True)
    open(os.path.join(d, 'cr_mmu.v'), 'w').write(text)
    env = dict(os.environ, VOPT='-O1', COPT='-O1')
    if subprocess.run(['tb/mmu/build.sh', d, d], cwd=ROOT, env=env, capture_output=True).returncode:
        return name, 'NOT BUILT', False
    exe = os.path.join(d, 'tb_mmu')
    why = []
    for sd in ('7', '1'):           # a second seed if the first saw nothing (a rule of the ports can need a coincidence of clocks)
        try:
            r = subprocess.run([exe, '-w', '2', '-s', sd] + VEC, cwd=ROOT, capture_output=True, text=True, timeout=600)
            if r.returncode:
                why.append('the vectors (%s)' % ', '.join('%s %s' % (x.split()[0], x.split(':')[1].strip().split('   ')[0])
                                                        for x in r.stdout.splitlines() if 'FAIL' in x and x[0] != 't'))
                break
        except subprocess.TimeoutExpired:
            why.append('the vectors (no end)')
            break
    # short waits, then long ones if the short ones saw nothing; (S9) the copies of the faster form: with the caches' answers
    # (S9f) pu_: with the mapping that depends on the supervisor bit as well
    for w in (('0', '-p', '-u'), ('2', '-p', '-u'), ('5', '-p', '-u')) if name.startswith('pu_') else (('0', '-p'), ('2', '-p'), ('5', '-p')) if name.startswith('p_') else (('2',), ('9',)):
        try:
            r = subprocess.run([exe, '-w', w[0], '-s', '7', '-x', '300000'] + list(w[1:]), cwd=ROOT, capture_output=True, text=True, timeout=600)
            if r.returncode:
                x = re.search(r'FAIL \((\d+); first: (.*?)( at clock|\))', r.stdout)
                why.append('the traffic test (%s)' % (x.group(2) if x else 'fails'))
                break
        except subprocess.TimeoutExpired:
            why.append('the traffic test (no end)')
            break
    return name, ('noticed by ' + ' and '.join(why)) if why else 'NOT NOTICED', bool(why)


def rnd_one(m):
    """(S8, O-188) the traffic test's random part alone (-r) on one copy: is it noticed, and by what"""
    name = m[0]
    text = changed(m)
    if text is None:
        return name, 'TEXT NOT FOUND ONCE', False
    d = os.path.join(ROOT, RDIR, name)
    os.makedirs(d, exist_ok=True)
    open(os.path.join(d, 'cr_mmu.v'), 'w').write(text)
    env = dict(os.environ, VOPT='-O1', COPT='-O1')
    if subprocess.run(['tb/mmu/build.sh', d, d], cwd=ROOT, env=env, capture_output=True).returncode:
        return name, 'NOT BUILT', False
    for w, sd in (('2', '7'), ('9', '7'), ('2', '1'), ('5', '3')):
        try:
            r = subprocess.run([os.path.join(d, 'tb_mmu'), '-w', w, '-s', sd, '-r', '-x', '300000'] + (['-p', '-u'] if name.startswith('pu_') else PK), cwd=ROOT, capture_output=True, text=True, timeout=600)
            if r.returncode:
                x = re.search(r'FAIL \((\d+); first: (.*?)( at clock|\))', r.stdout)
                return name, 'the random part alone: noticed (%s)' % (x.group(2) if x else 'fails'), True
        except subprocess.TimeoutExpired:
            return name, 'the random part alone: noticed (no end)', True
    return name, 'the random part alone: NOT NOTICED', False


RDIR = 'build/mmu/mutr'
PK = ['-p'] if os.environ.get('MUT_P') else []      # (S9, O-216) MUT_P=1: the random part with the wider traffic of -p


def main():
    global RDIR
    a = sys.argv[1:]
    if '--random' in a:         # --random [DIR]: the random part alone; TB_CPP in the environment names another bench source
        i = a.index('--random'); del a[i]
        if '--dir' in a:
            i = a.index('--dir'); RDIR = a[i + 1]; del a[i:i + 2]
        global one
        one = rnd_one
    j = 3
    if '-j' in a:
        i = a.index('-j'); j = int(a[i + 1]); del a[i:i + 2]
    pat = a[0] if a else '.'
    todo = [m for m in M if re.search(pat, m[0])]
    miss = 0
    with concurrent.futures.ThreadPoolExecutor(j) as ex:
        for name, text, ok in ex.map(one, todo):
            print('%-20s %s' % (name, text), flush=True)
            miss += not ok
    print('mutants: %d runs, %d not noticed: %s' % (len(todo), miss, 'PASS' if not miss else 'FAIL'))
    return 1 if miss else 0


if __name__ == '__main__':
    sys.exit(main())
