// cr_fpu: the floating-point unit, a 68882 to software (session A10, parts 2 to 4).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from docs/FPU_SPEC.md and
// docs/FPU_ARCH.md.  No source of any other FPU was read.
//
// What runs: every arithmetic instruction, the transcendental functions included, from a register or from memory in the
// formats B, W, L, S, D, X and P, in all four rounding modes and three precisions; FMOVECR; FMOVE to an EA in the same
// formats, the moves of the control registers and of FP0 to FP7, and what FSAVE and FRESTORE need.  Command words that
// do not exist must not be sent (cr68020.v takes the line-F trap for them).
//
// The transcendental functions and packed decimal are macro programs made of the unit's own instructions:
// tools/ucode/fpmacro.py.  `stop` abandons an FMOD or FREM for an interrupt (O-32).
//
// Exceptions: `due` says that the next arithmetic instruction or conditional has to trap, `vl` with which vector.
//
// **Provisional until the owner's 68882 has been asked** (docs/FPU_SPEC.md F-8, F-27 to F-31): the state after a reset,
// and what the state frames hold.  The frames are made in one place, "The state frames" near the end.
//
// Command words of class 001 do not exist in the 68882.  The core uses them inside, bits 9-7 say for what:
//   0 FSAVE begins: the exceptional operand to B.  1 a null frame was restored: the state after a reset.
//   2 an idle frame was restored: B is the exceptional operand, the two words given after it the flags and the command word.
//   3 the pending exception is cleared.  4 FRESTORE: three words to B.
//
// Numbers inside: sign, 17-bit signed exponent with the bias of extended precision, 72-bit mantissa with the
// integer bit on top.  An exponent field of 0 is nothing special.
//
// Microcode: tools/ucode/fpucode.py.  A jump has one delay slot.

