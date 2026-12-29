// cr68020: clean-room 68020 core, session S3 skeleton.
//
// Original work for this project, written from docs/SPEC.md (which was
// written from the Motorola manuals) and docs/ARCH.md.  No other 68k
// implementation was consulted.
//
// Organisation (docs/ARCH.md has the full description):
//   - a prefetch queue fed by the instruction port, with the head word
//     (IRD) already looked up in the entry ROM;
//   - an entry ROM indexed by opcode bits 15-6 that gives the first
//     micro-word of every instruction, and a flow ROM read as pairs for
//     the following micro-words;
//   - one execute stage: register file (LUT RAM) -> operand muxes ->
//     adder / logic -> register file, MAR, DOUT;
//   - a data port with one access at a time;
//   - multiplier (4 DSP blocks, also the shifter), bit-serial divider.
//
// This is the S3 skeleton: the datapath and the sequencer are complete in
// structure; microcode exists for a starter set of instructions only.

`default_nettype none

// With CR68020_FPU defined the core has the floating-point unit (cr_fpu.v, docs/FPU_ARCH.md section 10; not
// finished).  It is a define and not a parameter, so that without it the tools see the source
// from before: the same netlist, cell by cell.
// (A10) with the FPU: assignments to the copies of flip-flops
`ifdef CR68020_FPU
`define SC(x) x
`else
`define SC(x)
`endif
// (timing round of 20 December 2026: the stream's copies of the stall logic's inputs are in both builds)
`define ST(x) x
// With CR68030 defined the core is a 68030 (docs/MMU_SPEC.md, session S3): CACR has the 68030's bits, the words
// $F000 to $F03F are the MMU instructions, and the MMU itself is a block outside (its ports are below; with
// CR68030_STUB too the registers-only block cr_mmu_stub.v stands inside, for the benches of the core alone).
// Without the define nothing of it is there: SM(x) is then nothing.
`ifdef CR68030
`define SM(x) x
`define I_ACK i_ack_e
`define I_BERR i_berr_e
`define CR_BANK2
// (S6: the frames of MMU_SPEC sections 9 and 10.  The 68020's text for each is the second definition.)
`define FOKA (fok & ~rhalf)
`define FDAT fdat
`define FLONG (fmid | ~f_data)
`define FLONGC (rte_v ? rmd : (fmid | ~f_data))
`define RF1V (rte_v ? 4'd2 : 4'd1)
`define SSWD {2'b00, rc_q, rb_q}
`define SSWF (f_ae ? 4'b0011 : {rc_q, fb_q, rc_q, rb_q})
// (k = 12: the long frame's version word; k = 13: 2 if stage C's word is held, else 0: what is added to the stream
// pointer for the address of the first word a fetch fault is missing)
// (S7: k = 14: what RTE takes from the fault address for the address a register list goes on at.  With k = 12 the
// upper word has the record's counts and bits, `flg_f`.)
`define FMTK ((kk[3:0] == 4'd12) ? 4'd2 : ((kk[3:0] == 4'd13) | (kk[3:0] == 4'd14)) ? 4'd0 : kk[3:0])
`define FMTLO ((kk[3:0] == 4'd12) ? {3'd0, lin_f, ipc[1], f_data ? dpd : 2'd0, nwf} : (kk[3:0] == 4'd13) ? {10'd0, ~rc_q, 1'b0} : (kk[3:0] == 4'd14) ? {8'd0, lcon} : {2'b00, vec, 2'b00})
`define FMTHI ((kk[3:0] == 4'd12) ? flg_f : 16'd0)
`define SSWHI msk_f
`define RRWC (rte_v ? rsw[5] : bfm ? (~f_data & ~f_ae) : lfix)
`define SUBA ((pdl != 2'd0) ? {din[31:8] - 24'd1, 6'h3F, 2'd0 - pdl} : din)
// (S7: the instruction run again is answered from the record by position: no address is compared)
`define SUBHIT d_hold2
`define SUBD rvq
`define HOLDC rep & (u_bus != BUS_WRITE)
`define NREQ if (!rep)
`define PBSY ~(rep & (u_bus == BUS_WRITE))
`define LFN if (!lfix)
`define LFA & ~lfix
`define EVXI (evx & ~evt_tr)
`define MMZ (bfm ? (fq == 4'd12) : (mm_zero | lfix))
`define MMZO (bfm ? (fq == 4'd12) : ((mm_mask == 16'd0) | lfix))
`define HCC (bfm ? tpf : hc)
`define RFABC ((evx | bfm) ? t4v : (din[15:13] == 3'b101))
`else
`define SM(x)
`define I_ACK i_ack
`define I_BERR i_berr
`define FOKA fok
`define FDAT i_rdata
`define FLONG fmid | f_ae
`define FLONGC fmid | f_ae
`define RF1V 4'd1
`define SSWD 4'b0011
`define SSWF ~f_ae, 1'b0, 2'b11
`define FMTK kk[3:0]
`define FMTLO 2'b00, vec, 2'b00
`define RRWC rsw[5]
`define SUBA din
`define FMTHI 16'd0
`define SSWHI 16'd0
`define SUBHIT d_hold2 & sub_eq
`define SUBD sub_d
`define HOLDC sub_v & (u_bus == BUS_READ)
`define NREQ
`define PBSY 1'b1
`define LFN
`define LFA
`define EVXI evx
`define MMZ mm_zero
`define MMZO (mm_mask == 16'd0)
`define HCC hc
`define RFABC (din[15:13] == 3'b101)
`endif
`ifdef CR68020_FPU
`define CR_BANK2
`endif
`ifndef CR_PRED
`define CR_PRED 1
`endif
`ifndef CR_PRED_LOG2
`define CR_PRED_LOG2 5
`endif
`ifndef CR_PRED_WCMP
`define CR_PRED_WCMP 0
`endif
module cr68020 #(
    parameter PRED = `CR_PRED,    // 1: the branch predictor at the fetch is built (docs/ARCH.md sections 22.4 to 22.8); 0: the core without it
    parameter PRED_LOG2 = `CR_PRED_LOG2,  // log2 of the entries of its table
    parameter PRED_WCMP = `CR_PRED_WCMP,  // 0: every write on the data port ends a guess; 1: only a write near the guessed target (22.7)
    // two ranges of targets that are never guessed, so that nothing is fetched there before the program goes there
    // (22.7): a target is in a range when its address bits 31 to 16, under the mask, are the value.  None by default.
    parameter [15:0] PRED_X0M = 16'h0000, parameter [15:0] PRED_X0V = 16'hFFFF,
    parameter [15:0] PRED_X1M = 16'h0000, parameter [15:0] PRED_X1V = 16'hFFFF
) (
    input  wire        clk,
    input  wire        rst,        // synchronous, active high
    // instruction port (program space, long words)
    output wire        i_req,
    output wire [31:2] i_addr,
    output wire        i_super,
    // (T2; docs/MMU_SPEC.md 12.8) the inverse of i_super from a flip-flop of its own (1: user), for the MMU block's fetch
    // side in the 68030 build: a copy that synthesis cannot merge with SR's bit, and no lookup table at this port
    output wire        i_usr,
    input  wire        i_ack,
    input  wire [31:0] i_rdata,
    input  wire        i_berr,
    // data port
    output reg         d_req,
    output reg         d_we,
    output wire [31:0] d_addr,
    output reg  [1:0]  d_size,     // 0 byte, 1 word, 2 long, 3 three bytes (bit fields only)
    output wire [31:0] d_wdata,    // right-justified
    output reg  [2:0]  d_fc,
    output reg         d_rmw,
    input  wire        d_ack,
    input  wire [31:0] d_rdata,    // right-justified
    input  wire        d_berr,
    input  wire        d_avec,
    // interrupts, reset, status
    input  wire [2:0]  ipl,
    output reg         reset_out,
    output reg         halted,
    // cache control for the adapter (docs/INTERFACE.md): CACR bits 0 and 1 as levels, one-clock
    // pulses when MOVEC writes CACR with bit 3 (clear) or bit 2 (clear entry) set, and CAAR
    output wire        cache_en,
    output wire        cache_frz,
    output reg         cache_clr,
    output reg         cache_clre,
    output reg  [31:0] cache_caar,
    // (C1, the cache switch; docs/ADAPTER_SPEC.md 13.5) one clock: MOVEC has written CACR, whatever the value
    output reg         cache_wr,
`ifdef CR68030
    // (C1) 68030: CACR bits 8 and 9 as levels, the data cache's enable and freeze
    output wire        cache_den,
    output wire        cache_dfrz,
    // 68030: one-clock pulses when MOVEC writes CACR with bit 11 (clear the data cache) or bit 10 (clear an entry)
    output reg         cache_dclr,
    output reg         cache_dclre,
    // 68030, session S5 (docs/MMU_SPEC.md 11.3, 9.5): for the MMU block between the core's ports and the adapter
    output wire        i_spec,     // the fetch on the instruction port is for a guessed jump target
    input  wire [1:0]  d_part,     // with d_berr: bytes of the access already done (an access over a page's end)
`ifndef CR68030_STUB
    // 68030: the MMU's control port (docs/INTERFACE.md, "The 68030 build").  The address of a command is on d_addr.
    output reg         mmu_go,     // one clock: do what the other outputs say
    output wire [1:0]  mmu_op,     // 0 PMOVE to a register, 1 PFLUSH, 2 PLOAD, 3 PTEST
    output wire [2:0]  mmu_reg,    // 0 TC, 1 TT0, 2 TT1, 3 MMUSR, 4 SRP, 5 CRP (also selects mmu_rdata)
    output wire        mmu_fd,     // PMOVE: the translation cache is not to be flushed
    output wire [63:0] mmu_wdata,  // PMOVE: the value, right-justified
    output wire [2:0]  mmu_mode,   // PFLUSH: 1 all, 4 by function code, 6 and by address; PTEST: the level
    output wire [2:0]  mmu_mask,   // PFLUSH: the function code mask
    output wire [2:0]  mmu_fc,     // the command's function code
    output wire        mmu_rw,     // PLOAD, PTEST: 1 for a read
    input  wire [63:0] mmu_rdata,  // the register mmu_reg names, right-justified
    input  wire        mmu_done,   // one clock, at least one clock after mmu_go
    input  wire        mmu_cfg,    // with and after mmu_done: the value is refused (configuration exception)
    input  wire [31:0] mmu_daddr,  // after mmu_done of PTEST: the address of the last descriptor fetched
    input  wire        mmu_aw,     // with mmu_done of PTEST: the address register is written (MMU_SPEC 8.3, C-1)
    // The block's two words about the fetch answer.  They are joined to i_ack and i_berr in here and not in front
    // of the port, so that the join is mapped together with the logic that uses the answer (session S5: in front of
    // the port it was one level of logic more on the way from the instruction cache into the fetch unit).
    input  wire        i_ok,       // i_ack and i_berr count (0: the answer is for an address the core has left)
    input  wire        i_flt,      // the block refuses the fetch: as i_ack with i_berr
    // (S6, MMU_SPEC 9.5) with d_berr and d_part of a read: the bytes already read, in their place in the whole value
    input  wire [31:8] d_pdata,
`endif
`endif
    // debug / test bench
    output reg         dbg_insn,   // one clock per instruction started
    output reg  [31:0] dbg_pc
);

`include "gen/ufields.vh"
`ifdef CR68030
`ifdef CR68020_FPU
`include "gen/predecode_030_fpu.vh"
`else
`include "gen/predecode_030.vh"
`endif
`else
`ifdef CR68020_FPU
`include "gen/predecode_fpu.vh"
`else
`include "gen/predecode.vh"
`endif
`endif
`ifdef CR68030
    // ------------------------------------------------------------------
    // 68030: the MMU instructions (what stands between the MMU and the microcode is near the end)
    // ------------------------------------------------------------------
    localparam [9:0] UA_MMX = 10'd992;    // MMX_ENTRY in tools/ucode/ucode.py: the address routine's returns
`ifdef CR68030_STUB
    reg         mmu_go;
    wire [1:0]  mmu_op;
    wire [2:0]  mmu_reg, mmu_mode, mmu_mask, mmu_fc;
    wire        mmu_fd, mmu_rw, mmu_done, mmu_cfg;
    wire [63:0] mmu_wdata, mmu_rdata;
    wire [31:0] mmu_daddr;
    wire        mmu_aw = 1'b1;
    wire        i_ok = 1'b1, i_flt = 1'b0;
    wire [31:8] d_pdata = 24'd0;
`endif
    // (S6) the record of the instruction's stream words, the frame's fields and the replay behind RTE: the logic is
    // beside the queue ("the stream record"), the rules are in docs/MMU_SPEC.md sections 9 and 10 and ARCH.md 25
    reg  [3:0]  wix;          // ring index the next word taken from the stream gets
    reg  [3:0]  nw;           // words the instruction has taken
    reg  [15:0] s_a, s_b;     // the ring's write stage: one or two words,
    reg  [3:0]  s_w;          // ... the first one's index,
    reg  [1:0]  s_n;          // ... how many
    reg  [2:0]  rp;           // replay: the pair that answers the next fetch
    reg  [3:0]  rn;           // ... words left
    reg         rp_on;        // ... the fetch is answered from the ring
    reg         rp_arm;       // ... from RTE's redirect on
    reg  [3:0]  nwl;          // RTE: the frame's number of words
    reg  [2:0]  lix;          // RTE: the pair the next long word of the frame goes to
    reg  [1:0]  pdl;          // RTE: the frame's bytes done (a read over a page's end)
    reg  [1:0]  dpd;          // the bytes done of the data fault
    reg         roff;         // RTE: the frame's words begin at the first long word's second word
    reg         rrc, rrb;     // RTE: the frame's RC and RB
    reg         rmd;          // RTE: a read-modify-write cycle with DF cleared: the instruction is taken as done
    reg         rte_v;        // RTE has read a bus fault frame's status word
    reg         rc_q, rb_q, fb_q;     // the fault taken: stage C's word is not held, stage B's; stage B's fetch faulted
    reg         smov;         // the instruction has redirected: the queue's words are not the ones behind it
    reg  [3:0]  fq;           // bus fault processing: which long word the next write of the frame's own data is; RTE: the next read
    // (S7) the record's other half: the data accesses, the values read, the register lists, the pending trace
    // (the logic is behind "the stream record"; docs/MMU_SPEC.md sections 10.3 to 10.6, docs/ARCH.md section 26)
    reg  [5:0]  na;           // data accesses the instruction has started, answered from the record or made
    reg  [5:0]  rleft;        // accesses that are still to be answered from the record
    reg  [2:0]  nv;           // values the instruction has read so far (the next value's place)
    reg         r_arm, r_on;  // RTE has loaded a record; the instruction in execute is the one it is for
    reg         rec_ok;       // the fault was taken outside exception processing: the counts are the instruction's
    reg         rrd, rap, rrm;        // RTE: the frame's read is made again; its value is the handler's; a read-modify-write
    reg         lmode, lin;   // the instruction is in its register list; (FMOVEM) inside a register
    reg  [1:0]  lb;           // ... the accesses it had made before the list
    reg         larm, lfix;   // RTE has loaded a list's mask; the instruction in execute goes on in its list
    reg  [1:0]  rlin;         // RTE: the reads of the list's register that were done before the faulted one
    reg         evt_tr;       // the event taken at the instruction's end is the trace exception
    reg         tpf;          // the fault was taken in a trace exception's processing: the trace is pending (and RTE's copy)
    reg         t4v;          // the pending trace was set by RTE: the traced instruction's address is in the register file
    reg  [4:0]  cc0;          // the condition codes at the instruction's start
    reg         ldq, vwq;
    reg  [31:0] rvq;          // the value memory's output, a clock behind its address
    wire [15:0] flg_f, msk_f;
    wire [1:0]  lin_f;
    wire [3:0]  lcon;
    wire        rep;
    reg         pm_aw;        // PTEST: the block says that the address register is written (C-1; read by CS_EW8 and COND_EW8)
    wire        i_ack_e  = (i_ack & i_ok) | i_flt;      // the fetch answer with the block's two words (`I_ACK, `I_BERR)
    wire        i_berr_e = ((i_berr & i_ok) | i_flt) & ~rp_on;  // (S6: an answer the record replaces is no fault)
    reg         spq;          // a guess was on its way a clock ago
    reg         pm_line;      // the instruction is one of $F000 to $F03F (it changes with `ir`)
    reg  [15:0] pm_ek;        // its command word
    reg         pm_rd;        // its first word is followed by something else: the trap, or the flow without an address
    reg         pm_bad;       // ... the trap
    reg         pm_bsy;       // the MMU has not answered yet
    reg         pm_lo;        // PMOVE from CRP or SRP: the lower half is next
    reg  [2:0]  pm_fcd;       // the function code from a data register
    reg  [63:0] pm_wd;        // PMOVE to a register: the value
    reg  [31:0] pm_q;         // what a flow word reads from the MMU (the source DQ)
    wire        pm_on;        // an MMU instruction's own flow is running (not an exception's)
    wire [9:0]  pm_xb;        // where the address routine returns to
    wire [15:0] pm_iw;        // the command word as the flow wants it in `ew`
`endif
`ifdef CR68020_FPU
    // ------------------------------------------------------------------
    // floating-point unit (what stands between it and the microcode is near the end)
    // ------------------------------------------------------------------
    localparam [9:0] UA_FPX = 10'd1008;   // FPX_ENTRY there: the address routine's returns
    localparam [9:0] UA_FPW = 10'd1023;   // FPW_ENTRY in tools/ucode/ucode.py
    localparam [9:0] UA_FPA = 10'd1015;   // FPA_ENTRY: FMOD and FREM abandoned for an interrupt
    localparam [9:0] UA_FPD = 10'd1022;   // FPD_ENTRY: FMOVE to Dn that may have to trap
    reg         fp_line;      // the instruction is one of line F with coprocessor number 1 (it changes with `ir`)
    reg         fp_dn3;       // its first word is followed by the flow at UA_FPD
    reg  [7:0]  fp_vec;       // ... by the trap with this vector
    wire        fp_due, fp_any, fp_null, fp_ena;      // of the FPU: an exception is to be reported; EXC and the enables have a bit
    wire [2:0]  fp_vl;                                // in common, and its vector is 48 + this; reset state; something is enabled
    (* keep *) reg [15:0] fp_ek;                      // the command word or predicate: `ew` once more, at the instruction's first word
    reg         fp_nord;      // the address routine shall not start a read
    reg         fp_pre;       // FMOVEM: the list is the one for -(An)
    wire        fp_first;     // the ALU clock of its first word
    reg         fp_tq;        // the condition of FBcc, FScc, FDBcc, FTRAPcc
    reg  [3:0]  fp_ix;        // FSAVE: which long word of the frame
    reg         fp_n0, fp_i0; // FRESTORE: the long word just read begins a null frame, an idle frame
    function [7:0] revb(input [7:0] v); revb = {v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]}; endfunction
    reg         fp_row;       // the instruction is a general FP instruction (it changes with `ir`)
    reg         fp_rd;        // its first word is followed by something else: the trap, or the last word
    reg         fp_bad;       // ... the trap
    wire [1:0]  fp_isz;       // size of its memory accesses
    reg  [3:0]  fp_step;      // what (An)+ and -(An) add and subtract
    wire        fp_dir;       // condition DCSAME: the FPU is the source; with an immediate: it is one word
    wire        fp_more;      // condition RSTBUSY: more words follow
    wire        fp_bsy_nx;
    wire        fp_long;              // the FPU is in an FMOD or FREM that will take long yet
    reg         fp_abr, fp_abq;       // it may be abandoned for the interrupt that waits; it is (with `flt_r`)
    wire        fp_x3, fp_x2;         // the operand has three long words, two
    reg         fp_out_q;             // the FPU is the source
    reg         fp_ne;        // (FP) the word in uw is the last word of an instruction that only waits for the FPU
    reg         un_bsy;       // (A10) the divider or the floating-point unit is busy: one register
    wire [31:0] fp_q;
`endif
    // Copies of `need`, `opi`, `kill_r` and of the busy flags of the multiplier and of the divider (with the FPU:
    // of `un_bsy`) for the stream (see `sgo_s`).  A10 made them for the build with the FPU.  In both builds since
    // the timing round of 20 December 2026: without them the queue's `take` started at the queue's valid bits,
    // went through the stall logic beside the micro-word and came back to the queue, across the device twice
    // (the path from `rv` to `ird` that missed 11.75 ns on 3 of 16 placements).
    (* keep *) reg [5:0] need_s;
    (* keep *) reg       opi_s, kill_s, un_bsy_s;
    wire        mul_bsy_s;

    // ------------------------------------------------------------------
    // micro-word in the execute stage
    // ------------------------------------------------------------------
    reg  [71:0] uw;
    reg         w1_exc_r, w1_alt_r, w1_priv_r;   // first-word checks, made at dispatch
    reg         first;        // uw is the first micro-word of an instruction
    reg  [1:0]  ph;           // flow word fetch: 2 = ROM output being registered, 1 = decode, 0 = none
    reg         av;           // the word in uw acts in this clock
    reg         auto2;        // second step of an indexed effective address is pending
    reg  [15:0] ir;           // opcode of the instruction in execute
    reg  [3:0]  mc;           // mode class of ir[5:0]
    reg  [2:0]  eakr;         // EA kind from the predecode
    reg         earr;         // this instruction uses a microcoded EA routine
    reg  [1:0]  isz;          // instruction size
    reg  [9:0]  xbase;        // return address for EA routines
    reg  [9:0]  ua_r;         // flow address last presented
    reg  [15:0] ew;           // latched extension word
    reg  [15:0] iw;           // the instruction's own extension word, kept while ew serves an indexed address

    wire [3:0] u_ra   = uw[F_RA +: 4];
    wire [3:0] u_rb   = uw[F_RB +: 4];
    wire [3:0] u_wa   = uw[F_WA +: 4];
    wire       u_we   = uw[F_WE];
    wire [1:0] u_asel = uw[F_ASEL +: 2];
    wire [2:0] u_bsel = uw[F_BSEL +: 3];
    wire [3:0] u_src  = uw[F_SRC +: 4];
    wire [5:0] u_k    = uw[F_K +: 6];
    wire       u_binv = uw[F_BINV];
    wire [1:0] u_cin  = uw[F_CIN +: 2];
    wire [2:0] u_fn   = uw[F_FN +: 3];
    wire [1:0] u_sz   = uw[F_SZ +: 2];
    wire [3:0] u_fl   = uw[F_FL +: 4];
    wire [1:0] u_bus  = uw[F_BUS +: 2];
    wire [1:0] u_mar  = uw[F_MAR +: 2];
    wire [1:0] u_dsel = uw[F_DSEL +: 2];
    wire [1:0] u_cons = uw[F_CONS +: 2];
    wire [4:0] u_sp   = uw[F_SP +: 5];
    wire       u_last = uw[F_LAST];
    wire [9:0] u_next = uw[F_NEXT +: 10];
    wire [2:0] u_disp = uw[F_DISP +: 3];
    wire [4:0] u_cond = uw[F_COND +: 5];

    // ------------------------------------------------------------------
    // status register
    // ------------------------------------------------------------------
    reg        sr_t1, sr_t0, sr_s, sr_m;
    // (T2; docs/MMU_SPEC.md 12.8) The supervisor bit a second time, for the instruction port alone.  SR's own bit has
    // many loads all over the core and is placed among them; the fetch port's bit goes into the compares of the MMU
    // block and of the instruction cache, which were the longest paths of the 22x files.  The copy holds the
    // inverse (1: user), so that synthesis cannot merge the two; it is written in every place that writes sr_s,
    // and a check in simulation compares them in every clock.
    reg        sr_u;
    reg  [2:0] sr_i;
    reg        cc_x, cc_n, cc_z, cc_v, cc_c;
    reg        zn_pend, zn_dout, zn_sticky;   // N and Z are resolved one clock late
    reg  [1:0] zn_sz;
    reg [31:0] r;             // last result (flag source)
    reg [31:0] dout;          // data port write register (also a flag source)
    // Z: "is zero" of the low byte, the second byte and the upper word of the value the flags
    // come from.  The three bits are worked out in the ALU clock beside the adder (zb_n, below)
    // and registered with the result, so that a conditional branch behind a compare starts its
    // decision from three flip-flops and not from a 32-bit zero detect (S-polish).
    reg  [2:0] zb;
    wire       z_raw = zb[0] & (zb[1] | (zn_sz == 2'd0)) & (zb[2] | (zn_sz != 2'd2));
    wire       n_raw = zn_dout ? ((zn_sz == 2'd0) ? dout[7] : (zn_sz == 2'd1) ? dout[15] : dout[31])
                               : ((zn_sz == 2'd0) ? r[7] : (zn_sz == 2'd1) ? r[15] : r[31]);
    wire       n_now = zn_pend ? n_raw : cc_n;
    wire       z_now = zn_pend ? (zn_sticky ? (cc_z & z_raw) : z_raw) : cc_z;
    wire [15:0] sr_now = {sr_t1, sr_t0, sr_s, sr_m, 1'b0, sr_i, 3'b000, cc_x, n_now, z_now, cc_v, cc_c};

    function cctest(input [3:0] c, input n, input z, input v, input cy);
        reg t;
        begin
            case (c[3:1])
                3'd0: t = 1'b1;            // T / F
                3'd1: t = ~cy & ~z;        // HI / LS
                3'd2: t = ~cy;             // CC / CS
                3'd3: t = ~z;              // NE / EQ
                3'd4: t = ~v;              // VC / VS
                3'd5: t = ~n;              // PL / MI
                3'd6: t = ~(n ^ v);        // GE / LT
                default: t = ~z & ~(n ^ v);// GT / LE
            endcase
            cctest = t ^ c[0];
        end
    endfunction
    wire cc_true = cctest(ir[11:8], n_now, z_now, cc_v, cc_c);   // (registered in the operand clock: cc_q)

    // ------------------------------------------------------------------
    // prefetch queue and stream head
    // ------------------------------------------------------------------
    reg  [15:0] q0, q1, q2, q3;
    // Valid bits of the four queue slots, kept relative to the stream pointer:
    // rv[i] belongs to slot spc[2:1] + i.  With a word in IRD, rv[1] is the
    // word after it and rv[2] the one after that; the stall logic reads them
    // straight from the flip-flops.
    reg  [3:0]  rv;
    reg  [31:1] spc;          // address of the stream head word (IRD)
    reg         pc0;          // bit 0 of the PC: set by a transfer to an odd address (nothing is fetched then)
    reg         aej;          // ... by the instruction in execute: it starts no more bus cycles (JSR, BSR: no return address)
    reg  [31:1] ipn;          // what a JMP or RTR to an odd address stacks: the opcode's address plus 2 (plus 6: indexed JMP)
    reg         disp_q;       // the clock after a dispatch: the stream pointer is at the word behind the opcode
    reg  [15:0] ird;
    reg         ird_v;
    reg  [31:2] fpc;          // next long word to fetch
    reg         freq, farm, fskip, fen;   // fen: fetching is enabled (after the first redirect)
    reg  [31:1] ipc;          // address of the opcode in execute (or, at a boundary, of the next one)
    reg         ipc0;         // ... and its bit 0 (an odd address is only ever a next one)
    reg         evx;          // trace or interrupt processing: no instruction is in execute
    // ---- bus error and address error (docs/ARCH.md section 15)
    reg         df_p, df_w;   // a data access ended with a bus error (df_w: a write); the port stays closed
    reg         pbusy;        // the data port is busy or closed
    reg         fbad;         // the fetch of the next pair ended with a bus error: nothing more is fetched
    reg         pdv;          // pd belongs to the word in IRD
    reg         istarve;      // at a boundary: the next opcode, or the extension word its dispatch needs, is in that pair
    reg         flt_r;        // the fault is taken in this clock
    reg         bfm;          // reset, bus fault processing or RTE of a bus fault frame: another fault halts
    reg         f_data, f_ae, fmid, f_rm;   // the fault taken: data access, odd address, mid-instruction, read-modify-write
`ifdef CR68030
    wire [3:0]  nwf = (fmid & ~f_ae) ? nw : 4'd0;       // (S6) the words of the instruction the frame is for
`endif
    reg  [9:0]  ul0, ul1;     // undo log: {register, subtracted, amount} of the last two address register updates
    reg  [6:0]  sr_sh;        // T1, T0, S, M and the mask as they were before exception processing changed them
    reg         srsh_v;
    reg  [5:0]  rsw;          // RTE: {write to rerun, size code, function code} of the frame's special status word
    // a read the handler has done itself (DF cleared in a long frame): the instruction that runs
    // again takes the frame's data input buffer for its read at the fault address
    reg  [31:0] sub_a, sub_d;
    reg         rsub, sub_arm, sub_v, d_hold;
    // (two clocks: the address compare is registered in the first, S-polish)
    reg         d_hold2, sub_eq;
    wire        sub_hit = `SUBHIT;
    wire        hrst = rst | halted;
    function [4:0] undov(input [9:0] e);        // what puts the register back (to be sign extended)
        undov = e[4] ? {1'b0, e[3:0]} : {|e[3:0], 4'd0 - e[3:0]};
    endfunction
    reg  [4:0]  uv0, uv1;     // (A5b: registered; the log is not written while the fault flow reads it)
    always @(posedge clk) begin uv0 <= undov(ul0); uv1 <= undov(ul1); end
    reg  [31:1] rpc;          // return address latched by a redirect

    // (written as gates: an adder here becomes a carry chain on the stall path)
    function [1:0] inc2(input [1:0] x, input c);
        inc2 = {x[1] ^ (x[0] & c), x[0] ^ c};
    endfunction
    // ---- (A14b) the queue's slots are positions, and the branch predictor's state (docs/ARCH.md section 22.6).
    // Without the predictor (PRED 0) a slot is chosen by the address bits of its word, as before.
    reg  [1:0]  sl_r;         // slot of the stream head
    reg         wsl_r;        // pair of slots the next fetch fills
    wire [1:0]  sl  = PRED ? sl_r : spc[2:1];
    wire        wsl = PRED ? wsl_r : fpc[2];
    reg         jv;           // a jump is recorded: the stream in the queue goes on at another address behind slot js
    reg         jp;           // the stream head has passed a jump, and the instruction that took the word has not redirected yet
    reg         jc;           // ... it did, one clock ago: the stream pointer is compared with the remembered target
    reg         jh;           // the recorded jump's last word is the word in IRD
    reg         dh;           // a table hit for a long word that arrived behind a recorded jump waits for that jump to be passed
    reg         bbad;         // a fetch behind a jump ended with a bus error: nothing more is fetched, and no guess comes true
    reg         nopred;       // the first long word after a refill inside an instruction is not looked up
    reg         pflush;       // a wrong guess: the queue is emptied and filled from the stream pointer
    reg  [1:0]  js, bs;       // slot of the jump's last word; slot of the first word behind it
    reg  [3:0]  bv;           // valid bits of the words behind the recorded jump, relative to bs: not visible before it is passed
    reg  [31:1] jT, jTp;      // target of the recorded jump, of the passed one
    reg  [PRED_LOG2-1:0] ji, jip;     // their table entries: {index, which of the two tables}
    reg  [1:0]  jn, jnp;      // ... and the counters read with them
    wire [1:0]  qptr = inc2(sl, ird_v);
    wire [15:0] qw0 = (qptr == 2'd0) ? q0 : (qptr == 2'd1) ? q1 : (qptr == 2'd2) ? q2 : q3;
    wire        qv0 = ird_v ? rv[1] : rv[0];
    wire [1:0]  qptr1 = inc2(qptr, 1'b1);
    wire [15:0] qw1 = (qptr1 == 2'd0) ? q0 : (qptr1 == 2'd1) ? q1 : (qptr1 == 2'd2) ? q2 : q3;
    wire        qv1 = ird_v ? rv[2] : rv[1];

    assign i_req = freq;
    assign i_addr = fpc;
    assign i_super = sr_s;
    assign i_usr = sr_u;
`ifndef SYNTHESIS
    always @(posedge clk) if (!rst && sr_u !== ~sr_s) begin
        $display("cr68020: the fetch port's copy of the supervisor bit (user %b) is not SR's (supervisor %b)", sr_u, sr_s);
        $stop;
    end
`endif

    // ------------------------------------------------------------------
    // register file: 32 x 32 LUT RAM, two read ports
    // ------------------------------------------------------------------
    // Each read port is three RAMs (bits 31-16, 15-8, 7-0) with their own
    // write enables: a byte or word write to a data register leaves the
    // upper part alone without a merge mux after the adder.
    reg [15:0] rfa_h [0:31];
    reg [7:0]  rfa_m [0:31];
    reg [7:0]  rfa_l [0:31];
    reg [15:0] rfb_h [0:31];
    reg [7:0]  rfb_m [0:31];
    reg [7:0]  rfb_l [0:31];
    reg [5:0]  rfc_l [0:31];             // (A10) port B's low six bits once more, beside the shifter: the shift count
    integer ii;
    initial for (ii = 0; ii < 32; ii = ii + 1) begin
        rfa_h[ii] = 16'd0; rfa_m[ii] = 8'd0; rfa_l[ii] = 8'd0;
        rfb_h[ii] = 16'd0; rfb_m[ii] = 8'd0; rfb_l[ii] = 8'd0; rfc_l[ii] = 6'd0;
    end

    reg         xsew_r;       // the word in uw scales the index of the latched extension word (SP_XSEW)
    wire [3:0] mm_reg;        // MOVEM: number of the next register
    function [4:0] a7map(input [4:0] x);
        a7map = (x == 5'd15) ? (sr_s ? (sr_m ? 5'd17 : 5'd16) : 5'd28) : x;
    endfunction
    // The three register-file addresses are worked out while the micro-word
    // is being loaded and are registered with it, so that the execute clock
    // starts at the RAM address pins.  All sixteen possible addresses are
    // prepared from registers (irx is the opcode the word belongs to, xr the
    // register field of its extension word); the code from the ROM only
    // steers the last mux.
    function [79:0] rfcand(input [15:0] irx, input [3:0] xr, input [4:0] kr);
        rfcand = { 5'd22,                                    // T2
                   5'd31,                                    // ZERO
                   5'd21, 5'd20,                             // T1, T0
                   kr,                                       // KREG (the k field)
                   a7map({1'b0, mm_reg}),                    // MOVEM
                   a7map(5'd15),                             // SP
                   a7map({1'b0, xr}),                        // IRD_R
                   {2'b00, ew[2:0]}, {2'b00, ew[14:12]},     // EW_D0, EW_D12
                   a7map({1'b0, ew[15:12]}),                 // EW_R
                   a7map({2'b01, irx[2:0]}),                 // RY_A
                   {2'b00, irx[2:0]},                        // RY_D
                   a7map({1'b0, irx[5:3] != 3'd0, irx[2:0]}),// RY_EA
                   a7map({2'b01, irx[11:9]}),                // RX_A
                   {2'b00, irx[11:9]} };                     // RX_D
    endfunction
    // MOVEC: the register a control register code names (USP, VBR, CAAR, MSP,
    // ISP).  SFC, DFC and CACR are flip-flops; for them a write goes to T3.
    wire [4:0] creg = ~ew[11] ? 5'd23 : (ew[2:0] == 3'd0) ? 5'd28 : (ew[2:0] == 3'd1) ? 5'd18
                    : (ew[2:0] == 3'd2) ? 5'd19 : (ew[2:0] == 3'd3) ? 5'd17 : 5'd16;
    // (A5b) the register the k field names (only flow words do it):
    //   k = 32: the control register of MOVEC; 33: the data register in bits 8-6 of the extension word;
    //   34, 35: the register that holds a bit field's offset / width, or the zero register when the
    //   extension word holds the number itself; 36, 37: the registers of the undo log
    // (the extension word has been latched for two clocks or more when a flow word is decoded: what the
    // codes 32 to 35 name is registered)
    reg  [4:0]  kr_c, kr_o, kr_w;
    always @(posedge clk) begin
        kr_c <= creg; kr_o <= ew[11] ? {2'b00, ew[8:6]} : 5'd31; kr_w <= ew[5] ? {2'b00, ew[2:0]} : 5'd31;
    end
    function [4:0] kregf(input [5:0] kk);
        kregf = ~kk[5] ? kk[4:0]
               : kk[2] ? (kk[0] ? ul1[9:5] : ul0[9:5])
               : (kk[1:0] == 2'd0) ? kr_c : (kk[1:0] == 2'd1) ? {2'b00, ew[8:6]}
               : (kk[1:0] == 2'd2) ? kr_o : kr_w;
    endfunction
    function [4:0] rfpick(input [79:0] c, input [3:0] code);
        rfpick = c[code * 5 +: 5];
    endfunction
    reg  [4:0]  ra_i, rb_i, wa_i;
    (* keep *) reg [4:0] rb_ic;             // ... and for the copy that the shift count is read from
    (* keep *) reg [4:0] rb_ih;             // (A10) rb_i once more, for the upper half of the register file
    // ---- bit fields: offset (low five bits) and width (0 = 32) of the field, and what follows from them
    reg  [4:0]  bfo, bfw;
    wire [5:0]  bf_wd = {bfw == 5'd0, bfw};                          // width, 1 to 32
    wire [5:0]  bf_t  = {3'd0, bfo[2:0]} + bf_wd;                    // bits from the start of the first byte to the end of the field
    wire [5:0]  bf_t7 = bf_t + 6'd7;
    wire [2:0]  bf_n  = bf_t7[5:3];                                  // bytes that hold the field, 1 to 5
    wire        bf_5  = (bf_n == 3'd5);
    // size of the access: 1, 2, 3 or 4 bytes (the fifth byte is an access of its own)
    wire [1:0]  bf_plan = (bf_n == 3'd1) ? 2'd0 : (bf_n == 3'd2) ? 2'd1 : (bf_n == 3'd3) ? 2'd3 : 2'd2;
    // shift that brings the field to the top of a long word: 32 - 8 * min(bytes, 4) + bit offset
    wire [4:0]  bf_k1 = {(bf_n == 3'd1) ? 2'd3 : (bf_n == 3'd2) ? 2'd2 : (bf_n == 3'd3) ? 2'd1 : 2'd0, bfo[2:0]};
    function [5:0] bfcnt(input [2:0] sel);
        case (sel)
            3'd0:    bfcnt = {1'b0, bfo};
            3'd1:    bfcnt = {1'b0, 5'd0 - bfw};                     // 32 - width
            3'd2:    bfcnt = {1'b0, bf_k1};
            3'd3:    bfcnt = 6'd3;
            default: bfcnt = {2'b00, 4'd8 - {1'b0, bfo[2:0]}};
        endcase
    endfunction
    // the field's bits when it is at the top of a long word
    function [31:0] bfmaskf(input [5:0] wd);
        integer i;
        for (i = 0; i < 32; i = i + 1) bfmaskf[i] = ((31 - i) < wd);
    endfunction
    // (A5b: registered, like the fifth byte's flag; the words that use them are far behind the ones that
    // load offset and width)
    reg  [31:0] bf_mask;
    reg         bf_5q;
    always @(posedge clk) begin bf_mask <= bfmaskf(bf_wd); bf_5q <= bf_5; end
    // Zeros in front of the first one.  (A9) By nibbles, and the choice between them as a tree: the
    // first version found the upper bits first and each lower bit waited for them, the longest chain of
    // lookups in the core.
    function [4:0] clz32(input [31:0] v);
        reg [7:0] z;                                     // z[k]: the k-th nibble from the top is zero
        reg [1:0] p0, p1, p2, p3, p4, p5, p6, p7, q0, q1, q2, q3, h0, h1;
        begin
            z = {v[3:0] == 4'd0, v[7:4] == 4'd0, v[11:8] == 4'd0, v[15:12] == 4'd0,
                 v[19:16] == 4'd0, v[23:20] == 4'd0, v[27:24] == 4'd0, v[31:28] == 4'd0};
            p0 = nibz(v[31:28]); p1 = nibz(v[27:24]); p2 = nibz(v[23:20]); p3 = nibz(v[19:16]);
            p4 = nibz(v[15:12]); p5 = nibz(v[11:8]);  p6 = nibz(v[7:4]);   p7 = nibz(v[3:0]);
            q0 = z[0] ? p1 : p0; q1 = z[2] ? p3 : p2; q2 = z[4] ? p5 : p4; q3 = z[6] ? p7 : p6;
            h0 = (z[0] & z[1]) ? q1 : q0; h1 = (z[4] & z[5]) ? q3 : q2;
            clz32[4] = (z[3:0] == 4'hF);
            clz32[3] = clz32[4] ? (z[5:4] == 2'd3) : (z[1:0] == 2'd3);
            clz32[2] = clz32[4] ? ((z[5:4] == 2'd3) ? z[6] : z[4]) : ((z[1:0] == 2'd3) ? z[2] : z[0]);
            clz32[1:0] = clz32[4] ? h1 : h0;
        end
    endfunction
    function [1:0] nibz(input [3:0] n);
        nibz = {~n[3] & ~n[2], ~n[3] & (n[2] | ~n[1])};
    endfunction
    reg  [5:0]  ffo_q;        // BFFFO: zeros in front of the first one of the last result, or the width
    // shift controls of the word in uw: {count from the B operand, left, type, count}
    reg  [5:0]  sh_cnt_r;
    reg  [1:0]  sh_type_r;
    reg         sh_opb_r, sh_left_r;
    reg         ccimm_r;      // the word's B operand is the condition of the opcode (Scc)
    reg         amisc_r;      // the word's B operand is a MISC source and its A code is SPC: A is the shift result
    reg         dbf_r;        // the instruction in execute is DBcc
    function [9:0] shctl(input [4:0] sp, input [5:0] kk, input [15:0] irx);
        reg sk, mem;
        begin
            sk  = (sp == SP_ROLK) | (sp == SP_LSLK) | (sp == SP_LSRK);
            mem = (irx[7:6] == 2'b11);
            shctl[5:0] = sk ? kk : mem ? 6'd1 : {2'b00, irx[11:9] == 3'd0, irx[11:9]};
            shctl[7:6] = sk ? ((sp == SP_ROLK) ? 2'd3 : 2'd1) : mem ? irx[10:9] : irx[4:3];
            shctl[8]   = sk ? (sp != SP_LSRK) : irx[8];
            shctl[9]   = ~sk & ~mem & irx[5];
            // a shift word of a bit-field instruction: everything from its k field
            if ((sp == SP_SHIFT) & (irx[15:11] == 5'b11101) & (irx[7:6] == 2'b11))
                shctl = {1'b0, kk[2], kk[1:0], bfcnt(kk[5:3])};
        end
    endfunction
    wire [31:0] rfa_q = {rfa_h[ra_i], rfa_m[ra_i], rfa_l[ra_i]};
    wire [31:0] rfb_q = {rfb_h[rb_ih], rfb_m[rb_i], rfb_l[rb_i]};

    // ------------------------------------------------------------------
    // immediate and special-source buses
    // ------------------------------------------------------------------
    wire [1:0] szr = (u_sz == SZ_ISZ) ? isz : u_sz;
    // (A5b) The controls of the ALU clock are decoded in the operand clock and registered: the word
    // (uw) does not change from its operand clock to its ALU clock, and the operand clock is always
    // the clock before.  They are loaded in every clock, so they mean something only in an ALU clock
    // that had an operand clock.  The idle word has none; it is loaded with 'kill' set, so that
    // nothing acts in it.
    reg  [1:0] szq;           // the operand size (with the bit-field size that ISZ takes at this edge)
    reg        brd_w, brd_l;  // the opcode's 8-bit displacement field is $00 / $FF (set at dispatch)
    wire       wa_is_sp = (wa_i == 5'd16) | (wa_i == 5'd17) | (wa_i == 5'd28);
    wire [4:0] bitn;          // bit number for the one-hot source
    reg  [31:0] onehot;       // 1 << bit number, from the B operand of the word before
    // (A2b) The B operand's immediate and special sources.  Which one a word uses is decoded
    // when the word is loaded (the B select bm, below).  The sources that depend on the opcode
    // alone are worked out then too and held in CQ; the others are read where they are in the
    // operand clock: the stream words, the special sources (xstat), XS, the one-hot register,
    // the undo values, the operand size and the word's k field.
    function [31:0] constv(input [3:0] src, input [15:0] irx);
        case (src)
            // (BRD: the opcode's own 8-bit displacement; with $00 or $FF there the select is a stream word)
            IMM_IR8S, IMM_BRD: constv = {{24{irx[7]}}, irx[7:0]};
            IMM_QUICK: constv = {28'd0, irx[11:9] == 3'd0, irx[11:9]};
            // (all ones; the ALU clock turns it into the condition, see ccimm_r)
            IMM_CC:    constv = 32'hFFFFFFFF;
            IMM_C80:   constv = 32'h00000080;
            IMM_C2000: constv = 32'h00002000;
            default:   constv = 32'd0;
        endcase
    endfunction
    reg  [31:0] cq_r;

    reg  [7:0]  vec;          // exception vector number
    reg  [7:0]  rst_cnt;      // clocks left of the RESET instruction's pulse
    reg  [2:0]  ilv;          // level of the interrupt being taken
    reg  [31:0] din;          // data port read register
    reg  [31:0] mar;          // data port address register
    reg  [31:0] xs;           // scaled index
    wire [63:0] mul_p;
    wire [31:0] sh_res;
    wire [31:0] dv_q, dv_rem;
    wire [7:0]  bcd_res;
    wire        adj_hi;       // decimal carry or borrow of the BCD adjust
    wire        bcd_c;        // C and X of a BCD instruction
    reg         hc;           // carry out of the last ALU word (hidden, not in the CCR)
    wire        rox_x;        // X after a rotate through X
    reg  [2:0]  sfc, dfc;
    reg  [1:0]  cacr;
`ifdef CR68030
    reg  [4:0]  cacr_x;       // 68030: CACR's bits 13, 12, 9, 8 and 4
    wire [31:0] cacr_rd = (ew[1:0] == 2'd2) ? {18'd0, cacr_x[4:3], 2'd0, cacr_x[2:1], 3'd0, cacr_x[0], 4'd0} : 32'd0;
`endif
    assign cache_en = cacr[0];
    assign cache_frz = cacr[1];
`ifdef CR68030
    assign cache_den = cacr_x[1];
    assign cache_dfrz = cacr_x[2];
`endif
    reg  [15:0] mm_mask;
    // special sources that are stable when a flow word is decoded
`ifdef CR68020_FPU
    // (two of them once more through registers: nothing changes them in the clock before they are read)
    wire [31:0] ssw_n = f_data ? {16'd0, `SSWD, 3'b000, 1'b1, f_rm, ~d_we, d_size[0], ~(d_size[1] ^ d_size[0]), 1'b0, d_fc}
                               : {16'd0, `SSWF, 12'd0};
    wire [2:0]  ctl_n = (ew[1:0] == 2'd0) ? sfc : (ew[1:0] == 2'd1) ? dfc : {1'b0, cacr};
    reg  [15:0] ssw_q;
    reg  [2:0]  ctl_q;
    always @(posedge clk) begin ssw_q <= ssw_n[15:0]; ctl_q <= ctl_n; end
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && ld_flow && fw && (xq[F_BSEL +: 3] == BSEL_XBUS)) begin
        if ((xq[F_SRC +: 4] == XBUS_SSW) && (ssw_q !== ssw_n[15:0])) $display("CHECK ssw");
        if ((xq[F_SRC +: 4] == XBUS_CTL) && (ctl_q !== ctl_n)) $display("CHECK ctl");
    end
`endif
`endif
    // rearrangements of the last result (PACK, UNPK), and the bit-field values: offset or
    // width when the extension word holds it (else 0), the field mask, the BFFFO count
`ifdef CR68020_FPU
    function [31:0] xmisc(input [5:0] kk);
        xmisc = kk[5] ? (kk[0] ? {27'd0, ew[5] ? 5'd0 : ew[4:0]} : {27'd0, ew[11] ? 5'd0 : ew[10:6]})
              : (kk[2:0] == 3'd0) ? {24'd0, r[11:8], r[3:0]}
              : (kk[2:0] == 3'd1) ? {20'd0, r[7:4], 4'd0, r[3:0]}
              : (kk[2:0] == 3'd2) ? {24'd0, r[7:0]}
`ifdef CR68020_FPU
`ifndef CR_CHECK
              : bf_mask;
`else
              : (kk[2:0] == 3'd6) ? bf_mask : {26'd0, ffo_q};
`endif
`else
              : (kk[2:0] == 3'd6) ? bf_mask : {26'd0, ffo_q};
`endif
    endfunction
`endif
    function [31:0] xstat(input [3:0] src, input [5:0] kk);
        case (src)
            XBUS_SR:     xstat = {16'd0, sr_now};
            XBUS_IPC:    xstat = {ipc, ipc0};
            XBUS_VECA:   xstat = {22'd0, vec, 2'b00};
            // (k = 10: a bus fault frame, $A at a boundary and $B inside an instruction)
            XBUS_FMTVEC: xstat = {`FMTHI, (kk[3:0] == 4'd10) ? {3'b101, `FLONG} : `FMTK, `FMTLO};
`ifndef CR68020_FPU
            XBUS_BCD:    xstat = {24'd0, bcd_res};
`else
`ifdef CR_CHECK
            XBUS_BCD:    xstat = {24'd0, bcd_res};
`endif
`endif
`ifdef CR68020_FPU
            XBUS_CTL:    xstat = {29'd0, ctl_q} `SM(| cacr_rd);
            XBUS_IACK:   xstat = {28'hFFFFFFF, ilv, 1'b1};
            XBUS_SSW:    xstat = {`SSWHI, ssw_q};
`else
            XBUS_CTL:    xstat = (ew[1:0] == 2'd0) ? {29'd0, sfc} : (ew[1:0] == 2'd1) ? {29'd0, dfc}
                                 : {30'd0, cacr} `SM(| cacr_rd);
            XBUS_IACK:   xstat = {28'hFFFFFFF, ilv, 1'b1};
            // special status word: a data fault with the port's own registers, which nothing has
            // changed since; else a fetch fault (FC) or an odd address; RC and RB are always set
            XBUS_SSW:    xstat = f_data ? {`SSWHI, `SSWD, 3'b000, 1'b1, f_rm, ~d_we, d_size[0], ~(d_size[1] ^ d_size[0]), 1'b0, d_fc}
                                        : {`SSWHI, `SSWF, 12'd0};
`endif
            XBUS_CCR:    xstat = {27'd0, sr_now[4:0]};
            // rearrangements of the last result (PACK, UNPK), and the bit-field values: see xmisc
`ifndef CR68020_FPU
            XBUS_MISC:   xstat = kk[5] ? (kk[0] ? {27'd0, ew[5] ? 5'd0 : ew[4:0]} : {27'd0, ew[11] ? 5'd0 : ew[10:6]})
                                 : (kk[2:0] == 3'd0) ? {24'd0, r[11:8], r[3:0]}
                                 : (kk[2:0] == 3'd1) ? {20'd0, r[7:4], 4'd0, r[3:0]}
                                 : (kk[2:0] == 3'd2) ? {24'd0, r[7:0]}
                                 : (kk[2:0] == 3'd6) ? bf_mask : {26'd0, ffo_q};
`else
`ifdef CR_CHECK
            XBUS_MISC:   xstat = xmisc(kk);
`endif
`endif
`ifdef CR68020_FPU
            default:     xstat = {16'h000F, ir};      // (only frame $9 uses this code: $000F and the operation word, as the chip, F-28)
`else
            default:     xstat = {16'd0, mm_mask};
`endif
        endcase
    endfunction
`ifdef CR68020_FPU
    // (the choice between the special sources and the constants is the last gate, whatever the mapper thinks)
    wire        cq_sx = fw & (xq[F_BSEL +: 3] == BSEL_XBUS);
    wire [31:0] cq_x  = xstat(xq[F_SRC +: 4], xq[F_K +: 6]), cq_n;
    wire [31:0] cq_c  = (fw & (xq[F_SRC +: 4] == IMM_K)) ? {26'd0, xq[F_K +: 6]}
                      : (fw & (xq[F_SRC + 1 +: 3] == IMM_UNDO0 / 2)) ? (xq[F_SRC] ? {{28{uv1[4]}}, uv1[3:0]} : {{28{uv0[4]}}, uv0[3:0]})
                      : constv(fw ? xq[F_SRC +: 4] : pd[28:25], irs);
    genvar gq;
    generate for (gq = 0; gq < 32; gq = gq + 1) begin : u_cqm
        cr_mux2 u (.a(cq_c[gq]), .b(cq_x[gq]), .s(cq_sx), .y(cq_n[gq]));
    end endgenerate
`endif
    // results of the multiplier and the divider: read directly, they arrive late
    reg  [31:0] resq;
`ifdef CR68020_FPU
    // (A10) the adjusted decimal digits, in the clock after the result they are made of: the word that takes them reads them in its operand clock
    reg  [7:0]  bcd_q;
    always @(posedge clk) bcd_q <= bcd_res;
    // ... and the rearrangements have a register of their own beside cq_r, 0 for the digits and for the BFFFO count, which join them behind it
    reg  [31:0] msc_r;
    wire [31:0] msc_o = msc_r | {24'd0, ({8{u_src == XBUS_BCD}} & bcd_q) | {2'd0, {6{u_src[2] & u_k[2] & u_k[0]}} & ffo_q}};
`endif
    always @* begin
        case (u_src[2:0])
            3'd0:    resq = mul_p[31:0];
            3'd1:    resq = mul_p[63:32];
            3'd2:    resq = sh_res;
`ifdef CR68020_FPU
            3'd3:    resq = `SM(pm_line ? pm_q :) fp_line ? fp_q : dv_q;
`else
            3'd3:    resq = `SM(pm_line ? pm_q :) dv_q;
`endif
            default: resq = dv_rem;
        endcase
    end
    // B mux select, decoded when the word is loaded
    localparam [3:0] BM_RFB = 4'd0, BM_S16 = 4'd1, BM_S8 = 4'd2, BM_DIN = 4'd3, BM_CQ = 4'd4, BM_RES = 4'd5,
                     BM_XST = 4'd6, BM_XS = 4'd7, BM_Q16S = 4'd8, BM_Q32 = 4'd9, BM_Q8S = 4'd10, BM_Q16Z = 4'd11,
                     BM_OH = 4'd12, BM_FFO = 4'd13, BM_SIZE = 4'd14;
    reg  [3:0]  bm;
    reg         bm_rf;        // (A10) bm selects the register file in one of its three widths
    // (bw, bl: the opcode's 8-bit displacement is $00 / $FF)
    function [3:0] bmx(input [2:0] bsel, input [3:0] src, input [5:0] kk, input bw, input bl);
        case (bsel)
            BSEL_RFB:     bmx = BM_RFB;
            BSEL_RFB_S16: bmx = BM_S16;
            BSEL_RFB_S8:  bmx = BM_S8;
            BSEL_DIN:     bmx = BM_DIN;
`ifdef CR68020_FPU
            BSEL_XBUS:    bmx = (src == XBUS_BCD || src == XBUS_MISC) ? BM_FFO : (src <= XBUS_DREM) ? BM_RES :
`else
            BSEL_XBUS:    bmx = (src <= XBUS_DREM) ? BM_RES :
`endif
                              (src == XBUS_SR || src == XBUS_CCR) ? BM_XST
                              : (src == XBUS_MISC && kk[5:0] == 6'd7) ? BM_FFO : BM_CQ;
            BSEL_XS:      bmx = BM_XS;
            default:
                case (src)
                    IMM_Q16S:   bmx = BM_Q16S;
                    IMM_Q32:    bmx = BM_Q32;
                    IMM_Q8S:    bmx = BM_Q8S;
                    IMM_Q16Z:   bmx = BM_Q16Z;
                    IMM_BRD:    bmx = bw ? BM_Q16S : bl ? BM_Q32 : BM_CQ;
                    IMM_SIZE:   bmx = BM_SIZE;
                    IMM_ONEHOT: bmx = BM_OH;
                    default:    bmx = BM_CQ;
                endcase
        endcase
    endfunction
    wire        is_res  = (bm == BM_RES);
    // does the word adjust A7 (a byte on the stack is a word)?
    function wasp_f(input [3:0] code, input [15:0] irx);
        wasp_f = (code == RA_SP) | ((code == RA_RY_A || code == RA_RY_EA) & (irx[2:0] == 3'd7))
               | ((code == RA_RX_A) & (irx[11:9] == 3'd7));
    endfunction

    // ------------------------------------------------------------------
    // operand muxes, adder, logic unit
    // ------------------------------------------------------------------
    // Operand clock: the A and B operands are chosen and registered.
    // ALU clock: adder / logic, write-back, flags, bus start, redirect.
    reg [31:0] opa_s, opb_s;      // chosen in the operand clock
    reg [31:0] opa, opb;          // registered for the ALU clock
    always @* begin
        case (u_asel)
            ASEL_RFA: opa_s = rfa_q;
            // (with a MISC B operand: the shift result; DBcc's last word: the address behind the instruction)
            ASEL_SPC: opa_s = amisc_r ? sh_res : {spc, pc0};
            ASEL_MAR: opa_s = mar;
            default:  opa_s = din;
        endcase
        case (bm)
            BM_DIN:  opb_s = din;
            BM_RES:  opb_s = resq;
            BM_CQ:   opb_s = cq_r;
            // (A5b: only SR and CCR are read here; their N and Z may still be pending)
            BM_XST:  opb_s = (u_src == XBUS_CCR) ? {27'd0, sr_now[4:0]} : {16'd0, sr_now};
`ifdef CR68020_FPU
            BM_FFO:  opb_s = msc_o;
`else
            BM_FFO:  opb_s = {26'd0, ffo_q};
`endif
            BM_XS:   opb_s = xs;
            // the stream words: ird is the next one, qw0 the one after it
            BM_Q16S: opb_s = {{16{ird[15]}}, ird};
            BM_Q32:  opb_s = {ird, qw0};
            // (the displacement of a brief extension word; a full-format word has none here)
            BM_Q8S:  opb_s = ird[8] ? 32'd0 : {{24{ird[7]}}, ird[7:0]};
            BM_Q16Z: opb_s = {16'd0, ird};
            BM_OH:   opb_s = onehot;
`ifdef CR68020_FPU
            BM_SIZE: opb_s = fp_row ? {28'd0, fp_step} : {29'd0, (szr == 2'd0) ? (wa_is_sp ? 3'd2 : 3'd1) : (szr == 2'd1) ? 3'd2 : 3'd4};
`else
            BM_SIZE: opb_s = {29'd0, (szr == 2'd0) ? (wa_is_sp ? 3'd2 : 3'd1) : (szr == 2'd1) ? 3'd2 : 3'd4};
`endif
            default: opb_s = 32'bx;
        endcase
        // (A10) The register file is the last to arrive: it joins the others at the end, in one level.
        if (bm_rf) opb_s = {bm == BM_RFB ? rfb_q[31:16] : {16{bm[1] ? rfb_q[7] : rfb_q[15]}},
                            bm[1] ? {8{rfb_q[7]}} : rfb_q[15:8], rfb_q[7:0]};
    end
    // The Scc value: the B operand is all ones and is inverted here when the
    // condition, registered in the operand clock, is false.  (As an operand
    // it was the longest path: zero detect, condition, B mux, 32 flip-flops.)
    // (S-polish: the B operand is inverted, when the word asks for it, on its way into the operand
    // register, so that the adder starts at flip-flops; the Scc value only ever passes the logic unit)
    wire [31:0] opbx = opb;
    // The carry in is chosen in the operand clock and registered with the operands: X cannot
    // change between a word's operand clock and its ALU clock (only an ALU clock writes it, and
    // the two clocks of different words never overlap), so the adder starts at flip-flops.
    wire        cin_s = (u_cin == CIN_ZERO) ? 1'b0 : (u_cin == CIN_ONE) ? 1'b1
                      : (u_cin == CIN_X) ? cc_x : ~cc_x;
    reg         cin;
    wire [32:0] sum  = {1'b0, opa} + {1'b0, opbx} + {32'd0, cin};
    reg  [31:0] lg;
    always @* begin
        case (u_fn[1:0])
            2'd0: lg = opa & opbx;
            2'd1: lg = opa | opbx;
            2'd2: lg = opa ^ opbx;
            default: lg = opbx ^ {32{ccimm_r & ~cc_q}};
        endcase
    end
    wire [31:0] r0 = u_fn[2] ? lg : sum[31:0];
    wire        mrg = (wa_i[4:3] == 2'b00);         // writes to D0-D7 keep the upper part
    wire        we_h = (szq == 2'd2) | ~mrg;
    wire        we_m = (szq != 2'd0) | ~mrg;
    wire [31:0] res = r0;
    // Zero flags without the carry chain: a + b + cin is zero up to bit n exactly when, for every
    // bit up to n, a ^ b equals the carry that a zero sum below it implies (cin for bit 0, the OR
    // of the operand bits one place down for the others).
    wire [31:0] zs_k   = {opa[30:0] | opbx[30:0], cin};
    // (the logic unit's result without the Scc inversion: Scc sets no flags)
    wire [31:0] lgz    = (u_fn[1:0] == 2'd0) ? (opa & opbx) : (u_fn[1:0] == 2'd1) ? (opa | opbx)
                       : (u_fn[1:0] == 2'd2) ? (opa ^ opbx) : opbx;
    wire [31:0] zs_alu = u_fn[2] ? ~lgz : ~(opa ^ opbx ^ zs_k);
    function [2:0] zb3(input [31:0] v);        // v: ones where the value has zeros
        zb3 = {&v[31:16], &v[15:8], &v[7:0]};
    endfunction
    // (a move to memory takes its flags from the data it writes; A2b: each source has its own
    // zero detect and the choice is made on the three flags)
    // (A9) The data of such a move is steady in its operand clock already: the register file is written
    // in ALU clocks only, and the operand clock waits for the read data.  Its zero detect is taken
    // there, so the register file's read is not in front of it in the ALU clock.
    reg  [2:0]  zbd_q;
    always @(posedge clk) zbd_q <= (u_dsel == DSEL_RFB) ? zb3(~rfb_q) : zb3(~din);
    wire [2:0]  zb_n   = nzd_q ? zbd_q : zb3(zs_alu);

    // carry and overflow at the operand size
    wire c_out = (szq == 2'd0) ? (opa[8] ^ opbx[8] ^ sum[8])
               : (szq == 2'd1) ? (opa[16] ^ opbx[16] ^ sum[16]) : sum[32];
    wire a_m = (szq == 2'd0) ? opa[7]  : (szq == 2'd1) ? opa[15]  : opa[31];
    wire b_m = (szq == 2'd0) ? opbx[7] : (szq == 2'd1) ? opbx[15] : opbx[31];
    wire s_m = (szq == 2'd0) ? sum[7]  : (szq == 2'd1) ? sum[15]  : sum[31];
    wire v_out = (a_m == b_m) & (s_m != a_m);

    // ------------------------------------------------------------------
    // first-word checks (the entry word's own bits, registered)
    // ------------------------------------------------------------------
    // The checks use the LUT predecode of the opcode in IRD and are registered
    // at dispatch: is the addressing mode allowed, is the instruction
    // privileged, and does the row's first word apply to this opcode at all
    // (if not, its action is dropped and the flow continues at 'next').
    wire d_valid = vmask(pvc, pd[3:0]);
    wire use_earm = pd[39];
    wire use_immt = pd[40];
    wire use_mmld = pd[41];
    wire use_anq  = pd[42];
    wire use_dbf  = pd[53];
    wire use_cmpm = pd[54];
    wire d_priv  = pd[30] & ~sr_s & d_valid;      // an illegal word is illegal first
    wire d_alt   = pd[31];
    // w1_exc_r and w1_alt_r are cleared whenever a word that is not a first
    // word is loaded, so they need no qualification by 'first'.
    wire w1_alt   = w1_alt_r;
    wire w1_priv  = w1_priv_r;
    wire w1_exc   = w1_exc_r;
    reg  kill_r;              // the first word in uw is dropped (exception or not applicable)
    wire kill     = kill_r;

    // ------------------------------------------------------------------
    // stalls
    // ------------------------------------------------------------------
    wire imm_use  = (u_bsel == BSEL_IMM);
    wire brd_use  = (imm_use & (u_src == IMM_BRD)) | (u_cons == CONS_BRD);
    wire use_w0   = (imm_use & (u_src == IMM_Q16S || u_src == IMM_Q32 || u_src == IMM_Q8S ||
                                u_src == IMM_Q16Z))
                  | (brd_use & (brd_w | brd_l))
                  | (u_sp == SP_EWLD) | (u_sp == SP_MMLD) | (u_sp == SP_XSLD)
                  | (u_cons == CONS_C1) | (u_cons == CONS_C2) | (u_ra == RA_IRD_R) | (u_rb == RA_IRD_R);
    wire use_w1   = (imm_use & (u_src == IMM_Q32)) | (brd_use & brd_l) | (u_cons == CONS_C2);
    wire use_din  = (u_bsel == BSEL_DIN) | (u_asel == ASEL_DIN) | ((u_bus == BUS_WRITE) & (u_dsel == DSEL_DIN));
    reg         din_v;
    wire        mul_busy, dv_busy, dv_busy_nx;
    wire use_mul  = is_res & (u_src <= XBUS_SHRES);
    wire use_div  = is_res & (u_src > XBUS_SHRES);
    wire start_mul = (u_sp == SP_MULU) | (u_sp == SP_MULS) | (u_sp == SP_SHIFT);
    reg         ex;               // 0: operand clock, 1: ALU clock
    reg         idle;             // the word in uw is the idle word (waits for the next opcode)
    reg         cc_q;             // condition of the opcode, tested in the operand clock
    // What the word waits for is worked out when it is loaded:
    //   need[0] stream word in IRD, [1] the word after it, [2] read data,
    //   [3] a free data port, [4] the multiplier, [5] the divider
    reg  [5:0]  need;
    function [5:0] fneed(input [71:0] wd);
        reg iu, bu, xb;
        begin
            iu = (wd[F_BSEL +: 3] == BSEL_IMM);
            bu = (iu & (wd[F_SRC +: 4] == IMM_BRD)) | (wd[F_CONS +: 2] == CONS_BRD);
            xb = (wd[F_BSEL +: 3] == BSEL_XBUS);
            fneed[0] = (iu & (wd[F_SRC +: 4] == IMM_Q16S || wd[F_SRC +: 4] == IMM_Q32 ||
                              wd[F_SRC +: 4] == IMM_Q8S || wd[F_SRC +: 4] == IMM_Q16Z))
                     | (bu & (brd_w | brd_l))
                     | (wd[F_SP +: 5] == SP_EWLD) | (wd[F_SP +: 5] == SP_MMLD) | (wd[F_SP +: 5] == SP_XSLD)
                     | (wd[F_CONS +: 2] == CONS_C1) | (wd[F_CONS +: 2] == CONS_C2);
            fneed[1] = (iu & (wd[F_SRC +: 4] == IMM_Q32)) | (bu & brd_l) | (wd[F_CONS +: 2] == CONS_C2);
            fneed[2] = (wd[F_BSEL +: 3] == BSEL_DIN) | (wd[F_ASEL +: 2] == ASEL_DIN)
`ifdef CR68020_FPU
                     | ((wd[F_BUS +: 2] == BUS_WRITE) & (wd[F_DSEL +: 2] == DSEL_DIN))
                     | (fp_line & (wd[F_SP +: 5] == SP_DIVHI) & (wd[F_ASEL +: 2] == ASEL_MAR));
`else
                     | ((wd[F_BUS +: 2] == BUS_WRITE) & (wd[F_DSEL +: 2] == DSEL_DIN));
`endif
            // the data port must be free before MAR changes: it is the port's address
            fneed[3] = (wd[F_BUS +: 2] != BUS_NONE) | (wd[F_MAR +: 2] != MAR_HOLD);
            fneed[4] = (xb & (wd[F_SRC +: 4] <= XBUS_SHRES)) | (wd[F_SP +: 5] == SP_MULU)
                     | (xb & (wd[F_SRC +: 4] == XBUS_MISC) & (wd[F_ASEL +: 2] == ASEL_SPC))
                     | (wd[F_SP +: 5] == SP_MULS) | (wd[F_SP +: 5] == SP_SHIFT)
                     | (wd[F_SP +: 5] == SP_ROLK) | (wd[F_SP +: 5] == SP_LSLK) | (wd[F_SP +: 5] == SP_LSRK);
            fneed[5] = (xb & (wd[F_SRC +: 4] == XBUS_DQ || wd[F_SRC +: 4] == XBUS_DREM))
`ifdef CR68020_FPU
                     | (fp_line & ((wd[F_SP +: 5] == SP_MMNEXT) | (wd[F_SP +: 5] == SP_FCDATA)))      // (commands to the FPU)
`endif
                     | (wd[F_SP +: 5] == SP_DIVGO) | (wd[F_SP +: 5] == SP_ROX);
        end
    endfunction
`ifdef CR68020_FPU
    // (the word FP_W of the FP flows: it reads the FPU's output, writes nothing and ends the instruction)
    wire        fpw_x = fp_line & (xq[F_BSEL +: 3] == BSEL_XBUS) & (xq[F_SRC +: 4] == XBUS_DQ) & xq[F_LAST] & ~xq[F_WE] & (xq[F_BUS +: 2] == BUS_NONE);
`endif
    reg  [1:0]  cons_r;           // stream words the word in uw takes (branch displacement resolved)
    reg         fin_q;            // the word in its ALU clock ends the instruction without a redirect
    reg         rdq;              // the word in its ALU clock redirects
    reg         dok;              // the opcode in IRD can be dispatched: its early decode is there,
                                  // and so is the extension word an indexed mode needs
    reg  opi;                                // (A5b) the word in uw is in its operand clock: av & ~ex & ~idle
    wire stall    = ~kill & ( (need[0] & ~ird_v) | (need[1] & ~rv[1]) | (need[2] & ~din_v)
`ifdef CR68020_FPU
                         | (need[3] & pbusy) | (need[4] & mul_busy) | (need[5] & un_bsy) );
`else
                         | (need[3] & pbusy) | (need[4] & mul_busy) | (need[5] & dv_busy) );
`endif
    wire opgo = opi & ~stall;   // the operand clock completes
    wire sgo  = opgo & ~kill;                // ... and the word is not dropped
    // (A2b) "The word is in its ALU clock" and "... and ends the instruction" are flip-flops of
    // their own, set where ex, idle and fin_q are set: exi is av & (ex | idle), endq is that and
    // fin_q.  Every decision at the end of an ALU clock (dispatch, event, idle) starts from them.
    // dgo is dok without a pending interrupt, registered the same way.
    reg  exi, endq, dgo;
    wire act  = exi;                         // the ALU clock (it always completes)
    wire run  = act & ~kill;                 // and its actions take effect
`ifdef CR_CHECK
    always @(posedge clk) if (!rst) begin
        if (exi !== (av & (ex | idle))) $display("CHECK exi %b av %b ex %b idle %b", exi, av, ex, idle);
        if (endq !== (av & (ex | idle) & fin_q)) $display("CHECK endq");
        if (dgo !== (dok & ~irq_p)) $display("CHECK dgo");
        if (ld_flow && ({kr_c, kr_o, kr_w} !== {creg, ew[11] ? {2'b00, ew[8:6]} : 5'd31, ew[5] ? {2'b00, ew[2:0]} : 5'd31})) $display("CHECK kr");
        if (run && nz_q && nzd_q && (zbd_q !== (zsd_q ? zb3(~rfb_q) : zb3(~din)))) $display("CHECK zbd_q");
        if (opgo && is_bf && ~first && (u_cond == COND_BF5) && (bf_5q !== bf_5)) $display("CHECK bf_5");
        if (ld_flow && (xq[F_BSEL +: 3] == BSEL_XBUS) && (xq[F_SRC +: 4] == XBUS_MISC) && (xq[F_K +: 6] == 6'd6) && (bf_mask !== bfmaskf(bf_wd))) $display("CHECK bf_mask");
        if (ld_disp && (ph != 2'd0)) $display("CHECK fw");
        if (opgo && (u_bsel == BSEL_XBUS) && (u_src > XBUS_DREM) && (opb_s !== xstat(u_src, u_k))) $display("CHECK xstat %d %d", u_src, u_k);
        if (opgo && (u_bsel == BSEL_IMM) && (u_src == IMM_K) && (opb_s !== {26'd0, u_k})) $display("CHECK k");
        if (opgo && (u_bsel == BSEL_IMM) && (u_src[3:1] == 3'd7) && (opb_s[4:0] !== undov(u_src[0] ? ul1 : ul0))) $display("CHECK undo");
        if (ld_disp && (irs !== ird)) $display("CHECK irs %h %h", irs, ird);
        if (ld_flow && (irs !== ir)) $display("CHECK irs flow %h %h", irs, ir);
        if (opi !== (av & ~ex & ~idle)) $display("CHECK opi");
        if (opgo && (u_sp == SP_XSEW) !== xsew_r) $display("CHECK xsew");
    end
`endif
    always @(posedge clk) if (opgo) begin opa <= opa_s; opb <= opb_s ^ {32{u_binv}}; cc_q <= cc_true; cin <= cin_s; end
    wire       is_bf = (ir[15:11] == 5'b11101) & (ir[7:6] == 2'b11);
    always @(posedge clk) szq <= (u_sz != SZ_ISZ) ? u_sz : (is_bf & ~first) ? bf_plan : isz;

    // ------------------------------------------------------------------
    // stream consumption, redirect
    // ------------------------------------------------------------------
    // (A10: the stream takes its words with a copy of `sgo`, from copies of the flip-flops it starts from:
    // the queue stands at the instruction port, and the operand registers stand at the register file.
    // Without the FPU too since the timing round of 20 December 2026; `un_bsy_s` is then the divider's flag alone.)
    wire       sgo_s  = opi_s & ~kill_s & ~( (need_s[0] & ~ird_v) | (need_s[1] & ~rv[1]) | (need_s[2] & ~din_v)
                         | (need_s[3] & pbusy) | (need_s[4] & mul_bsy_s) | (need_s[5] & un_bsy_s) );
    wire [1:0] take_e = sgo_s ? cons_r : 2'd0;   // stream words are taken in the operand clock
`ifndef CR68020_FPU
    always @(posedge clk) un_bsy_s <= dv_busy_nx;
`endif
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && (sgo_s !== sgo)) $display("CHECK sgo_s");
`endif
    // Whether the word redirects, and whether it ends the instruction, is
    // decided in its operand clock and registered (rdq, fin_q), so that the
    // ALU clock's dispatch decision starts from flip-flops.
    // (DBcc, A14b.  Its first word is built in: REDIR_CC there redirects to the target when the condition is
    // false and the counter's low word is not zero, and the count follows as the second and last word while the
    // target is fetched.  The counter is the word's port B register, read here and not used by the ALU.  With the
    // condition true the first word is the last.  With a counter of zero nothing is redirected and the count
    // follows: the stream goes on behind the instruction.  An odd target redirects whatever the counter says:
    // the 68020 has asked for the target by then and its address error follows, S-polish; the displacement word
    // is the stream head in this clock.  FDBcc keeps its own order: its REDIR_CC in a flow word redirects when
    // the displacement is odd.)
    wire       dbz    = (rfb_q[15:0] == 16'd0);
    wire       db_go  = ~cc_true & (~dbz | ird[0]);
`ifdef CR68020_FPU
    // (FBcc, ir[7] set: the FPU's condition.  FDBcc with an expired counter is as DBcc.)
    wire       rd_now = ~kill & ((u_sp == SP_REDIR) | ((u_sp == SP_REDIR_CC) & (first ? (dbf_r ? db_go : cc_true) : (fp_line & ir[7]) ? fp_tq : ird[0])));
`else
    wire       rd_now = ~kill & ((u_sp == SP_REDIR) | ((u_sp == SP_REDIR_CC) & (first ? (dbf_r ? db_go : cc_true) : ird[0])));
`endif
    wire       redir  = av & ex & rdq;
    wire       dbl    = first & dbf_r;      // DBcc's first word: the last one only if the condition is true
    wire [31:1] spc_p1 = spc + 31'd1;
    wire [31:1] spc_p2 = spc + 31'd2;

    // ------------------------------------------------------------------
    // sequencing
    // ------------------------------------------------------------------
    // Trace and interrupts are looked at where an instruction ends, in place
    // of the dispatch of the next opcode (trace first).  All of it comes from
    // flip-flops:
    //   tp     a trace exception is due after the instruction in execute
    //   t0q    T0 was set when it began (a redirect then makes it traced)
    //   irq_p  an interrupt is pending, at level ilv_p
    //   stopped  after STOP: nothing is dispatched until an exception
    reg        tp, t0q, irq_p, nmi_p, stopped;
    reg        exf;          // exception processing: its reads are data space whatever the opcode's mode
    reg  [2:0] ipl_r, ipl_s, ilv_p;
    reg        avec_r, iberr_r;
`ifdef CR68020_FPU
    wire       ae_tgt = (ir[15:6] == 10'b0100_1110_10) | ((ir[15:12] == 4'h5) & (ir[7:3] == 5'b11001))     // JSR, DBcc, FDBcc
                      | (fp_line & (ir[8:3] == 6'b001001));
`else
    wire       ae_tgt = (ir[15:6] == 10'b0100_1110_10) | ((ir[15:12] == 4'h5) & (ir[7:3] == 5'b11001));   // JSR, DBcc
`endif
    wire       ae_p2  = (ir[15:6] == 10'b0100_1110_11) | (ir == 16'h4E77);                                 // JMP, RTR
    wire       w_last = u_last & ~w1_alt;
    wire       end_i  = endq;                        // the instruction ends in this clock
    wire       evt_take = end_i & (tp | irq_p);
    wire       st_op   = opi & ~kill;        // a word in its operand clock
    // (pbusy without df_p: an access is running, or held for the substitution compare)
    wire       s_miss  = fbad & (~pbusy | df_p) & (((need[0] | need[1]) & ~ird_v & ~rv[0]) | (need[1] & ird_v & ~rv[1]));
`ifdef CR68020_FPU
    // FMOD and FREM do not hold an interrupt off (O-32).  The word that waits for the FPU is left as one that waits for a closed
    // port is: the flow at UA_FPA puts the address registers back and jumps to the instruction itself, and the interrupt is
    // taken before it.  Nothing is written before the end of the instruction, so it can run again from the start.
    wire       fp_dead  = st_op & need[5] & fp_abr;
    wire       mid_dead = fp_dead | (st_op & ((need[3] & df_p) | (need[2] & df_p & ~df_w) | s_miss));
`else
    wire       mid_dead = st_op & ((need[3] & df_p) | (need[2] & df_p & ~df_w) | s_miss);
`endif
    wire       bnd_dead = av & idle & ~tp & ~irq_p & (df_p | (~stopped & ~pbusy & (istarve | pc0)));

    // mode class of an EA field
    function [3:0] mclass(input [5:0] ea);
        mclass = (ea[5:3] != 3'd7) ? {1'b0, ea[5:3]} : (ea[2:0] <= 3'd4) ? (4'd7 + {1'b0, ea[2:0]}) : 4'd12;
    endfunction

    // Early decode of the head word.  It is registered (pd, valid one clock
    // after the word has entered IRD), so that everything the dispatch needs
    // starts from a register.
    //   pd: [3:0] mode class, [6:4] EA kind, [8:7] size, [9] built-in first EA
    //   step, [10] address-only substitution, [11] immediate substitution,
    //   [12] indexed mode, [16:13] [20:17] [24:21] ra rb wa codes of the first
    //   word, [28:25] its immediate source, [29] its B operand is the condition (Scc), [30] privileged,
    //   [31] first word not applicable, [32] built-in step replaces the word
    //   [38:33] what the first word waits for (see 'need')
    //   [39] the effective address is worked out by the microcoded routine
    //   after the first word, [40] built-in first word "T0 := immediate",
    //   [41] built-in first word "load the MOVEM mask", [42] ADDQ/SUBQ to An,
    //   [44:43] stream words the first word takes, [45] STOP, or ORI, ANDI or EORI to CCR: counts
    //   as a change of flow for tracing with T0
    // (A2b) The decode has two sources.  rc is the class of the word's row (opcode bits 15-6): 18
    // bits from the row class ROM (rtl/gen/prom.hex, the generator says what they are), read when
    // the word entered the queue, so they are as early as a register here.  Everything that steers
    // the decode comes from rc and the word.  The fields of the row's own first word that only pass
    // through (register codes, source, stream words, B select, dispatch code) are a small table
    // (pre_tup) on six of the class bits: the rows have fewer than 64 different first words.
    // (A5b) What the word alone says about its decode (wfact) is worked out while the word is in the
    // queue, in the clock in which the class ROM is read, and is held in the slot beside the class.
    // The decode of the word in IRD starts from the two: pfact is what steers it, pdec the choices.
    // (The class cannot be used earlier: pa0 and pa1 are the block RAM's own outputs, 5.8 ns into
    // the clock.  Steering worked out on the way to the slot's register was tried: 12 to 13 ns.)
    // (A9) The class says in two bits what a row does with a memory mode, an immediate or a displacement
    // (rc[7:6], tools/ucode/ucode.py), and the word's facts hold the code of the operand its mode gives:
    // so one lookup behind the slot choice says whether something built in takes the row's place.
    //   wfact: [3:0] mode class, [6:4] the built-in operand of the mode (the codes of pfact [17:15]),
    //   [7] indexed, [8] any memory mode (both not for TRAPcc, which sits in the Scc rows as "modes"
    //   111/010 to 111/100), [9] immediate, [10] ADDQ or SUBQ to An, [11] in an Scc row: TRAPcc; in any
    //   other: the mode field is not 110101,
    //   [12] [13] displacement $00, $FF, [14] privileged, [15] STOP, or ORI, ANDI or EORI to CCR
    //   [16] DBcc (an Scc row with the mode An): its first word is built in (pfact [32])
    function [17:0] wfact(input [15:0] w);
        reg [3:0] m;
        reg       scc, tcc;
        begin
            m = mclass(w[5:0]);
            scc = (w[15:12] == 4'h5) & (w[7:6] == 2'd3);
`ifdef CR68020_FPU
            tcc = (scc | (w[15:6] == 10'h3C9)) & (m >= 4'd9) & (m <= 4'd11);       // (FTRAPcc sits in the FScc row the same way)
`else
            tcc = scc & (m >= 4'd9) & (m <= 4'd11);
`endif
            wfact[3:0] = m;
            wfact[6:4] = (m == 4'd2) ? 3'd1 : ((m == 4'd3) | (m == 4'd4)) ? 3'd2 : (m == 4'd8) ? 3'd3
                       : ((m == 4'd6) | (m == 4'd10)) ? 3'd4 : 3'd5;
            wfact[7] = ((m == 4'd6) | (m == 4'd10)) & ~tcc;
            wfact[8] = (m >= 4'd2) & (m <= 4'd10) & ~tcc;
            wfact[9] = (m == 4'd11);
            // ADDQ/SUBQ to an address register: the row's first word with the
            // size forced to long and no flags, instead of the alternative flow
            wfact[10] = (w[15:12] == 4'h5) & (w[7:6] != 2'd3) & (m == 4'd1);
            wfact[11] = scc ? tcc : (w[5:0] != 6'o65);
            wfact[12] = (w[7:0] == 8'h00);
            wfact[13] = (w[7:0] == 8'hFF);
            wfact[14] = pre_privx(w);
            wfact[15] = (w == 16'h4E72) | (({w[15:12], w[10], w[8:0]} == 14'h03C) & (w[9] | ~w[11]));
            wfact[16] = (w[15:12] == 4'h5) & (w[7:3] == 5'b11001);
            // CMPM: the row is EOR to memory's; its first word is the built-in read of (Ay)+
            wfact[17] = (w[15:12] == 4'hB) & w[8] & (w[7:6] != 2'd3) & (w[5:3] == 3'b001);
        end
    endfunction
    //   pfact: [5:0] number of the first word, [10:6] EA kind and size, [14:11] mode class,
    //   [17:15] the built-in operand: 0 none (or the MOVEM mask), 1 (An), 2 (An)+ -(An), 3 long
    //   word, 4 brief extension word, 5 word; [18] a built-in word or operand takes the row's place,
    //   [19] built-in step, [20] auto, [21] adsub, [22] immf, [23] immt, [24] mmld, [25] anq,
    //   [26] earm, [27] indexed, [28] alt,
    //   [29] the operand comes from [17:15]: [18], or a branch whose displacement follows the opcode,
    //   [31:30] wfact [15:14],
    //   [32] DBcc: the first word is the built-in "redirect to the target unless the condition holds", with the
    //   displacement word as its operand (the Scc rows have no size 2, so [17:15] is 5, a word, already)
    function [33:0] pfact(input [17:0] f, input [17:0] rc);
        reg [4:0] pre;
        reg [3:0] m;
        reg       md, ad, index, memm, ear, bi, bx, immr, auto, adsub, immf, sub, alt, earm, immt, mmld, anq, ovr, dbf, cmpm;
        reg [2:0] op;
        begin
            m = f[3:0]; index = f[7]; memm = f[8]; anq = f[10]; dbf = f[16]; cmpm = f[17];
            pre = rc[4:0]; ear = rc[5]; bi = rc[6]; bx = rc[7];
            // rows whose effective address follows other extension words leave
            // it to the routine: no built-in step for them
            earm = ear & memm;
            md = bi & ~ear & memm;                      // a step or an operand by the mode
            immr = bi & ear & memm;
            mmld = immr & (pre[4:2] == EAK_AD);
            immt = immr & (pre[4:2] != EAK_AD);
            ad = (pre[4:2] == EAK_AD);
            auto = md & ~ad & ~index;
            adsub = md & ad & ~index;
            immf = bi & bx & f[9];
            sub = (md & ~(ad & ~index)) | cmpm;
            alt = ((rc[8] & (m == 4'd1)) | (rc[9] & (m == 4'd0)) | (rc[10] & f[9]) | (rc[11] & f[11])) & ~anq & ~dbf & ~cmpm;
            ovr = (bi & (memm | (bx & f[9]))) | dbf | cmpm;
            // an immediate has the operation's size; a branch's displacement follows as a word if the
            // opcode's is $00, as a long word if it is $FF
            op = cmpm ? 3'd2 : md ? f[6:4] : (bi & ear & ad) ? 3'd0 : (bi ? (pre[1:0] == 2'd2) : f[13]) ? 3'd3 : 3'd5;
            pfact = { cmpm, dbf, f[15:14], ovr | (~bi & bx & (f[12] | f[13])), alt, md & index, earm, anq, mmld, immt, immf, adsub, auto, sub,
                      ovr, op, m, pre, rc[17:12] };
        end
    endfunction
    function [54:0] pdec(input [33:0] f, input [36:0] t);
        reg [3:0] osrc, obm, fsrc, fra, frb, fwa;
        reg [2:0] op;
        reg [1:0] cno, cn;
        reg       ovr, ovo, sub, adsub, immt, mmld, nw0, nw1, nbus;
        begin
            op = f[17:15]; ovr = f[18]; sub = f[19]; adsub = f[21]; immt = f[23]; mmld = f[24]; ovo = f[29];
            // the built-in operand: its source, its B select (as bmx gives it), the stream words it takes
            case (op)
                3'd2:    begin osrc = IMM_SIZE; obm = BM_SIZE; cno = 2'd0; end
                3'd3:    begin osrc = IMM_Q32;  obm = BM_Q32;  cno = 2'd2; end
                3'd4:    begin osrc = IMM_Q8S;  obm = BM_Q8S;  cno = 2'd1; end
                3'd5:    begin osrc = IMM_Q16S; obm = BM_Q16S; cno = 2'd1; end
                default: begin osrc = IMM_ZERO; obm = BM_CQ;   cno = {1'b0, ~op[0]}; end     // (0: the MOVEM mask)
            endcase
            fsrc = ovr ? osrc : t[15:12];
            fwa = sub ? RA_RY_A : immt ? RA_T0 : t[11:8];
            frb = sub ? RA_IRD_R : t[7:4];
            fra = (sub | adsub) ? RA_RY_A : t[3:0];
            cn = ovo ? cno : t[17:16];
            // stream words and units the first word needs
            // (the row's own word: t[26] it needs the stream head, t[27] the word after it too)
            nw0 = ovo ? (cno != 2'd0) : t[26];
            nw1 = ovo ? cno[1] : t[27];
            // (a first word that loads MAR or starts an access waits for a free data port)
            nbus = sub | (~(immt | mmld) & t[29]);
            // [49:46]: the B mux select of the first word, so that it does not wait for the entry ROM
            // [52:50]: the dispatch code of the row's first word, [53]: the built-in first word of DBcc, [54]: of CMPM
            pdec = { f[33], f[32], t[25:23],
                     ovo ? obm : t[21:18],     // (a branch with its displacement in the opcode: CQ)
                     f[31], cn,
                     f[25], mmld, immt, f[26],
                     1'b0, t[30] & ~(sub | immt | mmld), nbus, 1'b0, nw1, nw0,
                     sub, f[28], f[30],
                     t[31] & ~ovr,    // [29]: Scc value
                     fsrc, fwa, frb, fra,
                     f[27], f[22], adsub, f[20], f[7:6], f[10:8], f[14:11] };
        end
    endfunction
    // The row class ROM: one block RAM, read through its two ports with the rows of the two
    // words of the pair that was fetched last, in the clock after the fetch.  A block RAM output
    // is late in the clock (5.8 ns), so it is registered, then copied to the pair's class
    // registers: the class of a word is there two clocks after the word entered the queue, and
    // holds until its pair is fetched again.  The class of the word in IRD is read from its
    // slot (spc[2:1]).  A word that went through the queue without waiting (the first after a
    // redirect, or when the queue is empty) waits one clock for its class (rok); every other
    // word has it when it enters IRD, as before.  The pair may be fetched again while the word
    // waits in IRD, so pd is taken once (pdw).
    (* ram_style = "block" *) reg [17:0] prom [0:1023];
`ifdef CR68030
`ifdef CR68020_FPU
    initial $readmemh("rtl/gen/prom_030_fpu.hex", prom);
`else
    initial $readmemh("rtl/gen/prom_030.hex", prom);
`endif
`else
`ifdef CR68020_FPU
    initial $readmemh("rtl/gen/prom_fpu.hex", prom);
`else
    initial $readmemh("rtl/gen/prom.hex", prom);
`endif
`endif
    reg  [17:0] pa0, pa1;
    reg  [35:0] pr0, pr1, pr2, pr3;       // {wfact, class}
    reg  [1:0]  pfa, pfb;     // a pair was filled one clock ago, two clocks ago: its classes are not there yet
    wire [15:0] pra0 = pfa[1] ? q2 : q0;
    wire [15:0] pra1 = pfa[1] ? q3 : q1;
    reg  [17:0] wf0, wf1;
    always @(posedge clk) begin
        pa0 <= prom[pra0[15:6]]; pa1 <= prom[pra1[15:6]]; wf0 <= wfact(pra0); wf1 <= wfact(pra1);
        if (pfb[0]) begin pr0 <= {wf0, pa0}; pr1 <= {wf1, pa1}; end
        if (pfb[1]) begin pr2 <= {wf0, pa0}; pr3 <= {wf1, pa1}; end
    end
    // (A7) The slot choice has its own copy of the stream pointer's two low bits, kept inverted so
    // that the synthesis does not merge it with them: the pointer is a counter with the stall logic
    // at its enable, this choice belongs beside the decode, and one register cannot be near both.
    reg  [2:1]  spn;          // ~spc[2:1]
    wire [1:0]  slot = ~spn;
    wire [35:0] rcs = (slot == 2'd0) ? pr0 : (slot == 2'd1) ? pr1 : (slot == 2'd2) ? pr2 : pr3;
    wire        rok = slot[1] ? ~(pfa[1] | pfb[1]) : ~(pfa[0] | pfb[0]);
    reg         pdw;          // the early decode of the word in IRD has not been taken yet
    reg  [54:0] pd;
    reg  [4:0]  pvc;          // validity class of the opcode in IRD (the mask is applied at dispatch)
    wire [36:0] ptn = pre_tup(rcs[17:12]);
    wire [54:0] pd_n = pdec(pfact(rcs[35:18], rcs[17:0]), ptn);
    wire [4:0]  pvc_n = ptn[36:32];
    // (A7) pd_n[12], the built-in indexed step, is the one decode bit that the dispatch decision of
    // this same clock waits for (dok_n).  It is worked out beside each slot and chosen last, so the
    // late slot choice does not go through the whole decode first.
    function slidx(input [35:0] c);            // the same as pfact's `md & index`
        slidx = c[6] & ~c[5] & c[25];
    endfunction
    wire [3:0]  sx = {slidx(pr3), slidx(pr2), slidx(pr1), slidx(pr0)};
    wire        idx_n = sx[slot];
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && slot !== sl) $display("CHECK spn");
    always @(posedge clk) if (!rst && pdw && rok && ird_v && idx_n !== pd_n[12]) $display("CHECK idx_n %h", ird);
    // (the decode as it was first written, from the word and the class's plain meaning)
    function [54:0] pdec_ref(input [15:0] w, input [17:0] rcn);
        reg [17:0] rc;
        reg [4:0] pre;
        reg [3:0] m, asrc, osrc, fsrc, fra, frb, fwa;
        reg [36:0] t;
        reg [3:0] obm;
        reg       has, ad, simple, index, auto, adsub, immf, sub, alt, bw, bl, s0o, s1o, nw0, nw1, nbus;
        reg       memm, earm, immt, mmld, anq, tcc, ear, ovr, dbf, cmpm;
        reg [1:0] cn, cno;
        begin
            dbf = (w[15:12] == 4'h5) & (w[7:6] == 2'd3) & (w[5:3] == 3'd1);
            cmpm = (w[15:12] == 4'hB) & w[8] & (w[7:6] != 2'd3) & (w[5:3] == 3'd1);
            rc = rcn;
            rc[7:6] = (rcn[6] & rcn[5]) ? ((rcn[4:2] == EAK_AD) ? PFX_MMLD : PFX_IMMT) : PFX_NONE;
            rc[11] = rcn[11] & ~((w[15:12] == 4'h5) & (w[7:6] == 2'd3));
            t = pre_tup(rc[17:12]); t[17:16] = pre_brd(rc[17:12]) ? 2'd3 : t[17:16]; t[22] = pre_brd(rc[17:12]); t[28] = t[22];
            pre = rc[4:0];
            ear = rc[5];
            m = mclass(w[5:0]);
            // rows whose effective address follows other extension words leave
            // it to the routine: no built-in step for them
            memm = (m >= 4'd2) & (m <= 4'd10);
`ifdef CR68020_FPU
            if ((w[15:6] == 10'h3C9) & (m >= 4'd9)) memm = 1'b0;                // (FTRAPcc, likewise)
`endif
            earm = ear & memm;
            immt = (rc[7:6] == PFX_IMMT) & memm;
            mmld = (rc[7:6] == PFX_MMLD) & memm;
            // TRAPcc sits in the Scc rows as "modes" 111/010 to 111/100
            tcc = (w[15:12] == 4'h5) & (w[7:6] == 2'd3) & (m >= 4'd9) & (m <= 4'd11);
            has = (pre[4:2] != EAK_NONE) & ~ear & ~tcc;
            ad = (pre[4:2] == EAK_AD) & ~ear;
            simple = (m == 4'd2) | (m == 4'd3) | (m == 4'd4) | (m == 4'd5) | (m == 4'd7) | (m == 4'd8) | (m == 4'd9);
            index = (m == 4'd6) | (m == 4'd10);
            auto = has & ~ad & simple;
            adsub = ad & simple;
            immf = (pre[4:2] == EAK_RD) & (m == 4'd11) & ~ear;
            sub = auto | (has & index) | cmpm;
            ovr = sub | adsub | immf | immt | mmld | dbf; // a built-in word or operand takes the row's place
            asrc = (m == 4'd2) ? IMM_ZERO : (m == 4'd3 || m == 4'd4 || cmpm) ? IMM_SIZE : (m == 4'd8) ? IMM_Q32
                 : index ? IMM_Q8S : IMM_Q16S;
            // ADDQ/SUBQ to an address register: the row's first word with the
            // size forced to long and no flags, instead of the alternative flow
            anq = (w[15:12] == 4'h5) & (w[7:6] != 2'd3) & (m == 4'd1);
            // (rc[11]: the one row with a rule for a single mode field, 110101)
            alt = ((rc[8] & (m == 4'd1)) | (rc[9] & (m == 4'd0)) | (rc[10] & (m == 4'd11))
                | (rc[11] & (w[5:0] != 6'o65)) | tcc) & ~anq & ~dbf & ~cmpm;
            osrc = (sub | adsub) ? asrc : (immf | immt) ? ((pre[1:0] == 2'd2) ? IMM_Q32 : IMM_Q16S) : dbf ? IMM_Q16S : IMM_ZERO;
            fsrc = ovr ? osrc : t[15:12];
            fwa = sub ? RA_RY_A : immt ? RA_T0 : t[11:8];
            frb = sub ? RA_IRD_R : t[7:4];
            fra = (sub | adsub) ? RA_RY_A : t[3:0];
            // stream words and units the first word needs
            cno = (sub | adsub) ? ((m == 4'd8) ? 2'd2 : (m == 4'd2 || m == 4'd3 || m == 4'd4 || cmpm) ? 2'd0 : 2'd1)
                : (immf | immt) ? ((pre[1:0] == 2'd2) ? 2'd2 : 2'd1) : 2'd1;
            cn = ovr ? cno : t[17:16];
            bw = (w[7:0] == 8'h00); bl = (w[7:0] == 8'hFF);
            s0o = ~mmld & ((osrc == IMM_Q16S) | (osrc == IMM_Q8S) | (osrc == IMM_Q32));
            s1o = ~mmld & (osrc == IMM_Q32);
            // (the row's own word: t[26] it needs the stream head, t[27] the word after it too,
            // t[28] as its 8-bit displacement says)
            nw0 = ovr ? ((cno != 2'd0) | s0o | (has & index)) : (t[26] | (t[28] & (bw | bl)));
            nw1 = ovr ? ((cno == 2'd2) | s1o) : (t[27] | (t[28] & bl));
            // the B select of a built-in word or operand (as bmx gives it for osrc)
            obm = (sub | adsub) ? ((m == 4'd2) ? BM_CQ : (m == 4'd3 || m == 4'd4 || cmpm) ? BM_SIZE : (m == 4'd8) ? BM_Q32
                                   : index ? BM_Q8S : BM_Q16S)
                : (immf | immt) ? ((pre[1:0] == 2'd2) ? BM_Q32 : BM_Q16S) : dbf ? BM_Q16S : BM_CQ;
            // (a first word that loads MAR or starts an access waits for a free data port)
            nbus = (auto | (has & index) | cmpm) ? 1'b1 : (immt | mmld) ? 1'b0 : t[29];
            // [49:46]: the B mux select of the first word, so that it does not wait for the entry ROM
            // [52:50]: the dispatch code of the row's first word
            pdec_ref = { cmpm, dbf, t[25:23],
                     ovr ? obm : t[22] ? (bw ? BM_Q16S : bl ? BM_Q32 : BM_CQ) : t[21:18],
                     (w == 16'h4E72) | (({w[15:12], w[10], w[8:0]} == 14'h03C) & (w[9] | ~w[11])),   // STOP; ORI, ANDI, EORI to CCR
                 (cn == 2'd3) ? (bw ? 2'd1 : bl ? 2'd2 : 2'd0) : cn,
                     anq, mmld, immt, earm,
                     1'b0, t[30] & ~(sub | immt | mmld), nbus, 1'b0, nw1, nw0,
                     sub, alt, pre_privx(w),
                     t[31] & ~ovr,    // [29]: Scc value
                     fsrc, fwa, frb, fra,
                     has & index, immf, adsub, auto, pre[1:0], pre[4:2], m };
        end
    endfunction
    reg [17:0] ca0, ca1, ca2, ca3;
    always @(posedge clk) begin
        if (pfb[0]) begin ca0 <= pa0; ca1 <= pa1; end
        if (pfb[1]) begin ca2 <= pa0; ca3 <= pa1; end
        if (!rst && pdw && rok && ird_v && (pd_n !== pdec_ref(ird, (sl == 2'd0) ? ca0 : (sl == 2'd1) ? ca1 : (sl == 2'd2) ? ca2 : ca3)))
            $display("CHECK pd_n %h", ird);
    end
`endif
    wire [3:0] mc_d = pd[3:0];
    wire [2:0] pre_eak = pd[6:4];
    wire [1:0] pre_isz = pd[8:7];
    wire       d_index  = (mc_d == 4'd6) | (mc_d == 4'd10);
    wire       d_ad     = (pre_eak == EAK_AD);
    wire       use_auto  = pd[9];
    wire       use_adsub = pd[10];
    wire       use_imm   = pd[11];
    // an indexed mode: the brief format is done by two built-in steps.  For
    // the full format the first of them still serves (MAR := base, as the word
    // has no displacement of its own; XS := the scaled index; the word is
    // latched), and a microcoded tree does the rest.  The extension word is
    // the word behind the opcode, which is still in the queue at this point.
    wire       use_idx   = pd[12] & rv[1] & ~qw0[8];
    wire       use_ear   = pd[12] & rv[1] & qw0[8];

    wire [71:0] xe;           // entry ROM output for the word in IRD
    // built-in first step of a simple memory mode
    reg  [71:0] aw;
    always @* begin
        aw = 72'd0;
        aw[F_RA +: 4]   = RA_RY_A;
        aw[F_ASEL +: 2] = (mc_d == 4'd9 || mc_d == 4'd10) ? ASEL_SPC : ASEL_RFA;
        aw[F_BSEL +: 3] = BSEL_IMM;
        aw[F_SRC +: 4]  = (mc_d == 4'd2) ? IMM_ZERO : (mc_d == 4'd3 || mc_d == 4'd4) ? IMM_SIZE : (mc_d == 4'd8) ? IMM_Q32
                        : (mc_d == 4'd6 || mc_d == 4'd10) ? IMM_Q8S : IMM_Q16S;
        aw[F_BINV]      = (mc_d == 4'd4);
        aw[F_CIN +: 2]  = (mc_d == 4'd4) ? CIN_ONE : CIN_ZERO;
        aw[F_FN +: 3]   = (mc_d == 4'd7 || mc_d == 4'd8) ? FN_PASSB : FN_SUM;
        aw[F_SZ +: 2]   = pre_isz;
        aw[F_CONS +: 2] = (mc_d == 4'd8) ? CONS_C2 : (mc_d == 4'd5 || mc_d == 4'd7 || mc_d == 4'd9 ||
                           mc_d == 4'd6 || mc_d == 4'd10) ? CONS_C1 : CONS_C0;
        if (!d_ad) begin
            aw[F_WA +: 4]  = RA_RY_A;
            aw[F_WE]       = (mc_d == 4'd3) | (mc_d == 4'd4);
            aw[F_MAR +: 2] = (mc_d == 4'd2 || mc_d == 4'd3) ? MAR_A : MAR_ALU;
            aw[F_BUS +: 2] = d_index ? BUS_NONE : (pre_eak == EAK_RD || pre_eak == EAK_RMW) ? BUS_READ : BUS_NONE;
            aw[F_SP +: 5]  = d_index ? SP_XSLD : (mc_d == 4'd9) ? SP_FCPROG : SP_NONE;
            aw[F_RB +: 4]  = RA_IRD_R;
        end else begin
            aw[F_MAR +: 2] = MAR_ALU;       // indexed address-only modes go through MAR
            aw[F_SP +: 5]  = SP_XSLD;
            aw[F_RB +: 4]  = RA_IRD_R;
        end
        // the other built-in first words, for rows that use the EA routine
        if (use_immt) begin
            aw = 72'd0;
            aw[F_WA +: 4]   = RA_T0;
            aw[F_WE]        = 1'b1;
            aw[F_BSEL +: 3] = BSEL_IMM;
            aw[F_SRC +: 4]  = (pre_isz == 2'd2) ? IMM_Q32 : IMM_Q16S;
            aw[F_FN +: 3]   = FN_PASSB;
            aw[F_SZ +: 2]   = pre_isz;
            aw[F_CONS +: 2] = (pre_isz == 2'd2) ? CONS_C2 : CONS_C1;
        end
        if (use_mmld) begin
            aw = 72'd0;
            aw[F_SZ +: 2]   = pre_isz;
            aw[F_CONS +: 2] = CONS_C1;
            aw[F_SP +: 5]   = SP_MMLD;
        end
        // DBcc: the address of the displacement word plus the displacement; the word redirects there unless the
        // condition holds or the counter is zero (rd_now), and it is the last one only if the condition holds
        // CMPM: the read of (Ay)+, as the built-in step of that mode does it
        if (use_cmpm) begin
            aw = 72'd0;
            aw[F_RA +: 4]   = RA_RY_A;
            aw[F_ASEL +: 2] = ASEL_RFA;
            aw[F_BSEL +: 3] = BSEL_IMM;
            aw[F_SRC +: 4]  = IMM_SIZE;
            aw[F_FN +: 3]   = FN_SUM;
            aw[F_SZ +: 2]   = pre_isz;
            aw[F_WA +: 4]   = RA_RY_A;
            aw[F_WE]        = 1'b1;
            aw[F_MAR +: 2]  = MAR_A;
            aw[F_BUS +: 2]  = BUS_READ;
            aw[F_RB +: 4]   = RA_IRD_R;
        end
        if (use_dbf) begin
            aw = 72'd0;
            aw[F_ASEL +: 2] = ASEL_SPC;
            aw[F_BSEL +: 3] = BSEL_IMM;
            aw[F_SRC +: 4]  = IMM_Q16S;
            aw[F_FN +: 3]   = FN_SUM;
            aw[F_SZ +: 2]   = SZ_L;
            aw[F_CONS +: 2] = CONS_C1;
            aw[F_SP +: 5]   = SP_REDIR_CC;
            aw[F_LAST]      = 1'b1;
        end
    end
    // the first word that goes to execute
    // (A10) One level of logic behind the entry ROM: what replaces a field of its word (`w1a`) and which fields stay the
    // ROM's (`w1k`) come from the early decode's registers.  A word that needs the extension word (pd[12]) is only
    // dispatched with that word in the queue (`dok`), so rv[1] need not be asked here.
    reg [71:0] w1a, w1k;
    always @* begin
        w1a = 72'd0; w1k = {72{1'b1}};
        if (use_auto | pd[12] | use_immt | use_mmld | use_dbf | use_cmpm) begin
            w1a = aw; w1k = 72'd0;
            w1k[F_NEXT +: 10] = {10{1'b1}};
            w1k[F_DISP +: 3]  = {3{1'b1}};
            w1k[F_COND +: 5]  = {5{1'b1}};
        end else if (use_adsub) begin
            w1k[F_RA +: 4]   = 4'd0; w1a[F_RA +: 4]   = aw[F_RA +: 4];
            w1k[F_ASEL +: 2] = 2'd0; w1a[F_ASEL +: 2] = aw[F_ASEL +: 2];
            w1k[F_BSEL +: 3] = 3'd0; w1a[F_BSEL +: 3] = aw[F_BSEL +: 3];
            w1k[F_BINV]      = 1'b0;
            w1k[F_CIN +: 2]  = 2'd0; w1a[F_CIN +: 2]  = CIN_ZERO;
            w1k[F_FN +: 3]   = 3'd0; w1a[F_FN +: 3]   = aw[F_FN +: 3];
            w1k[F_CONS +: 2] = 2'd0; w1a[F_CONS +: 2] = aw[F_CONS +: 2];
        end else if (use_imm) begin
            w1k[F_BSEL +: 3] = 3'd0; w1a[F_BSEL +: 3] = BSEL_IMM;
            w1k[F_CONS +: 2] = 2'd0; w1a[F_CONS +: 2] = (pre_isz == 2'd2) ? CONS_C2 : CONS_C1;
        end
        // the immediate or special source: from the early decode, which holds it
        // for every one of the cases above (pre_src for the row's own word)
        w1k[F_SRC +: 4] = 4'd0; w1a[F_SRC +: 4] = pd[28:25];
        if (use_anq) begin
            w1k[F_SZ +: 2] = 2'd0; w1a[F_SZ +: 2] = SZ_L;
            w1k[F_FL +: 4] = 4'd0; w1a[F_FL +: 4] = FL_NONE;
        end
    end
    // (The last gate in front of UW: the entry ROM's word, or everything else, which comes from registers.)
    wire [71:0] uw_alt = (ph == 2'd1) ? xq : auto2 ? aw2 : ld_disp ? w1a : UW_IDLE;
    wire [71:0] uw_n;
    cr_mux2 u_uwm [71:0] (.a(uw_alt), .b(xe), .s(w1k & {72{ld_disp}}), .y(uw_n));
    // second built-in step of a brief indexed mode: MAR <- MAR + XS, start the read
    reg [71:0] aw2;
    always @* begin
        aw2 = uw;
        aw2[53:0] = 54'd0;
        aw2[F_ASEL +: 2] = ASEL_MAR;
        aw2[F_BSEL +: 3] = BSEL_XS;
        aw2[F_FN +: 3]   = FN_SUM;
        aw2[F_MAR +: 2]  = MAR_ALU;
        aw2[F_SZ +: 2]   = SZ_ISZ;
        aw2[F_BUS +: 2]  = (eakr == EAK_RD || eakr == EAK_RMW) ? BUS_READ : BUS_NONE;
        aw2[F_SP +: 5]   = (mc == 4'd10) ? SP_FCPROG : SP_NONE;
    end

    // late two-way choice between the pair read from the flow ROM
    // (A5b) Most conditions are stable in the word's operand clock: they are chosen there and
    // registered (cnd_q).  What can still change at the end of that clock is chosen in the ALU
    // clock from registers, by a registered select: N and Z (resolved one clock late) and the latched
    // extension word (the word itself may load it).
    reg        cnd_s, cnd_q;
    reg  [3:0] cs_s, cs_q;
    localparam [3:0] CS_Q = 4'd0, CS_CC = 4'd1, CS_Z = 4'd2, CS_N = 4'd3, CS_GT = 4'd4, CS_SAME = 4'd6,
                     CS_CRBAD = 4'd7, CS_EW8 = 4'd8, CS_EW10 = 4'd9, CS_EW11 = 4'd10, CS_EW15 = 4'd11;
    always @* begin
        cnd_s = 1'b0; cs_s = CS_Q;
        case (u_cond)
            COND_NEVER:   cnd_s = 1'b0;
            COND_CC:      cs_s = CS_CC;
            COND_Z:       cs_s = CS_Z;
            COND_N:       cs_s = CS_N;
`ifdef CR68020_FPU
            COND_C:       cnd_s = `SM(pm_on ? mmu_cfg :) fp_line ? fp_tq : cc_c;
`else
            COND_C:       cnd_s = `SM(pm_on ? mmu_cfg :) cc_c;
`endif
            COND_V:       cnd_s = cc_v;
            COND_MMEMPTY: cnd_s = (u_sp == SP_MMNEXT) ? mm_le1 : `MMZ;   // (the word's own step counted)
            COND_EAREG:   cnd_s = (mc <= 4'd1);
            COND_RFAB:    cnd_s = `RFABC;   // RTE: format $A or $B
            COND_EW8:     cs_s = CS_EW8;
`ifdef CR68020_FPU
            // (in RTE: frame $9.  FMOVE to memory: an enabled exception has happened.  FSAVE: the FPU is in its reset state.)
            COND_ROX:     cnd_s = `SM(pm_on ? ~pm_ek[15] :) fp_line ? (ir[8] ? fp_null : fp_any) : ~ir[13] ? (din[15:12] == 4'd9) : (ir[4:3] == 2'd2);
`else
            COND_ROX:     cnd_s = `SM(pm_on ? ~pm_ek[15] :) (ir[4:3] == 2'd2);
`endif
            COND_RRW:     cnd_s = `RRWC;                   // RTE: the frame's write is to be rerun
            COND_FB12:    cnd_s = din[12];
            COND_EAIMM:   cnd_s = (mc == 4'd11);
            COND_EACPLX:  cnd_s = (mc == 4'd6) | (mc == 4'd10);
            COND_HC:      cnd_s = `HCC;
            COND_BF5:     cnd_s = bf_5q;                    // the bit field reaches into a fifth byte
`ifdef CR68020_FPU
            COND_MC3:     cnd_s = (mc == 4'd3) | (fp_line & (mc == 4'd4));      // (An)+, -(An): each FP instruction has one of them
`else
            COND_MC3:     cnd_s = (mc == 4'd3);
`endif
            COND_EAMEM:   cnd_s = (mc >= 4'd2) & (mc <= 4'd10);
            COND_GT:      cs_s = CS_GT;
            COND_CRBAD:   cs_s = CS_CRBAD;
            COND_EW11:    cs_s = CS_EW11;
            COND_MC9UP:   cnd_s = (mc >= 4'd9);
            // RTE: the format code of the word just read
`ifdef CR68020_FPU
            COND_RF02:    cnd_s = fp_line ? fp_n0 : (din[15:14] == 2'd0) & ~din[12];
`else
            COND_RF02:    cnd_s = (din[15:14] == 2'd0) & ~din[12];
`endif
            COND_RF2:     cnd_s = din[13];
`ifdef CR68020_FPU
            COND_RF1:     cnd_s = fp_line ? fp_i0 : (din[15:12] == `RF1V);
`else
            COND_RF1:     cnd_s = (din[15:12] == `RF1V);
`endif
            COND_M:       cnd_s = sr_m;
`ifdef CR68020_FPU
            COND_RSTBUSY: cnd_s = (rst_cnt[7:1] != 7'd0) | fp_more `SM(| pm_bsy);   // (not zero in the next clock)
`else
            COND_RSTBUSY: cnd_s = (rst_cnt[7:1] != 7'd0) `SM(| pm_bsy);   // (not zero in the next clock)
`endif
            COND_EW10:    cs_s = CS_EW10;
            COND_EW15:    cs_s = CS_EW15;
            COND_DCSAME:  cs_s = CS_SAME;
            default:      cnd_s = `FLONGC;              // (COND_FMID: the long frame)
        endcase
    end
    always @(posedge clk) if (hrst) begin cnd_q <= 1'b0; cs_q <= CS_Q; end else begin cnd_q <= cnd_s; cs_q <= cs_s; end
    reg cond_t;
    always @* begin
        case (cs_q)
            CS_CC:    cond_t = cc_q;                        // (the condition of the opcode, with N and Z resolved)
            CS_Z:     cond_t = cc_z;
            CS_N:     cond_t = cc_n;
            CS_GT:    cond_t = ~cc_z & ~(cc_n ^ cc_v);
            // CAS2: the two compare registers are the same one (ew: second extension word, iw: first)
`ifdef CR68020_FPU
            CS_SAME:  cond_t = fp_line ? fp_dir : (ew[2:0] == iw[2:0]);
`else
            CS_SAME:  cond_t = (ew[2:0] == iw[2:0]);
`endif
            // MOVEC: a control register code the 68020 does not have
            CS_CRBAD: cond_t = ~((ew[10:3] == 8'd0) & (ew[11] ? (ew[2:0] <= 3'd4) : (ew[2:0] <= 3'd2)));
            CS_EW8:   cond_t =`SM( pm_on ? (ew[8] & pm_aw) :) ew[8];
            CS_EW10:  cond_t = ew[10];
            CS_EW11:  cond_t = ew[11];
            CS_EW15:  cond_t = ew[15];
            default:  cond_t = cnd_q;
        endcase
    end
`ifdef CR_CHECK
    reg cond_o;
    always @* begin
        case (u_cond)
            COND_NEVER:   cond_o = 1'b0;
            COND_CC:      cond_o = cctest(ir[11:8], cc_n, cc_z, cc_v, cc_c);
            COND_Z:       cond_o = cc_z;
            COND_N:       cond_o = cc_n;
`ifdef CR68020_FPU
            COND_C:       cond_o = `SM(pm_line ? cnd_q :) fp_line ? cnd_q : cc_c;
`else
            COND_C:       cond_o = `SM(pm_line ? cnd_q :) cc_c;
`endif
            COND_V:       cond_o = cc_v;
            COND_MMEMPTY: cond_o = `MMZO;
            COND_EAREG:   cond_o = (mc <= 4'd1);
            COND_RFAB:    cond_o = `RFABC;   // RTE: format $A or $B
            COND_EW8:     cond_o =`SM( pm_on ? (ew[8] & pm_aw) :) ew[8];
`ifdef CR68020_FPU
            COND_ROX:     cond_o = `SM(pm_line ? cnd_q :) (fp_line | ~ir[13]) ? cnd_q : (ir[4:3] == 2'd2);
`else
            COND_ROX:     cond_o = `SM(pm_line ? cnd_q :) (ir[4:3] == 2'd2);
`endif
            COND_RRW:     cond_o = `RRWC;                   // RTE: the frame's write is to be rerun
            COND_FB12:    cond_o = din[12];
            COND_EAIMM:   cond_o = (mc == 4'd11);
            COND_EACPLX:  cond_o = (mc == 4'd6) | (mc == 4'd10);
            COND_HC:      cond_o = `HCC;
            COND_BF5:     cond_o = bf_5;                     // the bit field reaches into a fifth byte
`ifdef CR68020_FPU
            COND_MC3:     cond_o = (mc == 4'd3) | (fp_line & (mc == 4'd4));
`else
            COND_MC3:     cond_o = (mc == 4'd3);
`endif
            COND_EAMEM:   cond_o = (mc >= 4'd2) & (mc <= 4'd10);
            COND_GT:      cond_o = ~cc_z & ~(cc_n ^ cc_v);
            // MOVEC: a control register code the 68020 does not have
            COND_CRBAD:   cond_o = ~((ew[10:3] == 8'd0) & (ew[11] ? (ew[2:0] <= 3'd4) : (ew[2:0] <= 3'd2)));
            COND_EW11:    cond_o = ew[11];
            COND_MC9UP:   cond_o = (mc >= 4'd9);
            // RTE: the format code of the word just read
`ifdef CR68020_FPU
            COND_RF02:    cond_o = fp_line ? cnd_q : (din[15:14] == 2'd0) & ~din[12];
`else
            COND_RF02:    cond_o = (din[15:14] == 2'd0) & ~din[12];
`endif
            COND_RF2:     cond_o = din[13];
`ifdef CR68020_FPU
            COND_RF1:     cond_o = fp_line ? cnd_q : (din[15:12] == `RF1V);
`else
            COND_RF1:     cond_o = (din[15:12] == `RF1V);
`endif
            COND_M:       cond_o = sr_m;
`ifdef CR68020_FPU
            COND_RSTBUSY: cond_o = `SM(pm_line ? cnd_q :) fp_line ? cnd_q : (rst_cnt != 8'd0);
`else
            COND_RSTBUSY: cond_o = `SM(pm_line ? cnd_q :) (rst_cnt != 8'd0);
`endif
            COND_EW10:    cond_o = ew[10];
            COND_EW15:    cond_o = ew[15];
            // CAS2: the two compare registers are the same one (ew: second extension word, iw: first)
`ifdef CR68020_FPU
            COND_DCSAME:  cond_o = fp_line ? fp_dir : (ew[2:0] == iw[2:0]);
`else
            COND_DCSAME:  cond_o = (ew[2:0] == iw[2:0]);
`endif
            default:      cond_o = `FLONGC;              // (COND_FMID: the long frame)
        endcase
    end
    always @(posedge clk) if (!rst && (ph == 2'd2) && !frc && (cond_o !== cond_t)) $display("CHECK cond %d", u_cond);
    always @(posedge clk) if (!rst && act && first && earr && (cond_o !== cond_t)) $display("CHECK cond first %d", u_cond);
`endif
    // (a forced flow address, exception or trace or interrupt, is taken as it is)
    reg  frc;
    wire sel = ua_r[0] ^ (cond_t & ~frc);
    // (A10) The choice stands in its own lookup tables, one level, whatever the mapper thinks: the two words
    // come straight from the block RAM, 5.6 ns after the clock edge, and Yosys knows no delay for it.  Left to
    // itself it put three more levels of the condition on them.
    wire [71:0] xq_n;
    cr_mux2 u_xqm [71:0] (.a(x0), .b(x1), .s(sel), .y(xq_n));

    // Flow address for the word after this one: "next OR a term".  The term
    // is formed when the word is loaded (dterm), from state that is stable by
    // then: the mode class, opcode fields, the latched extension word, the
    // saved return address.  For a first word the dispatch code comes from
    // the early decode, not from the entry ROM.
    function [9:0] dispt(input [2:0] d, input [3:0] m, input [15:0] irx);
        case (d)
            DISP_EAS:  dispt = {6'd0, m};
            DISP_EA4:  dispt = {8'd0, (m == 4'd0) ? 2'd0 : (m == 4'd1) ? 2'd1
                                      : (m == 4'd6 || m == 4'd10) ? 2'd3 : 2'd2};
            DISP_EWB:  dispt = {7'd0, ew[7], ew[5:4]};          // full format: base suppress, bd size
            DISP_EWI:  dispt = {6'd0, ew[6], ew[2:0]};          // index suppress, index/indirect
            DISP_OPX:  dispt = (irx[15:7] == 9'b0100_1100_0) ? {7'd0, ew[11:10], 1'b0} : {7'd0, irx[10:8]};
            DISP_XB:   dispt = xbase;
            DISP_IR50: dispt = {4'd0, irx[5:0]};
            default:   dispt = 10'd0;
        endcase
    endfunction
    reg  [9:0] dterm;         // the OR term of the word in uw
    reg        dabs;          // the term is the whole address (return from an EA routine)
    reg        eargo;         // a first word that is followed by the EA routine
    reg  [9:0] eaddr;         // ... and the routine's entry
    wire [9:0] ua_c = (u_next & ~{10{dabs}}) | dterm;
    wire [9:0] ua_n = hrst ? UA_RESET[9:0]
`ifdef CR68020_FPU
                    : flt_r ? (fp_abq ? UA_FPA : UA_BERR[9:0])
`else
                    : flt_r ? UA_BERR[9:0]
`endif
                    : (ph != 2'd0) ? ua_r
                    : w1_exc ? UA_EXC[9:0]
                    : evt_take ? (tp ? UA_TRACE[9:0] : UA_INT[9:0])
                    : eargo ? eaddr
                    : ua_c;

    // Entry ROM and flow ROM.  The entry ROM is read with the opcode in IRD, so
    // its output is there one clock after the opcode, together with the early
    // decode (the dispatch waits for that anyway).
    wire        ird_load;
    reg  [71:0] erom [0:1023];
`ifdef CR68030
    // (68030: the second bank serves the MMU instructions too, and is there without the FPU)
    reg  [71:0] from [0:2047];
`ifdef CR68020_FPU
    wire        fp_bank = (fp_line | pm_line) & ~exf;
    initial $readmemh("rtl/gen/erom_030_fpu.hex", erom);
    initial $readmemh("rtl/gen/from_030_fpu.hex", from);
`else
    wire        fp_bank = pm_line & ~exf;
    initial $readmemh("rtl/gen/erom_030.hex", erom);
    initial $readmemh("rtl/gen/from_030.hex", from);
`endif
`else
`ifdef CR68020_FPU
    // Two banks: the second one serves line F, coprocessor 1, until an exception begins.  The address routine and the first
    // words of the exceptions stand in both at the same addresses.
    reg  [71:0] from [0:2047];
    wire        fp_bank = fp_line & ~exf;
    initial $readmemh("rtl/gen/erom_fpu.hex", erom);
    initial $readmemh("rtl/gen/from_fpu.hex", from);
`else
    reg  [71:0] from [0:1023];
    initial $readmemh("rtl/gen/erom.hex", erom);
    initial $readmemh("rtl/gen/from.hex", from);
`endif
`endif
    reg  [71:0] xe_q;
    reg  [71:0] x0, x1;       // flow ROM outputs (slow: straight from the block RAM)
    reg  [71:0] xq;           // the chosen word of the pair, registered for the decode clock
    always @(posedge clk) begin
        xe_q <= erom[ird[15:6]];
`ifdef CR_BANK2
        x0   <= from[{fp_bank, ua_n[9:1], 1'b0}];
        x1   <= from[{fp_bank, ua_n[9:1], 1'b1}];
`else
        x0   <= from[{ua_n[9:1], 1'b0}];
        x1   <= from[{ua_n[9:1], 1'b1}];
`endif
    end
    assign xe = xe_q;

    localparam [71:0] UW_IDLE = 72'd1 << F_LAST;
    // (A2b) The register field of the word behind the opcode comes from a flip-flop: a dispatch
    // follows a clock in which nothing was taken from the stream (dgo), and a first word that
    // uses the field has waited for that word (pd[12], in dok), so the copy made one clock
    // earlier is the word's field.
    reg  [3:0]  qx;
    // (A14b: while the head waits behind a passed jump it is still in its slot, and the word behind it is the second)
    wire [3:0]  qx_n = (PRED && jp) ? qw1[15:12] : qw0[15:12];
    always @(posedge clk) qx <= qx_n;
    // (A5b) A flow word of this instruction (ph 1) and the first word of the next one are never loaded
    // in the same clock, and ph says which it can be.  There is one set of candidates and of choices
    // for both.  The opcode they start from is a register, chosen one clock earlier: ph is not zero in
    // the clock before a decode clock, it is zero in the clock before a dispatch, and neither ir
    // nor ird changes in the clock before it is used here.
    wire        fw = ph[0];
    reg  [15:0] irs;
    always @(posedge clk) irs <= (ph != 2'd0) ? ir : ird;
    wire [79:0] cand = rfcand(irs, qx, kregf(xq[F_K +: 6]));
    // The codes a port is never given (the generator checks it) are don't-cares of its choice:
    // port A has no MOVEM and no IRD_R, port B no SP and no ZERO, the write port no IRD_R and no ZERO.
    wire [79:0] cand_a = {cand[79:55], 5'bx, cand[49:45], 5'bx, cand[39:0]};
    wire [79:0] cand_b = {cand[79:75], 5'bx, cand[69:50], 5'bx, cand[44:0]};
    wire [79:0] cand_w = {cand[79:75], 5'bx, cand[69:45], 5'bx, cand[39:0]};
    // register-file address codes of a first word: from the early decode, not
    // from the entry ROM, whose outputs arrive too late for this
    wire [3:0]  w1_ra = pd[16:13];
    wire [3:0]  w1_rb = pd[20:17];
    wire [3:0]  w1_wa = pd[24:21];
    wire        ld_flow = (ph == 2'd1) & (~av | act);
    wire        ld_disp = endq & dgo & ~tp & ~stopped;
`ifdef CR_CHECK
    // (Only the built-in step of an addressing mode names the field, as its port B register.  The
    // step of a mode without an index does not read that port: its B operand is the immediate,
    // it writes nothing to memory and sets no flags.  So the indexed modes are what must agree.)
    always @(posedge clk) if (!rst && ld_disp && (qx !== qw0[15:12]) && pd[12]
                              && ((w1_ra == RA_IRD_R) || (w1_rb == RA_IRD_R) || (w1_wa == RA_IRD_R)))
        $display("CHECK qx %h", ird);
`endif
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && ld_disp && ((ph == 2'd1) | auto2 | ~act | ~w_last)) $display("CHECK uw_n");
`endif
    function [1:0] fcons(input [71:0] wd);
        fcons = (wd[F_CONS +: 2] == CONS_BRD) ? (brd_w ? 2'd1 : brd_l ? 2'd2 : 2'd0) : wd[F_CONS +: 2];
    endfunction

    always @(posedge clk) begin
        dbg_insn <= 1'b0;
        if (hrst) begin
            uw <= 72'd0; ph <= 2'd2; av <= 1'b0; ex <= 1'b0; idle <= 1'b0; first <= 1'b0; auto2 <= 1'b0;
            exi <= 1'b0; endq <= 1'b0; opi <= 1'b0; xsew_r <= 1'b0;
            `ST(opi_s <= 1'b0;)
            `SC(fp_ne <= 1'b0;)
            ua_r <= UA_RESET[9:0]; earr <= 1'b0; ir <= 16'd0;
            w1_exc_r <= 1'b0; w1_alt_r <= 1'b0; w1_priv_r <= 1'b0; mc <= 4'd0;
            kill_r <= 1'b0; cons_r <= 2'd0; fin_q <= 1'b0; rdq <= 1'b0; frc <= 1'b0; dbf_r <= 1'b0;
            `ST(kill_s <= 1'b0;)
            tp <= 1'b0; t0q <= 1'b0; stopped <= 1'b0; ilv <= 3'd0; exf <= 1'b0;
`ifdef CR68020_FPU
            fp_row <= 1'b0; fp_line <= 1'b0;
`endif
            `SM(pm_line <= 1'b0;)
            eakr <= 3'd0; isz <= 2'd2; xbase <= 10'd0; dterm <= 10'd0; dabs <= 1'b0; eargo <= 1'b0;
            flt_r <= 1'b0; fmid <= 1'b0; f_data <= 1'b0; f_ae <= 1'b0;
        end else begin
            if (ph == 2'd0 || flt_r) ua_r <= ua_n;
            if (ph == 2'd2) begin xq <= xq_n; ph <= 2'd1; end
            if (opgo) begin
                ex <= 1'b1; exi <= 1'b1; opi <= 1'b0;
                `ST(opi_s <= 1'b0;)
                rdq <= rd_now;
                fin_q <= w_last & ~w1_exc & ~auto2 & ~rd_now & ~(dbl & ~cc_true);
                endq  <= w_last & ~w1_exc & ~auto2 & ~rd_now & ~(dbl & ~cc_true);
                // a word that does not end the instruction: its successor is read
                // from the flow ROM while it is in its ALU clock
                if ((~w_last | w1_exc | (dbl & ~cc_true)) & ~(auto2 & ~first)) ph <= 2'd2;
                if (w1_exc | eargo) frc <= 1'b1;     // (the routine's entry is not a pair)
            end
            if (ld_disp | ld_flow) begin
                ra_i <= rfpick(cand_a, fw ? xq[F_RA +: 4] : w1_ra);
                rb_i  <= rfpick(cand_b, fw ? xq[F_RB +: 4] : w1_rb);
                rb_ih <= rfpick(cand_b, fw ? xq[F_RB +: 4] : w1_rb);
                rb_ic <= rfpick(cand_b, fw ? xq[F_RB +: 4] : w1_rb);
                wa_i <= rfpick(cand_w, fw ? xq[F_WA +: 4] : w1_wa);
                // (A5b) The special sources of a flow word, the k field and the undo values are stable in its
                // decode clock: they are taken here.  (Not SR and CCR, and not the BFFFO count.)
`ifdef CR68020_FPU
                cq_r <= cq_n;
                msc_r <= xmisc(xq[F_K +: 6]) & {32{xq[F_SRC + 2] & ~(~xq[F_K + 5] & (&xq[F_K +: 3]))}};       // (of 9 and 15, BCD and MISC, bit 2 tells which)
`else
                cq_r <= (fw & (xq[F_BSEL +: 3] == BSEL_XBUS)) ? xstat(xq[F_SRC +: 4], xq[F_K +: 6])
                      : (fw & (xq[F_SRC +: 4] == IMM_K)) ? {26'd0, xq[F_K +: 6]}
                      : (fw & (xq[F_SRC + 1 +: 3] == IMM_UNDO0 / 2)) ? (xq[F_SRC] ? {{28{uv1[4]}}, uv1[3:0]} : {{28{uv0[4]}}, uv0[3:0]})
                      : constv(fw ? xq[F_SRC +: 4] : pd[28:25], irs);
`endif
                {sh_opb_r, sh_left_r, sh_type_r, sh_cnt_r} <= shctl(fw ? xq[F_SP +: 5] : SP_NONE, xq[F_K +: 6], irs);
                dterm <= dispt(fw ? xq[F_DISP +: 3] : pd[52:50], fw ? mc : mc_d, irs);
            end
            if (ld_disp) begin
                bm   <= pd[49:46]; bm_rf <= (pd[49:46] <= BM_S8);
                need <= pd[38:33];
                `ST(need_s <= pd[38:33];)
                `SC(fp_ne <= 1'b0;)
                ccimm_r <= pd[29]; amisc_r <= 1'b0;
                dabs <= 1'b0;
                eargo <= use_ear | use_earm;
                // A full-format extension word behind the opcode: the built-in step
                // has put the base in MAR and the scaled index in XS, and the flow
                // goes straight to the tree's first table (UA_FTR with the read,
                // UA_FTN without), indexed by base suppress and the displacement size.
                // Otherwise the routine's table: UA_EAR + mc: address only; + 16:
                // with the read; + 32: An updated, no access.
                eaddr <= use_ear ? ((((pre_eak == EAK_RD) | (pre_eak == EAK_RMW)) ? UA_FTR[9:0] : UA_FTN[9:0])
                                    | {7'd0, qw0[7], qw0[5:4]})
                       : {4'd0, (pre_eak == EAK_RD) | (pre_eak == EAK_RMW) | (pre_eak == EAK_WR),
                          ~((pre_eak == EAK_RD) | (pre_eak == EAK_RMW)), mc_d};
            end
            if (ld_flow) begin
                // decode clock: prepare the register addresses and the B mux select
                uw <= uw_n; ph <= 2'd0; av <= 1'b1; first <= 1'b0; auto2 <= 1'b0; ex <= 1'b0; idle <= 1'b0;
                exi <= 1'b0; endq <= 1'b0; opi <= 1'b1; xsew_r <= (xq[F_SP +: 5] == SP_XSEW);
                `ST(opi_s <= 1'b1;)
                frc <= 1'b0;
                bm   <= bmx(xq[F_BSEL +: 3], xq[F_SRC +: 4], xq[F_K +: 6], brd_w, brd_l);
                bm_rf <= (xq[F_BSEL +: 3] == BSEL_RFB) | (xq[F_BSEL +: 3] == BSEL_RFB_S16) | (xq[F_BSEL +: 3] == BSEL_RFB_S8);
                need <= fneed(xq);
                `ST(need_s <= fneed(xq);)
                `SC(fp_ne <= fpw_x;)
                ccimm_r <= (xq[F_BSEL +: 3] == BSEL_IMM) & (xq[F_SRC +: 4] == IMM_CC);
                amisc_r <= (xq[F_BSEL +: 3] == BSEL_XBUS) & (xq[F_SRC +: 4] == XBUS_MISC) & (xq[F_ASEL +: 2] == ASEL_SPC);
                dabs <= (xq[F_DISP +: 3] == DISP_XB); eargo <= 1'b0;
                cons_r <= fcons(xq); kill_r <= 1'b0; w1_exc_r <= 1'b0; w1_alt_r <= 1'b0;
                `ST(kill_s <= 1'b0;)
            end else if (act) begin
                ex <= 1'b0; exi <= 1'b0; endq <= 1'b0;
`ifdef CR68020_FPU
                if (first) isz <= fp_row ? fp_isz : u_sz;
`else
                if (first) isz <= u_sz;
`endif
                // the routine returns to the row's continuation, chosen as the row's
                // first word would have chosen it
`ifdef CR68020_FPU
                // (an FP instruction: to the words for its direction, and for one word or more)
                // (the same block: two entries for FMOVEM, and one for a store that may have to trap)
                if (first & earr) xbase <= `SM(pm_line ? pm_xb :) fp_row ? {UA_FPX[9:3], (fp_cl[2] & fp_cl[1]) ? {1'b1, ew[13], 1'b0} : (ew[15:10] == 6'b011111) ? 3'd5
                                                     : {1'b0, ew[13], ew[13] ? ~ew[15] & fp_ena : (fp_x3 | fp_x2)}} : {ua_c[9:1], ua_c[0] ^ cond_t};
`else
                if (first & earr) xbase <= `SM(pm_line ? pm_xb :) {ua_c[9:1], ua_c[0] ^ cond_t};
`endif
                if (w1_exc) begin
                    av <= 1'b0; first <= 1'b0; earr <= 1'b0;
                    tp <= 1'b0; t0q <= 1'b0;     // the instruction did not execute: no trace
                    exf <= 1'b1;
                end else if (evt_take) begin
                    ph <= 2'd2; av <= 1'b0; first <= 1'b0; earr <= 1'b0; frc <= 1'b1;
                    if (!tp) ilv <= ilv_p;
                    exf <= 1'b1;
                end else if (first & auto2) begin
                    // indexed mode, step 1 done: step 2 runs while the flow word is fetched
                    uw <= uw_n; av <= 1'b1; opi <= 1'b1; first <= 1'b0; bm <= BM_XS; bm_rf <= 1'b0; ccimm_r <= 1'b0; amisc_r <= 1'b0;
                    `ST(opi_s <= 1'b1;)
                    cons_r <= 2'd0; kill_r <= 1'b0; w1_exc_r <= 1'b0; w1_alt_r <= 1'b0;
                    `ST(kill_s <= 1'b0;)
                    need <= 6'b001000;      // MAR changes: the data port must be free
                    `ST(need_s <= 6'b001000;)
                    `SC(fp_ne <= 1'b0;)
                end else if (auto2) begin
                    av <= 1'b0;             // step 2 done before the flow word is ready
                end else if (w_last & ~(dbl & ~cc_q)) begin
                    if (ld_disp) begin
                        uw <= uw_n; first <= 1'b1; av <= 1'b1; opi <= 1'b1; xsew_r <= 1'b0; idle <= 1'b0;
                        `ST(opi_s <= 1'b1;)
                        cons_r <= pd[44:43];
                        kill_r <= ~d_valid | d_priv | d_alt;
                        `ST(kill_s <= ~d_valid | d_priv | d_alt;)
                        ir <= ird; mc <= mc_d; eakr <= pre_eak;
`ifdef CR68020_FPU
                        fp_row <= (irs[15:6] == 10'h3C8); fp_line <= (irs[15:9] == 7'h79);
`endif
                        `SM(pm_line <= (irs[15:6] == 10'h3C0);)
                        brd_w <= (ird[7:0] == 8'h00); brd_l <= (ird[7:0] == 8'hFF); dbf_r <= pd[53];
                        w1_exc_r <= ~d_valid | d_priv; w1_alt_r <= d_alt; w1_priv_r <= d_priv;
                        earr <= use_ear | use_earm; auto2 <= use_idx;
                        // the T bits as they are when the instruction begins
                        tp <= sr_t1 | (sr_t0 & pd[45]); t0q <= sr_t0; exf <= 1'b0;
                        dbg_insn <= 1'b1; dbg_pc <= {spc, 1'b0};
                    end else begin
                        uw <= uw_n; first <= 1'b0; av <= 1'b1; idle <= 1'b1; need <= 6'd0;
                        `ST(need_s <= 6'd0;)
                        `SC(fp_ne <= 1'b0;)
                        cons_r <= 2'd0; kill_r <= 1'b1; w1_exc_r <= 1'b0; w1_alt_r <= 1'b0;
                        `ST(kill_s <= 1'b1;)
                        fin_q <= 1'b1; rdq <= 1'b0; exi <= 1'b1; endq <= 1'b1;
                    end
                end else begin
                    av <= 1'b0;
                end
            end
            // a bit-field instruction: the size of its memory access follows from offset and width
            if (is_bf & ~first) isz <= bf_plan;
`ifdef CR68020_FPU
            // An FP instruction whose command word does not run, or needs no operand: the word that was
            // loaded behind the first one is dropped before its operand clock, and the flow goes on at the
            // trap or at the last word.  (ph 3: the flow ROM reads the new address.)
            if (ph == 2'd3) ph <= 2'd2;
            if (fp_rd) begin
                ua_r <= fp_bad ? UA_EXC[9:0] : fp_dn3 ? UA_FPD : UA_FPW; ph <= 2'd3; frc <= 1'b1; av <= 1'b0; opi <= 1'b0;
                `ST(opi_s <= 1'b0;)
                if (fp_bad) begin tp <= 1'b0; t0q <= 1'b0; exf <= 1'b1; end
            end
`endif
`ifdef CR68030
            // 68030: the same for an MMU instruction: a command word that is not one of the four instructions in a
            // valid form goes to the line F trap, PFLUSHA and PFLUSH without an address to their flow.
`ifndef CR68020_FPU
            if (ph == 2'd3) ph <= 2'd2;
`endif
            if (pm_rd) begin
                ua_r <= pm_bad ? UA_EXC[9:0] : (UA_MMX + 10'd6); ph <= 2'd3; frc <= 1'b1; av <= 1'b0; opi <= 1'b0;
                `ST(opi_s <= 1'b0;)
                if (pm_bad) begin tp <= 1'b0; t0q <= 1'b0; exf <= 1'b1; end
            end
`endif
            // trace and stop state changed by the word in its ALU clock
            // a change of flow with T0 set; a transfer to an odd address ends in the address error,
            // which is part of the instruction: no trace exception follows it
            // (DBcc with an expired counter comes back: that is no change of flow, and only T1 traces it)
            if (redir) begin if (r0[0]) tp <= 1'b0; else if (t0q) tp <= 1'b1; end
            if (run) begin
                if (veck_q) begin stopped <= 1'b0; exf <= 1'b1; if (u_k[5]) begin tp <= 1'b0; t0q <= 1'b0; end end
                if (vectrap_q) exf <= 1'b1;
                if (seti_q) begin stopped <= 1'b0; tp <= 1'b0; t0q <= 1'b0; end
`ifdef CR68020_FPU
                // (F-34: RTE from frame $9 ends a traced FMOVE that took its own exception: the trace exception follows now)
                if (srw_q & u_k[0] & r0[15]) tp <= 1'b1;
`endif
`ifdef CR68030
                // (S7; MMU_SPEC 10.6) RTE of a frame with the trace pending: the trace exception follows RTE, if the SR it
                // loads still has a trace bit
                if (srw_q & rte_v & tpf & (r0[15] | r0[14])) tp <= 1'b1;
`endif
                if (u_sp == SP_STOP) stopped <= 1'b1;
            end
            // A fault is taken where nothing else can happen: a word that waits for
            // the closed port, for the data of a faulted read or for a stream word
            // that could not be fetched (inside an instruction: frame $B), or the
            // idle word (at a boundary: frame $A).
            flt_r <= ~flt_r & (mid_dead | bnd_dead);
            if (~flt_r & (mid_dead | bnd_dead)) fmid <= mid_dead;
            if (flt_r) begin
                av <= 1'b0; ph <= 2'd2; frc <= 1'b1; first <= 1'b0; earr <= 1'b0; auto2 <= 1'b0; idle <= 1'b0;
`ifdef CR68020_FPU
                ex <= 1'b0; exf <= ~fp_abq; tp <= 1'b0; t0q <= 1'b0; stopped <= 1'b0; eargo <= 1'b0;     // (abandoned: still in its own bank)
`else
                ex <= 1'b0; exf <= 1'b1; tp <= 1'b0; t0q <= 1'b0; stopped <= 1'b0; eargo <= 1'b0;
`endif
                exi <= 1'b0; endq <= 1'b0; opi <= 1'b0;
                `ST(opi_s <= 1'b0;)
                w1_exc_r <= 1'b0; w1_alt_r <= 1'b0; kill_r <= 1'b0; fin_q <= 1'b0; rdq <= 1'b0;
                `ST(kill_s <= 1'b0;)
                f_data <= df_p; f_ae <= ~df_p & pc0;
            end
        end
    end
    always @(posedge clk) begin
        if (rst) begin
            ipl_r <= 3'd0; ipl_s <= 3'd0; ilv_p <= 3'd0; irq_p <= 1'b0; nmi_p <= 1'b0;
        end else begin
            // the level must be the same in two samples; level 7 is also an edge
            ipl_r <= ipl;
            if (ipl_r == ipl) begin
                ipl_s <= ipl_r;
                if ((ipl_r == 3'd7) & (ipl_s != 3'd7)) nmi_p <= 1'b1;
            end
            // (not between a transfer to an odd address and its address error)
            irq_p <= irq_n;
            ilv_p <= nmi_p ? 3'd7 : ipl_s;
            if (run & seti_q & (ilv == 3'd7)) nmi_p <= 1'b0;
        end
    end
    // note: when auto2 is set, "first" is true for step 1 only; step 2 runs
    // with ph = 1 and av = 1, and the flow word is taken when it completes.

    // ------------------------------------------------------------------
    // queue, IRD, PC registers
    // ------------------------------------------------------------------
    wire        disp_now = ld_disp;
    wire [1:0]  take = disp_now ? 2'd1 : take_e;
    assign      ird_load = (take != 2'd0) | ~ird_v;
    wire [15:0] lw = (take == 2'd2) ? qw1 : qw0;     // candidates first; 'take' is late
    wire        lv = (take == 2'd2) ? qv1 : qv0;
    // (fdrop: the fetch that was on its way when a guess ended because of a store is answered, and its answer is
    // not taken: it was asked for before the store and may hold the old words.  The fetch that follows is asked for
    // behind the store.)
    reg         fdrop;
`ifdef CR68030
    // (S5) The MMU block answers a guessed fetch whose page it does not know with a bus error and searches no table
    // for it (MMU_SPEC 11.3).  It decides that a clock before its answer.  If the guess has come true in between,
    // the answer is not a fault of the program: it is not taken, and the request stays up and is answered again,
    // as a fetch that is no guess.
    // The same holds when the guess comes true in the very clock of the answer (jxo): the answer is then not
    // recorded as a bad word behind the jump (bbad), which would end all fetching with no redirect left to clear
    // it; the request falls for a clock and comes again as a fetch that is no guess.
    wire        spx = spq & ~(jv | jp);
    assign      i_spec = (PRED != 0) & (jv | jp);
    always @(posedge clk) spq <= (PRED != 0) & (jv | jp) & ~hrst;
`endif
    wire        fraw = freq & farm & `I_ACK;
    wire        facc = fraw & ~fdrop;
    wire        fok  = facc & ~`I_BERR;         // (a pair with a bus error never becomes valid)
    wire [1:0]  fslot = {wsl, 1'b0};
`ifdef CR68030
    // ---- (S6) the stream record (docs/MMU_SPEC.md sections 9.2 and 10.3; docs/ARCH.md section 25)
    // A ring of 16 words holds the words the stream has given, each at the place after the one before it; an
    // instruction's first word goes to a place of the kind of its address (even: the first word of a long word), so
    // that a pair of places is a long word of the program.  Two memories, the even and the odd places: an instruction
    // can take three words in two clocks.  A bus fault frame gets the six pairs from the instruction's first word on
    // and, as its stage images, the two words the queue holds behind the last word taken.  RTE writes the pairs and
    // the images back, and the fetches behind its redirect are answered from the ring (their requests are made as
    // always; data and bus error of the answers are not looked at) for as many words as the frame holds.
    (* ram_style = "distributed" *) reg [15:0] rwe [0:7];
    (* ram_style = "distributed" *) reg [15:0] rwo [0:7];
    integer rwk;
    initial for (rwk = 0; rwk < 8; rwk = rwk + 1) begin rwe[rwk] = 16'd0; rwo[rwk] = 16'd0; end
    reg         rm0, rfb;                               // RTE: a read of a read-modify-write with DF clear; the frame is long
    wire [3:0]  fb0   = wix - nwf;                      // the ring's place of the frame's first word
    // (S7: the frame's long words written from here, and read back by RTE, in the order of `fq`: 1 to 4 values 0 to 3
    // (+$1C, +$20, +$30, +$38), 5 to 10 the six long words of the stream (+$3C to +$50), 11 and 12 values 4 and 5
    // (+$54, +$58), 13 the images)
    wire        fqv   = ((fq != 4'd0) & (fq <= 4'd4)) | (fq == 4'd11) | (fq == 4'd12);
    wire [2:0]  vix   = fq[3] ? {2'b10, fq[2]} : (fq[2:0] - 3'd1);
    wire [2:0]  fpr   = (fq == 4'd13) ? (wix[3:1] + 3'd1) : (fb0[3:1] + (fq[2:0] - 3'd5));   // (13: the images' pair)
    wire [2:0]  rra   = bfm ? fpr : rp;
    // (S7, O-192) the pair is read one clock ahead into a register: a fetch takes two clocks at least and so does a
    // write of the frame, and the place of the pair (`rp`, `fq`) changes only with the answer or the write before, so
    // the register holds the pair of the place when it is used.  The ring's read is then no part of the fetch path.
    reg  [31:0] rpair;
    always @(posedge clk) rpair <= {rwe[rra], rwo[rra]};
    wire [31:0] fdat  = rp_on ? rpair : i_rdata;
    wire        rhalf = rp_on & ~fskip & (rn == 4'd1);  // the pair's second word is not the record's
    wire [3:0]  rused = fskip ? 4'd1 : 4'd2;
    wire        hcq    = ird_v & ~(fmid & smov);         // the queue holds the word behind the last one taken
    wire        bf_k   = run & (u_sp == SP_BF) & (u_bus == BUS_NONE);
    wire        bf_ssw = bf_k & u_k[0];                 // RTE has the status word in `din`,
    wire        bf_ver = bf_k & (u_k == 6'd8);          // ... the long frame's version word,
    wire        bf_rng = bf_k & (u_k == 6'd16);         // ... a long word of the record,
    wire        bf_pc  = bf_k & (u_k == 6'd24);         // ... the PC,
    wire        bf_img = bf_k & (u_k == 6'd32);         // ... the stage images
    wire        rl     = (bf_rng & ~fqv) | bf_img;
    wire [3:0]  widx   = {3'd0, roff} + (rmd ? nwl : 4'd0);                 // the place of the first word behind RTE
    wire [3:0]  wtk    = ld_disp ? wix + {3'd0, wix[0] ^ spc[1]} : wix;     // the place of the word taken now
    always @(posedge clk) begin
        if (hrst) begin
            wix <= 4'd0; nw <= 4'd0; s_n <= 2'd0; rp_on <= 1'b0; rp_arm <= 1'b0; rn <= 4'd0; rte_v <= 1'b0; smov <= 1'b0;
            fq <= 4'd0; rmd <= 1'b0; rm0 <= 1'b0; rfb <= 1'b0; nwl <= 4'd0; pdl <= 2'd0; roff <= 1'b0; lix <= 3'd0;
            rc_q <= 1'b1; rb_q <= 1'b1; fb_q <= 1'b0; rrc <= 1'b1; rrb <= 1'b1; rp <= 3'd0;
        end else begin
            // the write stage: the words taken; at a fault the two words the queue holds, into the pair above the
            // record; in RTE a long word of the frame
            s_a <= rl ? din[31:16] : ird;
            s_b <= rl ? din[15:0]  : qw0;
            s_w <= bf_rng ? {lix, 1'b0} : bf_img ? ({3'd0, roff} + nwl) : flt_r ? {wix[3:1] + 3'd1, 1'b0} : wtk;
            s_n <= (rl | flt_r) ? 2'd2 : take;
            wix <= wtk + {2'd0, take};
            nw  <= ld_disp ? 4'd1 : evt_take ? 4'd0 : nw + {2'd0, take_e};
            if (redir) smov <= 1'b1;
            if (ld_disp | evt_take) smov <= 1'b0;
            // RTE of a bus fault frame
            if (bf_ssw) begin
                rte_v <= 1'b1; rrc <= din[13]; rrb <= din[12]; rm0 <= din[7] & din[6] & ~din[8];
                rmd <= 1'b0; rfb <= 1'b0; nwl <= 4'd0; pdl <= 2'd0; roff <= 1'b0; lix <= 3'd0; fq <= 4'd1;
            end
            if (bf_ver) begin nwl <= din[3:0]; pdl <= din[5:4]; roff <= din[6]; rmd <= rm0; rfb <= 1'b1; end
            if (bf_rng) begin fq <= fq + 4'd1; if (!fqv) lix <= lix + 3'd1; end
            if (run & veck_q) rp_arm <= 1'b0;           // (S7: an exception taken by RTE itself drops the record)
            if (bf_pc & ~rfb) roff <= din[1];           // (a short frame's images are the words at its PC)
            if (bf_img) begin
                wix <= widx; nw <= 4'd0; rp_arm <= 1'b1;
                rn <= (rmd ? 4'd0 : nwl) + (rrc ? 4'd0 : rrb ? 4'd1 : 4'd2);
            end
            if (ld_disp | flt_r) rte_v <= 1'b0;
            // the fault: what the queue holds; the frame's writes count its long words
            if (flt_r) begin
                rc_q <= ~hcq; rb_q <= ~(hcq & rv[1]); fb_q <= fbad & ~(hcq & rv[1]) & (hcq | ~spc[1]);
                fq <= 4'd0; rp_on <= 1'b0; rp_arm <= 1'b0;
            end
            if (bus_go & (u_bus == BUS_WRITE) & (u_dsel == DSEL_RPC) & bfm) fq <= ((fq == 4'd0) & ~`FLONG) ? 4'd13 : fq + 4'd1;
            // the replay
            if (fok & rp_on) begin
                rp <= rp + 3'd1; rn <= (rn <= rused) ? 4'd0 : rn - rused;
                if (rn <= rused) rp_on <= 1'b0;
            end
            if (qclr) begin
                rp_on <= redir & rp_arm & (rn != 4'd0) & (qtg[1] == wix[0]); rp <= wix[3:1]; rp_arm <= 1'b0;
            end
        end
    end
    always @(posedge clk) begin
        if ((s_n != 2'd0) & (~s_w[0] | s_n[1])) rwe[s_w[3:1] + {2'd0, s_w[0]}] <= s_w[0] ? s_b : s_a;
        if ((s_n != 2'd0) & ( s_w[0] | s_n[1])) rwo[s_w[3:1]] <= s_w[0] ? s_a : s_b;
    end
    // ---- (S7) the record's other half (docs/MMU_SPEC.md sections 10.3 to 10.6; docs/ARCH.md section 26)
    // The instruction's data accesses are counted where they start (`na`), and the value of every read goes into a
    // memory of eight long words (`nv` is the next place).  A bus fault frame gets the count, six values, the codes
    // of the instruction's start and, for a register list, the registers still to be moved.  RTE loads them back
    // (`rleft`: accesses to be answered from the record) and the instruction at its PC is run again from its start:
    // while `rleft` lasts a read gets the memory's next value two clocks after it was asked for (the port's
    // `d_hold`, `d_hold2`), a write is not made, and no access goes to the port.  Then it runs as always.
    (* ram_style = "distributed" *) reg [31:0] rval [0:7];
    integer rvk;
    initial for (rvk = 0; rvk < 8; rvk = rvk + 1) rval[rvk] = 32'd0;
    assign      rep    = r_on & ~exf & (rleft != 6'd0);
    wire        bf_dib = bf_k & (u_k == 6'd2);          // RTE has the frame's data input buffer in `din`,
    wire        bf_lst = bf_k & (u_k == 6'd40);         // a flow of a register list from memory: the list begins
    wire        mmn    = sgo & (u_sp == SP_MMNEXT);     // a register of the list
    wire        cnt_on = ~bfm & ~rte_v;
    wire        rec_f  = rec_ok & fmid;                         // the frame is for an instruction that has begun
    wire        lst_f  = lmode & rec_f & f_data & ~d_we;        // the fault is a read of the list
    wire [5:0]  na_t   = na + rleft;
    wire [1:0]  lin_n  = na[1:0] - lb - 2'd1;
    assign      flg_f  = {rec_f ? na_t : 6'd0, nv, lst_f, tpf, rec_f ? cc0 : sr_now[4:0]};
    assign      lin_f  = lst_f ? lin_n : 2'd0;
    assign      lcon   = {rlin, 2'b00} + {2'b00, pdl};
`ifdef CR68020_FPU
    // (FMOVEM has taken the register it is in out of its mask: the frame's mask has it again)
    assign      msk_f  = mm_mask | ((lin & fp_line) ? (16'd1 << ew[9:7]) : 16'd0);
`else
    assign      msk_f  = mm_mask;
`endif
    // (the frame's values are loaded after the data input buffer: the place of the appended value is kept)
    wire        rv_we  = vwq | (bf_rng & fqv & ~(rap & (vix == nv))) | (bf_dib & rap);
    wire [2:0]  rv_wa  = bf_rng ? vix : nv;
    always @(posedge clk) begin
        if (rv_we) rval[rv_wa] <= din;
        rvq <= rval[(bfm & ~rte_v) ? vix : nv];
    end
    always @(posedge clk) begin
        if (hrst) begin
            na <= 6'd0; rleft <= 6'd0; nv <= 3'd0; r_arm <= 1'b0; r_on <= 1'b0; rec_ok <= 1'b0; rrd <= 1'b0; rap <= 1'b0;
            rrm <= 1'b0; lmode <= 1'b0; lin <= 1'b0; lb <= 2'd0; larm <= 1'b0; lfix <= 1'b0; rlin <= 2'd0; evt_tr <= 1'b0;
            tpf <= 1'b0; t4v <= 1'b0; cc0 <= 5'd0; ldq <= 1'b0; vwq <= 1'b0;
        end else begin
            ldq <= ld_disp;
            if (ldq) cc0 <= sr_now[4:0];
            vwq <= dacc & ~d_we & ~dfault & cnt_on;
            if (bus_go & cnt_on) begin na <= na + 6'd1; if (rep) rleft <= rleft - 6'd1; end
            if (vwq | (sub_hit & cnt_on)) nv <= nv + {2'd0, nv != 3'd7};
            // the register lists: a register that is done takes its reads out of the counts
            if (bf_lst) begin lmode <= 1'b1; lb <= na[1:0]; end
            if (mmn) lfix <= 1'b0;
            if (mmn & lmode) begin na <= {4'd0, lb}; nv <= {1'b0, lb}; lin <= 1'b1; end
            if (run & srw_q & rte_v & tpf & (r0[15] | r0[14])) t4v <= 1'b1;
            if (ld_disp) begin
                na <= 6'd0; nv <= 3'd0; lmode <= 1'b0; lin <= 1'b0; t4v <= 1'b0;
                evt_tr <= 1'b0;         // (what an older event left says nothing about this instruction)
                r_on <= r_arm; r_arm <= 1'b0; lfix <= larm; larm <= 1'b0;
                if (!r_arm) rleft <= 6'd0;
            end
            if (evt_take) begin r_arm <= 1'b0; larm <= 1'b0; evt_tr <= tp; end
            if (run & veck_q) begin r_arm <= 1'b0; larm <= 1'b0; end
            // RTE of a bus fault frame
            if (bf_ssw) begin
                rrd <= din[6] & din[8] & ~din[7]; rap <= din[6] & ~din[8] & ~din[7]; rrm <= din[7]; tpf <= 1'b0;
                r_arm <= 1'b0; larm <= 1'b0; rleft <= 6'd0;
            end
            if (bf_ver) begin
                rleft <= (rrm | (din[31:26] == 6'd0)) ? 6'd0 : din[31:26] - {5'd0, rrd};
                nv <= din[25:23]; larm <= din[22] & ~rrm; tpf <= din[21]; cc0 <= din[20:16]; rlin <= din[8:7];
                r_arm <= 1'b1;
            end
            if (flt_r) begin r_arm <= 1'b0; larm <= 1'b0; rec_ok <= ~exf; tpf <= evx & evt_tr; end
        end
    end
`ifndef SYNTHESIS
    // The record's size, counted where it is used (docs/MMU_SPEC.md section 10.4): a frame holds six values, so an
    // instruction that is no register list must not start an access behind seven reads.  Every bench stops here.
    // (An exception's own flow counts on from the instruction before it and is not looked at: it has no record.)
    always @(posedge clk)
        if (!hrst && bus_go && cnt_on && !exf && !lmode && !lfix && !rep && (nv == 3'd7)) begin
            $display("cr68020: an access behind seven recorded reads, the record holds six (pc %h)", ipc);
            $stop;
        end
`endif
`endif

    // ---- (A14b) the branch predictor: table, return stack, the recorded jump (docs/ARCH.md sections 22.4 to 22.8)
    // The table is read with the address of the long word being fetched and its entry registered: a fetch takes
    // two clocks at least, so the entry is there when the long word arrives.  {tag, end, ret, target}.
    // There are two tables, each with half the entries: one for the instructions whose last word is the first
    // word of its long word, one for the second.  So two branches in one long word do not share an entry, and a
    // table of 16 is one level of distributed RAM.
    localparam PL  = PRED_LOG2 - 1;             // log2 of the entries of one table
    localparam PN  = 1 << PL;
    localparam PTG = 15 - PL;                   // tag: address bits 16 down to PL + 2
    (* ram_style = "distributed" *) reg [PTG + 31:0] ptab0 [0:PN - 1];    // {tag, ret, target}
    (* ram_style = "distributed" *) reg [PTG + 31:0] ptab1 [0:PN - 1];
    (* ram_style = "distributed" *) reg [1:0]        pctr0 [0:PN - 1];    // 2, 3: predict
    (* ram_style = "distributed" *) reg [1:0]        pctr1 [0:PN - 1];
    (* ram_style = "distributed" *) reg [31:0]       rstk [0:3];          // return addresses, pushed and popped in execute; bit 31: never guessed
    reg  [1:0]  rsp;
    integer pk;
    initial begin
        for (pk = 0; pk < PN; pk = pk + 1) begin
            ptab0[pk] = {(PTG + 32){1'b0}}; ptab1[pk] = {(PTG + 32){1'b0}}; pctr0[pk] = 2'd0; pctr1[pk] = 2'd0;
        end
        for (pk = 0; pk < 4; pk = pk + 1) rstk[pk] = 32'd0;
    end
    wire [PL-1:0] pix = fpc[2 +: PL];
    wire [PTG + 31:0] pe0 = ptab0[pix];
    wire [PTG + 31:0] pe1 = ptab1[pix];
    wire [1:0]  pn0 = pctr0[pix];
    wire [1:0]  pn1 = pctr1[pix];
    // (the first word's entry goes first, if the stream has that word: fskip belongs to this long word as fpc does)
    wire        ph0 = (pe0[PTG + 31:32] == fpc[16:PL + 2]) & pn0[1] & ~fskip;
    wire        ph1 = (pe1[PTG + 31:32] == fpc[16:PL + 2]) & pn1[1];
    wire [31:0] pes = ph0 ? pe0[31:0] : pe1[31:0];
    reg         ph_hit, pe_end;
    wire [31:0] rstk_t = rstk[rsp];
    // (the ranges without guesses: a redirect into one does not train, a return address in one is marked on the stack,
    // and a long word fetched from one finds no entry: the tag is short, and an entry learnt elsewhere would fit it)
    function pxc(input [15:0] a);
        pxc = ((a & PRED_X0M) == PRED_X0V) | ((a & PRED_X1M) == PRED_X1V);
    endfunction
    reg  [31:1] ptg;
    reg  [1:0]  pn;
    // a hit: from flip-flops, the arriving long word (fok) decides
    wire        hpre = (PRED != 0) & ph_hit & ~nopred & ~dh`SM( & ~rp_on);
    wire        hit  = fok & hpre & ~jv;       // recorded at once
    wire        dhit = fok & hpre & jv;        // behind a recorded jump: kept until that one is passed
    wire        dprom = (PRED != 0) & dh & ~jv; // ... and recorded then, from the same flip-flops (they hold meanwhile)
    wire        k2   = hpre & ~pe_end;         // the long word's second word is not in the predicted stream
    always @(posedge clk) if ((PRED != 0) && !(dh | dhit)) begin
        ph_hit <= (ph0 | ph1) & ~(pes[31] & ~(jv | jp | dh) & rstk_t[31]) & ~pxc(fpc[31:16]);
        pe_end <= ~ph0;
        // (a return takes the stack's top while no other guess is on its way: the stack is then what the program did)
        ptg    <= (pes[31] & ~(jv | jp | dh)) ? rstk_t[30:0] : pes[30:0];
        pn     <= ph0 ? pn0 : pn1;
    end
    // the stream head takes the jump's last word
    // (the slot of the word in IRD is free and may hold the word four places on: where the jump's last word
    // is, IRD or that slot, is kept in jh)
    wire [1:0]  jr = js - sl;
    wire        p1 = (PRED != 0) & jv & ird_v & jh;                        // it is the word in IRD
    wire        p2 = (PRED != 0) & jv & ird_v & ~jh & (jr == 2'd1);        // it is the word behind
    wire        jh_n = jv & lv & (((take == 2'd2) ? qptr1 : qptr) == js);   // the word that goes into IRD is the jump's last
    wire        pass = (p1 & (take != 2'd0)) | (p2 & (take == 2'd2));
    // the redirect of the instruction that took it: the queue stays, the compare follows
    wire        rkeep = (PRED != 0) & redir & jp & ~jc`SM( & ~rp_arm);
    // The compare is made in the redirect's own clock, so that the head becomes valid a clock earlier, but not on
    // the ALU's result, which is the end of the adder's carry chain: "A + B + carry = K" is true when every bit's
    // carry in, as A, B and K ask for it, is the carry the bit below gives; that needs no carry chain.  A word that
    // passes B (a return) is the same with A zero.  Any other function is taken as a wrong guess.
    wire        jsum  = ~u_fn[2];
    wire [31:0] jka   = opa & {32{jsum}};
    wire [31:0] jkk   = {jTp, 1'b0};
    wire [31:0] jku   = jka ^ opbx ^ jkk;                               // the carry in each bit needs
    wire [31:0] jkw   = (jka & opbx) | ((jka | opbx) & ~jkk);           // the carry out each bit gives then
    wire        jkf   = jsum | ((u_fn[1:0] == 2'd3) & ~ccimm_r);
    wire        jeq   = (jku == {jkw[30:0], cin & jsum}) & jkf;
    // What memory holds at a guessed target may change between the fetch there and the jump (22.7).  Without a guess
    // the target is fetched after the jump, and so after every store, RESET or change of mode in front of the jump;
    // with one, its words may be in the queue already.  So while a jump is recorded or passed, each of these makes
    // the guess wrong, and the refill fetches the words again:
    //   - a write on the data port, in every clock it is there (PRED_WCMP 0).  The write may be into the words
    //     themselves, or to a register that changes what the addresses hold: the core cannot tell;
    //   - the RESET instruction's output (it changes the memory map on an Amiga);
    //   - a change of the supervisor bit, which is part of every fetch's address;
    //   - a redirect by exception processing (never a right guess).
    // With PRED_WCMP 1 only a write that can touch the fetched words counts: at a target T they are at most the long
    // words T, T + 4 and T + 8, and a write may begin three bytes below its last byte, so with 16-byte blocks it is
    // the target's block, the one below and the one above (address bits PWB + 3 to 4 are compared: more stores than
    // necessary make a guess wrong, never fewer).  That is right only where no write changes the memory map.
    // (The memory system's part, docs/INTERFACE.md: a fetch asked for after the clock in which a write was asked for
    // gets the new contents.  So only fetches made before the write matter, and those were made for a jump that is
    // recorded or passed while the write is on the port.)
    localparam  PWB = 20;
    wire        wlive = d_req & d_we;
    reg  [PWB-1:0] jTm, jT1, jTpm, jTp1;
    reg         wst;                                       // the guesses in the queue are void
    reg         srs_q;
    wire [PWB-1:0] wb = mar[PWB + 3:4];
    wire        wm_v  = (PRED_WCMP == 0) | (wb == jT[PWB + 3:4])  | (wb == jTm)  | (wb == jT1);
    wire        wm_p  = (PRED_WCMP == 0) | (wb == jTp[PWB + 3:4]) | (wb == jTpm) | (wb == jTp1);
    wire        wnow  = (PRED != 0) & ((wlive & ((jv & wm_v) | (jp & wm_p))) | ((jv | jp) & (reset_out | (sr_s ^ srs_q))));
    wire        jxo   = rkeep & jeq & ~bbad & ~wst & ~wnow & ~exf;  // the guess was right: the head becomes valid
    reg         jx_q;                                      // ... one clock ago
    // a wrong guess (22.6): the instruction ends without a redirect; it wants another stream word; the compare fails;
    // before the jump is passed, the head is its last word and the word behind it is asked for (in an operand clock,
    // or by the dispatch of an indexed mode)
    wire        pfl_t1 = jp & ~jc & endq;          // (jp stays through the clock of a compare that failed)
    wire        pfl_t2 = jp & ~jc & opi & ~kill & (need[0] | need[1]);
    wire        pfl_t3 = p1 & ((opi & ~kill & need[1]) | (av & idle & pdv & pd[12] & ~rv[1]));
    wire        pfl_n  = (PRED != 0) & ~redir & ~pflush & (pfl_t1 | pfl_t2 | pfl_t3 | jc);
    wire        qclr  = (redir & ~rkeep) | pflush;         // the queue is emptied and filled from an address
    wire [31:0] qtg   = redir ? r0 : {spc, pc0};
    // training, in the clock after a redirect, from flip-flops: the return address latch is the address behind the
    // instruction, the stream pointer the target.  Exception processing and RTE are not predicted.
    reg         trw_r, rs_push, rs_pop, tr_ret;
    wire        trw = trw_r & ~pxc(spc[31:16]);
    wire [16:1] lwa = rpc[16:1] - 16'd1;                   // the instruction's last word
    wire        is_ret = (ir == 16'h4E75) | (ir == 16'h4E74) | (ir == 16'h4E77);
    wire        cw_t = pfl_t1 | pfl_t2;                    // (a passed jump: its counter goes down)
    wire        cw_c = jc | jx_q;                          // (the compare: down or up)
    wire        cw   = trw | cw_c | cw_t | pfl_t3;
    wire [PRED_LOG2-1:0] cwa = trw ? {lwa[2 +: PL], lwa[1]} : (cw_c | cw_t) ? jip : ji;
    wire [1:0]  cwd = trw ? 2'd2 : jx_q ? 2'd3 : (cw_c | cw_t) ? jnp - 2'd1 : jn - 2'd1;
    // The next valid bits are prepared for each possible 'take' (which is
    // late) and chosen by it: the slot that goes into IRD and a skipped slot
    // are cleared, the bits are turned to the new stream pointer, and a pair
    // that arrives from the instruction port is set.
    function [3:0] rotr(input [3:0] v, input [1:0] n);     // result[i] = v[i + n]
        rotr = (n == 2'd0) ? v : (n == 2'd1) ? {v[0], v[3:1]} : (n == 2'd2) ? {v[1:0], v[3:2]} : {v[2:0], v[3]};
    endfunction
    wire        fokv = fok & ~jv;                    // a pair of the visible stream arrives
    function [3:0] rvnext(input [3:0] v, input [1:0] t, input [1:0] e);
        reg [3:0] x;
        begin
            x = rotr(v, t);
            if (fokv) begin x[e] = ~fskip; x[e + 2'd1] = ~k2`SM( & ~rhalf); end
            rvnext = x;
        end
    endfunction
    wire [1:0] frel = fslot - sl;                    // the fetched pair, relative to the stream head's slot
    // (behind a passed jump the head stays in its slot until the guess has come true)
    wire [3:0] rv_t0 = rvnext(rv & {3'b111, ird_v | (jp & ~jxo)}, 2'd0, frel);
    wire [3:0] rv_t1 = rvnext(rv & 4'b1101, 2'd1, frel - 2'd1);
    wire [3:0] rv_t2 = rvnext(rv & 4'b1001, 2'd2, frel - 2'd2);
    wire [1:0] nrel = {wsl ^ `FOKA, 1'b0} - sl;        // pair the next fetch would fill
    // the words behind the recorded jump: relative to their first slot
    wire [1:0] brel  = fslot - bs;
    wire [1:0] nrelb = {wsl ^ `FOKA, 1'b0} - bs;
`ifdef CR68030
    // (S8, O-204) The fetch request of the next clock, from flip-flops alone, for each answer of this clock.  Until
    // S8 the answer went through six levels of logic into `freq` (the accept, the bus error, which pair is next,
    // that pair's valid bits), and with the block's registered words about the answer (`i_ok`, `i_flt`) that was the
    // path that missed 11.75 ns in one placement of eight.  The values are those of the 68020's one equation:
    //   fq_n  no answer is taken in this clock: the pair asked for must (still) be free;
    //   fq_k  a good answer is taken: the next pair must be free (the same pair again when the record ends with the
    //         long word's first word, `rhalf`), and a hit of the jump memory that waits holds the fetch;
    //   fq_e  an answer with a bus error is taken: no request, but for a guess that has come true (`spx`).
    // An answer the record replaces (`rp_on`) is never a bus error, and an answer is taken only by a request in
    // its second clock that is not to be dropped (`fq_p`): both are folded into the three, so that nothing but the
    // port's own signals stands between them and the flip-flop.
    wire [1:0] nrl0  = {wsl, 1'b0} - sl,  nrl1  = {~wsl, 1'b0} - sl;
    wire [1:0] nrb0  = {wsl, 1'b0} - bs,  nrb1  = {~wsl, 1'b0} - bs;
    wire       fq_c  = fen & ~fbad & ~bbad & ~dh;
    wire       fq_f0 = ~rv[nrl0] & ~rv[nrl0 + 2'd1] & ~bv[nrb0] & ~bv[nrb0 + 2'd1];
    wire       fq_f1 = ~rv[nrl1] & ~rv[nrl1 + 2'd1] & ~bv[nrb1] & ~bv[nrb1 + 2'd1];
    wire       fq_p  = freq & farm & ~fdrop;
    wire       fq_kk = fq_c & (rhalf ? fq_f0 : fq_f1) & ~(hpre & jv);
    (* keep *) wire fq_n = fq_c & fq_f0;
    (* keep *) wire fq_k = fq_p ? fq_kk : fq_n;
    (* keep *) wire fq_e = fq_p ? (rp_on ? fq_kk : (fq_c & fq_f0 & spx)) : fq_n;
    wire       fq_nx = ((i_ack & i_ok) | i_flt) ? (((i_berr & i_ok) | i_flt) ? fq_e : fq_k) : fq_n;
`ifndef SYNTHESIS
    // (in simulation only: every bench stops in the clock in which the value is not that of the 68020's equation)
    wire       fq_20 = fen & ~fbad & ~(facc & `I_BERR & ~spx) & ~rv[nrel] & ~rv[nrel + 2'd1]
                       & ~bbad & ~bv[nrelb] & ~bv[nrelb + 2'd1] & ~dh & ~(hpre & jv & fok);
    always @(posedge clk)
        if (!hrst && (fq_nx !== fq_20)) begin
            $display("cr68020: the fetch request as prepared (%b) is not the equation's (%b) (pc %h)", fq_nx, fq_20, ipc);
            $stop;
        end
`endif
`endif
    reg  [3:0] bv_n;
    always @* begin
        bv_n = bv;
        if (fok & jv) begin bv_n[brel] = ~fskip; bv_n[brel + 2'd1] = ~k2; end
    end
    // (passing the jump: the slot pointer goes to the first word behind it, and those words' bits are the queue's)
    wire [3:0] rv_s1 = p1 ? bv_n : rv_t1;
    wire [3:0] rv_s2 = (p1 | p2) ? bv_n : rv_t2;
    wire [1:0] sl_s1 = p1 ? bs : sl + 2'd1;
    wire [1:0] sl_s2 = (p1 | p2) ? bs : sl + 2'd2;
    wire [1:0] sl_n  = (take == 2'd2) ? sl_s2 : (take == 2'd1) ? sl_s1 : sl;
    always @(posedge clk) if (PRED != 0) begin
        if (hrst) begin
            jv <= 1'b0; jp <= 1'b0; jc <= 1'b0; jh <= 1'b0; dh <= 1'b0; bbad <= 1'b0; nopred <= 1'b0; pflush <= 1'b0; bv <= 4'd0;
            wst <= 1'b0;
            trw_r <= 1'b0; rs_push <= 1'b0; rs_pop <= 1'b0; tr_ret <= 1'b0; rsp <= 2'd0; jx_q <= 1'b0;
        end else begin
            pflush <= pfl_n;
            jc <= rkeep & ~jxo; jx_q <= jxo; srs_q <= sr_s;
            trw_r <= redir & ~rkeep & ~exf & (ir != 16'h4E73);
            tr_ret <= is_ret;
            rs_push <= redir & ~exf & ((ir[15:8] == 8'h61) | (ir[15:6] == 10'b0100_1110_10));
            rs_pop  <= redir & ~exf & is_ret;
            if (rs_push) begin rstk[rsp + 2'd1] <= {pxc(rpc[31:16]), rpc}; rsp <= rsp + 2'd1; end
            else if (rs_pop) rsp <= rsp - 2'd1;
            if (trw & ~pc0 & ~lwa[1]) ptab0[lwa[2 +: PL]] <= {lwa[16:PL + 2], tr_ret, spc};
            if (trw & ~pc0 &  lwa[1]) ptab1[lwa[2 +: PL]] <= {lwa[16:PL + 2], tr_ret, spc};
            if (cw & ~(trw & pc0) & ~cwa[0]) pctr0[cwa[PRED_LOG2-1:1]] <= cwd;
            if (cw & ~(trw & pc0) &  cwa[0]) pctr1[cwa[PRED_LOG2-1:1]] <= cwd;
            if (qclr) begin
                jv <= 1'b0; jp <= 1'b0; jh <= 1'b0; dh <= 1'b0; bbad <= 1'b0; bv <= 4'd0; wst <= 1'b0;
                nopred <= pflush & ~redir & nopred;         // (set with pflush where it is needed, see below)
            end else begin
                if (fok) nopred <= 1'b0;
                if (facc & `I_BERR & (jv | jp)`SM( & ~jxo)) bbad <= 1'b1;
                if (hit | dprom) begin
                    jv <= 1'b1; js <= {wsl, pe_end}; bs <= {~wsl, ptg[1]}; jT <= ptg; ji <= {pix, pe_end}; jn <= pn; dh <= 1'b0;
                    jTm <= ptg[PWB + 3:4] - 1'b1; jT1 <= ptg[PWB + 3:4] + 1'b1;
                end
                if (dhit) dh <= 1'b1;
                bv <= pass ? 4'd0 : bv_n;
                if (ird_load) jh <= jh_n;
                if (pass) begin jp <= 1'b1; jv <= 1'b0; jh <= 1'b0; jTp <= jT; jip <= ji; jnp <= jn; jTpm <= jTm; jTp1 <= jT1; end
                if (wnow) wst <= 1'b1;
                if (jc | jxo) jp <= 1'b0;
                // (a refill inside an instruction: its first long word is taken as it is, so that the same
                // wrong guess is not made again and the instruction gets its words)
                if (pfl_n & (pfl_t2 | pfl_t3)) nopred <= 1'b1;
            end
        end
    end else begin
        jv <= 1'b0; jp <= 1'b0; jc <= 1'b0; jh <= 1'b0; dh <= 1'b0; bbad <= 1'b0; nopred <= 1'b0; pflush <= 1'b0; bv <= 4'd0;
        wst <= 1'b0;
    end
    always @(posedge clk) disp_q <= disp_now & ~hrst;
`ifdef CR68030
    // (X1; MMU_SPEC 10.3) No interrupt is taken between RTE of a bus fault frame and the instruction that RTE returns
    // to: the frame's work (the record, the stage images, a completed access) belongs to that instruction, and the
    // chip, which continues the instruction, looks at interrupts only where an instruction ends.  A handler that asks
    // for an interrupt before its RTE (MuForce does, for its report) would otherwise meet the same fault without end.
    // The hold ends when that instruction is dispatched, when a fault or a trace exception is taken in its place.
    reg         rhold;
    always @(posedge clk) rhold <= ~hrst & (bf_ssw | (rhold & ~ld_disp & ~flt_r & ~evt_take));
    wire        irq_n = ((ipl_s > sr_i) | nmi_p) & ~pc0 & ~(redir & r0[0]) & ~rhold;   // irq_p in the next clock
`else
    wire        irq_n = ((ipl_s > sr_i) | nmi_p) & ~pc0 & ~(redir & r0[0]);     // irq_p in the next clock
`endif
    // (A14b: the head behind a passed jump counts from the clock in which the guess comes true; it has been in IRD
    // and through the early decode since, as a word that is not valid)
    // (... if it has: ibh says that IRD was loaded from the head's slot a clock ago.  Otherwise it is valid one clock later.)
    reg         ibh;
    always @(posedge clk) ibh <= (PRED != 0) & jp & rv[0];
    wire        ivn   = (ird_v & ~ird_load) | (jxo & rv[0] & ibh);
    wire        dok_n = ivn & (~pdw | rok) & ~((pdw ? idx_n : pd[12]) & ~rv[1]) & ~df_p & ~(dacc & dfault) & ~pfl_n;
    always @(posedge clk) dgo <= ~hrst & (~redir | jxo) & ~pflush & dok_n & ~irq_n;
    always @(posedge clk) begin
        if (hrst) begin
            rv <= 4'd0; ird_v <= 1'b0; freq <= 1'b0; farm <= 1'b0; fskip <= 1'b0; fen <= 1'b0; fdrop <= 1'b0;
            spc <= 31'd0; spn <= 2'b11; fpc <= 30'd0; ipc <= 31'd0; rpc <= 31'd0; ird <= 16'd0; pd <= 55'd0; pc0 <= 1'b0; pdv <= 1'b0;
            dok <= 1'b0; fbad <= 1'b0; istarve <= 1'b0; ipc0 <= 1'b0; evx <= 1'b0; aej <= 1'b0; pdw <= 1'b1; pfa <= 2'd0; pfb <= 2'd0;
            sl_r <= 2'd0; wsl_r <= 1'b0;
        end else if (qclr) begin
            if (redir) begin
                aej <= r0[0] & ~exf;
                rpc <= spc;             // the stream words were taken in the operand clock
            end
            // (S7) the address error of an odd target can arrive in the clock of a wrong guess's flush (the jump
            // went past a remembered entry of its own, `rkeep`): its flow makes bus cycles too.  Without this
            // line the flag stays up to the vector's jump and the frame is not written.  It was the 68030's
            // alone until 26 December 2026; since then the 68020 has it too (question O-205).
            if (flt_r) aej <= 1'b0;
            spc <= qtg[31:1]; spn <= ~qtg[2:1]; fpc <= qtg[31:2]; fskip <= qtg[1]; pc0 <= qtg[0];
            sl_r <= qtg[2:1]; wsl_r <= qtg[2];
            rv <= 4'd0; ird_v <= 1'b0; freq <= ~qtg[0]; farm <= 1'b0; fen <= ~qtg[0];
            fdrop <= (PRED != 0) & (wst | wnow) & freq & ~fraw & ~qtg[0];
            dok <= 1'b0; fbad <= 1'b0; istarve <= 1'b0; pdw <= 1'b1; pfa <= 2'd0; pfb <= pfa;
        end else begin
            pfa <= {fok & wsl, fok & ~wsl}; pfb <= pfa;
            if (facc & `I_BERR & ~((PRED != 0) & (jv | jp))`SM( & ~spx)) fbad <= 1'b1;
            if (fok) begin
                if (!wsl) begin q0 <= `FDAT[31:16]; q1 <= `FDAT[15:0]; end
                else      begin q2 <= `FDAT[31:16]; q3 <= `FDAT[15:0]; end
                // (a hit: the fetch goes on at the target.  A hit that waits leaves the fetch where it is.)
                if (!(hpre & jv)) begin
                    fpc <= (hpre ? ptg[31:2] : fpc + 30'd1); fskip <= hpre & ptg[1];
                    wsl_r <= ~wsl_r;
                end
`ifdef CR68030
                // (S6) the record ends with this long word's first word: the second is fetched, as after a jump
                // to it.  That fetch is asked for only when both slots of the pair are free (freq, below), so the
                // first word has left the queue by then and its slot may be written again.
                if (rhalf) begin fpc <= fpc; fskip <= 1'b1; wsl_r <= wsl_r; end
`endif
            end
            if (dprom) begin fpc <= ptg[31:2]; fskip <= ptg[1]; wsl_r <= ~wsl_r; end
            // (the valid bits of that pair can only be cleared in this clock, so the
            // registered bits are a safe, slightly late, view)
`ifdef CR68030
            // (S8, O-204) the same value as the 68020's text below, with the answer last: what the request will be
            // is prepared from flip-flops for each of the three things the port can say in this clock (`fq_n`,
            // `fq_k`, `fq_e`), and the port's four signals only choose among them.
            freq <= fq_nx;
`else
            freq <= fen & ~fbad & ~(facc & `I_BERR`SM( & ~spx)) & ~rv[nrel] & ~rv[nrel + 2'd1]
                    & ~bbad & ~bv[nrelb] & ~bv[nrelb + 2'd1] & ~dh & ~(hpre & jv & fok);
`endif
            farm <= freq & ~fraw;
            if (fraw) fdrop <= 1'b0;
            rv <= (take == 2'd2) ? rv_s2 : (take == 2'd1) ? rv_s1 : rv_t0;
            if (ird_load) begin ird <= lw; ird_v <= lv & (~jp | jxo); end
            // the early decode of the word in IRD is ready one clock after the word
            pdw <= ird_load | (pdw & ~rok);
            if (pdw & rok) pd <= pd_n;
            if (pdw & rok) pvc <= pvc_n;
            pdv <= ivn & (~pdw | rok);
            dok <= dok_n;
            // (only after a fetch fault, where a clock does not matter: from the registered decode)
            istarve <= fbad & ((~ird_v & ~rv[0]) | (ird_v & ~ird_load & pdv & pd[12] & ~rv[1]));
`ifdef CR68020_FPU
            spc <= (spc_p2 & {31{take == 2'd2}}) | (spc_p1 & {31{take == 2'd1}}) | (spc & {31{(take != 2'd2) & (take != 2'd1)}});
`else
            spc <= (take == 2'd2) ? spc_p2 : (take == 2'd1) ? spc_p1 : spc;
`endif
            // (A10) ... as a sum without a clock enable: `take` is late, and its enable was the longest path
            if (PRED != 0) begin spn <= ~sl_n; sl_r <= sl_n; end
            else spn <= {spn[2] ^ take[1] ^ (take[0] & ~spn[1]), spn[1] ^ take[0]};
            // (A14b) the redirect behind a passed jump: the stream pointer and the return address as always
            if (rkeep) begin aej <= r0[0] & ~exf; rpc <= spc; spc <= r0[31:1]; pc0 <= r0[0]; end
            // (an exception between instructions, and a fault at a boundary, belong to the next one;
            // a stopped processor stays with its STOP)
            // (a JMP with an indexed mode stacks the address two words further: the 68020's prefetch
            // has gone on by then.  The data has the brief format only; the full format is taken to do the same.)
            if (disp_q) ipn <= ((ir[15:6] == 10'b0100_1110_11) & ((mc == 4'd6) | (mc == 4'd10))) ? spc_p2 : spc;
            if (flt_r) aej <= 1'b0;
            // The address error of an odd target stacks what the 68020 stacks (WinUAE's cputest data):
            // the odd target for JSR and DBcc, the instruction's address plus 2 for JMP and RTR, the
            // instruction's address for the other transfers (Bcc, BSR, RTS, RTD, RTE), and for an odd
            // exception vector the vector offset (four times the vector number, without VBR).
            if (flt_r & ~df_p & pc0) begin
                if (exf) begin ipc <= {22'd0, vec, 1'b0}; ipc0 <= 1'b0; end
                else if (ae_tgt) begin ipc <= spc; ipc0 <= pc0; end
                else if (ae_p2) ipc <= ipn;
            end else
            if (disp_now | (flt_r & ((~fmid & ~stopped) | `EVXI))) begin ipc <= spc; ipc0 <= pc0; end
            if (disp_now) evx <= 1'b0; else if (evt_take) evx <= 1'b1;
        end
    end
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && (PRED != 0)) begin
        if (jp && (take != 2'd0)) $display("CHECK pred: a word taken behind a passed jump");
        if (jp && ird_v) $display("CHECK pred: the head is valid behind a passed jump");
        if (p1 && rv[1]) $display("CHECK pred: a word is visible behind the jump");
        if (!jv && (bv != 4'd0)) $display("CHECK pred: hidden words without a jump");
        if (fok && dh) $display("CHECK pred: a fetch behind a waiting hit");
        if (rkeep && (jeq !== (jkf && (r0 == jkk)))) $display("CHECK pred: the compare without carries");
    end
`endif
`ifdef CR_PSTAT
    // (simulation only: what the predictor does, one line an event, for the tests' coverage)
    always @(posedge clk) if (!rst && (PRED != 0)) begin
        if (jxo) $display("PSTAT right%s", (rv[0] & ibh) ? "" : " late");
        if (pfl_n & pfl_t1) $display("PSTAT not-taken");
        if (pfl_n & pfl_t2) $display("PSTAT longer");
        if (pfl_n & pfl_t3) $display("PSTAT head%s", (opi & ~kill & need[1]) ? "" : " indexed");
        if (pfl_n & jc) $display("PSTAT target%s%s", bbad ? " bus-error" : "", wst ? " void" : "");
        if (redir & ~rkeep & (jv | dh)) $display("PSTAT dropped");
        if (dhit) $display("PSTAT second");
        if (trw & ~pc0) $display("PSTAT learned%s", tr_ret ? " return" : "");
        if (facc & `I_BERR & (jv | jp)) $display("PSTAT bus-error");
    end
`endif

    // ------------------------------------------------------------------
    // register file write, result registers, flags
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (run & u_we & we_h) begin rfa_h[wa_i] <= r0[31:16]; rfb_h[wa_i] <= r0[31:16]; end
        if (run & u_we & we_m) begin rfa_m[wa_i] <= r0[15:8];  rfb_m[wa_i] <= r0[15:8];  end
        if (run & u_we)        begin rfa_l[wa_i] <= r0[7:0];   rfb_l[wa_i] <= r0[7:0];   rfc_l[wa_i] <= r0[5:0]; end
    end

    // Undo log: an address register changed by a small constant (the (An)+ and -(An) steps, pops)
    // is put back when the instruction is abandoned for a fault and run again after RTE.
    // (A5b: all but the size of the step is decoded in the operand clock)
    wire ulk_s = u_we & (u_bsel == BSEL_IMM) & ((u_src == IMM_SIZE) | (u_src == IMM_K)) & (u_asel == ASEL_RFA)
              & ~u_fn[2] & (ra_i == wa_i) & (wa_i[4:3] != 2'b00) & (wa_i[4:2] != 3'b101);
    reg  ulk_q;
    always @(posedge clk) ulk_q <= ulk_s;
    wire ulog = run & ulk_q & (opb[5:4] == {2{u_binv}});
    always @(posedge clk) begin
        if (hrst | ld_disp | evt_take | (flt_r & ~fmid)) begin ul0 <= 10'd0; ul1 <= 10'd0; end
        else if (ulog) begin ul1 <= ul0; ul0 <= {wa_i, u_binv, opb[3:0] ^ {4{u_binv}}}; end
    end
    // (A5b) decoded in the operand clock, like szq: the flag class and the special functions
    reg  nz_q, nzd_q, nzs_q, zsd_q;
    reg  f_ar_q, f_sub_q, f_arx_q, f_vz_q, f_cz_q, f_sh_q, f_mul_q, f_dvo_q, f_bcd_q, f_rox_q, f_ccr_q, f_bit_q;
    reg  veck_q, vectrap_q, seti_q, sets_q, srw_q, clrm_q, ctlw_q;
    always @(posedge clk) begin
        nz_q  <= fl_nz;
        nzd_q <= (u_fl == FL_LOGICD);
        zsd_q <= (u_dsel == DSEL_RFB);
        nzs_q <= (u_fl == FL_ADDX) | (u_fl == FL_SUBX) | (u_fl == FL_BCD) | (u_fl == FL_ZS);
        f_ar_q  <= (u_fl == FL_ADD) | (u_fl == FL_ADDX) | (u_fl == FL_SUB) | (u_fl == FL_SUBX) | (u_fl == FL_CMP);
        f_sub_q <= (u_fl == FL_SUB) | (u_fl == FL_SUBX) | (u_fl == FL_CMP);
        f_arx_q <= (u_fl == FL_ADD) | (u_fl == FL_ADDX) | (u_fl == FL_SUB) | (u_fl == FL_SUBX);
        f_vz_q  <= (u_fl == FL_LOGIC) | (u_fl == FL_LOGICD) | (u_fl == FL_BCD) | (u_fl == FL_ROX);
        f_cz_q  <= (u_fl == FL_LOGIC) | (u_fl == FL_LOGICD) | (u_fl == FL_MUL) | (u_fl == FL_DIVOV);
        f_sh_q  <= (u_fl == FL_SHIFT); f_mul_q <= (u_fl == FL_MUL); f_dvo_q <= (u_fl == FL_DIVOV); f_bcd_q <= (u_fl == FL_BCD);
        f_rox_q <= (u_fl == FL_ROX); f_ccr_q <= (u_fl == FL_CCRW) | (u_sp == SP_SRW); f_bit_q <= (u_fl == FL_BITZ);
        veck_q <= (u_sp == SP_VECK); vectrap_q <= (u_sp == SP_VECTRAP); seti_q <= (u_sp == SP_SETI);
        sets_q <= (u_sp == SP_SETS); srw_q <= (u_sp == SP_SRW); clrm_q <= (u_sp == SP_CLRM); ctlw_q <= (u_sp == SP_CTLW);
    end
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && run) begin
        if ({nz_q, nzd_q} !== {fl_nz, (u_fl == FL_LOGICD)} || zsd_q !== (u_dsel == DSEL_RFB)) $display("CHECK nz_q");
        if ({veck_q, vectrap_q, seti_q, sets_q, srw_q, clrm_q, ctlw_q, ulk_q} !== {u_sp == SP_VECK, u_sp == SP_VECTRAP, u_sp == SP_SETI,
              u_sp == SP_SETS, u_sp == SP_SRW, u_sp == SP_CLRM, u_sp == SP_CTLW, ulk_s}) $display("CHECK sp_q");
    end
`endif
    wire fl_nz = (u_fl == FL_LOGIC) | (u_fl == FL_ADD) | (u_fl == FL_SUB) | (u_fl == FL_CMP)
               | (u_fl == FL_ADDX) | (u_fl == FL_SUBX) | (u_fl == FL_LOGICD) | (u_fl == FL_SHIFT)
               | (u_fl == FL_MUL) | (u_fl == FL_BCD) | (u_fl == FL_ROX) | (u_fl == FL_ZS);
    wire sh_c, sh_v, sh_cvalid;
    wire mul_v;
    always @(posedge clk) begin
        if (rst) begin
            sr_t1 <= 1'b0; sr_t0 <= 1'b0; sr_s <= 1'b1; sr_u <= 1'b0; sr_m <= 1'b0; sr_i <= 3'd7;
            cc_x <= 1'b0; cc_n <= 1'b0; cc_z <= 1'b0; cc_v <= 1'b0; cc_c <= 1'b0;
            zn_pend <= 1'b0; zn_dout <= 1'b0; zn_sticky <= 1'b0; zn_sz <= 2'd2;
            vec <= 8'd0; sfc <= 3'd0; dfc <= 3'd0; cacr <= 2'd0; srsh_v <= 1'b0;
            cache_clr <= 1'b0; cache_clre <= 1'b0; cache_wr <= 1'b0;
            `SM(cacr_x <= 5'd0; cache_dclr <= 1'b0; cache_dclre <= 1'b0;)
        end else begin
            cache_clr <= 1'b0; cache_clre <= 1'b0; cache_wr <= 1'b0;
            `SM(cache_dclr <= 1'b0; cache_dclre <= 1'b0;)
            // exception processing that is abandoned for a bus error leaves the SR as it found it
            if (ld_disp | flt_r) srsh_v <= 1'b0;
            else if (run & (sets_q | seti_q) & ~srsh_v) begin
                srsh_v <= 1'b1; sr_sh <= {sr_t1, sr_t0, sr_s, sr_m, sr_i};
            end
            // (not for the address error of an odd vector: that exception's processing is complete,
            // and the frame of the address error holds the SR it left, as on the 68020)
            if (flt_r & srsh_v & (fmid | evx) & (df_p | ~pc0)) begin {sr_t1, sr_t0, sr_s, sr_m, sr_i} <= sr_sh; sr_u <= ~sr_sh[4]; end
            if (zn_pend) begin cc_n <= n_now; cc_z <= z_now; end
            zn_pend <= 1'b0;
`ifdef CR68020_FPU
            if (w1_exc & act) vec <= w1_priv ? 8'd8 : 8'd4;
            if (fp_rd & fp_bad) vec <= fp_vec;
`else
            if (w1_exc & act) vec <= w1_priv ? 8'd8 : 8'd4;
`endif
            `SM(if (pm_rd & pm_bad) vec <= 8'd11;)
            if (flt_r) vec <= (~df_p & pc0) ? 8'd3 : 8'd2;
            if (run) begin
                r <= res;
                if (nz_q) begin
                    zn_pend <= 1'b1; zn_sz <= szq; zn_dout <= nzd_q; zb <= zb_n;
                    zn_sticky <= nzs_q;
                end
                // (A5b: by registered decodes; one class at most.  The sources that come out of the
                // adder are the latest and stand last, nearest to the flip-flops.)
                if (f_vz_q)  cc_v <= 1'b0;                       // logic, BCD, rotate through X
                if (f_cz_q)  cc_c <= 1'b0;                       // logic, multiply, divide overflow
                if (f_sh_q)  begin cc_v <= sh_v; cc_c <= sh_c; if (sh_cvalid) cc_x <= sh_c; end
                if (f_mul_q) cc_v <= mul_v;
                if (f_dvo_q) cc_v <= 1'b1;
                if (f_bcd_q) begin cc_c <= bcd_c; cc_x <= bcd_c; end
                if (f_rox_q) begin cc_c <= rox_x; cc_x <= rox_x; end
                if (f_bit_q) cc_z <= ~|(opa & (opb ^ {32{u_binv}}));     // (the mask as it was)
                // (a write to the CCR, alone or as the low byte of SR)
                if (f_ccr_q) begin cc_x <= r0[4]; cc_n <= r0[3]; cc_z <= r0[2]; cc_v <= r0[1]; cc_c <= r0[0]; end
                if (f_ar_q)  begin cc_v <= v_out; cc_c <= c_out ^ f_sub_q; end
                if (f_arx_q) cc_x <= c_out ^ f_sub_q;
`ifdef CR68030
                // (S7; MMU_SPEC 10.3) RTE of a long frame: the instruction that is run again gets the codes it began with
                // (not after a read-modify-write cycle marked as done: the stacked codes stay)
                if (srw_q & rte_v & rfb & ~rmd) begin cc_x <= cc0[4]; cc_n <= cc0[3]; cc_z <= cc0[2]; cc_v <= cc0[1]; cc_c <= cc0[0]; end
`endif
                // (one of these at most)
                if (srw_q) begin
                    sr_t1 <= r0[15]; sr_t0 <= r0[14]; sr_s <= r0[13]; sr_u <= ~r0[13]; sr_m <= r0[12];
                    sr_i <= r0[10:8];
                end
                if (sets_q | seti_q) begin sr_s <= 1'b1; sr_u <= 1'b0; sr_t1 <= 1'b0; sr_t0 <= 1'b0; end
                // interrupt: the mask becomes the level; the vector comes from the
                // acknowledge cycle (autovector, the device's byte, or spurious)
                if (seti_q) begin sr_i <= ilv; vec <= iberr_r ? 8'd24 : avec_r ? {5'b00011, ilv} : din[7:0]; end
                if (clrm_q) sr_m <= 1'b0;
`ifdef CR68020_FPU
                if (veck_q) vec <= `SM((pm_line & (u_k[4:0] == 5'd0)) ? 8'd56 :) (u_k[4:0] == 5'd0) ? {5'b00110, fp_vl} : {3'b000, u_k[4:0]};      // (0: what the FPU says)
`else
                if (veck_q) vec <= `SM((pm_line & (u_k[4:0] == 5'd0)) ? 8'd56 :) {3'b000, u_k[4:0]};
`endif
                if (vectrap_q) vec <= {4'h2, ir[3:0]};
                if (ctlw_q) begin
                    if (~ew[11] & (ew[1:0] == 2'd0)) sfc <= r0[2:0];
                    if (~ew[11] & (ew[1:0] == 2'd1)) dfc <= r0[2:0];
                    if (~ew[11] & (ew[1:0] == 2'd2)) begin cacr <= r0[1:0]; cache_clr <= r0[3]; cache_clre <= r0[2]; cache_wr <= 1'b1; end
                    if (ew[11] & (ew[1:0] == 2'd2)) cache_caar <= r0;
`ifdef CR68030
                    // (68030: IBE, ED, FD, DBE and WA are kept and reported and change nothing; CED and CD are pulses)
                    if (~ew[11] & (ew[1:0] == 2'd2)) begin cacr_x <= {r0[13:12], r0[9:8], r0[4]}; cache_dclr <= r0[11]; cache_dclre <= r0[10]; end
`endif
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // extension word latch, scaled index, MOVEM mask, misc
    // ------------------------------------------------------------------
    wire [2:0]  xw = xsew_r ? ew[11:9] : ird[11:9];
    wire [31:0] xn = xw[2] ? rfb_q : {{16{rfb_q[15]}}, rfb_q[15:0]};
    wire [31:0] xn_s = (xw[1:0] == 2'd0) ? xn : (xw[1:0] == 2'd1) ? {xn[30:0], 1'b0}
                     : (xw[1:0] == 2'd2) ? {xn[29:0], 2'b00} : {xn[28:0], 3'b000};
`ifdef CR68020_FPU
    wire        mm_pre = fp_line ? fp_pre : (ir[5:3] == 3'd4);
`else
    wire        mm_pre = (ir[5:3] == 3'd4);
`endif
    reg  [3:0]  mm_lo;
    integer mi;
    always @* begin
        mm_lo = 4'd0;
        for (mi = 15; mi >= 0; mi = mi - 1) if (mm_mask[mi]) mm_lo = mi[3:0];
    end
    // The number of the next register is registered.  The mask is stepped in
    // the operand clock of a word, so that the number is there when the
    // register addresses of the following word are prepared.
    always @(posedge clk) ffo_q <= (r == 32'd0) ? bf_wd : {1'b0, clz32(r)};
`ifdef CR68020_FPU
    // commands the microcode sends to the FPU: for the list's next register; number k
    wire [15:0] fp_c_mm = {2'b11, fp_out_q, 3'b010, mm_reg[2:0], 7'd0}, fp_c_fc = {3'b001, 3'b010, u_k[2:0], 7'd0};
`endif
    reg  [3:0]  mm_reg_r;
    always @(posedge clk) mm_reg_r <= mm_pre ? ~mm_lo : mm_lo;   // -(An): mask bit 0 is A7, and A7 goes first
    assign mm_reg = mm_reg_r;
    // (A5b) the mask has no bit, at most one bit: registered too (words that use them are three
    // clocks or more behind the word that changed the mask)
    reg         mm_zero, mm_le1;
    always @(posedge clk) begin
        mm_zero <= (mm_mask == 16'd0);
        mm_le1  <= ((mm_mask & (mm_mask - 16'd1)) == 16'd0);
    end
    always @(posedge clk) begin
        if (rst) begin
            ew <= 16'd0; iw <= 16'd0; xs <= 32'd0; mm_mask <= 16'd0; reset_out <= 1'b0; halted <= 1'b0;
            rst_cnt <= 8'd0; bfm <= 1'b1; rsw <= 6'd0; rsub <= 1'b0; sub_arm <= 1'b0; sub_v <= 1'b0;
        end else begin
            if (ld_disp) bfm <= 1'b0;                 // the handler's first instruction has begun
`ifdef CR68030
            if (redir & rte_v) bfm <= 1'b0;           // (S6) ... or RTE of a bus fault frame has redirected (MMU_SPEC 9.4)
`endif
            // the substitution serves the first instruction after the RTE, and only that
            if (ld_disp) begin sub_v <= sub_arm; sub_arm <= 1'b0; end
            if (evt_take | flt_r) begin sub_arm <= 1'b0; sub_v <= 1'b0; end
            if (sub_hit) sub_v <= 1'b0;
`ifdef CR68020_FPU
            if (flt_r & ~fp_abq) begin bfm <= 1'b1; if (bfm) halted <= 1'b1; end
`else
            if (flt_r) begin bfm <= 1'b1; if (bfm) halted <= 1'b1; end     // a double bus fault
`endif
            if (rst_cnt != 8'd0) rst_cnt <= rst_cnt - 8'd1;
            reset_out <= (rst_cnt != 8'd0);
            if (sgo) begin                  // these use the stream head, which moves on at this edge
                case (u_sp)
`ifdef CR68020_FPU
                    // (FMOVEM with its list in a register, FMOVE.P with its k-factor there: that register's number goes where a flow word can name it)
                    SP_EWLD:   begin ew <= ird; fp_ek <= ird; if (first) iw <= `SM(pm_line ? pm_iw :) (fp_row & ird[14] & (ird[15] | (&ird[13:10]))) ? {1'b0, ird[6:4], ird[11:0]} : ird; end
                    // commands to the FPU: the list's next register; a step of FSAVE or FRESTORE
                    SP_FCDATA: if (fp_line) ew <= fp_c_fc;
`else
                    SP_EWLD:   begin ew <= ird; if (first) iw <= `SM(pm_line ? pm_iw :) ird; end
`endif
                    SP_EWRST:  ew <= iw;
                    SP_XSLD:   begin xs <= xn_s; ew <= ird; end
                    SP_XSEW:   xs <= xn_s;
                    SP_MMLD:   `LFN mm_mask <= ird;
`ifdef CR68020_FPU
                    SP_MMNEXT: begin
                        mm_mask <= mm_mask & (mm_mask - 16'd1);
                        if (fp_line) ew <= fp_c_mm;
                    end
`else
                    SP_MMNEXT: mm_mask <= mm_mask & (mm_mask - 16'd1);
`endif
                    default: ;
                endcase
            end
`ifdef CR68020_FPU
            // (bit 0 of mm_mask is the register that goes first: FP0, or FP7 for -(An))
            if (fp_first `LFA) mm_mask <= {8'd0, revb(fp_ek[7:0])};
            if (run & fp_line & (u_sp == SP_FCPROG) `LFA) mm_mask <= {8'd0, revb(r0[7:0])};
`endif
`ifdef CR68030
            if (bf_ssw) mm_mask <= din[31:16];        // (S7: RTE; the frame's list of registers still to be moved)
`endif
            // a word that adds a bit field's offset or width (MISC source, k bit 5) loads the latch
            if (run & (u_bsel == BSEL_XBUS) & (u_src == XBUS_MISC) & u_k[5]) begin
                if (u_k[0]) bfw <= r0[4:0]; else bfo <= r0[4:0];
            end
            if (run) begin
                case (u_sp)
                    SP_RESET:  rst_cnt <= 8'd124;
                    // BF: with a read, the loading of a bus fault frame begins; with a write, it is the
                    // frame's write, run again; alone: k = 1 takes the frame's special status word
                    SP_BF:     if (u_bus == BUS_READ) bfm <= 1'b1;
                               else if (u_bus == BUS_WRITE) bfm <= 1'b0;
                               else if (u_k[0]) begin
                                   rsw <= {din[8] & ~din[6], din[5:4], din[2:0]};
                                   rsub <= ~din[8] & din[6] & ~din[7]; sub_arm <= 1'b0;
                               end
                               else if (u_k[1]) begin sub_d <= din; sub_arm <= rsub; end     // (long frame)
                               else if (u_k[2]) sub_a <= `SUBA;
`ifdef CR68030
                               else if (u_k[5:3] != 3'd0) ;       // (S6: the frame's record, see "the stream record")
`endif
                               else halted <= 1'b1;
                    default: ;
                endcase
            end
        end
    end

    // ------------------------------------------------------------------
    // data port
    // ------------------------------------------------------------------
    reg d_arm;
    reg rmw_fin;              // the instruction has ended: the read-modify-write output falls after its last write
    wire wr_busy = (d_req & d_we & ~dacc) | (bus_go & (u_bus == BUS_WRITE));
    initial begin avec_r = 1'b0; iberr_r = 1'b0; end
    reg fc_prog, fc_cpu;
`ifdef CR68020_FPU
    // (the address routine's last word starts the operand's read; not if the FPU is the source)
    wire bus_go = run & (u_bus != BUS_NONE) & ~aej & ~(fp_row & fp_nord & dabs);
`else
    wire bus_go = run & (u_bus != BUS_NONE) & ~aej;
`endif
    wire is_tas = (ir[15:6] == 10'b0100_1010_11);
    wire dacc = d_req & d_arm & (d_ack | d_berr);
`ifdef CR68020_FPU
    reg  d_iak;                                 // the access is an interrupt acknowledge: a bus error means "spurious"
    wire dfault = d_berr & ~d_iak;              // (MOVES with function code 7 gets its bus error: FPU_SPEC.md F-2)
`else
    wire dfault = d_berr & (d_fc != 3'd7);      // (on an interrupt acknowledge it means: spurious)
`endif
    wire bf_wr = (u_sp == SP_BF) & (u_bus == BUS_WRITE);
    wire [31:0] rdat = d_hold2 ? `SUBD : d_rdata;
`ifdef CR68030
    wire [2:0]  dp_left = ((d_size == 2'd0) ? 3'd1 : (d_size == 2'd1) ? 3'd2 : (d_size == 2'd2) ? 3'd4 : 3'd3) - {1'b0, d_part};
    reg         dfl_q;                          // (S9b) the bytes already read of a faulted read are loaded in this clock
`endif
    assign d_addr = mar;
    assign d_wdata = dout;
    always @(posedge clk) begin
        if (hrst) begin
            df_p <= 1'b0; df_w <= 1'b0; pbusy <= 1'b0; f_rm <= 1'b0; d_hold <= 1'b0; d_hold2 <= 1'b0;
            d_req <= 1'b0; d_arm <= 1'b0; d_we <= 1'b0; d_size <= 2'd2; d_fc <= 3'd5; d_rmw <= 1'b0;
            din_v <= 1'b0; mar <= 32'd0; dout <= 32'd0; din <= 32'd0; rmw_fin <= 1'b0;
`ifdef CR68030
            dfl_q <= 1'b0;
`endif
        end else begin
            // d_rmw stays up to the end of the instruction's last write (CAS2 has two), or to the
            // end of the instruction when it writes nothing (CAS, CAS2 with a compare that fails)
            if (end_i | rmw_fin) begin
                rmw_fin <= wr_busy;
                if (!wr_busy) d_rmw <= 1'b0;
            end
            d_arm <= d_req & ~dacc;
            if (dacc) begin
                d_req <= 1'b0;
                avec_r <= d_avec; iberr_r <= d_berr;
                if (dfault) begin df_p <= 1'b1; df_w <= d_we; f_rm <= d_rmw; end
                else pbusy <= 1'b0;
            end
            if ((dacc & ~d_we & ~dfault) | sub_hit) begin
                din <= d_size[1] ? rdat                         // (three bytes: the top byte is not used)
                     : (d_size == 2'd1) ? {{16{rdat[15]}}, rdat[15:0]}
                     : {{24{rdat[7]}}, rdat[7:0]};
                din_v <= 1'b1;
            end
            // a read while a substitution is armed waits two clocks for the address compare
            sub_eq <= (mar == sub_a);
            d_hold <= 1'b0; d_hold2 <= d_hold;
            if (d_hold2) begin
                if (sub_hit) pbusy <= 1'b0; else begin d_req <= 1'b1; d_arm <= 1'b0; end
            end
            if (run) begin
                if (u_mar == MAR_ALU) mar <= r0;
                if (u_mar == MAR_A)   mar <= opa;
            end
`ifdef CR68030
            // (S5; MMU_SPEC 9.5) A bus error after the first part of an access over a page's end: the frame names the
            // first byte that was not done and the bytes that are left.  The port is closed from here to the frame,
            // so its registers are the frame's; RTE's rerun of a write writes just those bytes, the low end of the
            // data output buffer.
            if (dacc & dfault & (d_part != 2'd0)) begin
                mar <= mar + {30'd0, d_part};
                d_size <= (dp_left == 3'd1) ? 2'd0 : (dp_left == 3'd2) ? 2'd1 : 2'd3;
            end
`endif
            if (flt_r) begin df_p <= 1'b0; pbusy <= 1'b0; d_rmw <= 1'b0; rmw_fin <= 1'b0; end
`ifdef CR68030
            // (S6; MMU_SPEC 9.5) The frame's data input buffer is this register as it is: after a read over a page's
            // end it holds the bytes already read in their place.
            if (dacc & dfault) dpd <= d_part;
            // (S9b, O-242; MMU_SPEC 12.7) The bytes already read are loaded a clock after the bus error, from a flip-flop
            // of this load's own: the bus error is then no part of the choice of the register's value.  The port holds
            // d_pdata from the first part's end to the next access over a page's end, and nothing looks at the register
            // in that one clock: the read's data is not valid (din_v), the port is closed, and the fault is taken two
            // clocks after the bus error at the earliest (the check in simulation is below the port).
            dfl_q <= dacc & dfault & ~d_we & (d_part != 2'd0);
            if (dfl_q) din <= {d_pdata, 8'd0};
            if (flt_r) din_v <= 1'b1;
`endif
            if (bus_go) begin
                if (`HOLDC) d_hold <= 1'b1; else `NREQ d_req <= 1'b1;
                d_arm <= 1'b0; pbusy <= `PBSY;
                d_we <= (u_bus == BUS_WRITE);
                d_size <= bf_wr ? {~(rsw[4] ^ rsw[3]), rsw[4]} : szq;
                // a read of an instruction with a PC-relative operand is that operand
`ifdef CR68020_FPU
                d_iak <= (u_sp == SP_FCCPU);
`endif
                d_fc <= (u_sp == SP_FCCPU) ? 3'd7
                      : bf_wr ? rsw[2:0]
                      : (u_sp == SP_FCALT) ? ((u_bus == BUS_WRITE) ? dfc : sfc)     // MOVES
                      : (u_sp == SP_FCDATA) ? {sr_s, 2'b01}
                      : {sr_s, ((u_sp == SP_FCPROG) | ((u_bus == BUS_READ) & ~exf & (mc == 4'd9 || mc == 4'd10)))
                               ? 2'b10 : 2'b01};
                // (TAS: its byte read, not the pointer fetch of a memory indirect mode)
                if ((u_bus == BUS_RMWRD) | ((u_bus == BUS_READ) & is_tas & (szq == 2'd0))) d_rmw <= 1'b1;
                if (u_bus != BUS_WRITE) din_v <= 1'b0;
                if (u_bus == BUS_WRITE) begin
                    case (u_dsel)
                        DSEL_RES: dout <= r0;
                        DSEL_RFB: dout <= rfb_q;
                        DSEL_DIN: dout <= din;
                        default:  if (!bfm) dout <= {rpc, 1'b0};   // (in bus fault processing: the data output buffer as it is)
`ifdef CR68030
                                  else if (fq != 4'd0) dout <= fqv ? rvq : rpair;  // (S6, S7: then the record's long words and the images)
`endif
                    endcase
                end
            end
        end
    end

`ifdef CR68030
`ifndef SYNTHESIS
    // (S9b) The check of the late load: `din_o` is the register as it was loaded before (the bytes already read in the
    // clock of the bus error).  The two are the same in every clock but the one of the late load, and in that clock
    // no microcode word acts, no access starts or ends, the fault is not taken and nothing is put into the record.
    reg [31:0] din_o;
    always @(posedge clk) begin
        if (hrst) din_o <= 32'd0;
        else begin
            if ((dacc & ~d_we & ~dfault) | sub_hit)
                din_o <= d_size[1] ? rdat : (d_size == 2'd1) ? {{16{rdat[15]}}, rdat[15:0]} : {{24{rdat[7]}}, rdat[7:0]};
            if (dacc & dfault & ~d_we & (d_part != 2'd0)) din_o <= {d_pdata, 8'd0};
            if (!dfl_q && din !== din_o) begin
                $display("cr68020: the data input register (%h) is not what the load in the bus error's clock gives (%h)", din, din_o);
                $stop;
            end
            if (dfl_q && (run | flt_r | din_v | bus_go | rv_we | sub_hit | dacc)) begin
                $display("cr68020: the data input register is used in the clock of its late load (run %b, fault %b, valid %b, start %b, record %b, substitute %b, answer %b)",
                         run, flt_r, din_v, bus_go, rv_we, sub_hit, dacc);
                $stop;
            end
        end
    end
`endif
`endif

    // ------------------------------------------------------------------
    // multiplier / shifter, divider, BCD adjust
    // ------------------------------------------------------------------
    // Shift controls.  A register shift takes them from the opcode, a memory
    // shift (opcode bits 7-6 = 11) shifts by one, and the microcode can ask
    // for a rotate left, a shift left or a logical shift right by its k field.
    // They are worked out when the word is loaded (shctl) and registered with
    // it, so that the path to the multiplier's input registers starts at
    // flip-flops: only the choice "count from the B operand" is left here.
    // (MULx.L and DIVx.L: the extension word says whether the operation is signed)
    wire       mlong  = (ir[15:7] == 9'b0100_1100_0);
    wire       sh_k   = (u_sp == SP_ROLK) | (u_sp == SP_LSLK) | (u_sp == SP_LSRK);
    // (A5b) The count, and the place of the one in the power of two that the multiplier takes for a
    // shift, are worked out in the operand clock.  A count from a register is the word's port B
    // register (these words have no other B operand), read here directly and not behind the B mux.
    wire [5:0] sh_cnt_s = sh_opb_r ? rfc_l[rb_ic] : sh_cnt_r;
    reg  [5:0] sh_cnt;
    // left: 2^n; right: 2^(32-n), and the high half of the product is the result (2^0 from a count of
    // 32 on); rotates: n modulo the size, to the left, or the size minus that
    wire       sh_rot_s = (sh_type_r == 2'd3);
    wire [4:0] sh_n_s = sh_left_r ? sh_cnt_s[4:0] : (5'd0 - sh_cnt_s[4:0]);
    wire [4:0] sh_m_s = ~sh_rot_s ? {5{sh_left_r | ~sh_cnt_s[5]}} : {szr[1], (szr != 2'd0), 3'b111};
    reg  [4:0] sh_kq;
    always @(posedge clk) begin sh_cnt <= sh_cnt_s; sh_kq <= sh_n_s & sh_m_s; end
    wire [1:0] sh_type = sh_type_r;
    wire       sh_left = sh_left_r;
    reg        mul_q, shs_q, msg_q, asg_q;     // multiplies, shifts, signed multiply, the A operand is signed
    wire       shs_s = (u_sp == SP_SHIFT) | sh_k;
    wire       msg_s = (u_sp == SP_MULS) & (~mlong | ew[11]);
    always @(posedge clk) begin
        mul_q <= (u_sp == SP_MULU) | (u_sp == SP_MULS); shs_q <= shs_s;
        msg_q <= msg_s; asg_q <= shs_s ? (sh_type_r == 2'd0) : msg_s;
    end
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && act && !idle) begin
        if ((shs_s | (u_sp == SP_ROX)) && (sh_cnt !== (sh_opb_r ? opb[5:0] : sh_cnt_r))) $display("CHECK sh_cnt");
        if (szq !== szr) $display("CHECK szq");
        if ({mul_q, shs_q, msg_q} !== {(u_sp == SP_MULU) | (u_sp == SP_MULS), shs_s, msg_s}) $display("CHECK mul_q");
        if (asg_q !== (shs_s ? (sh_type_r == 2'd0) : msg_s)) $display("CHECK asg_q");
    end
`endif
    cr_mulsh u_mulsh (
        .clk(clk), .rst(rst),
        .start_mul(run & mul_q), .mul_signed(msg_q), .a_signed(asg_q),
        .start_sh(run & shs_q), .sh_sel(shs_q), .sh_left(sh_left), .sh_type(sh_type), .sh_cnt(sh_cnt), .sh_k(sh_kq),
        .size(szq), .a(opa), .b(opb),
        .busy_s(mul_bsy_s),
        .busy(mul_busy), .p(mul_p), .sh_res(sh_res), .sh_c(sh_c), .sh_v(sh_v),
        .sh_cvalid(sh_cvalid), .mul_v(mul_v));

    cr_div u_div (
        .clk(clk), .rst(rst), .ld_hi(run & (u_sp == SP_DIVHI)), .go(run & (u_sp == SP_DIVGO)),
        .rox(run & (u_sp == SP_ROX)), .rox_left(ir[8]), .rox_x(cc_x), .rox_cnt(sh_cnt), .size(szq),
        .hi(r0), .lo(opa), .dv(opb), .busy(dv_busy), .busy_nx(dv_busy_nx), .q(dv_q), .rem(dv_rem), .xo(rox_x));

`ifdef CR68020_FPU
    // The floating-point unit and what stands between it and the microcode (docs/FPU_ARCH.md 10.3).
    reg         fp_last_q, fp_cmd_v, fp_op_v, fp_op_l, fp_cnd_v, fp_bs_v, fp_xt_v;
    reg         fp_wr_v, fp_wr_c, fp_wr_ia;      // a command word or predicate is written, whatever becomes of the instruction (F-30, F-31, F-6)
    reg  [1:0]  fp_cnt;                  // words after the next one to be moved
    reg  [31:0] fp_op_d;
    wire        fp_ubusy_nx, fp_enb, fp_end_nx, fp_end_c_nx;
    wire [3:0]  fp_cc;                   // N Z I NAN
    // the command word, checked in the ALU clock of the instruction's first word
    wire [2:0]  fp_cl = fp_ek[15:13], fp_fm = fp_ek[12:10];
    // (codes with bit 6 set do not exist; all the others do something, the redundant ones (F-4) included)
    wire        fp_opok = ~fp_ek[6];
    wire        fp_mcr  = (fp_cl == 3'd2) & (&fp_fm);                                // FMOVECR: no operand; offsets $40 to $7F do not exist (F-24)
    wire        fp_reg  = (fp_cl == 3'd0) | fp_mcr;                                  // what the EA field says does not matter
    wire        fp_dn = (mc == 4'd0), fp_an = (mc == 4'd1), fp_memw = (mc >= 4'd2) & (mc <= 4'd8);
    wire        fp_mem  = (mc >= 4'd2) & (mc <= 4'd10), fp_imm = (mc == 4'd11);
    wire        fp_big  = (fp_fm == 3'd2) | (fp_fm == 3'd5) | (fp_fm[1:0] == 2'd3);   // X, D and packed decimal
    // control registers: none (which is FPIAR) or FPIAR; one of the others; more than one
    wire        fp_cia = (fp_fm[2:1] == 2'd0), fp_cmu = (fp_fm == 3'd3) | (fp_fm[2] & (fp_fm[1:0] != 2'd0));
    reg         fp_ok0;                  // the general type
    always @*
        case (fp_cl)
            3'd0:    fp_ok0 = fp_opok;
            3'd1:    fp_ok0 = 1'b0;
            3'd2:    fp_ok0 = fp_opok & (fp_mcr | fp_mem | fp_imm | (fp_dn & ~fp_big));
            3'd3:    fp_ok0 = fp_memw | (fp_dn & ~fp_big);
            3'd4:    fp_ok0 = fp_mem | fp_imm | (~fp_cmu & fp_dn) | (fp_cia & fp_an);
            3'd5:    fp_ok0 = fp_memw | (~fp_cmu & fp_dn) | (fp_cia & fp_an);
            3'd6:    fp_ok0 = fp_mem & (mc != 4'd4);
            default: fp_ok0 = fp_memw & (mc != 4'd3);
        endcase
    wire [2:0]  fp_ty = ir[8:6];
    wire        fp_cnd = ~fp_ty[2] & (fp_ty[1:0] != 2'd0);                           // FScc, FDBcc, FTRAPcc; FBcc.W; FBcc.L
    wire        fp_ok   = (fp_ty == 3'd0) ? fp_ok0 : (fp_ty == 3'd1) ? (mc != 4'd12)
                        : (fp_ty == 3'd4) ? fp_memw & (mc != 4'd3) : (fp_ty == 3'd5) ? fp_mem & (mc != 4'd4) : 1'b1;
    // the condition: bit 5 of the predicate is ignored, bit 4 asks for BSUN if the last result was a NaN
    wire [4:0]  fp_p = ir[7] ? ir[4:0] : fp_ek[4:0];
    reg         fp_tr;
    always @* begin
        case (fp_p[2:0])                 // (the upper eight are the lower eight the other way round, each the opposite of its partner)
            3'd0:    fp_tr = 1'b0;
            3'd1:    fp_tr = fp_cc[2];
            3'd2:    fp_tr = ~(fp_cc[0] | fp_cc[2] | fp_cc[3]);
            3'd3:    fp_tr = fp_cc[2] | ~(fp_cc[0] | fp_cc[3]);
            3'd4:    fp_tr = fp_cc[3] & ~(fp_cc[0] | fp_cc[2]);
            3'd5:    fp_tr = fp_cc[2] | (fp_cc[3] & ~fp_cc[0]);
            3'd6:    fp_tr = ~(fp_cc[0] | fp_cc[2]);
            default: fp_tr = fp_cc[2] | ~fp_cc[0];       // (OR, GLE: with Z and NAN both set the chip says true, F-11)
        endcase
        if (fp_p[3])
            case (fp_p[2:0])
                3'd0:    fp_tr = fp_cc[0];
                3'd1:    fp_tr = fp_cc[0] | fp_cc[2];
                3'd2:    fp_tr = fp_cc[0] | ~(fp_cc[3] | fp_cc[2]);
                3'd3:    fp_tr = fp_cc[0] | fp_cc[2] | ~fp_cc[3];
                3'd4:    fp_tr = fp_cc[0] | (fp_cc[3] & ~fp_cc[2]);
                3'd5:    fp_tr = fp_cc[0] | fp_cc[2] | fp_cc[3];
                3'd6:    fp_tr = fp_cc[0] | ~fp_cc[2];   // (NE, SNE: the same pair of codes, true)
                default: fp_tr = 1'b1;
            endcase
    end
    reg  [4:0]  fp_pq;
    always @(posedge clk) fp_pq <= fp_p;
    wire        fp_bsun = fp_cnd & fp_p[4] & fp_cc[0];
    // A pending exception goes before everything else in every instruction of the general type (the moves of the control
    // registers and FMOVEM too: F-28, as the owner's 68882 does) and in a conditional, also before the line-F trap of a
    // command word or an addressing mode that does not exist.  Only FSAVE and FRESTORE pass.
    wire        fp_pend = fp_due & (fp_cnd ? fp_ok : (fp_ty == 3'd0));
    wire        fp_trap = fp_pend | ~fp_ok | (fp_bsun & fp_enb);
    wire        fp_out3 = (fp_ty == 3'd0) & (fp_cl == 3'd3) & fp_dn & fp_ena;
    wire        fp_byt = ~fp_cl[2] & (fp_fm == 3'd6), fp_wrd = ~fp_cl[2] & (fp_fm == 3'd4);
    assign      fp_x3 = fp_cl[2] ? &fp_fm : (fp_fm == 3'd2) | (fp_fm == 3'd3) | (&fp_fm[2:0] & fp_cl[0]), fp_x2 = fp_cl[2] ? fp_cmu & ~&fp_fm : (fp_fm == 3'd5);
    wire        fp_mv = fp_cl[2] & fp_cl[1];                                         // FMOVEM of FP0 to FP7
    assign      fp_first = run & first & fp_line;
    wire        fp_give = fp_line & (u_sp == SP_DIVHI);
    reg         fp_kq;                   // FMOVE to an EA, not FMOVEM (`fp_ek` may be an extension word by now)
    wire        fp_kgiv = run & fp_line & (u_sp == SP_FCPROG) & fp_kq;          // the k-factor of a store in packed decimal, from Dn
    wire        fp_send = sgo & fp_line & ((u_sp == SP_MMNEXT) | (u_sp == SP_FCDATA));       // (the word puts the command in `ew`)
    // What the FPU sees of `ew` is a register of its own, inside it, one clock before `fp_cmd_v`: so `ew` can stand where the core wants it, beside its register file.
    wire [15:0] fp_ew = (u_sp == SP_MMNEXT) ? fp_c_mm : (u_sp == SP_FCDATA) ? fp_c_fc : fp_ek;   // (not by `sgo`, which is late: a word that waits gives it again)
    wire        fp_go1  = fp_first & (fp_ty == 3'd0) & ~fp_trap & ~fp_mv & ~hrst;
    always @(posedge clk) begin
        fp_rd <= fp_first & (fp_trap | ((fp_ty == 3'd0) & fp_reg) | fp_out3) & ~hrst;
        fp_bad <= fp_trap; fp_dn3 <= fp_out3;
        fp_vec <= fp_pend ? {5'b00110, fp_vl} : ~fp_ok ? 8'd11 : 8'd48;
        fp_cmd_v <= (fp_go1 | fp_send) & ~hrst;
        fp_cnd_v <= fp_first & fp_cnd & ~fp_pend & fp_ok & ~hrst; fp_bs_v <= fp_bsun;
        fp_xt_v <= run & fp_line & veck_q & (u_k[4:0] == 5'd0) & ~hrst;             // an FMOVE to memory or Dn takes its exception
        fp_wr_v <= fp_first & ((fp_ty == 3'd0) | fp_cnd) & ~hrst; fp_wr_c <= fp_cnd;
        // (line F for the mode of a command that exists, FMOVE from or to an EA: FPIAR is loaded, F-6; a pending exception goes first)
        fp_wr_ia <= (fp_ty == 3'd0) & ~fp_pend & ~fp_ok0 & (((fp_cl == 3'd2) & fp_opok) | (fp_cl == 3'd3));
        if (fp_first) fp_tq <= fp_tr;                          // (the EA routine puts its own words in `ew` afterwards)
        fp_n0 <= (din[31:24] == 8'd0); fp_i0 <= (din[31:16] == 16'h1F38);
        if (fp_first) begin
            fp_cnt <= fp_x3 ? 2'd2 : fp_x2 ? 2'd1 : 2'd0;
            fp_step <= fp_mv ? 4'd0 : fp_x3 ? 4'd12 : fp_x2 ? 4'd8 : fp_byt ? ((ir[2:0] == 3'd7) ? 4'd2 : 4'd1) : fp_wrd ? 4'd2 : 4'd4;
            fp_out_q <= (fp_ty == 3'd0) ? fp_cl[0] : ~fp_ty[0];
            fp_kq <= ~fp_ek[15]; fp_nord <= fp_cl[0] | fp_mv; fp_pre <= ~fp_ek[12];
        end else if (fp_send) fp_cnt <= 2'd2;
        else if (sgo & fp_give) begin                                                 // (the words after FRESTORE's operand are not its last one)
            fp_last_q <= (fp_cnt == 2'd0); if (ir[8] | (fp_cnt != 2'd0)) fp_cnt <= fp_cnt - 2'd1;
        end
        if (sgo & fp_line & (u_sp == SP_FCDATA)) fp_ix <= 4'd0;
        else if (sgo & fp_give) fp_ix <= (fp_ix == 4'd0) ? 4'd14 : fp_ix - 4'd1;
        fp_abr <= fp_long & irq_p & fp_line & ~pbusy & ~df_p & ~hrst; fp_abq <= fp_dead & ~flt_r;
        un_bsy <= dv_busy_nx | fp_bsy_e; un_bsy_s <= dv_busy_nx | fp_bsy_e;
        fp_op_v <= (run & fp_give & ~fp_out_q) | fp_kgiv; fp_op_l <= fp_last_q | fp_kgiv;
        fp_op_d <= (u_asel == ASEL_MAR) ? din : r0;
    end
    assign fp_bsy_nx = fp_ubusy_nx | fp_go1 | fp_send | fp_kgiv | (run & fp_give & ~fp_out_q);
    // The last word of an instruction that only waits for the FPU (FP_W) goes a clock before the FPU is free, when the FPU says for
    // certain that it ends.  The next instruction then begins a clock sooner, and that may not be a conditional unless FPSR is ready
    // for it (`fp_end_c_nx`): so only with FP_W already waiting, when the word at the head of the queue is the next operation word.
    wire        fp_cnd_i = (ird[15:9] == 7'h79) & ~ird[8] & (ird[7:6] != 2'd0);
    wire        fp_early = fp_ne & (fp_end_c_nx | (fp_end_nx & ird_v & ~fp_cnd_i));
    wire        fp_bsy_e = (fp_ubusy_nx & ~fp_early) | fp_go1 | fp_send | fp_kgiv | (run & fp_give & ~fp_out_q);
    assign fp_isz = fp_byt ? 2'd0 : fp_wrd ? 2'd1 : 2'd2;
    reg    fp_dq;                        // (decided with the instruction's first word: the mode does not change after it)
    always @(posedge clk) if (fp_first) fp_dq <= fp_imm ? fp_byt | fp_wrd : (fp_ty == 3'd0) ? fp_cl[0] : ~fp_ty[0];
    assign fp_dir = fp_dq;
    // (a word that hands over read data has started the next read: it asks about the one after that)
    assign fp_more = fp_line & (ir[8] ? (fp_ix != 4'd1) : (fp_give & (u_asel == ASEL_MAR)) ? fp_cnt[1] : (fp_cnt != 2'd0));
    wire   fp_busy;
    cr_fpu #(.UCODE("rtl/gen/fpu_ucode.hex"), .RFINIT("rtl/gen/fpu_rf.hex"), .MCODE("rtl/gen/fpu_macro.hex")) u_fpu (
        .clk(clk), .rst(hrst), .cmd_v(fp_cmd_v), .cmd_n(fp_ew), .pc(ipc[31:1]), .op_v(fp_op_v), .op_last(fp_op_l), .op_d(fp_op_d),
        .cnd_v(fp_cnd_v), .cnd_bsun(fp_bs_v), .cnd_p(fp_pq), .take(fp_xt_v), .wr_v(fp_wr_v), .wr_c(fp_wr_c), .wr_ia(fp_wr_ia), .stop(flt_r & fp_abq), .kill(flt_r & ~fp_abq), .long_o(fp_long),
        .busy(fp_busy), .busy_nx(fp_ubusy_nx), .end_nx(fp_end_nx), .end_c_nx(fp_end_c_nx), .q_sel({fp_cnt == 2'd0, fp_cnt == 2'd1}), .q_ix(fp_ix), .q(fp_q),
        .cc(fp_cc), .en_bsun(fp_enb), .en_any(fp_ena), .any(fp_any), .due(fp_due), .vl(fp_vl), .null_st(fp_null));
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && fp_busy && (fp_first || fp_cmd_v)) $display("CHECK fpu busy %h", ir);
    // an interrupt waits for an FP instruction no longer than the longest one that cannot be abandoned (a store in packed
    // decimal); only an FMOD or FREM that has been abandoned seven times is let through
    reg  [12:0] fp_lat;
    always @(posedge clk) begin
        fp_lat <= (rst | ~irq_p | ~fp_busy | (u_fpu.nab == 3'd7)) ? 13'd0 : fp_lat + 13'd1;
        if (flt_r & fp_abq) $display("NOTE abandoned");
        if (fp_lat == 13'd4000) $display("CHECK interrupt held off by the FPU, %h %h", ir, fp_ek);
    end
`endif

`endif
    // decimal adjust of the last byte result (ABCD, SBCD, NBCD)
    // hc is the carry out of the last ALU word at its size; it is not part of
    // the CCR (the BCD adjust and the microcode condition HC use it)
    reg bcd_h, bcd_sub;
    always @(posedge clk) if (run) begin bcd_h <= opa[4] ^ opbx[4] ^ sum[4]; bcd_sub <= u_binv; hc <= c_out; end
    wire       adj_lo = bcd_sub ? ~bcd_h : (bcd_h | (r[3:0] > 4'd9));
    assign     adj_hi = bcd_sub ? ~hc : (hc | (r[7:0] > 8'h99));
    wire [7:0] adj = {1'b0, adj_hi, adj_hi, 1'b0, 1'b0, adj_lo, adj_lo, 1'b0};
    // a subtraction's low adjust can borrow out of the byte (operands that are not decimal)
    assign     bcd_c = adj_hi | (bcd_sub & adj_lo & (r[7:0] < 8'd6));
    assign bcd_res = bcd_sub ? (r[7:0] - adj) : (r[7:0] + adj);

    wire [4:0] opb_lo = opb[4:0] ^ {5{u_binv}};
    assign bitn = (mc == 4'd0) ? opb_lo : {2'b00, opb_lo[2:0]};
    always @(posedge clk) if (run & ~(imm_use & (u_src == IMM_ONEHOT))) onehot <= 32'd1 << bitn;

    wire _unused = &{1'b0, u_last, mul_p, 1'b0};
`ifdef CR68030
    // ------------------------------------------------------------------
    // 68030: the MMU instructions' side of the MMU (docs/MMU_SPEC.md sections 3, 4 and 12.2)
    // ------------------------------------------------------------------
    // The command word is checked in the first word's ALU clock (it was latched at the end of the operand clock):
    // the next clock sends the flow to the line F trap, or to the flow of a form that has no address.  The
    // microcode (mm_flows in tools/ucode/ucode.py) says what its special functions mean here.
    wire [2:0]  pm_top = pm_ek[15:13], pm_ppp = pm_ek[12:10];
    wire        pm_first = run & first & pm_line;
    // (the control alterable modes)
    wire        pm_ea   = (mc == 4'd2) | (mc == 4'd5) | (mc == 4'd6) | (mc == 4'd7) | (mc == 4'd8);
    // (the function code field: immediate, a data register, SFC or DFC)
    wire        pm_fcf  = pm_ek[4] | pm_ek[3] | (pm_ek[2:1] == 2'd0);
    wire        pm_low0 = (pm_ek[7:0] == 8'd0);
    wire        pm_noea = (pm_top == 3'd1) & ((pm_ppp == 3'd1) | (pm_ppp == 3'd4));    // PFLUSHA, PFLUSH by function code
    reg         pm_ok;
    always @* begin
        case (pm_top)
            // PMOVE of TT0, TT1; of TC, SRP, CRP; of MMUSR.  The FD bit with a move to memory is not an instruction.
            3'd0:    pm_ok = pm_low0 & (pm_ppp[2:1] == 2'b01) & ~(pm_ek[9] & pm_ek[8]) & pm_ea;
            3'd2:    pm_ok = pm_low0 & ((pm_ppp == 3'd0) | (pm_ppp[2:1] == 2'b01)) & ~(pm_ek[9] & pm_ek[8]) & pm_ea;
            3'd3:    pm_ok = pm_low0 & (pm_ppp == 3'd0) & ~pm_ek[8] & pm_ea;
            // PLOAD; PFLUSH all, by function code, by function code and address
            3'd1:    pm_ok = (pm_ppp == 3'd0) ? (pm_ek[8:5] == 4'd0) & pm_fcf & pm_ea
                           : (pm_ek[9:8] == 2'd0) & ((pm_ppp == 3'd1) ? pm_low0 : (pm_ppp == 3'd4) ? pm_fcf
                                                     : (pm_ppp == 3'd6) ? pm_fcf & pm_ea : 1'b0);
            // PTEST: no address register with level 0, and none named without the A bit
            3'd4:    pm_ok = ~((pm_ppp == 3'd0) & pm_ek[8]) & ~(~pm_ek[8] & (pm_ek[7:5] != 3'd0)) & pm_fcf & pm_ea;
            default: pm_ok = 1'b0;
        endcase
    end
    assign      pm_on = pm_line & ~exf;
    // the entry in the block at UA_MMX: 0 to 2 PMOVE to a register (long word, two, word), 3 to 5 from one, 6 a command
    wire        pm_r64 = (pm_top == 3'd2) & pm_ppp[1];
    wire [2:0]  pm_code = (pm_ek[15] | pm_ek[13] & ~pm_ek[14]) ? 3'd6
                        : (pm_top == 3'd3) ? (pm_ek[9] ? 3'd5 : 3'd2)
                        : pm_ek[9] ? (pm_r64 ? 3'd4 : 3'd3) : (pm_r64 ? 3'd1 : 3'd0);
    assign      pm_xb = {UA_MMX[9:3], pm_code};
    // PTEST's address register where the code EW_R reads it; the rest as it is (the A bit, the data register of the function code)
    assign      pm_iw = {1'b1, ird[7:5], ird[11:0]};
    wire        pm_go_n = run & pm_on & (u_sp == SP_FCDATA);
    assign      mmu_op   = pm_ek[15] ? 2'd3 : (pm_top != 3'd1) ? 2'd0 : (pm_ppp == 3'd0) ? 2'd2 : 2'd1;
    assign      mmu_reg  = (pm_top == 3'd3) ? 3'd3 : (pm_top == 3'd0) ? (pm_ppp[0] ? 3'd2 : 3'd1) : pm_ppp[1] ? {2'b10, pm_ppp[0]} : 3'd0;
    assign      mmu_fd   = pm_ek[8];
    assign      mmu_rw   = pm_ek[9];
    assign      mmu_mode = pm_ppp;
    assign      mmu_mask = pm_ek[7:5];
    assign      mmu_fc   = pm_ek[4] ? pm_ek[2:0] : pm_ek[3] ? pm_fcd : pm_ek[0] ? dfc : sfc;
    assign      mmu_wdata = pm_wd;
    always @(posedge clk) begin
        pm_rd  <= pm_first & (~pm_ok | pm_noea) & ~hrst;
        pm_bad <= ~pm_ok;
        if (sgo & first & (u_sp == SP_EWLD)) pm_ek <= ird;
        if (pm_first) pm_lo <= 1'b0;
        if (run & pm_on & (u_sp == SP_DIVHI)) begin pm_wd <= {pm_wd[31:0], r0}; pm_lo <= 1'b1; end
        if (run & pm_on & (u_sp == SP_FCPROG)) pm_fcd <= r0[2:0];
        mmu_go <= pm_go_n & ~hrst;
        if (hrst) pm_bsy <= 1'b0;
        else if (pm_go_n) pm_bsy <= 1'b1;
        else if (mmu_done) pm_bsy <= 1'b0;
        if (mmu_done) pm_aw <= mmu_aw;
        // (the register's number has stood since the first word, and a flow word reads this two clocks after `pm_lo` changes)
        pm_q <= pm_ek[15] ? mmu_daddr : (pm_r64 & ~pm_lo) ? mmu_rdata[63:32] : mmu_rdata[31:0];
    end
`ifdef CR68030_STUB
    cr_mmu_stub u_mmu (.clk(clk), .rst(rst), .go(mmu_go), .op(mmu_op), .rsel(mmu_reg), .fd(mmu_fd), .wdata(mmu_wdata),
        .mode(mmu_mode), .mask(mmu_mask), .fc(mmu_fc), .rw(mmu_rw), .addr(d_addr),
        .rdata(mmu_rdata), .done(mmu_done), .cfg(mmu_cfg), .daddr(mmu_daddr));
`endif
`endif
endmodule

// ----------------------------------------------------------------------
// 33 x 33 signed multiplier from four 18 x 18 DSP blocks, registered in
// and out.  It also does the shifts and rotates: a shift is a multiply by
// a power of two, and the two halves of the product give the left and the
// right result.
// ----------------------------------------------------------------------
module cr_mulsh (
    output wire        busy_s,
    input  wire        clk, rst,
    input  wire        start_mul, mul_signed,
    input  wire        a_signed,     // the A operand is signed (signed multiply or arithmetic shift)
    input  wire        start_sh, sh_left,
    input  wire        sh_sel,       // the word is a shift word (start_sh without the 'it runs' part: for the operands)
    input  wire [1:0]  sh_type,      // 0 arithmetic, 1 logical, 3 rotate
    input  wire [5:0]  sh_cnt,
    input  wire [4:0]  sh_k,         // the shift is a multiplication by 2^sh_k
    input  wire [1:0]  size,
    input  wire [31:0] a, b,
    output wire        busy,
    output reg  [63:0] p,
    output wire [31:0] sh_res,
    output reg         sh_c, sh_v, sh_cvalid,
    output reg         mul_v
);
    // operand, extended to the operation size
    wire        sgn = a_signed;
    wire [32:0] ax = (size == 2'd0) ? {{25{sgn & a[7]}}, a[7:0]}
                   : (size == 2'd1) ? {{17{sgn & a[15]}}, a[15:0]} : {sgn & a[31], a};
    wire [32:0] bm = (size == 2'd1) ? {{17{mul_signed & b[15]}}, b[15:0]} : {mul_signed & b[31], b};
    wire [5:0] bits = (size == 2'd0) ? 6'd8 : (size == 2'd1) ? 6'd16 : 6'd32;
    wire       rot = (sh_type == 2'd3);
    wire       big = sh_cnt[5];                          // count >= 32
    wire [32:0] bs = {1'b0, 32'd1 << sh_k};
    wire [32:0] mb = sh_sel ? bs : bm;

    reg [2:0] st;
    // (A14) A shift's result is chosen in its last clock (st = 1) and goes to the word that reads it in that
    // same clock, past the result register: the unit is not busy for that clock.  The carry is there one clock
    // after the result, in time for that word's flags.  The overflow of an arithmetic shift to the left is there
    // one clock later still (it is worked out from the result register), so that shift keeps the unit busy for
    // its last clock and its word reads the register, as before.
    reg        r_sh, r_left, r_arith;
    wire       sh_pen = r_sh & (st == 3'd2) & ~(r_left & r_arith);     // the next clock is such a shift's last
    reg        sh_l;                              // a shift's last clock
    always @(posedge clk) sh_l <= ~rst & ~(start_mul | start_sh) & sh_pen;
    (* keep *) reg busy_rs;              // (A10) ... and once more for the stream
    assign busy_s = busy_rs;
    always @(posedge clk) busy_rs <= ~rst & (start_mul | start_sh | ((st != 3'd0) & (st != 3'd1) & ~sh_pen));
    (* keep *) reg busy_r;               // (A10) its only reader is the stall logic: it stands there, and `st` here
    assign busy = busy_r;
    reg        r_rot, r_big, r_zero, r_a0, r_c32, r_over, r_gt, r_sgn;
    reg [1:0]  r_size;
    reg [2:0]  r_nzp;
    wire       r_nz = r_nzp[0] | (r_nzp[1] & (r_size != 2'd0)) | (r_nzp[2] & r_size[1]);   // the operand is not zero
    always @(posedge clk) begin
        if (rst) begin st <= 3'd0; busy_r <= 1'b0; end
        else if (start_mul | start_sh) begin st <= start_sh ? 3'd2 : 3'd3; busy_r <= 1'b1; end
        else if (st != 3'd0) begin st <= st - 3'd1; busy_r <= (st != 3'd1) & ~sh_pen; end
        if (start_mul | start_sh) begin
            r_sgn <= mul_signed; r_sh <= start_sh; r_left <= sh_left; r_rot <= rot; r_big <= big; r_size <= size;
            r_zero <= (sh_cnt == 6'd0); r_arith <= (sh_type == 2'd0); r_a0 <= a[0];
            r_nzp <= {a[31:16] != 16'd0, a[15:8] != 8'd0, a[7:0] != 8'd0};
            r_c32 <= (sh_cnt == 6'd32);
            r_over <= (sh_cnt > 6'd32);
            r_gt <= (sh_cnt > bits);              // every bit of the operand has left on the left
        end
    end

    wire [17:0] a_lo = {2'b00, ax[15:0]}, a_hi = {ax[32], ax[32:16]};
    wire [17:0] b_lo = {2'b00, mb[15:0]}, b_hi = {mb[32], mb[32:16]};
    wire [35:0] p_ll, p_lh, p_hl, p_hh;
    cr_mul18 m_ll (.clk(clk), .a(a_lo), .b(b_lo), .p(p_ll));
    cr_mul18 m_lh (.clk(clk), .a(a_lo), .b(b_hi), .p(p_lh));
    cr_mul18 m_hl (.clk(clk), .a(a_hi), .b(b_lo), .p(p_hl));
    cr_mul18 m_hh (.clk(clk), .a(a_hi), .b(b_hi), .p(p_hh));
    wire signed [36:0] mid = $signed(p_lh) + $signed(p_hl);
    wire signed [65:0] full = ($signed(p_hh) <<< 32) + ($signed({{29{mid[36]}}, mid}) <<< 16)
                            + $signed({30'd0, p_ll});
    reg [65:0] pf;
    always @(posedge clk) pf <= full;
    // (A14) A shift multiplies by one power of two, so of the four partial products at most two are not zero
    // and those two have no bit in common: the sum is their OR, one level of logic, and a shift takes its
    // result from there, one clock before a multiplication's sum is registered.
    wire [35:0] mid_o = p_lh | p_hl;
    wire [65:0] fo = {p_hh[33:0], 32'd0} | {{14{mid_o[35]}}, mid_o, 16'd0} | {30'd0, p_ll};
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && r_sh && (st == 3'd1) && (fo !== full)) $display("CHECK shift sum");
`endif

    // result selection, one clock after the sum
    wire [31:0] lo = fo[31:0], hi = fo[63:32];
    wire [31:0] rotv = (r_size == 2'd0) ? {24'd0, lo[7:0] | lo[15:8]}
                     : (r_size == 2'd1) ? {16'd0, lo[15:0] | lo[31:16]} : (lo | hi);
    wire        c_left = (r_size == 2'd0) ? lo[8] : (r_size == 2'd1) ? lo[16] : fo[32];
    wire        msb_rot = (r_size == 2'd0) ? rotv[7] : (r_size == 2'd1) ? rotv[15] : rotv[31];
    // (A5b) The overflow flags are worked out in the clock after the result: the first word that can use
    // them reads the result in that clock and takes the flags in the next.
    // (A14) A shift's overflow comes from the registered sum, which holds the shift's product in exactly that
    // clock (the multipliers run on); a multiplication's from the product register.
    wire [65:0] pr = pf;
    reg         shv_ld;
    always @(posedge clk) shv_ld <= r_sh & (st == 3'd1);
    wire        same_hi = (pr[65:31] == 35'd0) | (pr[65:31] == {35{1'b1}});
    wire        same_w = same_hi & ((pr[30:15] == 16'd0 & ~pr[31]) | (pr[30:15] == 16'hFFFF & pr[31]));
    wire        same_b = same_w & ((pr[14:7] == 8'd0 & ~pr[15]) | (pr[14:7] == 8'hFF & pr[15]));
    wire        fits = (r_size == 2'd0) ? same_b : (r_size == 2'd1) ? same_w : same_hi;
    always @(posedge clk) begin
        // (any other shift clears it at once: its word may take the flags a clock earlier)
        if (shv_ld | ~(r_left & r_arith)) sh_v <= ~r_rot & r_left & r_arith & ~r_zero & (r_big ? r_nz : ~fits);
        // the product does not fit in 32 bits (signed: is not the sign extension of its low half)
        mul_v <= r_sgn ? ~((p[63:31] == 33'd0) | (p[63:31] == {33{1'b1}})) : (p[63:32] != 32'd0);
    end
    // (count 0 to the right: the product by 2^32 is not used, the low half is the operand)
    wire [31:0] sh_n = r_rot ? rotv : r_left ? (r_big ? 32'd0 : lo) : (r_zero ? lo : hi);
    reg  [31:0] sh_rr;
    assign sh_res = sh_l ? sh_n : sh_rr;
    // The multipliers run every clock; the results are taken once, in the last
    // clock of an operation, and then hold until the next one.
    // (the product register is loaded by a shift too, with a sum that is not its own: nothing reads it then)
    always @(posedge clk) if (st == 3'd1) begin
        p <= pf[63:0];
        sh_cvalid <= ~r_zero & ~r_rot;
        sh_rr <= sh_n;
        if (r_rot)       sh_c <= ~r_zero & (r_left ? rotv[0] : msb_rot);
        else if (r_left) sh_c <= ~r_zero & (r_big ? (r_c32 & (r_size == 2'd2) & r_a0) : (~r_gt & c_left));
        else             sh_c <= ~r_zero & ~(r_over & ~r_arith) & fo[31];
    end
endmodule

// 18 x 18 signed multiplier with input and output registers (one DSP block)
module cr_mul18 (input wire clk, input wire [17:0] a, b, output wire [35:0] p);
`ifdef CR68020_FPU
`ifdef YOSYS
`define CR_DSP_REGS
`endif
`endif
`ifdef CR_DSP_REGS
    // (A10) the block's own input and output registers, named by hand: Yosys leaves them outside, and the wires to them were as long as a path may be
    MULT18X18D #(.REG_INPUTA_CLK("CLK0"), .REG_INPUTA_CE("CE0"), .REG_INPUTA_RST("RST0"), .REG_INPUTB_CLK("CLK0"), .REG_INPUTB_CE("CE0"), .REG_INPUTB_RST("RST0"),
            .REG_OUTPUT_CLK("CLK0"), .REG_OUTPUT_CE("CE0"), .REG_OUTPUT_RST("RST0")) m (
            .CLK0(clk), .CE0(1'b1), .RST0(1'b0), .SIGNEDA(1'b1), .SIGNEDB(1'b1), .SOURCEA(1'b0), .SOURCEB(1'b0),
            .A0(a[0]), .A1(a[1]), .A2(a[2]), .A3(a[3]), .A4(a[4]), .A5(a[5]), .A6(a[6]), .A7(a[7]), .A8(a[8]), .A9(a[9]), .A10(a[10]), .A11(a[11]),
            .A12(a[12]), .A13(a[13]), .A14(a[14]), .A15(a[15]), .A16(a[16]), .A17(a[17]),
            .B0(b[0]), .B1(b[1]), .B2(b[2]), .B3(b[3]), .B4(b[4]), .B5(b[5]), .B6(b[6]), .B7(b[7]), .B8(b[8]), .B9(b[9]), .B10(b[10]), .B11(b[11]),
            .B12(b[12]), .B13(b[13]), .B14(b[14]), .B15(b[15]), .B16(b[16]), .B17(b[17]),
            .P0(p[0]), .P1(p[1]), .P2(p[2]), .P3(p[3]), .P4(p[4]), .P5(p[5]), .P6(p[6]), .P7(p[7]), .P8(p[8]), .P9(p[9]), .P10(p[10]), .P11(p[11]),
            .P12(p[12]), .P13(p[13]), .P14(p[14]), .P15(p[15]), .P16(p[16]), .P17(p[17]), .P18(p[18]), .P19(p[19]), .P20(p[20]), .P21(p[21]), .P22(p[22]), .P23(p[23]),
            .P24(p[24]), .P25(p[25]), .P26(p[26]), .P27(p[27]), .P28(p[28]), .P29(p[29]), .P30(p[30]), .P31(p[31]), .P32(p[32]), .P33(p[33]), .P34(p[34]), .P35(p[35]));
`else
    reg signed [17:0] ar, br;
    reg signed [35:0] pr;
    always @(posedge clk) begin ar <= a; br <= b; pr <= ar * br; end
    assign p = pr;
`endif
endmodule

// ----------------------------------------------------------------------
// unsigned 64 / 32 divider, one bit per clock (32 clocks)
// ----------------------------------------------------------------------
// one 2-to-1 multiplexer that the synthesis leaves as it is (a lookup table of the ECP5)
module cr_mux2 (input wire a, b, s, output wire y);
`ifdef YOSYS
    LUT4 #(.INIT(16'hCACA)) u (.A(a), .B(b), .C(s), .D(1'b0), .Z(y));
`else
    assign y = s ? b : a;
`endif
endmodule

module cr_div (
    input  wire        clk, rst,
    input  wire        ld_hi, go,
    input  wire        rox, rox_left, rox_x,     // rotate lo through X by rox_cnt places
    input  wire [5:0]  rox_cnt,
    input  wire [1:0]  size,
    input  wire [31:0] hi, lo, dv,
    output wire        busy, busy_nx,
    output wire [31:0] q, rem,
    output wire        xo
);
    reg [32:0] rr;
    reg [31:0] qq, dd;
    reg [5:0]  cnt;
    reg        busy_r;
    // The quotient register doubles as the rotate-through-X register: one
    // place per clock, to the left or to the right, with X in rx.
    reg        rm, rl, rx;
    reg [1:0]  rsz;
    assign xo = rx;
    wire       msb = (rsz == 2'd0) ? qq[7] : (rsz == 2'd1) ? qq[15] : qq[31];
    assign busy = busy_r;
    // (A10) `busy` of the next clock, for a flag that joins it with another unit's
    assign busy_nx = ~rst & (busy_r ? (cnt != 6'd1) : (go | (rox & (rox_cnt != 6'd0))));
`ifdef CR_CHECK
    always @(posedge clk) if (!rst && busy_r && (go | rox | ld_hi)) $display("CHECK div busy");
`endif
    assign q = qq;
    assign rem = rr[31:0];
    wire [32:0] sh = {rr[31:0], qq[31]};
    wire [33:0] df = {1'b0, sh} - {2'b00, dd};
    always @(posedge clk) begin
        if (rst) begin cnt <= 6'd0; busy_r <= 1'b0; end
        else if (busy) begin cnt <= cnt - 6'd1; busy_r <= (cnt != 6'd1); end
        else if (go) begin cnt <= 6'd32; busy_r <= 1'b1; end
        else if (rox) begin cnt <= rox_cnt; busy_r <= (rox_cnt != 6'd0); end
        // (A10) A new operation starts only when the last one is done: what a running one does is asked
        // first, so that the start signals, which wait for `kill`, stay out of its data path.
        if (go) begin dd <= dv; rm <= 1'b0; end
        if (rox) begin rm <= 1'b1; rl <= rox_left; rsz <= size; end
        if (~busy) begin
            if (ld_hi) rr <= {1'b0, hi};
            if (go | rox) begin qq <= lo; rx <= rox_x; end
        end else if (rm) begin
            if (rl) begin qq <= {qq[30:0], rx}; rx <= msb; end
            else begin
                qq <= {rx, qq[31:17], (rsz == 2'd1) ? rx : qq[16], qq[15:9], (rsz == 2'd0) ? rx : qq[8], qq[7:1]};
                rx <= qq[0];
            end
        end else begin
            rr <= df[33] ? sh : df[32:0];
            qq <= {qq[30:0], ~df[33]};
        end
    end
endmodule

`default_nettype wire
