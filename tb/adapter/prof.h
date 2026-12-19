// Where the clocks go (docs/PIPELINE_STUDY.md): every clock of the timed pass is given to one cause,
// from the core's own registers.  Written for this project.  Used by tb_adapter.cpp with prof=1.
//
// A sample is taken after each rising edge, so it shows the state the core is in during the next clock.
//   operand clock   a micro-word reads its operands (opi, not stalled)
//   ALU clock       it computes and writes (exi, not the idle word)
//   stalled         the word waits in its operand clock; the cause is what it waits for (`need`)
//   flow clock      no word is in execute: the next one comes from the flow ROM (its read and decode clock)
//   boundary        the idle word: the next opcode cannot be dispatched yet
// Micro-words are sorted into: effective address (the built-in steps and the address routine's words),
// and the instruction's own words (first word, flow words).
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <map>
#include <string>
#define PC(x) r->b64_top__DOT__core__DOT__##x
struct Prof {
    enum { OP_EA, ALU_EA, OP_W1, ALU_W1, OP_FLOW, ALU_FLOW, FLOW_EA, FLOW_OWN,
           ST_DATA, ST_PORT_W, ST_PORT_R, ST_STREAM, ST_MUL, ST_DIV,
           BR_FETCH, BR_QUEUE, BR_CLASS, BR_DISP, BD_FETCH, BD_DECODE, BD_OTHER, OTHER, NCAT };
    long c[NCAT] = {0}, n_insn = 0, n_uw = 0, n_flow = 0, n_redir = 0, n_rd = 0, n_wr = 0, n_first_last = 0;
    long n_bound = 0, n_b2b = 0, n_raw = 0, n_cc = 0, n_cc_dep = 0, n_port = 0, n_ext_last = 0, n_x = 0;
    long n_redir_first = 0, n_redir_bcc = 0, n_bcc_nt = 0, n_stream_words = 0, n_w1_ea = 0, n_ear = 0, n_free = 0;
    long ov_pair = 0, ov_raw = 0, ov_flag = 0, ov_stall = 0, ov_flow = 0, ov_flow_c = 0, ov_flow_w = 0, ov_first = 0; int p_cat = OTHER; bool p_cond = false, p_we2 = false, p_fl2 = false; int p_wa2 = 0;
    bool after_redir = false, in_ear = false, ea_w1 = false, p_first = false;
    // the branch predictor (docs/ARCH.md section 22): right guesses, and wrong ones by their kind
    long pr_ok = 0, pr_tgt = 0, pr_nt = 0, pr_long = 0, pr_head = 0, pr_un = 0, pr_un_ret = 0, pr_ok_wait = 0, pr_un_tag = 0, pr_un_ctr = 0, pr_un_other = 0, pr_void = 0;
    // the last word of the instruction before, as it was in its ALU clock
    bool l_we = false, l_fl = false, l_bus = false, l_first = false, l_idle = false, l_alu = false; int l_wa = 0, l_cons = 0;
    std::map<std::string, std::pair<long, long>> byop;      // class of instruction -> (count, clocks)
    long last_k = 0; std::string last_cls;
    // floating point: the clocks the core waits for the FPU in an instruction whose result stays in the FPU,
    // and the integer clocks that follow before the next line-F instruction
    long fp_n = 0, fp_reg_n = 0, fp_wait_all = 0, fp_wait_reg = 0, fp_gain = 0, fp_w = 0, fp_i = 0; bool fp_reg = false, fp_in = false, fp_open = false;
    long trace_n = getenv("PROF_TRACE") ? atol(getenv("PROF_TRACE")) : 0;
    static const char *cls(uint16_t op) {
        int hi = op >> 12;
        switch (hi) {
        case 0: return "0 bit, imm";
        case 1: case 2: case 3: {
            int sm = (op >> 3) & 7, dm = (op >> 6) & 7;
            bool smem = sm >= 2 && !(sm == 7 && (op & 7) == 4), dmem = dm >= 2;
            return smem ? (dmem ? "MOVE mem,mem" : "MOVE mem,reg") : (dmem ? "MOVE reg/imm,mem" : "MOVE reg/imm,reg");
        }
        case 4: if ((op & 0xFFC0) == 0x4E80) return "JSR"; if (op == 0x4E75) return "RTS"; if ((op & 0xFFC0) == 0x4EC0) return "JMP";
                if ((op & 0xFB80) == 0x4880 && ((op >> 3) & 7) >= 2) return "MOVEM"; if ((op & 0xF1C0) == 0x41C0) return "LEA";
                if ((op & 0xFF00) == 0x4A00) return "TST"; return "4 misc";
        case 5: if ((op & 0xF0F8) == 0x50C8) return "DBcc"; if ((op & 0xC0) == 0xC0) return "Scc"; return ((op >> 3) & 7) >= 2 ? "ADDQ/SUBQ mem" : "ADDQ/SUBQ reg";
        case 6: return (op & 0xFF00) == 0x6100 ? "BSR" : (op & 0xFF00) == 0x6000 ? "BRA" : "Bcc";
        case 7: return "MOVEQ";
        case 14: return "shift";
        case 15: return "line F";
        default: if ((hi == 8 || hi == 12) && (op & 0xC0) == 0xC0) return "MULx/DIVx.W";
                 if (hi == 11 && (op & 0x138) == 0x108 && (op & 0xC0) != 0xC0) return "CMPM";
                 { int sm = (op >> 3) & 7; bool mem = sm >= 2 && !(sm == 7 && (op & 7) == 4); bool tomem = ((op >> 8) & 1) && ((op >> 6) & 3) != 3 && sm >= 2;
                   return tomem ? "ALU reg,mem" : mem ? "ALU mem,reg" : "ALU reg/imm,reg"; }
        }
    }
    template <class R> void clock(R *r, long k, uint16_t ext = 0) {
        bool opi = PC(opi), exi = PC(exi), idle = PC(idle), av = PC(av), first = PC(first), auto2 = PC(auto2), kill = PC(kill_r);
        if (PC(jxo)) { pr_ok++; if (!PC(dok_n)) pr_ok_wait++; }
        if (PC(pfl_n)) { if (PC(pfl_t1)) pr_nt++; else if (PC(pfl_t2)) pr_long++; else if (PC(pfl_t3)) pr_head++; else if (PC(wst)) pr_void++; else pr_tgt++; }
        if (PC(trw) && !PC(pc0)) {
            pr_un++; if (PC(tr_ret)) pr_un_ret++;
            unsigned v = PC(lwa), e = v & 1, ix = (v >> 1) & 15, tg = v >> 5;
            uint64_t en = e ? PC(ptab1)[ix] : PC(ptab0)[ix]; unsigned ct = e ? PC(pctr1)[ix] : PC(pctr0)[ix];
            if ((unsigned)(en >> 32) != tg) pr_un_tag++; else if (ct < 2) pr_un_ctr++; else pr_un_other++;
            if (getenv("PROF_PRED")) fprintf(stderr, "PP unguessed pc=%08x ir=%04x last=%05x %s\n", (unsigned)PC(ipc) << 1, (unsigned)PC(ir), v << 1,
                                             (unsigned)(en >> 32) != tg ? "tag" : ct < 2 ? "counter" : "other");
        }
        int need = PC(need), ph = PC(ph);
        bool stall = PC(stall);
        uint64_t uwl = ((uint64_t)PC(uw)[1] << 32) | PC(uw)[0];
        int bus = (uwl >> 40) & 3, fl = (uwl >> 36) & 15, asel = (uwl >> 13) & 3;
        bool we = (uwl >> 12) & 1;
        if (PC(dbg_insn)) {                              // a first word was loaded at this edge
            n_insn++;
            uint64_t pd = PC(pd);
            ea_w1 = ((pd >> 9) & 1) | ((pd >> 12) & 1) | ((pd >> 40) & 1) | ((pd >> 41) & 1);
            if (ea_w1) n_w1_ea++;
            after_redir = false; in_ear = false;
            if (!last_cls.empty()) { auto &e = byop[last_cls]; e.first++; e.second += k - last_k; }
            last_cls = cls(PC(ir)); last_k = k;
            if ((PC(ir) >> 12) == 15) {
                if (fp_open && fp_reg) fp_gain += fp_w < fp_i ? fp_w : fp_i;
                fp_n++; fp_in = true; fp_open = true; fp_w = 0; fp_i = 0;
                fp_reg = ((PC(ir) >> 6) & 7) == 0 && ((ext >> 13) == 0 || (ext >> 13) == 2);     // FPm or memory to FPn
                if (fp_reg) fp_reg_n++;
            } else fp_in = false;
            // the boundary just crossed, for the overlap of an operand clock with the ALU clock before it
            n_bound++;
            if (l_alu && !l_idle) {
                n_b2b++;
                int ra = PC(ra_i), rb = PC(rb_i);
                bool useb = PC(bm_rf) || (bus == 2 && ((uwl >> 44) & 3) == 1);
                if (l_we && ((asel == 0 && ra == l_wa) || (useb && rb == l_wa))) n_raw++;
                if (l_bus && (need & 8)) n_port++;
            }
            uint16_t op = PC(ir);
            bool cc = ((op >> 12) == 6 && ((op >> 8) & 15) >= 2) || ((op >> 12) == 5 && (op & 0xC0) == 0xC0 && ((op >> 8) & 15) >= 2);
            if (cc) { n_cc++; if (l_fl) n_cc_dep++; }
            if (l_cons && l_first) n_ext_last++;
        }
        int cat = OTHER;
        if (av && idle) {
            if (PC(stopped)) cat = BD_OTHER;
            else if (after_redir) cat = !PC(ird_v) ? ((PC(freq) || PC(farm)) ? BR_FETCH : BR_QUEUE) : PC(pdw) ? BR_CLASS : BR_DISP;
            else cat = !PC(ird_v) ? BD_FETCH : BD_DECODE;
        } else if (opi) {
            if (stall && !kill) {
                bool s_str = ((need & 1) && !PC(ird_v)) || ((need & 2) && !(PC(rv) & 2));
                if ((need & 4) && !PC(din_v)) cat = ST_DATA;
                else if ((need & 8) && PC(pbusy)) cat = PC(d_we) ? ST_PORT_W : ST_PORT_R;
                else if ((need & 16) && PC(u_mulsh__DOT__busy_r)) cat = ST_MUL;
                else if (s_str) cat = ST_STREAM;
                else cat = ST_DIV;
            } else {
                bool ea = (first && ea_w1) || (!first && auto2) || in_ear;
                cat = ea ? OP_EA : first ? OP_W1 : OP_FLOW;
                n_uw++; if (!first) n_flow++;
                n_stream_words += PC(cons_r);
                if (bus == 1 || bus == 3) n_rd++; if (bus == 2) n_wr++;
            }
        } else if (exi) {
            bool ea = (first && ea_w1) || (!first && auto2) || in_ear;
            cat = ea ? ALU_EA : first ? ALU_W1 : ALU_FLOW;
            if (PC(rdq)) { n_redir++; after_redir = true; if (first) { n_redir_first++; if ((PC(ir) >> 12) == 6) n_redir_bcc++; } }
            else if (first && (PC(ir) >> 12) == 6 && !kill) n_bcc_nt++;
            if (first && PC(eargo)) { in_ear = true; n_ear++; }
            else if (PC(dabs)) in_ear = false;
            // remember the word, in case it is the instruction's last
            l_we = we && !kill; l_wa = PC(wa_i); l_fl = fl != 0 && !kill; l_bus = (bus != 0 || ((uwl >> 42) & 3) != 0) && !kill;
            l_first = first; l_cons = PC(cons_r);
            if (PC(endq) && first) n_first_last++;
        } else if (!av || ph != 0) {
            cat = in_ear ? FLOW_EA : FLOW_OWN;
        }
        l_idle = av && idle; l_alu = exi && !idle;
        c[cat]++;
        if (fp_in && cat == ST_DIV) { fp_wait_all++; if (fp_reg) { fp_wait_reg++; fp_w++; } } else if (!fp_in && fp_open) fp_i++;
        // for the estimate of an overlapped pipeline: what follows an ALU clock, and what follows a flow ROM clock
        {
            bool is_op = cat == OP_EA || cat == OP_W1 || cat == OP_FLOW;
            bool is_st = cat >= ST_DATA && cat <= ST_DIV;
            bool p_alu = p_cat == ALU_EA || p_cat == ALU_W1 || p_cat == ALU_FLOW;
            bool p_flw = p_cat == FLOW_EA || p_cat == FLOW_OWN;
            if (p_alu && is_op) {
                ov_pair++; if (first) ov_first++;
                int ra = PC(ra_i), rb = PC(rb_i);
                bool useb = PC(bm_rf) || (bus == 2 && ((uwl >> 44) & 3) == 1);
                if (p_we2 && ((asel == 0 && ra == p_wa2) || (useb && rb == p_wa2))) ov_raw++;
                uint16_t op = PC(ir);
                bool cc = first && (((op >> 12) == 6 && ((op >> 8) & 15) >= 2) || ((op >> 12) == 5 && (op & 0xC0) == 0xC0 && ((op >> 8) & 15) >= 2));
                if (cc && p_fl2) ov_flag++;
            }
            if (p_alu && is_st) ov_stall++;
            if (p_flw && is_op) { ov_flow++; if (p_cond) ov_flow_c++; }
            if (p_flw && is_st) ov_flow_w++;
            if (cat == ALU_EA || cat == ALU_W1 || cat == ALU_FLOW) {
                p_we2 = we && !kill; p_wa2 = PC(wa_i); p_fl2 = fl != 0 && !kill;
                p_cond = (((uint64_t)PC(uw)[2] >> (67 - 64)) & 31) != 0;
            }
            p_cat = cat;
        }
        if (trace_n > 0) {                               // PROF_TRACE=n: the first n clocks, one line each
            trace_n--;
            fprintf(stderr, "T %7ld %s%s pc=%08x ir=%04x opi%d exi%d idle%d av%d ph%d first%d need%02x stall%d rdq%d redir%d | ireq%d iack%d ia=%08x freq%d farm%d rv%x ird_v%d pdw%d rok%d dok%d dgo%d | dreq%d dack%d dinv%d pbusy%d cat=%d\n",
                    k, PC(dbg_insn) ? "I" : " ", PC(ld_flow) ? "F" : " ", PC(dbg_pc), PC(ir), opi, exi, idle, av, ph, first, need, stall, (int)PC(rdq), (int)PC(redir),
                    (int)PC(i_req), (int)PC(i_ack), (unsigned)PC(i_addr) << 2, (int)PC(freq), (int)PC(farm), (int)PC(rv), (int)PC(ird_v), (int)PC(pdw), (int)PC(rok), (int)PC(dok), (int)PC(dgo),
                    (int)PC(d_req), (int)PC(d_ack), (int)PC(din_v), (int)PC(pbusy), cat);
        }
    }
    void report(FILE *f, const char *name, long clocks) {
        static const char *nm[NCAT] = {
            "EA: operand clock", "EA: ALU clock", "first word: operand clock", "first word: ALU clock", "flow word: operand clock", "flow word: ALU clock",
            "flow ROM clock, address routine", "flow ROM clock, instruction",
            "wait: read data", "wait: data port busy with a write", "wait: data port busy with a read", "wait: extension word from the queue", "wait: multiplier/shifter", "wait: divider or FPU",
            "branch: fetch of the target", "branch: target into the queue and IRD", "branch: row class and early decode", "branch: dispatch",
            "boundary: opcode not fetched", "boundary: early decode and dispatch", "boundary: stopped", "other" };
        long sum = 0; for (long v : c) sum += v;
        fprintf(f, "PROF %s: instructions %ld, clocks %ld (classified %ld), cpi %.3f\n", name, n_insn, clocks, sum, (double)clocks / n_insn);
        for (int i = 0; i < NCAT; i++) fprintf(f, "PROF   %-46s %7ld  %6.3f  %5.1f%%\n", nm[i], c[i], (double)c[i] / n_insn, 100.0 * c[i] / sum);
        auto g = [&](std::initializer_list<int> l) { long s = 0; for (int i : l) s += c[i]; return s; };
        struct { const char *n; long v; } grp[] = {
            {"decode (flow ROM clocks, early decode at a boundary)", g({FLOW_EA, FLOW_OWN, BD_DECODE})},
            {"effective address (its micro-words)", g({OP_EA, ALU_EA})},
            {"execute (the instruction's own micro-words)", g({OP_W1, ALU_W1, OP_FLOW, ALU_FLOW})},
            {"waits for fetch (opcode or extension word)", g({ST_STREAM, BD_FETCH})},
            {"waits for read data", g({ST_DATA})},
            {"waits for the data port (bus)", g({ST_PORT_W, ST_PORT_R})},
            {"branches (refill after a change of flow)", g({BR_FETCH, BR_QUEUE, BR_CLASS, BR_DISP})},
            {"multiplier, divider, FPU", g({ST_MUL, ST_DIV})},
            {"other", g({BD_OTHER, OTHER})} };
        for (auto &x : grp) fprintf(f, "PROFG  %-56s %7ld  %6.3f  %5.1f%%\n", x.n, x.v, (double)x.v / n_insn, 100.0 * x.v / sum);
        fprintf(f, "PROFE  per instruction: micro-words %.3f (flow words %.3f), first words that are an EA step %.3f, address routines %.3f, stream words %.3f, "
                   "data reads %.3f, writes %.3f, changes of flow %.3f (by a first word %.3f, Bcc/BRA/BSR %.3f), Bcc not taken %.3f\n",
                (double)n_uw / n_insn, (double)n_flow / n_insn, (double)n_w1_ea / n_insn, (double)n_ear / n_insn, (double)n_stream_words / n_insn,
                (double)n_rd / n_insn, (double)n_wr / n_insn, (double)n_redir / n_insn, (double)n_redir_first / n_insn, (double)n_redir_bcc / n_insn, (double)n_bcc_nt / n_insn);
        fprintf(f, "PROFE  boundaries %ld: dispatched straight from an ALU clock %.3f; of those the new first word reads the register just written %.3f, "
                   "needs the data port the word before has just taken %.3f; conditional (Bcc, Scc, DBcc) %.3f, with flags from the word before %.3f; "
                   "single-word instructions (first word is the last) %.3f, of them with extension words %.3f\n",
                n_bound, (double)n_b2b / n_bound, (double)n_raw / n_bound, (double)n_port / n_bound, (double)n_cc / n_bound, (double)n_cc_dep / n_bound,
                (double)n_first_last / n_bound, (double)n_ext_last / n_bound);
        fprintf(f, "PROFO  per instruction: an operand clock follows an ALU clock at once %.3f (a first word %.3f); of those it reads the register just written %.3f, "
                   "is a conditional word behind new flags %.3f; a stalled operand clock follows an ALU clock %.3f; an operand clock follows a flow ROM clock at once %.3f "
                   "(the word before chose by a condition %.3f); a stalled one follows a flow ROM clock %.3f\n",
                (double)ov_pair / n_insn, (double)ov_first / n_insn, (double)ov_raw / n_insn, (double)ov_flag / n_insn, (double)ov_stall / n_insn,
                (double)ov_flow / n_insn, (double)ov_flow_c / n_insn, (double)ov_flow_w / n_insn);
        fprintf(f, "PROFP  predictor: redirects guessed right %ld (%ld of them with the target not ready to dispatch), not guessed %ld (returns %ld; no entry %ld, counter low %ld, entry not used %ld); "
                   "wrong guesses: other target %ld, made void by a store, RESET or the mode %ld, not taken %ld, instruction longer %ld, word behind the jump wanted %ld\n",
                pr_ok, pr_ok_wait, pr_un, pr_un_ret, pr_un_tag, pr_un_ctr, pr_un_other, pr_tgt, pr_void, pr_nt, pr_long, pr_head);
        if (fp_n) fprintf(f, "PROFF  line-F instructions %ld (%.3f of all), %ld of them leave their result in the FPU; clocks waited for the FPU %ld, %ld in those; "
                             "of these %ld (%.3f per instruction of the load) lie beside integer instructions that follow before the next line-F instruction\n",
                          fp_n, (double)fp_n / n_insn, fp_reg_n, fp_wait_all, fp_wait_reg, fp_gain, (double)fp_gain / n_insn);
        for (auto &e : byop) fprintf(f, "PROFI  %-20s %6ld  %5.1f%%  %6.2f clocks\n", e.first.c_str(), e.second.first, 100.0 * e.second.first / n_insn, (double)e.second.second / e.second.first);
    }
};
#undef PC