`default_nettype none

module cr_fpu #(parameter UCODE = "gen/fpu_ucode.hex", parameter RFINIT = "gen/fpu_rf.hex",
                parameter MCODE = "gen/fpu_macro.hex") (
    input  wire        clk, rst,
    input  wire        cmd_v,        // `cmd` is a command word that this unit runs
    input  wire [15:0] cmd_n,        // ... in the clock after this one: it is taken in every clock
    input  wire [31:1] pc,           // address of the instruction, for FPIAR
    input  wire        op_v,         // an operand word from the core, most significant first
    input  wire        op_last,      // ... and it is the last one
    input  wire [31:0] op_d,         // (bytes and words right-justified)
    output reg         busy,         // the core has to wait
    output wire        busy_nx,      // the same for the next clock (A10: the core keeps it in a register of its own)
    output wire        end_nx,       // it ends with the next clock for certain: `busy_nx` will be low then
    output wire        end_c_nx,     // ... and the word that ends it is the last one that writes FPSR (a compare)
    input  wire [1:0]  q_sel,        // which word of the result the core wants: 0 to 2 of an extended number
    input  wire [3:0]  q_ix,         // ... which long word of a state frame
    output reg  [31:0] q,
    input  wire        cnd_v,        // a conditional runs, with this predicate; it raises BSUN
    input  wire        cnd_bsun,
    input  wire [4:0]  cnd_p,
    input  wire        take,         // the exception of an FMOVE to an EA is taken
    input  wire        wr_v,         // an instruction's command word (`cmd_n` a clock ago) or predicate (`cnd_p`) was written, whatever becomes of it
    input  wire        wr_c,         // ... it is a predicate
    input  wire        wr_ia,        // ... line F is taken for the addressing mode of a command that exists: FPIAR is loaded all the same (F-6)
    input  wire        stop,         // the instruction is abandoned (only while `long_o`)
    input  wire        kill,         // the core takes a bus error: a store in packed decimal is not worked out any further
    output reg         long_o,       // an FMOD or FREM with more than 256 steps to go: it may be abandoned
    output wire [3:0]  cc,           // N Z I NAN
    output wire        en_bsun, en_any,
    output wire        any,          // EXC and the enables have a bit in common
    output reg         due,          // ... and it has not been dealt with: the next instruction has to report it
    output reg  [2:0]  vl,           // its vector is 48 + vl
    output reg         null_st       // nothing has happened since the last reset
);
`include "gen/fpu_fields.vh"

    // ---- command ------------------------------------------------------------------------------------------
    reg  [15:0] cw;
    reg  [15:0] cmd;
    always @(posedge clk) cmd <= cmd_n;
    wire [2:0]  ccls = cmd[15:13];
    wire        cld  = (ccls == 3'd1) & cmd[9];                                          // FRESTORE's operand
    wire        ccr  = (ccls == 3'd2) & (&cmd[12:10]);                                    // FMOVECR: a move from a page of constants, at the offset
    wire        cmem = ((ccls == 3'd2) & ~ccr) | (ccls == 3'd6) | cld;
    // (F-24) The offsets of FMOVECR that the manual does not name, $01 to $0A and $10 to $2F: the chip's ROM holds patterns there
    // that are loaded as they are.  $0F is the manual's 0.0, and $40 to $7F never come here (line F, the core's).
    function crpat(input [6:0] o); crpat = (o[5:4] != 2'd3) & ((o[5:4] != 2'd0) | ((o[3:0] != 4'd0) & (o[3:0] < 4'd11))); endfunction
    reg         o_cr, o_crp, o_lg;                                                            // FMOVECR; ... of a pattern
    reg         cgo;                                                                      // it starts without an operand
    always @(posedge clk) cgo <= (cmd_n[15:13] == 3'd0) | ((cmd_n[15:13] == 3'd2) & (&cmd_n[12:10])) | ((cmd_n[15:13] == 3'd3) & (cmd_n[12:10] != 3'd7))
                               | (cmd_n[15:13] == 3'd7) | ((cmd_n[15:13] == 3'd1) & ~cmd_n[9]);
    wire        cmint = (cmd[12:10] == 3'd0) | (cmd[12:10] == 3'd4) | (cmd[12:10] == 3'd6);
    reg         o_add, o_sub, o_mul, o_cmp, o_tst, o_abs, o_neg, f_rf, f_int, f_s, f_d;
    reg         o_div, o_sgl, o_mod, o_rem, o_scl, o_sqrt, o_irz, o_gexp, o_gman;        // (o_mul, o_div: FSGLMUL, FSGLDIV too)
    reg         o_dm, o_sge;            // o_div or o_mod; o_sqrt, o_gexp or o_gman
    reg         o_xp;                   // FINT, FINTRZ, FGETMAN: FPCR's precision and its range do not count (F-15)
    reg         o_st, st_x, st_i;       // FMOVE to an EA; in the format X; in an integer format
    reg  [2:0]  fmt;
    wire        pkd = (fmt == 3'd3) | (fmt == 3'd7);                                      // packed decimal (a store with the k-factor in Dn: 7)
    reg         iph;                    // the result is being rounded to an integer
    wire        cst = (ccls == 3'd3);
    // The operation.  The redundant codes (F-4: what each of them does is a guess, made here and in CODE of fpucode.py, nowhere
    // else): $05 is $04, $1B $1A, $29 to $2F are $28; $38 to $3F are FTST if bit 1 is set and FCMP if not.
    reg  [5:0]  cop;                   // (made with ent_c below, a clock before it is used)
    wire        csub = (cop[5:3] == 3'd5), ctc = (cop[5:3] == 3'd7);
    always @(posedge clk) begin
        if (rst) cw <= 16'h2880;
        else if (cmd_v) begin
            cw <= cmd;
            o_st <= cst; st_x <= cst & (cmd[12:10] == 3'd2); st_i <= cst & cmint;
            f_rf  <= ~cmem; fmt <= cmd[12:10];
            f_int <= cmint;
            f_s   <= (cmd[12:10] == 3'd1); f_d <= (cmd[12:10] == 3'd5);
            o_cr  <= ccr; o_crp <= ccr & crpat(cmd[6:0]);
            o_lg  <= ~cmd[15] & ~cmd[13] & ~ccr & (cmd[6:2] == 5'b00101) & (cmd[1:0] != 2'd3);
        end else if (uw[U_IEXP]) begin f_rf <= 1'b0; f_int <= 1'b1; end
        else if ((uw[U_RADR] & uw[U_IPC]) | mst) begin f_rf <= 1'b1; f_int <= 1'b0; end     // (B from the register file from now on)
        if (go) begin
            o_add <= (cop == 6'h22); o_sub <= csub; o_mul <= (cop == 6'h23) | (cop == 6'h27);
            o_cmp <= ctc & ~cop[1]; o_tst <= ctc & cop[1]; o_abs <= (cop == 6'h18); o_neg <= (cop[5:1] == 5'h0D);
            o_div <= (cop == 6'h20) | (cop == 6'h24); o_sgl <= (cop == 6'h24) | (cop == 6'h27);
            o_mod <= (cop == 6'h21) | (cop == 6'h25); o_rem <= (cop == 6'h25); o_scl <= (cop == 6'h26);
            o_sqrt <= (cop[5:1] == 5'h02); o_irz <= (cop == 6'h03); o_gexp <= (cop == 6'h1E); o_gman <= (cop == 6'h1F);
            o_xp <= (cop == 6'h01) | (cop == 6'h03) | (cop == 6'h1F);
            o_dm <= (cop == 6'h20) | (cop == 6'h24) | (cop == 6'h21) | (cop == 6'h25); o_sge <= (cop[5:1] == 5'h02) | (cop == 6'h1E) | (cop == 6'h1F);
        end
        if (go) iph <= (cmd_v & cst & cmint) | (cop == 6'h01) | (cop == 6'h03) | (cop == 6'h26);
        else if (uw[U_IPC]) iph <= 1'b0;
    end
    // Where its program starts (a command with operands: with the last of them) is made of its own bits, two words of microcode
    // for each: tools/ucode/fpucode.py, TABLE and OTHER.
    wire [2:0]  ncl = cmd_n[15:13];
    wire        nint = (cmd_n[12:10] == 3'd0) | (cmd_n[12:10] == 3'd4) | (cmd_n[12:10] == 3'd6);
    wire [3:0]  nix = ncl[2] ? {2'b11, ncl[1:0]} : ncl[1] ? {2'b10, (cmd_n[12:10] == 3'd2) | npk, nint | npk} : {1'b0, cmd_n[9:7]};
    reg         pgo;                   // a program starts that works out the exceptional operand, or an instruction of a macro program
    reg         mst;                   // (the second of them)
    wire        go = cmd_v | mst;      // an instruction's operation is there
    reg         xev;
    wire        start_i = (cmd_v & cgo) | (op_v & op_last);
    wire        start = start_i | pgo;
    reg  [9:0]  ent_m;
    // A store whose EA meets a bus error (a pointer in memory) is begun again later, and the handler may use the FPU before.  Only one in
    // packed decimal is still running by then, and its macro program would get in the way of the next command: so it ends here.
    reg  [3:0]  kq;                    // (until the words on their way out of the ROM have gone by)
    wire        stp = stop | kq[0];
    // (worked out while the command is on its way into `cmd`, so that the ROM's address starts at a register)
    reg  [9:0]  ent_c;
    wire        npk = ncl[1] & (cmd_n[11:10] == 2'd3) & ~(~ncl[0] & cmd_n[12]);      // packed decimal, in or out
    wire        ncrp = (ncl == 3'd2) & (&cmd_n[12:10]) & crpat(cmd_n[6:0]);              // FMOVECR of a pattern: FMOVEM's program, which changes nothing
    wire [5:0]  nop = cmd_n[5:0] & {6{~(ncl[1] & (cmd_n[11:10] == 2'd3))}};   // (0 for FMOVECR, and for a packed operand: first it is converted)
    always @(posedge clk) begin
        ent_c <= mg ? ((o_st & mw[0] & ~mw[1]) ? {5'b10111, 4'd6, 1'b0} : (~mbr & (mw[8:5] != 4'd0)) ? {5'b10110, mw[8:5], 1'b0}        // (a routine it names: MTAB)
                                                                        : {3'b110, mrd ? cw[5:0] : mw[35:30], 1'b0})
               : (~ncl[2] & ~ncl[0]) ? (npk ? {5'b10111, 4'd5, 1'b0} : ncrp ? {5'b10111, 4'd7, 1'b0} : {2'b11, ncl[1] & nint, nop, 1'b0}) : {5'b10111, nix, 1'b0};
        cop <= mg ? (mrd ? cw[5:0] : mw[35:30]) : nop & {6{~ncl[2] & ~ncl[0]}};                                // (0 for every command that is not an operation)
    end
    wire [9:0]  ent_x;
    always @(posedge clk) if (cmd_v) ent_m <= ent_c; else if (xev) ent_m <= ent_x; else if (stp) ent_m <= A_STOP;

    // ---- sequencer --------------------------------------------------------------------------------------------
    (* ram_style = "block" *) reg [71:0] urom [0:1023];
    initial $readmemh(UCODE, urom);
    reg  [71:0] uo, uw;
    reg  [9:0]  upc;
    wire [4:0]  jc = uw[U_JC +: 5];
    reg         taken;
    reg         start_q;               // the word before the first one of a program still acts: its jump does not
    wire [9:0]  ua = start ? (go ? ent_c : ent_m) : (taken & ~start_q) ? uw[U_NEXT +: 10] : upc + 10'd1;
    always @(posedge clk) begin
        uo <= urom[ua];
        uw <= rst ? 72'd0 : uo;
        upc <= rst ? A_XNULL - 10'd1 : ua;         // (a reset ends with that program)
        start_q <= start;
    end

    // ---- macro programs: the transcendental functions (tools/ucode/fpmacro.py) ----------------------------------------
    // The function's microcode leaves the argument in a temporary and in B and jumps with J_MACRO.  From there each macro word is one
    // of the unit's own instructions on temporaries, started when the one before it writes its result; a branch takes three clocks.
    // The temporaries have 72 bits and 17 of exponent, cut and not rounded (`mx`); the last word's result is the function's.
    (* ram_style = "block" *) reg [35:0] mrom [0:1023];
    initial $readmemh(MCODE, mrom);
    reg  [35:0] mq, mw;
    reg  [9:0]  mpc;
    reg         mg, md1, md2;          // the word in `mw` is looked at; the clocks after a branch
    reg         mfn;                   // a macro program runs or has run in this command
    reg         mnl;                   // ... and its last instruction has not begun
    reg         mx;                    // the instruction's result is a temporary
    reg         minx, mto;             // inexact whatever the last step says (F-22); the result goes to FPc (FSINCOS)
    reg  [4:0]  m_a, m_d;
    reg         sx, zx;                // sign of the argument; it is a zero
    reg         xen;                   // an exponent of $7FFF means infinity or NaN: not so in a macro program, unless its argument is one
    reg  [9:0]  rdf;                   // what the register file reads if nobody else asks: B, then A
    // (J_MEV: a routine asks for the next macro word while it still runs; that word's routine begins four clocks later, and the
    // three words in between still act)
    wire        mev = (jc == J_MACRO) | (mnl & ((jc == J_MEV) | uw[U_WR] | uw[U_SPEC] | uw[U_CC]));
    wire        mbr = mw[3];
    wire        kx = kq != 4'd0;
    // Packed decimal: the operand is converted first, and rounded with FPCR's mode into a temporary (`mrn`); then the word `mrd` starts
    // the instruction itself, with that as its source.  A store ends with the program PUT of the microcode.
    wire        mrd = mbr & (&mw[20:17]);
    reg         mrn, mrq;
    reg         spk;                   // `sx` has the operand's sign already
    reg         pix;                   // the conversion was inexact
    wire        mgo = mg & (~mbr | mrd);
    reg         mtk;
    // (EL: the number written last, the argument at first, is below 2^n in size, n in the word; K0: e^x has k = 0)
    reg  [16:0] wex;
    reg         mzq;
    wire [6:0]  eln = {mw[13], mw[10:5]};
    wire [16:0] wexn;                  // (the write of the instruction before is under way when its successor's word is looked at)
    wire [17:0] wdf = {wexn[16], wexn} - 18'd16383 - {{11{eln[6]}}, eln};
    reg         mk;                    // FSCALE by the k of e^x: the integer latch without its last 7 bits, to the nearest
    wire        k0;
    reg  [1:0]  mcc;                   // less, equal: the last compare's, until the next one
    always @* begin
        case (mw[20:17])
            4'd0:    mtk = 1'b1;
            4'd1:    mtk = mcc[1];
            4'd2:    mtk = mcc[0];
            4'd3:    mtk = sx;
            4'd4:    mtk = zrob;
            4'd5:    mtk = xb;
            4'd6:    mtk = nanb;
            4'd7:    mtk = i_m[0];
            4'd8:    mtk = i_m[1];
            4'd9:    mtk = cw[0];
            4'd10:   mtk = cw[1];
            4'd11:   mtk = cw[3];
            4'd12:   mtk = cw[4];
            4'd13:   mtk = cw[5];
            default: mtk = mw[12] ? wdf[17] : mw[13] ? k0 : mw[11] ? o_st : ow0[30];
        endcase
        if (mw[16]) mtk = ~mtk;
    end
    always @(posedge clk) begin
        mq <= mrom[mpc]; mw <= mq;
        if (uw[U_CC]) mcc <= q_ccn[3:2];
        if (cmd_v) mpc <= {3'd0, cop, 1'b0}; else if (mg) mpc <= mrd ? {3'd0, cw[5:0], 1'b0} : (mbr & mtk) ? {mw[15], mw[29:21]} : mpc + 10'd1;
        md1 <= mg & mbr & ~mrd & ~kx; md2 <= md1 & ~kx; mg <= ~rst & ~kx & (mev | md2); mst <= mgo & ~kx;
        kq <= {kq[2:0], kill & busy & o_st & pkd & ~xph & ~rst};
        if (go) spk <= 1'b0; else if (uw[U_IEXP] & ~uw[U_IABS]) spk <= 1'b1;
        if (((jc == J_MACRO) & ~spk) | (uw[U_IEXP] & ~uw[U_IABS])) sx <= sb;
        if (((jc == J_MACRO) & ~spk) | (uw[U_IEXP] & ~uw[U_IABS])) zx <= zrob;
        if (rst | cmd_v | (mg & mrd)) xen <= 1'b1; else if (jc == J_MACRO) xen <= xb;
        if (rst | cmd_v | kx | (mg & mrd)) begin mfn <= 1'b0; mnl <= 1'b0; end
        else if (jc == J_MACRO) begin mfn <= 1'b1; mnl <= 1'b1; end
        else if (mgo) mnl <= ~mw[0] | mw[1];
        if (rst | cmd_v | kx) begin mx <= 1'b0; mrn <= 1'b0; minx <= 1'b0; mto <= 1'b0; mk <= 1'b0; end
        else if (mgo) begin mx <= ~mw[0] & ~mw[1] & ~mbr; mrn <= mw[0] & mw[1]; minx <= mw[4] & ~mbr; mto <= mw[1] & ~mw[0]; mk <= mw[10] & ~mbr; end
        mrq <= mrd;
        if (cmd_v) pix <= 1'b0; else if (uw[U_WR] & mrn) pix <= (inex & ~rz) | inx0;
        if (mgo) begin m_a <= mw[20:16]; m_d <= mw[15:11]; end
        // (a table's entry is chosen by the integer that the last FINT left: its last 8 bits, or 7 for the tables of e^x)
        if (cmd_v) rdf <= {7'd0, cmd[9:7]};
        else if (mg) rdf <= {mw[9] & ~mbr, mw[29], mw[28:21] | ({8{mw[2]}} & {i_m[7] & ~mw[10], i_m[6:0]})};
        else if (mst) rdf <= mrq ? {7'd0, cw[9:7]} : {5'b00001, m_a};
    end

    // ---- control registers -----------------------------------------------------------------------------------------
    reg  [15:4] fpcr;
    reg  [27:3] fpsr;
    reg  [31:0] fpiar;
    wire [1:0]  rmode = fpcr[5:4] & {2{~mx}};
    // Precision of the result: what FPCR says (3 is double, F-9), a store's format, single for FSGLMUL and FSGLDIV,
    // whose range stays the extended one.  p_x and p_s are the place where it is rounded: an integer at the extended one.
    wire        b_x = o_st ? ~f_s & ~f_d : mx | mrn | o_xp | (fpcr[7:6] == 2'd0), b_s = o_st ? f_s : ~mx & ~mrn & ~o_xp & (fpcr[7:6] == 2'd1);
    reg         p_x, p_s, r_rz, px_q;
    always @(posedge clk) begin
        px_q <= b_x | o_sgl | o_st;
        // (SUBF in a word that rounds: to 64 bits, whatever the precision; in a store only if it is not to be rounded at all)
        p_x <= iph | (b_x & ~o_sgl) | (uo[U_SUBF] & (~o_st | uo[U_NORUP])); p_s <= ~iph & (b_s | o_sgl) & ~(uo[U_SUBF] & (~o_st | uo[U_NORUP]));
        r_rz <= iph & o_irz;
    end

    // ---- operands from memory: shifted in, so that the last word is always in ow2 -----------------------------------
    reg  [31:0] ow0, ow1, ow2;
    always @(posedge clk) if (op_v) begin ow0 <= ow1; ow1 <= ow2; ow2 <= op_d; end
    reg  [16:0] dba;                    // eB - eA
    reg  [64:0] rq;                    // rounded mantissa with its carry
    // (packed decimal: the k-factor of a store; the first digit and those of the exponent)
    wire [6:0]  kf = fmt[2] ? ow2[6:0] : cw[6:0];
    wire        kbig = o_st & pkd & ~kf[6] & (kf[5] | (kf[4] & (kf[3:1] != 3'd0)));                    // more than 17 digits asked for
    wire [31:0] ixp = o_st ? {{26{kf[6]}}, kf[5:0]} : {12'd0, ow0[3:0], 4'd0, ow0[27:16]};
    wire [31:0] ix = uw[U_IEXP] ? {{15{dba[16]}}, dba} : uw[U_ICAP] ? rq[31:0] : (fmt == 3'd6) ? {{24{ow2[7]}}, ow2[7:0]} : (fmt == 3'd4) ? {{16{ow2[15]}}, ow2[15:0]} : pkd ? ixp : ow2;
    reg         i_s;
    reg  [31:0] i_m;
    assign      k0 = (i_m[31:6] == 26'd0) | (&i_m[31:6]);
    reg         hz1, hz2, hz3, iz;     // an integer to be stored: bits 63-32, 31-16, 15-8, 31-0 are zero
    wire        ineg = uw[U_ICAP] ? sb : ix[31];
    // ... and, one clock later, the largest one there is if it does not fit
    wire        i_ov, i_lim = uw[U_WR] & st_i & i_ov & ~nanb;
    wire [31:0] i_top = {(fmt == 3'd0) ? sb : ~sb, {15{~sb}}, (fmt == 3'd4) ? sb : ~sb, {7{~sb}}, (fmt == 3'd6) ? sb : ~sb, {7{~sb}}};
    wire [33:0] i_mag;
    cr_addsub #(.P(17)) u_mag (.a({1'b0, i_top & {32{i_lim}}, 1'b1}), .b({1'b0, ix, 1'b0}), .en({1'b0, {32{~i_lim}}, 1'b0}), .sub({1'b0, {33{ineg & ~i_lim}}}), .s(i_mag));
    always @(posedge clk) if (uw[U_IABS] | i_lim) i_m <= i_mag[32:1];
    always @(posedge clk) if (uw[U_IABS]) begin
        i_s <= ix[31];
        hz1 <= (rq[63:32] == 32'd0); hz2 <= (rq[31:16] == 16'd0); hz3 <= (rq[15:8] == 8'd0); iz <= (rq[31:0] == 32'd0);
    end

    // ---- register file: FP0 to FP7, later constants and temporaries ----------------------------------------------------
    // Read: address, memory, output register.  The source is addressed with the command, the destination after it.
    // (The speed round: 1,024 words of 90 bits, five block RAMs, where 512 of 108, 18 of them unused, took three.  The upper half holds the
    // polynomials' coefficients and tables; only a macro word can name it.)
    (* ram_style = "block" *) reg [89:0] rf [0:1023];
    initial $readmemh(RFINIT, rf);
    reg  [89:0]  rfo, rfq;
    reg          we;
    reg  [9:0]   wadr;
    reg  [89:0]  wdr;                  // the result, if it neither overflowed nor vanished
    reg          wz, wo, wj;             // it is a zero; it is wk, infinity or the largest number (decided beside wdr, put in behind it)
    reg  [5:0]   wk;
    wire [88:0]  wkx = {2'b00, 1'b1, {4{wk[5]}}, {3{wk[4]}}, 6'h3F, wk[3], {24{wk[2]}}, {29{wk[1]}}, {11{wk[0]}}, 8'd0};
    wire [89:0]  wd = {wdr[89], wz ? 89'd0 : wo ? {wkx[88:72], wkx[71] | wj, wkx[70:0]} : wdr[88:0]};
    assign       wexn = ~we ? wex : mzq ? 17'h10000 : wd[88:72];           // (an argument that is zero may have any exponent)
    wire [9:0]   radr = uw[U_RADR] ? {1'b0, uw[U_RAC +: 9]}
                      : (cmd_v & ccr) ? {3'b001, cmd[6:0]} : {7'd0, cmd_v ? ((ccls[1:0] == 2'd3) ? cmd[9:7] : cmd[12:10]) : 3'd0} | (rdf & {10{~cmd_v}});
    always @(posedge clk) begin
        rfo <= rf[radr];
        rfq <= rfo;
        if (we) rf[wadr] <= wd;
        mzq <= (jc == J_MACRO) & zrob;
        wex <= wexn;
`ifdef FPU_TRACE
        if (we) $display("RFW %0d %h", wadr, wd);
`endif
    end

    // ---- operand registers A (destination) and B (source) ------------------------------------------------------------------
    reg         sa, sb;
    reg  [16:0] ea, eb;
    reg  [71:0] ma, mb;
    reg         xa, za, ja, qa;        // exponent all ones; fraction zero; integer bit; quiet bit
    reg         xb, zb, jb, qb, nnb;
    reg         sla, slb;              // exponent all ones, or neither normalised nor a zero
    wire        cut24 = uw[U_T24] & o_sgl & o_mul & ja & jb & ~xa & ~xb;       // (F-17: FSGLDIV takes its operands whole)
    reg         bs;
    reg  [16:0] be;
    reg  [63:0] bm;
    always @* begin
        bs = f_int ? i_s : f_s ? ow2[31] : f_d ? ow1[31] : ow0[31];
        if (f_int) begin be = 17'd16414; bm = {i_m, 32'd0}; end
        else if (f_s) begin
            // (exponent field 0 weighs as much as 1, without the integer bit)
            be = (ow2[30:23] == 8'hFF) ? 17'h07FFF : {9'd0, ow2[30:24], ow2[23] | (ow2[30:24] == 7'd0)} + 17'd16256;
            // (F-12: an infinity and a NaN come without the integer bit, as the chip widens them)
            bm = {(|ow2[30:23]) & ~(&ow2[30:23]), ow2[22:0], 40'd0};
        end else if (f_d) begin
            be = (ow1[30:20] == 11'h7FF) ? 17'h07FFF : {6'd0, ow1[30:21], ow1[20] | (ow1[30:21] == 10'd0)} + 17'd15360;
            bm = {(|ow1[30:20]) & ~(&ow1[30:20]), ow1[19:0], ow2, 11'd0};
        end else begin be = {2'b00, ow0[30:16]}; bm = {ow1, ow2}; end
    end
    wire [16:0] bie = f_rf ? rfq[88:72] : be;
    wire [71:0] bim = f_rf ? rfq[71:0] : {bm, 8'd0};

    // (A10) "The exponent is all ones" and "the fraction is zero" for every format by itself: behind the conversion
    // above they were eight levels.
    wire        w2z = ow2[22:0] == 23'd0, w2zz = w2z & (ow2[31:23] == 9'd0), w1z = ow1[19:0] == 20'd0;
    wire        xbi = f_rf ? (&rfq[86:72]) & ~rfq[88] & xen :         // (a temporary's exponent may be negative)
                      f_int ? 1'b0 : f_s ? &ow2[30:23] : f_d ? &ow1[30:20] : &ow0[30:16];
    wire        zbi = f_rf ? rfq[70:8] == 63'd0 : f_int ? i_m[30:0] == 31'd0 : f_s ? w2z
                    : w2zz & w1z & (f_d | (ow1[30:20] == 11'd0));

    reg  [71:0] n;                     // shifter result, and what did not fit
    reg         nst;
    reg  [16:0] en;
    reg         rz;                    // the result is zero
    always @(posedge clk) begin
        if (uw[U_LDA]) begin
            sa <= rfq[89]; ea <= rfq[88:72]; ma <= rfq[71:0];
            xa <= (&rfq[86:72]) & xen; za <= (rfq[70:8] == 63'd0); ja <= rfq[71]; qa <= rfq[70];
            sla <= ((&rfq[86:72]) & ~rfq[88] & xen) | (~rfq[71] & (rfq[70:8] != 63'd0));
        end else if (cut24) ma[47:0] <= 48'd0;          // (FSGLMUL: 24 bits of each, once they are normalised)
        else if (uw[U_WBA]) begin ma <= uw[U_WBB] ? r : n;         // (both: the sum of a polynomial's step, straight from the adder)
            ea <= rz ? 17'h10000 : en; ja <= n[71]; za <= rz; sla <= xa | (~n[71] & ~rz); end
        if (uw[U_LDB]) begin
            sb <= f_rf ? rfq[89] & (jc != J_MEV) : bs; eb <= bie; mb <= bim;       // (a polynomial's u: only its size counts)
            xb <= xbi; zb <= zbi; jb <= bim[71]; qb <= bim[70];
            slb <= xbi | (~bim[71] & ~zbi);
            nnb <= ~rfq[71] & ~&rfq[86:72] & (rfq[86:72] != 15'd0);      // (a register, going out) not normalised, or a zero with an exponent
        end else if (cut24) mb[47:0] <= 48'd0;
        else if (uw[U_WBB] & ~uw[U_WBA]) begin mb <= n; eb <= rz ? 17'h10000 : en; jb <= n[71]; zb <= rz; slb <= xb | (~n[71] & ~rz); end
    end
    wire nana = xa & ~za, infa = xa & za, zroa = ~xa & za & ~ja;
    wire nanb = xb & ~zb, infb = xb & zb, zrob = ~xb & zb & ~jb;
    wire sbe = sb ^ o_sub;             // the source's sign in a sum

    wire        x_div = o_div & ~xph, x_sqr = o_sqrt & ~xph, x_mod = o_mod & ~xph;
    // ---- exponents and magnitudes compared ------------------------------------------------------------------------------------
    reg         age, aeq;              // |A| >= |B|, equal
    reg  [16:0] dab, esum, ex;
    wire [89:0] cmpd = {1'b0, ~ea[16], ea[15:0], ma} - {1'b0, ~eb[16], eb[15:0], mb};
    always @(posedge clk) begin
        if (uw[U_CMP]) begin
            // (a zero is the smaller one, whatever its exponent field says)
            age <= zrob | (~zroa & ~cmpd[89]); aeq <= (ea == eb) & (ma == mb);
            dab <= ea - eb; dba <= eb - ea;
        end
        esum <= ea + eb;
        // The result's exponent where it is made of the operands': product; quotient; root; remainder
        // (and for the exceptional operand always the product's)
        ex <= (x_div ? dab : x_sqr ? {eb[16], eb[16:1]} : x_mod ? eb : esum)
            + (x_div ? 17'd16382 : x_sqr ? 17'd8190 : x_mod ? 17'h1FFFF : 17'h1C001) + {16'd0, x_sqr & eb[0]};
    end

    // ---- adder -------------------------------------------------------------------------------------------------------------------
    // Everything goes in shifted right by one, so that a sum has room; R is the value with its point behind bit 70.
    reg  [71:0] r;
    reg         rst_;                  // sticky bit of R
    reg  [16:0] er;
    reg  [89:0] acc;
    reg         accst;
    wire [2:0]  es = uw[U_ER +: 3];
    // (A10) The adder's controls are decoded one clock early, from the microcode memory's output, and each half of the
    // adder has its own: they were 72 loads behind two levels, in front of the carry chain.  So the larger operand
    // and the signs have to be known one clock before the word that adds (they are known three clocks before).
    (* keep *) reg [1:0] xm, xmh;
    (* keep *) reg       yen, yenh, esub, esubh;
    wire        esub_n = uo[U_YEN] & ((sa ^ sbe) | uo[U_SUBF]);
    wire [1:0]  xm_n = {uo[U_XSEL + 1], uo[U_XSEL + 2] ? ~age : uo[U_XSEL]};      // (XS_BIG is the only code with bit 2)
    always @(posedge clk) begin
        xm <= xm_n; xmh <= xm_n;
        yen <= uo[U_YEN]; yenh <= uo[U_YEN];
        esub <= esub_n; esubh <= esub_n;
    end
    wire [71:0] xv1 = {1'b0, ma[71:1]}, xv2 = {1'b0, mb[71:1]}, xv3 = {1'b0, rq[63:0], 7'd0};
    wire [71:0] xv;
    assign      xv[35:0]  = (xm  == 2'd0) ? xv1[35:0]  : (xm  == 2'd1) ? xv2[35:0]  : (xm  == 2'd2) ? xv3[35:0]  : acc[53:18] | dq[35:0];            // (one of the two is zero)
    assign      xv[71:36] = (xmh == 2'd0) ? xv1[71:36] : (xmh == 2'd1) ? xv2[71:36] : (xmh == 2'd2) ? xv3[71:36] : acc[89:54] | dq[71:36];
    wire        yst = (n[0] | nst) & yen;
    wire [73:0] sum;
cr_addsub #(.P(37)) u_add (.a({1'b0, xv, 1'b1}), .b({2'b00, n[71:1], n[0] | nst}),
        .en({1'b0, {36{yenh}}, {36{yen}}, esub}), .sub({1'b0, {36{esubh}}, {36{esub}}, esub}), .s(sum));
    always @(posedge clk) if (uw[U_ADD]) begin
        r <= sum[72:1];
        rst_ <= yst | ((xm == 2'd3) & (accst | acc[17:0] != 18'd0 | (dv_nz & ~o_mod & ~o_mul)));
        er <= (es == ER_X) ? ex : (es == ER_N) ? en : ((es == ER_BIG) ? ~age : es[0]) ? eb : ea;
    end

    // ---- leading zeros of R ---------------------------------------------------------------------------------------------------------
    reg  [6:0]  lz;
    function [1:0] nz2(input [3:0] v); nz2 = {~v[3] & ~v[2], ~v[3] & (v[2] | ~v[1])}; endfunction
    function [4:0] lz16(input [15:0] v);           // {all zero, count}
        reg [3:0] z; reg [1:0] a, b;
        begin
            z = {v[15:12] == 4'd0, v[11:8] == 4'd0, v[7:4] == 4'd0, v[3:0] == 4'd0};
            a = z[3] ? nz2(v[11:8]) : nz2(v[15:12]);
            b = z[1] ? nz2(v[3:0]) : nz2(v[7:4]);
            lz16[4] = &z; lz16[3] = z[3] & z[2];
            lz16[2] = lz16[3] ? z[1] : z[3];
            lz16[1:0] = lz16[3] ? b : a;
        end
    endfunction
    wire [4:0] l4 = lz16(r[71:56]), l3 = lz16(r[55:40]), l2 = lz16(r[39:24]), l1 = lz16(r[23:8]), l0 = lz16({r[7:0], 8'd0});
    always @(posedge clk) begin
        // A zero operand takes the fast way: the result is known to be zero without counting.
        if (go) rz <= 1'b0;
        else if (uw[U_SH1] & (uw[U_EN +: 3] == EN_B)) rz <= zrob;
        else if (uw[U_SH1] & (uw[U_CNT +: 3] == CNT_TOP)) rz <= (zroa | zrob) & o_mul;
        else if (uw[U_SH1] & uw[U_EN + 2]) rz <= 1'b0;                  // (EN_A, EN_SCL: A is not zero)
        else if (uw[U_LZ]) begin
            rz <= l4[4] & l3[4] & l2[4] & l1[4] & l0[4] & ~rst_;
            lz <= ~l4[4] ? {3'd0, l4[3:0]} : ~l3[4] ? {3'd1, l3[3:0]} : ~l2[4] ? {3'd2, l2[3:0]}
                : ~l1[4] ? {3'd3, l1[3:0]} : {3'd4, l0[3:0]};
        end
    end

    // ---- shifter: to the right, in two clocks; to the left with the bits in reverse order --------------------------------------------
    function [71:0] rev(input [71:0] v); integer i; for (i = 0; i < 72; i = i + 1) rev[i] = v[71 - i]; endfunction
    reg  [16:0] tm1;                   // how far below the range N is, less one
    reg  [16:0] emin, emax;
    wire [16:0] tm1_d = emin - 17'd1 - en;
    always @(posedge clk) begin
        // (rounding to an integer: the last bit shall weigh 1)
        // (FMOVECR rounds its constant to the precision and does not look at the range: F-24)
        emin <= iph ? 17'h0403E : (b_x | o_sgl | xph | o_cr) ? 17'd0 : b_s ? 17'h03F81 : 17'h03C01;
        emax <= (b_x | o_sgl | o_cr) ? 17'h07FFE : b_s ? 17'h0407E : 17'h043FE;
        tm1 <= tm1_d;
    end
    wire        tiny = ~tm1[16] & ~rz & ~(mx & ~iph);
    wire [2:0]  sin = uw[U_SIN +: 3];
    wire [2:0]  cs = uw[U_CNT +: 3];
    wire [16:0] dif = age ? dab : dba;
    // (the first step's amount comes from here straight into 72 bits: which count it is, is decoded with the word)
    (* keep *) reg c_dif, c_lz, c_tin;
    reg         c_sb, c_sm;            // what is shifted: B; the smaller one
    always @(posedge clk) begin
        c_dif <= ~rst & (uo[U_CNT +: 3] == CNT_DIFF); c_lz <= ~rst & (uo[U_CNT +: 3] == CNT_LZ); c_tin <= ~rst & (uo[U_CNT +: 3] == CNT_TINY);
        c_sb <= (uo[U_SIN +: 3] == SIN_B) | ((uo[U_SIN +: 3] == SIN_SP) & ~q_a); c_sm <= (uo[U_SIN +: 3] == SIN_SMALL);
    end
    wire [2:0]  cnh = ({3{c_dif}} & dif[6:4]) | ({3{c_lz}} & lz[6:4]) | ({3{c_tin}} & tm1[6:4]);
    wire [6:0]  cnt = (cs == CNT_DIFF) ? dif[6:0] : (cs == CNT_LZ) ? lz : (cs == CNT_TINY) ? tm1[6:0] : {6'd0, ((cs == CNT_TOP) & ~r[71]) | ((cs == CNT_ODD) & eb[0])};
    wire        far = (cs == CNT_DIFF) ? (dif[16:7] != 10'd0) : (cs == CNT_TINY) & (tm1[16:7] != 10'd0);
    wire        sb_in = c_sb | (c_sm & age);
    wire [71:0] si = sin[1] ? (sin[0] ? {1'b0, n[71:1]} : rev(r)) : sb_in ? mb : ma;
    reg  [71:0] s1;
    reg  [4:0]  sg;                    // what falls out of the first step, by groups
    reg  [3:0]  s2c;
    reg         s_left, s_far, s_st;
    always @(posedge clk) if (uw[U_SH1]) begin
        case (cnh)
            3'd0: s1 <= si;
            3'd1: s1 <= {16'd0, si[71:16]};
            3'd2: s1 <= {32'd0, si[71:32]};
            3'd3: s1 <= {48'd0, si[71:48]};
            3'd4: s1 <= {64'd0, si[71:64]};
            default: s1 <= 72'd0;
        endcase
        sg <= {(si[71:64] != 8'd0) & (cnh > 3'd4), (si[63:48] != 16'd0) & (cnh > 3'd3), (si[47:32] != 16'd0) & (cnh > 3'd2),
               (si[31:16] != 16'd0) & (cnh > 3'd1), (si[15:0] != 16'd0) & (cnh > 3'd0)};
        s2c <= cnt[3:0]; s_left <= (sin == SIN_R); s_far <= far;
        s_st <= (sin == SIN_N) ? (n[0] | nst) : (sin == SIN_R) ? rst_ : 1'b0;
    end
    wire [71:0] s1a = s1 >> {s2c[3:2], 2'b00};
    wire [71:0] s2v = s1a >> s2c[1:0];
    reg  [14:0] lost;
    always @* begin : lose integer i; for (i = 0; i < 15; i = i + 1) lost[i] = s1[i] & (s2c > i); end
    always @(posedge clk) if (uw[U_SH2]) begin
        n <= s_left ? rev(s2v) : s_far ? 72'd0 : s2v;
        nst <= s_st | (|sg) | (|lost) | (s_far & (s1 != 72'd0));
    end
    always @(posedge clk)
        if (uw[U_SH1])
            case (uw[U_EN +: 3])
                EN_B:    en <= eb;
                // (the exceptional operand of FSCALE by 2^14 or more: F-18)
                EN_NORM: en <= (xph & (unfl ? er[16] : ~er[16] & er[15])) ? 17'd0 : er + 17'd1 - {10'd0, cnt};
                EN_MIN:  en <= emin;
                EN_A:    en <= ea;
                EN_SCL:  en <= scl;
                EN_SP:   en <= 17'h07FFF;
                default: ;
            endcase

    // FSCALE: N holds the source with its units in bit 8.  2^14 or more always overflows, -2^14 or less always underflows (F-18).
    reg  [16:0] scl;
    wire        sc_far = ~zrob & ~eb[16] & eb[14] & ((eb[13:4] != 10'd0) | (eb[3] & eb[2] & (eb[1] | eb[0])));
    always @(posedge clk)
        scl <= (sc_far & ~mfn) ? {sb, ~sb, 1'b1, ~sb, 13'd0} : ea + (mk ? i_m[23:7] : ({1'b0, n[23:8]} ^ {17{sb}})) + {16'd0, mk ? i_m[6] : sb};         // (a macro program goes to 2^16)

    // ---- multiplier: four 18 x 18 blocks in a row, 72 x 18 bits a clock ------------------------------------------------------------------
    wire [1:0]  dg = uw[U_MDIG +: 2];
    wire [17:0] dig = (dg == 2'd0) ? mb[17:0] : (dg == 2'd1) ? mb[35:18] : (dg == 2'd2) ? mb[53:36] : mb[71:54];
    wire [35:0] mp0, mp1, mp2, mp3;
    cr_umul18 u_m0 (.clk(clk), .a(ma[17:0]),  .b(dig), .p(mp0));
    cr_umul18 u_m1 (.clk(clk), .a(ma[35:18]), .b(dig), .p(mp1));
    cr_umul18 u_m2 (.clk(clk), .a(ma[53:36]), .b(dig), .p(mp2));
    cr_umul18 u_m3 (.clk(clk), .a(ma[71:54]), .b(dig), .p(mp3));
    reg  [89:0] row;
    reg  [2:0]  mv;
    always @(posedge clk) begin
        mv <= {mv[1:0], uw[U_MGO]};
        row <= {18'd0, mp2, mp0} + {mp3, mp1, 18'd0};
        if (uw[U_LDB] | uw[U_WBB]) begin acc <= 90'd0; accst <= 1'b0; end      // (an operand comes: what is there is of no use any more)
        else if (mv[2]) begin
            acc <= {18'd0, acc[89:18]} + row;
            accst <= accst | (acc[17:0] != 18'd0);
        end
    end

    // ---- divide, square root, remainder: one bit a clock ------------------------------------------------------------------------------------
    wire [71:0] dq;
    wire        dv_nz, dv_wt, dv_ge, dv_far;
    // FMOD and FREM take a clock for each power of two between their operands, up to 32,800.  An interrupt may abandon them; they change
    // nothing before their end and run again afterwards (O-32).  So that one is finished at last even if interrupts come
    // faster than it can run, the next one after seven that were abandoned is not.
    reg  [2:0]  nab;
    always @(posedge clk) begin
        long_o <= dv_far & o_mod & ~stop & ~&nab;
        if (rst | (x_end & o_mod)) nab <= 3'd0; else if (stop) nab <= nab + 3'd1;
    end
    wire [6:0]  dv_q7;
    cr_fdiv u_div (.clk(clk), .clr(go), .stop(stp), .far(dv_far), .ld(uw[U_DVLD]), .one(uw[U_DVGO]), .n(n), .d(mb), .sq(o_sqrt), .md(o_mod),
        .cnt0(o_mod ? dab : mx ? (o_sqrt ? 17'd68 : 17'd71) : (p_x | fpcr[12] | fpcr[11]) ? 17'd65 : p_s ? 17'd25 : 17'd54), .waiting(dv_wt), .out(dq), .nz(dv_nz), .ge(dv_ge), .q7(dv_q7));
    // FMOD and FREM: the remainder may be the destination itself.  FREM: twice the remainder against the divisor
    // is one step more; more than half, or half with an odd quotient: the next multiple is nearer.
    reg         moda, rup, go1, go2;
    reg  [6:0]  quo;
    wire        rupn = o_rem & dv_ge & (dv_nz | dv_q7[0]);
    always @(posedge clk) begin
        moda <= xb | (dab[16] & ~(o_rem & (&dab)));
        go1 <= uw[U_DVGO]; go2 <= go1;
        if (go) begin rup <= 1'b0; quo <= 7'd0; end
        else begin
            if (go1) rup <= rupn;
            if (go2) quo <= dv_q7 + {6'd0, rup};
        end
    end

    // ---- rounding ----------------------------------------------------------------------------------------------------------------------------------
    reg         rs;                    // sign of the result (a zero sum: see rsz)
    always @(posedge clk) rs <= (o_mul | o_div) ? sa ^ sb : o_mod ? sa ^ rup : o_scl ? sa : (o_add | o_sub) ? (age ? sa : sbe) : o_abs ? 1'b0 : sb ^ o_neg;
    reg         up, inex, inx0, unfl, ov0, ov1;
    wire        or1 = (n[6:0] != 7'd0) | nst;
    wire        or2 = (n[17:7] != 11'd0) | or1;
    wire        or3 = (n[46:18] != 29'd0) | or2;
    wire        gb = p_x ? n[7] : p_s ? n[47] : n[18];
    wire        sk = p_x ? or1 : p_s ? or3 : or2;
    wire        lb = p_x ? n[8] : p_s ? n[48] : n[19];
    wire        upn = r_rz ? 1'b0 : (rmode == 2'd0) ? gb & (sk | lb) : (rmode == 2'd1) ? 1'b0 : (gb | sk) & (rs ^ rmode[0]);
    wire        u2 = up & ~uw[U_NORUP] & ~(mx & ~iph);
    reg  [7:0]  rql;                   // (a temporary's last 8 bits)
    always @(posedge clk) begin
        if (go) unfl <= 1'b0; else if (uw[U_RND1] & uw[U_UNFL]) unfl <= 1'b1;
        if (uw[U_RND1]) begin up <= upn; inex <= gb | sk; end
        if (go) inx0 <= 1'b0; else if (uw[U_RND1] & iph) inx0 <= gb | sk;                   // (lost on the way to the integer)
        // (F-17: FSGLMUL, FSGLDIV far below the range round at bit 40 too, as the chip: the smallest number of 24 bits)
        if (uw[U_RND2]) begin
            rq <= {1'b0, n[71:48], n[47:19] & {29{~p_s}}, n[18:8] & {11{p_x}}}
                + {24'd0, u2 & p_s, 28'd0, u2 & ~p_s & ~p_x, 10'd0, u2 & p_x};
            rql <= {n[7:1], n[0] | nst} & {8{mx & ~iph}};        // (the last bit says that something was cut off)
            ov0 <= ~en[16] & (en[15:0] > emax[15:0]);
            ov1 <= ~en[16] & (en[15:0] >= emax[15:0]);
        end
    end

    // ---- special operands: the result comes from a table ------------------------------------------------------------------------------------------------
    wire        dy = o_add | o_sub | o_mul | o_cmp | o_div | o_mod | o_scl;
    wire        sp_nan = nanb | (dy & nana);
    wire        sp_sn = (nanb & ~qb) | (dy & nana & ~qa);
    wire        sp_oe = ~sp_nan & ((o_mul & ((infa & zrob) | (zroa & infb))) | ((o_add | o_sub) & infa & infb & (sa ^ sbe))
                         | (o_div & ((infa & infb) | (zroa & zrob))) | (o_mod & (infa | zrob)) | (o_scl & infb)
                         | (o_sqrt & sb & ~zrob) | ((o_gexp | o_gman) & infb));
    wire        sp_dz = o_div & zrob & ~zroa & ~xa;
    // the result is a zero, not an infinity
    wire        sp_z = (o_div & (zroa | infb)) | ((o_mod | o_scl) & zroa) | ((o_sqrt | o_gexp | o_gman) & zrob);
    // operands that go to the table, for a jump two clocks after they were loaded
    reg         spa, spb;
    always @(posedge clk) begin
        spa <= nanb | xa | (xb & ~o_mod) | (zroa & (o_div | o_mod | o_scl)) | (zrob & (o_div | o_mod));
        spb <= xb | (zrob & (o_sqrt | o_gexp | o_gman)) | (sb & o_sqrt);
    end
    wire        sp_a = dy & nana;                                     // the destination's NaN is the one that stays
    // FCMP: less, equal
    wire        sp_lt = infa ? (infb ? sa & ~sb : sa) : ~sb;
    wire        sp_eq = infa & infb & (sa == sb);
    // FCMP of numbers (both normalised, magnitudes compared)
    wire        c_zz = zroa & zrob;
    wire        c_eq = c_zz | (aeq & (sa == sb));
    wire        c_lt = ~c_eq & ((sa != sb) ? sa : (sa ^ ~age));
    // (A10) All of this through registers: the operands, and the compare, stand for a clock before the word that uses it.
    reg         q_nan, q_oe, q_a, q_rs, q_z, q_j;
    // (F-12) an infinity that comes from an infinite operand keeps that operand's integer bit: the source's if it is one, else the destination's
    wire        sp_j = infb ? jb : dy & infa & ja;
    reg  [7:0]  q_exc;
    reg  [3:0]  q_cc, q_ccn;           // condition codes of a special operand, of a compare of numbers
    always @(posedge clk) begin
        q_nan <= sp_nan; q_oe <= sp_oe; q_a <= sp_a; q_rs <= rs_sp; q_z <= sp_z; q_j <= sp_j;
        q_exc <= {1'b0, sp_sn, sp_oe, 2'd0, sp_dz & ~sp_nan, 2'd0};
        // (F-12: FCMP with a NaN gives NAN alone, without N)
        q_cc  <= sp_nan ? {(sp_a ? sa : sb) & ~o_cmp, 3'b001} : sp_oe ? 4'b0001
               : o_cmp ? {sp_lt | (sp_eq & sa), sp_eq, 2'b00} : o_tst ? {sb, zrob, infb, 1'b0} : {rs_sp, sp_z, ~sp_z, 1'b0};
        q_ccn <= {c_lt | (c_eq & sa), c_eq, 2'b00};
    end

    // ---- result, registers and status ------------------------------------------------------------------------------------------------------------------------
    wire        over = ~rz & (rq[64] ? ov1 : ov0);
    // (F-18: FLOGN, FLOG10 and FLOG2 of 1 give the zero of a difference too: -0 toward minus infinity)
    wire        rsz = (rz & ~unfl & (((o_add | o_sub) & (sa ^ sbe)) | (o_lg & mfn & ~mnl))) ? (rmode == 2'd2) : rs;
    wire        oinf = (rmode == 2'd0) | (rmode[1] & (rs ^ rmode[0]));                 // overflow gives infinity, else the largest number
    reg  [7:0]  x_exc;                 // exceptions of this instruction, its condition codes
    reg  [3:0]  x_cc;
    reg         x_ccw, x_we, x_end, x_qw, x_den;
    // An integer to be stored: does it fit?
    wire        im_s = (fmt == 3'd0) ? i_m[31] : (fmt == 3'd4) ? i_m[15] : i_m[7];
    wire        fit = hz1 & ((fmt == 3'd0) | (hz2 & ((fmt == 3'd4) | hz3))) & (iz | (im_s == sb));
    reg         i_big;                 // (2^33 or more)
    always @(posedge clk) i_big <= infb | (~zrob & ~eb[16] & eb[14] & (eb[13:5] != 9'd0));
    assign      i_ov = i_big | ~fit;
    wire        hold = (q_exc & fpcr[15:8]) != 8'd0;
    always @(posedge clk) begin
        x_we <= 1'b0; x_end <= 1'b0; x_ccw <= ~o_st; x_qw <= 1'b0;
        wadr <= uw[U_RADR] ? {1'b0, uw[U_RAC +: 9]} : (mx | mrn) ? {5'b00001, m_d} : {7'd0, mto ? cw[2:0] : cw[9:7]};
        if (uw[U_SPEC] | uw[U_WR]) begin
            // (exponents: $7FFF for infinity, else the largest one of the precision, $7FFE, $43FE or $407E; all ones: the NaN of an invalid operation)
            // (F-15: a result that vanished below single or double precision's range keeps that precision's lowest exponent)
            wz <= uw[U_SPEC] ? q_z & ~q_nan & ~q_oe : rz & (~uw[U_SUBF] | uw[U_IPC]) & ~(unfl & ~px_q);
            wj <= uw[U_SPEC] & q_j;
            wo <= uw[U_SPEC] ? ~q_nan : (over & ~uw[U_SUBF] & ~mx) | (uw[U_IPC] & infb);
            wk <= (uw[U_SPEC] | uw[U_NORUP] | oinf) ? {3'b111, {3{uw[U_SPEC] & q_oe}}} : {b_x | o_sgl, ~b_s | o_sgl, 2'b01, ~p_s | o_sgl, p_x | o_sgl};
            // NORUP: B as it is, for FMOVEM, or the exceptional operand (an infinity's and a zero's other bits are 0)
            wdr[89] <= uw[U_SPEC] ? (q_nan ? (q_a ? sa : sb) : ~q_oe & q_rs) : uw[U_NORUP] & uw[U_SUBF] ? sb : uw[U_SUBF] ? rs : rsz;
            wdr[88:0] <= {rq[64] ? en + 17'd1 : en, rq[64] | rq[63], rq[62] | uw[U_SPEC], rq[61:0], rql};
        end
        if (uw[U_SPEC]) begin
            // (F-14: a result held back by an enabled SNAN, OPERR or DZ still gives its condition codes, and FSINCOS its cosine register)
            x_end <= ~mnl; x_exc <= q_exc; x_cc <= q_cc; x_we <= (~hold | mto) & ~o_cmp & ~o_tst & ~o_st; x_ccw <= ~o_st;
            x_qw <= o_mod & ~q_nan & ~q_oe; x_den <= 1'b0;
        end else if (uw[U_CC]) begin
            x_end <= ~mnl; x_exc <= {2'b00, minx | (kbig & ~zx), 5'd0};         // (F-21: not for a zero)
            x_cc <= q_ccn;             // (or a store in packed decimal)
        end else if (uw[U_WR]) begin
            // (SUBF: the result rounded to 64 bits, without a look at the range, into a temporary)
            // (a pattern of FMOVECR: no exception; Z if it is all zero, NAN where the chip sets it, which the ROM word's last bit says)
            x_end <= (~uw[U_SUBF] | o_crp) & ~mnl; x_we <= uw[U_SUBF] | ~o_st | mfn; x_qw <= o_mod;
            x_exc <= o_crp ? 8'd0 : st_i ? {1'b0, nanb & ~qb, nanb ? qb : i_ov, 3'd0, inx0 & ~nanb, 1'b0}
                          : {3'b000, over, unfl, 1'b0, ((inex | minx) & ~rzx) | inx0, 1'b0};
            x_den <= ~rq[64] & ~rq[63];
            x_cc <= o_crp ? {1'b0, zb & ~jb, 1'b0, mb[0]} : {rsz, rz, over & oinf, 1'b0};
        end
    end
    wire        rs_sp = (o_mul | o_div) ? sa ^ sb : (o_mod | o_scl) ? sa : (o_add | o_sub) ? (infa ? sa : sbe) : rs;
    wire        rzx = rz & ~unfl;      // an exact zero (a zero after an underflow is inexact)
    always @* we = x_we;

    wire [7:0]  x_ex = x_exc | {6'd0, pix & o_st, pix & ~o_st};                                       // (INEX1: the operand's conversion)
    always @(posedge clk) begin
        if (rst) begin fpcr <= 12'd0; fpsr <= 25'd0; fpiar <= 32'd0; end
        else begin
            // (F-10; with the last operand word, so that an instruction that meets a bus error has changed nothing)
            if (((start_i & st_ar) | (wr_v & wr_ia)) & (fpcr[14:8] != 7'd0) | (cnd_v & cnd_bsun & fpcr[15])) fpiar <= {pc, 1'b0};
            if (cnd_v & cnd_bsun) begin fpsr[15] <= 1'b1; fpsr[7] <= 1'b1; end
            if (x_end) begin
                if (x_ccw) fpsr[27:24] <= x_cc;
                if (x_qw) fpsr[23:16] <= {sa ^ sb, quo};
                fpsr[15:8] <= x_ex;
                fpsr[7:3] <= fpsr[7:3] | {|x_ex[7:5], x_ex[4], x_ex[3] & x_ex[1], x_ex[2], x_ex[4] | x_ex[1] | x_ex[0]};
            end
            if (o_out) begin
                fpsr[15:8] <= {1'b0, nanb & ~qb, kbig & ~xb, 1'b0, ~jb & ~zb & ~xb & (eb == 17'd0), 3'b000};
                fpsr[7] <= fpsr[7] | (nanb & ~qb) | (kbig & ~xb);          // (F-21: k above 17 is an operand error for a number only)
            end
            // a list of control registers comes in the order FPCR, FPSR, FPIAR; an empty list is FPIAR (F-5)
            if (uw[U_CTL] & cw[15]) begin
                if (cw[12]) fpcr <= (cw[11] & cw[10]) ? ow0[15:4] : (cw[11] | cw[10]) ? ow1[15:4] : ow2[15:4];
                if (cw[11]) fpsr <= cw[10] ? ow1[27:3] : ow2[27:3];
                if (cw[10] | ~(cw[12] | cw[11])) fpiar <= ow2;
            end
            if (uw[U_CTL] & ~cw[15] & (cw[8:7] == 2'd1)) begin fpcr <= 12'd0; fpsr <= 25'd0; fpiar <= 32'd0; end
        end
    end
    wire        o_out = uw[U_OUT];

    // ---- exceptions (FPU_SPEC.md F-27 to F-31) -------------------------------------------------------------------------------------------------------
    // An arithmetic instruction that ends with an enabled exception leaves PEND behind; an FMOVE to an EA does when the core takes
    // the exception at its end.  The vector is worked out from EXC and the enables at all times, not kept.
    reg         pend;
    reg         xph;                   // the exceptional operand is being worked out
    reg  [15:0] lcmd;                  // the last command or predicate that used the unit, for the state frame: the culprit's while an exception waits
    reg  [15:0] lw;                    // the last one written at all: of the instruction that reports, too (F-31)
    wire        st_ar = cmd_v ? (ccls[2] == 1'b0) & (ccls != 3'd1) : (cw[15] == 1'b0) & (cw[15:13] != 3'd1);       // ... of an arithmetic instruction
    wire [7:0]  ef = {fpsr[15:10], fpsr[9] | fpsr[12], fpsr[8]} & fpcr[15:8];        // (an overflow counts as inexact)
    reg         any_q;
    wire        x_st = take;
    assign      cc = fpsr[27:24], en_bsun = fpcr[15], any = any_q;
    reg         en_q;
    assign      en_any = en_q;
    always @(posedge clk) begin
        en_q <= fpcr[14:8] != 7'd0;
        any_q <= ef != 8'd0; due <= pend & any_q;
        vl <= ef[7] ? 3'd0 : ef[6] ? 3'd6 : ef[5] ? 3'd4 : ef[4] ? 3'd5 : ef[3] ? 3'd3 : ef[2] ? 3'd2 : 3'd1;
        if (rst) begin pend <= 1'b0; null_st <= 1'b1; xev <= 1'b0; pgo <= 1'b0; xph <= 1'b0; lcmd <= 16'd0; lw <= 16'd0; end
        else begin
            xev <= (x_end & ~o_st) | x_st;
            if (cmd_v) xph <= 1'b0; else if (xev) xph <= 1'b1;
            pgo <= (xev & (ef[6:2] != 5'd0)) | mgo | stp;                       // (nothing to work out for an inexact result)
            if ((start_i & st_ar) | cnd_v) pend <= 1'b0;
            else if (xev) pend <= (ef[6:0] != 7'd0);
            else if (uw[U_CTL] & ~cw[15]) pend <= (cw[8:7] == 2'd2) & ~ow1[27];
            if (uw[U_CTL] & ~cw[15] & ~&cw[8:7]) null_st <= (cw[8:7] == 2'd1);
            // (F-30: the reset state ends with the first command word or predicate that is written, one that takes line F too)
            else if ((start_i & (cmd_v ? ccls != 3'd1 : cw[15:13] != 3'd1)) | (cmd_v & (ccls == 3'd5)) | cnd_v | wr_v) null_st <= 1'b0;
            if (cnd_v) lcmd <= {11'd0, cnd_p};
            else if (start_i & st_ar) lcmd <= cmd_v ? cmd : cw;
            else if (uw[U_CTL] & ~cw[15] & (cw[8:7] == 2'd2)) lcmd <= ow2[15:0];
            if (wr_v) lw <= wr_c ? {11'd0, cnd_p} : cmd;
            else if (uw[U_CTL] & ~cw[15] & (cw[8:7] == 2'd2)) lw <= ow2[31:16];
        end
    end
    // SNAN, OPERR, DZ: the source; OVFL, UNFL: the result before its range was looked at, for a store in the store's precision
    assign      ent_x = (ef[6] | ef[5] | (ef[2] & ~ef[4] & ~ef[3])) ? (mfn ? A_X_TSRC : A_X_SRC) : ef[4] ? (o_st ? A_X_SOV : A_X_OV) : ~o_st ? A_X_UN : st_x ? A_X_SX : A_X_SUN;
    // ---- to the core ---------------------------------------------------------------------------------------------------------------------------------------------
    // One line for each thing that can go out, and at most one of them is 1.  FMOVE to an EA in S and D takes it from the
    // result register, in X, and FMOVEM, from B, an integer from I_M.  (A chain of choices took 470 cells, this half of it.)
    // **The state frames, in long words (provisional, see the top)**: 0 the format word; 1 the last word written and the last command word; 10 to 12 the exceptional
    // operand, as FMOVEM would write it; 14 the flags; the others are 0.
    reg         q_fr, q_ct, q_sw, q_dw, q_xw, q_pw, qs_i, qs_nl, qs_nw, qs_nb;         // (which instruction it is: long known)
    always @(posedge clk) begin
        q_fr <= (cw[15:13] == 3'd1); q_ct <= (cw[15:14] == 2'd2); q_sw <= o_st & f_s; q_dw <= o_st & f_d;
        q_xw <= st_x | (o_st & pkd) | (cw[15:14] == 2'd3); q_pw <= o_st & mfn; qs_i <= st_i & ~nanb;
        qs_nl <= st_i & nanb & (fmt == 3'd0); qs_nw <= st_i & nanb & (fmt == 3'd4); qs_nb <= st_i & nanb & (fmt == 3'd6);
    end
    wire        qs_ia = q_ct & q_sel[1] & (cw[10] | ~(cw[12] | cw[11]));
    wire        qs_sr = q_ct & ~qs_ia & cw[11] & (q_sel[1] | (q_sel[0] & cw[10]));
    wire        qs_cr = q_ct & ~qs_ia & ~qs_sr;
    wire        qs_p0 = q_pw & (q_sel == 2'd0);                                             // (packed decimal's first word is in I_M)
    wire        qs_x0 = (q_xw & ~q_pw & (q_sel == 2'd0)) | (q_fr & (q_ix == 4'd10));
    wire        qs_x1 = (q_xw & q_sel[0]) | (q_fr & (q_ix == 4'd11)) | qs_nl;
    wire        qs_x2 = (q_xw & q_sel[1]) | (q_fr & (q_ix == 4'd12));
    wire        qs_s  = q_sw, qs_dh = q_dw & q_sel[0], qs_dl = q_dw & ~q_sel[0];
    wire        qs_f0 = q_fr & (q_ix == 4'd0), qs_f1 = q_fr & (q_ix == 4'd1), qs_fe = q_fr & (q_ix == 4'd14);
    wire        qs_j1 = mb[71] & ~(infb & o_st), qs_qb = mb[70] | (nanb & o_st);             // (an infinity's integer bit; a NaN gets quiet)
    wire [31:0] q_nx =
          ({32{qs_ia}} & fpiar) | ({32{qs_sr}} & {4'd0, fpsr, 3'd0}) | ({32{qs_cr}} & {16'd0, fpcr, 4'd0})
        | ({32{qs_x0}} & {sb, eb[14:0], 16'd0}) | ({32{qs_x1}} & {qs_j1, qs_qb, mb[69:40]}) | ({32{qs_x2}} & mb[39:8])
        | ({32{qs_s}} & {1'b0, wd[86] & ~x_den, wd[78:72] & {7{~x_den}}, wd[70:48]})
        | ({32{qs_dh}} & {1'b0, wd[86] & ~x_den, wd[81:72] & {10{~x_den}}, wd[70:51]})
        | ({32{qs_dl}} & wd[50:19]) | {(qs_s | qs_dh) & wd[89], 31'd0}
        | ({32{qs_i | qs_p0}} & i_m) | {qs_p0 & sb, 31'd0}
        | {16'd0, {16{qs_nw}} & {mb[71], 1'b1, mb[69:56]}} | {24'd0, {8{qs_nb}} & {mb[71], 1'b1, mb[69:64]}}      // (a NaN as an integer: its first bits)
        | ({32{qs_f0}} & {null_st ? 16'h0038 : 16'h1F38, 16'hFFFF}) | ({32{qs_f1}} & {lw, lcmd})
        | ({32{qs_fe}} & (pend ? 32'h770FFFFF : 32'h7F0FFFFF));
    always @(posedge clk) q <= q_nx;

    always @* case (jc)
        J_ALWAYS, J_MACRO: taken = 1'b1;
        J_SLOW:    taken = sla | slb | (~ja & (o_dm | o_scl)) | (~jb & o_dm);
        J_SLOWB:   taken = slb | (~jb & o_sge) | (sb & o_sqrt);
        J_TINY:    taken = tiny;
        J_SPECIAL: taken = spa;
        J_SPECB:   taken = spb;
        J_PRECX:   taken = px_q;
        J_DVW:     taken = dv_wt;
        J_MODA:    taken = moda;
        J_RUP:     taken = rup;
        J_XUN:     taken = fpcr[11];                    // the UNFL trap is enabled
        J_XSL:     taken = slb;                         // B is not a normalised number or a zero
        J_XB:      taken = xb;
        J_XNN:     taken = nnb;
        default:   taken = 1'b0;
    endcase
    // With something enabled an arithmetic instruction stays busy until it is known whether there is an exception, and
    // if there is one until the exceptional operand is there.
    reg  [2:0]  tl;
    wire        ended = uw[U_END] & ~mnl & ~(((jc == J_TINY) & tiny) | ((jc == J_XNN) & nnb));
    wire        tail  = ended & en_q & ~xph & ~cw[15] & (cw[15:13] != 3'd1);
    always @(posedge clk) if (rst | start) tl <= 3'd0; else if (tail) tl <= 3'd7; else if (tl != 3'd0) tl <= tl - 3'd1;
    assign busy_nx = rst | start | (busy & ~(ended & ~tail) & (tl != 3'd1));
    always @(posedge clk) busy <= busy_nx;
    // The word that ends an instruction is known a clock before it acts, by its address (`upc` is the address of the word on its way out
    // of the ROM, whose own output comes too late in the clock for this).  Whether the result is below the range (J_TINY: then it
    // does not end there) is known then too: `tm1` is a register of `en`.  Only where nothing is enabled (no tail), no macro program
    // has run and the instruction writes an FP register or compares: the core lets its last word go by this.
    wire [2:0]  ue = uend(upc);
    assign end_nx = busy & ~start & ~rst & ue[0] & ~mfn & ~en_q & ~cw[15] & ~cw[13] & ~(ue[1] & ~tm1_d[16]);
    // FPSR has an instruction's condition codes two clocks after the word that makes them.  That word is the one that ends the instruction
    // (a compare), or it comes up to two words later: then a conditional may not follow a clock sooner than it does without this.
    assign end_c_nx = end_nx & ~ue[2];
`ifdef CR_CHECK
    reg         end_q;
    always @(posedge clk) begin
        end_q <= end_nx & ~rst;
        if (end_q & (busy_nx | ~busy)) $display("CHECK the FPU said it ends and does not");
    end
`endif
endmodule

// Divide, square root and remainder, two bits of the result a clock.  A step is: what is left, less the divisor (or twice the
// root so far and the next bit); if it is not negative it is kept and the bit is 1; what is left moves to the left by one, so the
// divisor stands still.  Two steps are taken at once with three subtractions side by side: the first step's (s1), and the second
// step's for either outcome of the first: s2 if its bit was 0, s3 if it was 1 (two numbers are taken off there; they are brought
// to one by a row of carry-save adders, so every one of the three is one carry chain long).
// `rem` is twice what is left, 73 bits: a run with an odd number of steps starts half a step early, with a step that gives a 0
// for certain, and needs the bit below.  Weights: rem[71] and yr[70] are 1, as n[71] and d[71]; q[71] is the first bit.
// (The square root never takes more than 69 steps: with the last two of 72, what is taken off would have bits below the last one.)
module cr_fdiv (
    input  wire        clk, clr, ld,
    input  wire        stop,
    output wire        far,          // more than 256 steps to go
    input  wire        one,          // one step that gives no bit of the quotient
    input  wire [71:0] n, d,
    input  wire        sq, md,
    input  wire [16:0] cnt0,         // steps less one (negative: none)
    output reg         waiting,      // goes low two clocks before the result can be used
    output wire [71:0] out,          // quotient or root; with `md` what is left, times two
    output wire        nz,           // something is left
    output reg         ge,           // the last step's bit
    output reg  [6:0]  q7
);
    reg  [72:0] rem;
    reg  [71:0] q;
    reg  [71:0] yr;                     // half the divisor; half the root so far
    reg  [72:0] w, ws, wk;              // where the next bit goes (2^72: the step before the first); the same, for a root only; that and an eighth of it
    reg  [16:0] cnt;
    reg         run;
    wire        odd = ~cnt0[16] & ~cnt0[0];
    wire [71:0] y1 = yr | {1'b0, ws[72:2]};             // what the first step takes off; the second one after a 0
    wire [71:0] y2 = yr | {2'b00, ws[72:3]};
    wire [73:0] s1 = {1'b0, rem} - {1'b0, y1, 1'b0};
    wire [74:0] s2 = {1'b0, rem, 1'b0} - {2'b00, y2, 1'b0};
    // after a 1: twice what the first step took and what the second takes, (q | w) / 2 + w / 8 for a root: together 2 yr + w + w / 8 and yr
    wire [72:0] o1 = {yr, 1'b0} | wk;
    wire [75:0] ca = {2'b00, rem, 1'b0}, cb = ~{2'b00, o1, 1'b0}, cc = ~{3'b000, yr, 1'b0};
    wire [75:0] sm = ca ^ cb ^ cc, cr = (ca & cb) | (ca & cc) | (cb & cc);
    // (sm + 2 cr + 2: bit 0 is 0 and cr[0] is 1, so above it sm + cr + 1, which is sm less the complement of cr)
    wire [74:0] s3 = sm[75:1] - ~cr[74:0];              // (without its bit 0)
    wire        b1 = ~s1[73], z2 = ~s2[74], z3 = ~s3[74];
    wire        b0 = b1 ? z3 : z2;
    wire        hold = ld | one;
    wire [72:0] m0 = ld ? (odd ? {1'b0, n[71:1]} : {n[71:1], 1'b0}) : one ? {rem[71:0], 1'b0} : {rem[70:0], 2'b00};
    wire [72:0] m1 = one ? {s1[71:0], 1'b0} : {s1[70:0], 2'b00};
    wire [72:0] u0 = (z2 & ~hold) ? {s2[71:0], 1'b0} : m0;
    wire [72:0] u1 = (z3 & ~hold) ? {s3[70:0], 2'b00} : m1;
    wire [71:0] qn = b1 ? (q | w[71:0] | (w[72:1] & {72{z3}})) : (q | (w[72:1] & {72{z2}}));
    always @(posedge clk) begin
        if (ld | run | one) rem <= (b1 & ~ld) ? u1 : u0;
        if (ld) yr <= sq ? 72'd0 : {1'b0, d[71:1]};
        else if (run & sq) yr <= {1'b0, qn[71:1]};
        if (run) ge <= b0; else if (one) ge <= b1;
        if (clr) begin q <= 72'd0; w <= 73'd0; ws <= 73'd0; wk <= 73'd0; q7 <= 7'd0; end
        else if (ld) begin
            w  <= {odd, ~odd, 71'd0};
            ws <= {odd & sq, ~odd & sq, 71'd0};
            wk <= {odd & sq, ~odd & sq, 1'b0, odd & sq, ~odd & sq, 68'd0};
        end else if (run) begin q <= qn; w <= w >> 2; ws <= ws >> 2; wk <= wk >> 2; q7 <= {q7[4:0], b1, b0}; end
        if (clr | stop) begin run <= 1'b0; waiting <= 1'b0; end
        else if (ld) begin run <= ~cnt0[16]; waiting <= ~cnt0[16]; end
        else begin run <= run & (cnt != 17'd0); waiting <= run & ((cnt[16:2] != 15'd0) | (&cnt[1:0])); end
        cnt <= ld ? {cnt0[16], cnt0[16:1]} : cnt - 17'd1;
    end
    assign out = md ? rem[72:1] : q;
    assign far = run & (cnt[15:7] != 9'd0);
    assign nz = (rem != 73'd0) | d[0];     // (a divisor with a last bit, which only a temporary has, is not exact: something is always left)
endmodule

// a + b, a - b - 1 (`sub`) or a (neither), chosen for every bit, with the choice inside the carry cells: P pairs of bits.
module cr_addsub #(parameter P = 4) (input wire [2*P-1:0] a, b, en, sub, output wire [2*P-1:0] s);
`ifdef YOSYS
    wire [P:0] c;
    assign c[0] = 1'b0;
    genvar i;
    generate for (i = 0; i < P; i = i + 1) begin : g
        CCU2C #(.INIT0(16'h996A), .INIT1(16'h996A), .INJECT1_0("NO"), .INJECT1_1("NO")) u (.CIN(c[i]), .COUT(c[i + 1]),
            .A0(a[2*i]), .B0(b[2*i]), .C0(en[2*i]), .D0(sub[2*i]), .S0(s[2*i]), .A1(a[2*i+1]), .B1(b[2*i+1]), .C1(en[2*i+1]), .D1(sub[2*i+1]), .S1(s[2*i+1]));
    end endgenerate
`else
    assign s = a + ((b & en & ~sub) | (~b & sub));
`endif
endmodule

// 18 x 18 unsigned multiplier with input and output registers (one DSP block)
module cr_umul18 (input wire clk, input wire [17:0] a, b, output wire [35:0] p);
`ifdef YOSYS
    // (A10) the block's own input and output registers, named by hand: Yosys leaves them outside, and the wires to them were as long as a path may be
    MULT18X18D #(.REG_INPUTA_CLK("CLK0"), .REG_INPUTA_CE("CE0"), .REG_INPUTA_RST("RST0"), .REG_INPUTB_CLK("CLK0"), .REG_INPUTB_CE("CE0"), .REG_INPUTB_RST("RST0"),
            .REG_OUTPUT_CLK("CLK0"), .REG_OUTPUT_CE("CE0"), .REG_OUTPUT_RST("RST0")) m (
            .CLK0(clk), .CE0(1'b1), .RST0(1'b0), .SIGNEDA(1'b0), .SIGNEDB(1'b0), .SOURCEA(1'b0), .SOURCEB(1'b0),
            .A0(a[0]), .A1(a[1]), .A2(a[2]), .A3(a[3]), .A4(a[4]), .A5(a[5]), .A6(a[6]), .A7(a[7]), .A8(a[8]), .A9(a[9]), .A10(a[10]), .A11(a[11]),
            .A12(a[12]), .A13(a[13]), .A14(a[14]), .A15(a[15]), .A16(a[16]), .A17(a[17]),
            .B0(b[0]), .B1(b[1]), .B2(b[2]), .B3(b[3]), .B4(b[4]), .B5(b[5]), .B6(b[6]), .B7(b[7]), .B8(b[8]), .B9(b[9]), .B10(b[10]), .B11(b[11]),
            .B12(b[12]), .B13(b[13]), .B14(b[14]), .B15(b[15]), .B16(b[16]), .B17(b[17]),
            .P0(p[0]), .P1(p[1]), .P2(p[2]), .P3(p[3]), .P4(p[4]), .P5(p[5]), .P6(p[6]), .P7(p[7]), .P8(p[8]), .P9(p[9]), .P10(p[10]), .P11(p[11]),
            .P12(p[12]), .P13(p[13]), .P14(p[14]), .P15(p[15]), .P16(p[16]), .P17(p[17]), .P18(p[18]), .P19(p[19]), .P20(p[20]), .P21(p[21]), .P22(p[22]), .P23(p[23]),
            .P24(p[24]), .P25(p[25]), .P26(p[26]), .P27(p[27]), .P28(p[28]), .P29(p[29]), .P30(p[30]), .P31(p[31]), .P32(p[32]), .P33(p[33]), .P34(p[34]), .P35(p[35]));
`else
    reg [17:0] ar, br;
    reg [35:0] pr;
    always @(posedge clk) begin ar <= a; br <= b; pr <= ar * br; end
    assign p = pr;
`endif
endmodule

`default_nettype wire
