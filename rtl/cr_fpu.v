// cr_fpu: the floating-point unit, a 68882 to software (session A10, part 2: the skeleton).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from docs/FPU_SPEC.md and
// docs/FPU_ARCH.md.  No source of any other FPU was read.
//
// What runs: every arithmetic instruction but the transcendental ones, from a register or from memory in the
// formats B, W, L, S, D and X, in all four rounding modes and three precisions; FMOVE to an EA in the same
// formats, the moves of the control registers and of FP0 to FP7, and what FSAVE and FRESTORE need.  Everything else is
// not here yet and must not be sent (cr68020.v takes the line-F trap for it).
//
// Exceptions: `due` says that the next arithmetic instruction or conditional has to trap, `vl` with which vector.
//
// **Provisional until the owner's 68882 has been asked** (docs/FPU_SPEC.md F-8, F-27 to F-31): the state after a reset,
// and what the state frames hold.  The frames are made in one place, `fr` near the end.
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

module cr_fpu #(parameter UCODE = "gen/fpu_ucode.hex", parameter RFINIT = "gen/fpu_rf.hex") (
    input  wire        clk, rst,
    input  wire        cmd_v,        // `cmd` is a command word that this unit runs
    input  wire [15:0] cmd_n,        // ... in the clock after this one: it is taken in every clock
    input  wire [31:1] pc,           // address of the instruction, for FPIAR
    input  wire        op_v,         // an operand word from the core, most significant first
    input  wire        op_last,      // ... and it is the last one
    input  wire [31:0] op_d,         // (bytes and words right-justified)
    output reg         busy,         // the core has to wait
    output wire        busy_nx,      // the same for the next clock (A10: the core keeps it in a register of its own)
    input  wire [1:0]  q_sel,        // which word of the result the core wants: 0 to 2 of an extended number
    input  wire [3:0]  q_ix,         // ... which long word of a state frame
    output reg  [31:0] q,
    input  wire        cnd_v,        // a conditional runs, with this predicate; it raises BSUN
    input  wire        cnd_bsun,
    input  wire [4:0]  cnd_p,
    input  wire        take,         // the exception of an FMOVE to an EA is taken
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
    wire        cmem = (ccls == 3'd2) | (ccls == 3'd6) | cld;
    wire        cgo  = (ccls == 3'd0) | (ccls == 3'd3) | (ccls == 3'd7) | ((ccls == 3'd1) & ~cmd[9]);     // it starts without an operand
    wire        cmint = (cmd[12:10] == 3'd0) | (cmd[12:10] == 3'd4) | (cmd[12:10] == 3'd6);
    reg         o_add, o_sub, o_mul, o_cmp, o_tst, o_abs, o_neg, f_rf, f_int, f_s, f_d;
    reg         o_div, o_sgl, o_mod, o_rem, o_scl, o_sqrt, o_irz, o_gexp, o_gman;        // (o_mul, o_div: FSGLMUL, FSGLDIV too)
    reg         o_dm, o_sge;            // o_div or o_mod; o_sqrt, o_gexp or o_gman
    reg         o_st, st_x, st_i;       // FMOVE to an EA; in the format X; in an integer format
    reg  [2:0]  fmt;
    reg         iph;                    // the result is being rounded to an integer
    wire        cst = (ccls == 3'd3);
    wire [6:0]  cop = cmd[6:0] & {7{~cst}};
    always @(posedge clk) begin
        if (rst) cw <= 16'h2880;
        else if (cmd_v) begin
            cw <= cmd;
            o_add <= (cop == 7'h22); o_sub <= (cop == 7'h28); o_mul <= (cop == 7'h23) | (cop == 7'h27);
            o_cmp <= (cop == 7'h38); o_tst <= (cop == 7'h3A); o_abs <= (cop == 7'h18); o_neg <= (cop == 7'h1A);
            o_div <= (cop == 7'h20) | (cop == 7'h24); o_sgl <= (cop == 7'h24) | (cop == 7'h27);
            o_mod <= (cop == 7'h21) | (cop == 7'h25); o_rem <= (cop == 7'h25); o_scl <= (cop == 7'h26);
            o_sqrt <= (cop == 7'h04); o_irz <= (cop == 7'h03); o_gexp <= (cop == 7'h1E); o_gman <= (cop == 7'h1F);
            o_dm <= (cop == 7'h20) | (cop == 7'h24) | (cop == 7'h21) | (cop == 7'h25); o_sge <= (cop == 7'h04) | (cop == 7'h1E) | (cop == 7'h1F);
            o_st <= cst; st_x <= cst & (cmd[12:10] == 3'd2); st_i <= cst & cmint;
            f_rf  <= ~cmem; fmt <= cmd[12:10];
            f_int <= cmint;
            f_s   <= (cmd[12:10] == 3'd1); f_d <= (cmd[12:10] == 3'd5);
        end else if (uw[U_IEXP]) begin f_rf <= 1'b0; f_int <= 1'b1; end
        else if (uw[U_RADR] & uw[U_IPC]) begin f_rf <= 1'b1; f_int <= 1'b0; end     // (B from the register file from now on)
        if (cmd_v) iph <= (cst & cmint) | (cop == 7'h01) | (cop == 7'h03) | (cop == 7'h26);
        else if (uw[U_IPC]) iph <= 1'b0;
    end
    // Where its program starts; a command with operands starts with the last of them.
    function [9:0] entry(input [2:0] cls, input [6:0] op, input isint, isx, input [2:0] sub);
        case (cls)
            3'd1:    entry = sub[2] ? A_XLOAD : (sub == 3'd0) ? A_XSAVE : (sub == 3'd1) ? A_XNULL : (sub == 3'd2) ? A_XCOM : A_CTL;
            3'd6:    entry = A_MMIN;
            3'd7:    entry = A_MMOUT;
            3'd3:    entry = isint ? A_OUTI : isx ? A_OUTX : A_OUTS;
            3'd4:    entry = A_CTL;
            default:
                case (op)
                    7'h22, 7'h28: entry = cls[1] ? (isint ? A_I_ADD : A_M_ADD) : A_R_ADD;
                    7'h23:        entry = cls[1] ? (isint ? A_I_MUL : A_M_MUL) : A_R_MUL;
                    7'h38:        entry = cls[1] ? (isint ? A_I_CMP : A_M_CMP) : A_R_CMP;
                    7'h20, 7'h24: entry = cls[1] ? (isint ? A_I_DIV : A_M_DIV) : A_R_DIV;
                    7'h27:        entry = cls[1] ? (isint ? A_I_SMUL : A_M_SMUL) : A_R_SMUL;
                    7'h21, 7'h25: entry = cls[1] ? (isint ? A_I_MOD : A_M_MOD) : A_R_MOD;
                    7'h26:        entry = cls[1] ? (isint ? A_I_SCALE : A_M_SCALE) : A_R_SCALE;
                    7'h04:        entry = cls[1] ? (isint ? A_I_SQRT : A_M_SQRT) : A_R_SQRT;
                    7'h01, 7'h03: entry = cls[1] ? (isint ? A_I_INT : A_M_INT) : A_R_INT;
                    7'h1E:        entry = cls[1] ? (isint ? A_I_GEXP : A_M_GEXP) : A_R_GEXP;
                    7'h1F:        entry = cls[1] ? (isint ? A_I_GMAN : A_M_GMAN) : A_R_GMAN;
                    7'h3A:        entry = cls[1] ? (isint ? A_I_TST : A_M_TST) : A_R_TST;
                    default:      entry = cls[1] ? (isint ? A_I_MONO : A_M_MONO) : A_R_MONO;
                endcase
        endcase
    endfunction
    reg         xgo;                   // a program that works out the exceptional operand
    reg         xev;
    wire        start_i = (cmd_v & cgo) | (op_v & op_last);
    wire        start = start_i | xgo;
    reg  [9:0]  ent_m;
    // (worked out while the command is on its way into `cmd`, so that the ROM's address starts at a register)
    reg  [9:0]  ent_c;
    always @(posedge clk)
        ent_c <= entry(cmd_n[15:13], cmd_n[6:0], (cmd_n[12:10] == 3'd0) | (cmd_n[12:10] == 3'd4) | (cmd_n[12:10] == 3'd6), cmd_n[12:10] == 3'd2, cmd_n[9:7]);
    wire [9:0]  ent_x;
    always @(posedge clk) if (cmd_v) ent_m <= ent_c; else if (xev) ent_m <= ent_x;

    // ---- sequencer --------------------------------------------------------------------------------------------
    (* ram_style = "block" *) reg [71:0] urom [0:1023];
    initial $readmemh(UCODE, urom);
    reg  [71:0] uo, uw;
    reg  [9:0]  upc;
    wire [4:0]  jc = uw[U_JC +: 5];
    reg         taken;
    reg         start_q;               // the word before the first one of a program still acts: its jump does not
    wire [9:0]  ua = start ? (cmd_v ? ent_c : ent_m) : (taken & ~start_q) ? uw[U_NEXT +: 10] : upc + 10'd1;
    always @(posedge clk) begin
        uo <= urom[ua];
        uw <= rst ? 72'd0 : uo;
        upc <= rst ? A_XNULL - 10'd1 : ua;         // (a reset ends with that program)
        start_q <= start;
    end

    // ---- control registers -----------------------------------------------------------------------------------------
    reg  [15:4] fpcr;
    reg  [27:3] fpsr;
    reg  [31:0] fpiar;
    wire [1:0]  rmode = fpcr[5:4];
    // Precision of the result: what FPCR says (3 is double, F-9), a store's format, single for FSGLMUL and FSGLDIV,
    // whose range stays the extended one.  p_x and p_s are the place where it is rounded: an integer at the extended one.
    wire        b_x = o_st ? ~f_s & ~f_d : (fpcr[7:6] == 2'd0), b_s = o_st ? f_s : (fpcr[7:6] == 2'd1);
    reg         p_x, p_s, r_rz, px_q;
    always @(posedge clk) begin
        px_q <= b_x | o_sgl | o_st;
        // (SUBF in a word that rounds: to 64 bits, whatever the precision; not in a store)
        p_x <= iph | (b_x & ~o_sgl) | (uo[U_SUBF] & ~o_st); p_s <= ~iph & (b_s | o_sgl) & ~(uo[U_SUBF] & ~o_st);
        r_rz <= iph & o_irz;
    end

    // ---- operands from memory: shifted in, so that the last word is always in ow2 -----------------------------------
    reg  [31:0] ow0, ow1, ow2;
    always @(posedge clk) if (op_v) begin ow0 <= ow1; ow1 <= ow2; ow2 <= op_d; end
    reg  [16:0] dba;                    // eB - eA
    reg  [64:0] rq;                    // rounded mantissa with its carry
    wire [31:0] ix = uw[U_IEXP] ? {{15{dba[16]}}, dba} : uw[U_ICAP] ? rq[31:0] : (fmt == 3'd6) ? {{24{ow2[7]}}, ow2[7:0]} : (fmt == 3'd4) ? {{16{ow2[15]}}, ow2[15:0]} : ow2;
    reg         i_s;
    reg  [31:0] i_m;
    reg         hz1, hz2, hz3, iz;     // an integer to be stored: bits 63-32, 31-16, 15-8, 31-0 are zero
    wire        ineg = uw[U_ICAP] ? sb : ix[31];
    always @(posedge clk) if (uw[U_IABS]) begin
        i_s <= ix[31]; i_m <= (ix ^ {32{ineg}}) + {31'd0, ineg};
        hz1 <= (rq[63:32] == 32'd0); hz2 <= (rq[31:16] == 16'd0); hz3 <= (rq[15:8] == 8'd0); iz <= (rq[31:0] == 32'd0);
    end

    // ---- register file: FP0 to FP7, later constants and temporaries ----------------------------------------------------
    // Read: address, memory, output register.  The source is addressed with the command, the destination after it.
    (* ram_style = "block" *) reg [107:0] rf [0:511];
    initial $readmemh(RFINIT, rf);
    reg  [107:0] rfo, rfq;
    reg          we;
    reg  [8:0]   wadr;
    reg  [89:0]  wdr;                  // the result, if it neither overflowed nor vanished
    reg          wz, wo;               // it is a zero; it is wk, infinity or the largest number (decided beside wdr, put in behind it)
    reg  [5:0]   wk;
    wire [88:0]  wkx = {2'b00, 1'b1, {4{wk[5]}}, {3{wk[4]}}, 6'h3F, wk[3], {24{wk[2]}}, {29{wk[1]}}, {11{wk[0]}}, 8'd0};
    wire [89:0]  wd = {wdr[89], wz ? 89'd0 : wo ? wkx : wdr[88:0]};
    wire [8:0]   radr = uw[U_RADR] ? uw[U_RAC +: 9]
                      : {6'd0, cmd_v ? ((ccls[1:0] == 2'd3) ? cmd[9:7] : cmd[12:10]) : cw[9:7]};
    always @(posedge clk) begin
        rfo <= rf[radr];
        rfq <= rfo;
        if (we) rf[wadr] <= {18'd0, wd};
    end

    // ---- operand registers A (destination) and B (source) ------------------------------------------------------------------
    reg         sa, sb;
    reg  [16:0] ea, eb;
    reg  [71:0] ma, mb;
    reg         xa, za, ja, qa;        // exponent all ones; fraction zero; integer bit; quiet bit
    reg         xb, zb, jb, qb, nnb;
    reg         sla, slb;              // exponent all ones, or neither normalised nor a zero
    wire        cut24 = uw[U_T24] & o_sgl & ja & jb & ~xa & ~xb;
    reg         bs;
    reg  [16:0] be;
    reg  [63:0] bm;
    always @* begin
        bs = f_int ? i_s : f_s ? ow2[31] : f_d ? ow1[31] : ow0[31];
        if (f_int) begin be = 17'd16414; bm = {i_m, 32'd0}; end
        else if (f_s) begin
            // (exponent field 0 weighs as much as 1, without the integer bit)
            be = (ow2[30:23] == 8'hFF) ? 17'h07FFF : {9'd0, ow2[30:24], ow2[23] | (ow2[30:24] == 7'd0)} + 17'd16256;
            bm = {|ow2[30:23], ow2[22:0], 40'd0};
        end else if (f_d) begin
            be = (ow1[30:20] == 11'h7FF) ? 17'h07FFF : {6'd0, ow1[30:21], ow1[20] | (ow1[30:21] == 10'd0)} + 17'd15360;
            bm = {|ow1[30:20], ow1[19:0], ow2, 11'd0};
        end else begin be = {2'b00, ow0[30:16]}; bm = {ow1, ow2}; end
    end
    wire [16:0] bie = f_rf ? rfq[88:72] : be;
    wire [71:0] bim = f_rf ? rfq[71:0] : {bm, 8'd0};

    // (A10) "The exponent is all ones" and "the fraction is zero" for every format by itself: behind the conversion
    // above they were eight levels.
    wire        w2z = ow2[22:0] == 23'd0, w2zz = w2z & (ow2[31:23] == 9'd0), w1z = ow1[19:0] == 20'd0;
    wire        xbi = f_rf ? &rfq[86:72] : f_int ? 1'b0 : f_s ? &ow2[30:23] : f_d ? &ow1[30:20] : &ow0[30:16];
    wire        zbi = f_rf ? rfq[70:8] == 63'd0 : f_int ? i_m[30:0] == 31'd0 : f_s ? w2z
                    : w2zz & w1z & (f_d | (ow1[30:20] == 11'd0));

    reg  [71:0] n;                     // shifter result, and what did not fit
    reg         nst;
    reg  [16:0] en;
    reg         rz;                    // the result is zero
    always @(posedge clk) begin
        if (uw[U_LDA]) begin
            sa <= rfq[89]; ea <= rfq[88:72]; ma <= rfq[71:0];
            xa <= &rfq[86:72]; za <= (rfq[70:8] == 63'd0); ja <= rfq[71]; qa <= rfq[70];
            sla <= (&rfq[86:72]) | (~rfq[71] & (rfq[70:8] != 63'd0));
        end else if (cut24) ma[47:0] <= 48'd0;          // (FSGLMUL: 24 bits of each, once they are normalised)
        else if (uw[U_WBA]) begin ma <= n; ea <= rz ? 17'h10000 : en; ja <= n[71]; za <= rz; sla <= xa | (~n[71] & ~rz); end
        if (uw[U_LDB]) begin
            sb <= f_rf ? rfq[89] : bs; eb <= bie; mb <= bim;
            xb <= xbi; zb <= zbi; jb <= bim[71]; qb <= bim[70];
            slb <= xbi | (~bim[71] & ~zbi);
            nnb <= ~bim[71] & ~xbi & (bie[14:0] != 15'd0);         // not normalised, or a zero with an exponent
        end else if (cut24) mb[47:0] <= 48'd0;
        else if (uw[U_WBB]) begin mb <= n; eb <= rz ? 17'h10000 : en; jb <= n[71]; zb <= rz; slb <= xb | (~n[71] & ~rz); end
    end
    wire nana = xa & ~za, infa = xa & za, zroa = ~xa & za & ~ja;
    wire nanb = xb & ~zb, infb = xb & zb, zrob = ~xb & zb & ~jb;
    wire sbe = sb ^ o_sub;             // the source's sign in a sum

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
        ex <= (o_div ? dab : o_sqrt ? {eb[16], eb[16:1]} : o_mod ? eb : esum)
            + (o_div ? 17'd16382 : o_sqrt ? 17'd8190 : o_mod ? 17'h1FFFF : 17'h1C001) + {16'd0, o_sqrt & eb[0]};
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
    wire [1:0]  xm_n = {uo[U_XSEL + 1], uo[U_XSEL + 2] ? ~age : uo[U_XSEL]};      // (XS_BIG is the only code with bit 2)
    always @(posedge clk) begin
        xm <= xm_n; xmh <= xm_n;
        yen <= uo[U_YEN]; yenh <= uo[U_YEN];
        esub <= uo[U_YEN] & ((sa ^ sbe) | uo[U_SUBF]); esubh <= uo[U_YEN] & ((sa ^ sbe) | uo[U_SUBF]);
    end
    wire [71:0] xv1 = {1'b0, ma[71:1]}, xv2 = {1'b0, mb[71:1]}, xv3 = {1'b0, rq[63:0], 7'd0};
    wire [71:0] xv;
    assign      xv[35:0]  = (xm  == 2'd0) ? xv1[35:0]  : (xm  == 2'd1) ? xv2[35:0]  : (xm  == 2'd2) ? xv3[35:0]  : acc[53:18] | dq[35:0];            // (one of the two is zero)
    assign      xv[71:36] = (xmh == 2'd0) ? xv1[71:36] : (xmh == 2'd1) ? xv2[71:36] : (xmh == 2'd2) ? xv3[71:36] : acc[89:54] | dq[71:36];
    wire        yst = (n[0] | nst) & yen;
    wire [71:0] yv = {{1'b0, n[71:37]} & {36{yenh}}, n[36:1] & {36{yen}}};
    wire [72:0] sum = {xv, 1'b1} + {yv ^ {{36{esubh}}, {36{esub}}}, esub & ~yst};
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
        if (cmd_v) rz <= 1'b0;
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
    always @(posedge clk) begin
        // (rounding to an integer: the last bit shall weigh 1)
        emin <= iph ? 17'h0403E : (b_x | o_sgl | xph) ? 17'd0 : b_s ? 17'h03F81 : 17'h03C01;
        emax <= (b_x | o_sgl) ? 17'h07FFE : b_s ? 17'h0407E : 17'h043FE;
        tm1 <= emin - 17'd1 - en;
    end
    wire        tiny = ~tm1[16] & ~rz;
    wire [2:0]  sin = uw[U_SIN +: 3];
    wire [2:0]  cs = uw[U_CNT +: 3];
    wire [16:0] dif = age ? dab : dba;
    // (the first step's amount comes from here straight into 72 bits: which count it is, is decoded with the word)
    (* keep *) reg c_dif, c_lz, c_tin;
    always @(posedge clk) begin
        c_dif <= ~rst & (uo[U_CNT +: 3] == CNT_DIFF); c_lz <= ~rst & (uo[U_CNT +: 3] == CNT_LZ); c_tin <= ~rst & (uo[U_CNT +: 3] == CNT_TINY);
    end
    wire [2:0]  cnh = ({3{c_dif}} & dif[6:4]) | ({3{c_lz}} & lz[6:4]) | ({3{c_tin}} & tm1[6:4]);
    wire [6:0]  cnt = (cs == CNT_DIFF) ? dif[6:0] : (cs == CNT_LZ) ? lz : (cs == CNT_TINY) ? tm1[6:0] : {6'd0, ((cs == CNT_TOP) & ~r[71]) | ((cs == CNT_ODD) & eb[0])};
    wire        far = (cs == CNT_DIFF) ? (dif[16:7] != 10'd0) : (cs == CNT_TINY) & (tm1[16:7] != 10'd0);
    wire        sb_in = (sin == SIN_B) | ((sin == SIN_SMALL) & age);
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
                EN_NORM: en <= er + 17'd1 - {10'd0, cnt};
                EN_MIN:  en <= emin;
                EN_A:    en <= ea;
                EN_SCL:  en <= scl;
                default: ;
            endcase

    // FSCALE: N holds the source with its units in bit 8.  2^14 or more always overflows, -2^14 or less always underflows (F-18).
    reg  [16:0] scl;
    wire        sc_far = ~zrob & ~eb[16] & eb[14] & ((eb[13:4] != 10'd0) | (eb[3] & eb[2] & (eb[1] | eb[0])));
    always @(posedge clk)
        scl <= sc_far ? {sb, ~sb, 1'b1, ~sb, 13'd0} : ea + ({3'd0, n[21:8]} ^ {17{sb}}) + {16'd0, sb};

    // ---- multiplier: four 18 x 18 blocks in a row, 72 x 18 bits a clock ------------------------------------------------------------------
    wire [1:0]  dg = uw[U_MDIG +: 2];
    wire [17:0] dig = (dg == 2'd0) ? mb[17:0] : (dg == 2'd1) ? mb[35:18] : (dg == 2'd2) ? mb[53:36] : mb[71:54];
    wire [35:0] mp0, mp1, mp2, mp3;
    cr_umul18 u_m0 (.clk(clk), .a(ma[17:0]),  .b(dig), .p(mp0));
    cr_umul18 u_m1 (.clk(clk), .a(ma[35:18]), .b(dig), .p(mp1));
    cr_umul18 u_m2 (.clk(clk), .a(ma[53:36]), .b(dig), .p(mp2));
    cr_umul18 u_m3 (.clk(clk), .a(ma[71:54]), .b(dig), .p(mp3));
    reg  [89:0] row;
    reg  [2:0]  mv, mf;
    always @(posedge clk) begin
        mv <= {mv[1:0], uw[U_MGO]}; mf <= {mf[1:0], uw[U_MGO] & (dg == {o_sgl, 1'b0})};      // (FSGLMUL has two rows)
        row <= {18'd0, mp2, mp0} + {mp3, mp1, 18'd0};
        if (cmd_v) begin acc <= 90'd0; accst <= 1'b0; end
        else if (mv[2]) begin
            acc <= {18'd0, mf[2] ? 72'd0 : acc[89:18]} + row;
            accst <= ~mf[2] & (accst | (acc[17:0] != 18'd0));
        end
    end

    // ---- divide, square root, remainder: one bit a clock ------------------------------------------------------------------------------------
    wire [71:0] dq;
    wire        dv_nz, dv_wt, dv_ge;
    wire [6:0]  dv_q7;
    cr_fdiv u_div (.clk(clk), .clr(cmd_v), .ld(uw[U_DVLD]), .one(uw[U_DVGO]), .n(n), .d(mb), .sq(o_sqrt), .md(o_mod), .sgl(o_sgl),
        .cnt0(o_mod ? dab : (p_x | fpcr[12] | fpcr[11]) ? 17'd65 : p_s ? 17'd25 : 17'd54), .waiting(dv_wt), .out(dq), .nz(dv_nz), .ge(dv_ge), .q7(dv_q7));
    // FMOD and FREM: the remainder may be the destination itself.  FREM: twice the remainder against the divisor
    // is one step more; more than half, or half with an odd quotient: the next multiple is nearer.
    reg         moda, rup, go1, go2;
    reg  [6:0]  quo;
    wire        rupn = o_rem & dv_ge & (dv_nz | dv_q7[0]);
    always @(posedge clk) begin
        moda <= xb | (dab[16] & ~(o_rem & (&dab)));
        go1 <= uw[U_DVGO]; go2 <= go1;
        if (cmd_v) begin rup <= 1'b0; quo <= 7'd0; end
        else begin
            if (go1) rup <= rupn;
            if (go2) quo <= dv_q7 + {6'd0, rup};
        end
    end

    // ---- rounding ----------------------------------------------------------------------------------------------------------------------------------
    reg         rs;                    // sign of the result (a zero sum: see rsz)
    always @(posedge clk) rs <= (o_mul | o_div) ? sa ^ sb : o_mod ? sa ^ rup : o_scl ? sa : (o_add | o_sub) ? (age ? sa : sbe) : o_abs ? 1'b0 : sb ^ o_neg;
    reg         up, inex, inx0, unfl, ov0, ov1, deep;
    wire        or1 = (n[6:0] != 7'd0) | nst;
    wire        or2 = (n[17:7] != 11'd0) | or1;
    wire        or3 = (n[46:18] != 29'd0) | or2;
    wire        gb = p_x ? n[7] : p_s ? n[47] : n[18];
    wire        sk = p_x ? or1 : p_s ? or3 : or2;
    wire        lb = p_x ? n[8] : p_s ? n[48] : n[19];
    wire        upn = r_rz ? 1'b0 : (rmode == 2'd0) ? gb & (sk | lb) : (rmode == 2'd1) ? 1'b0 : (gb | sk) & (rs ^ rmode[0]);
    wire        u2 = up & ~uw[U_NORUP];
    always @(posedge clk) begin
        if (cmd_v) unfl <= 1'b0; else if (uw[U_RND1] & uw[U_UNFL]) unfl <= 1'b1;
        if (uw[U_RND1]) begin up <= upn; inex <= gb | sk; end
        if (cmd_v) inx0 <= 1'b0; else if (uw[U_RND1] & iph) inx0 <= gb | sk;                   // (lost on the way to the integer)
        // FSGLMUL, FSGLDIV far below the range: rounded up, they give the smallest extended number, not the smallest one of 24 bits
        if (cmd_v) deep <= 1'b0;
        else if (uw[U_SH1] & (cs == CNT_TINY)) deep <= o_sgl & ((tm1[15:6] != 10'd0) | (&tm1[5:0]));
        if (uw[U_RND2]) begin
            rq <= {1'b0, n[71:48], n[47:19] & {29{~p_s}}, n[18:8] & {11{p_x}}}
                + {24'd0, u2 & p_s & ~deep, 28'd0, u2 & ~p_s & ~p_x, 10'd0, u2 & (p_x | deep)};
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
    reg         q_nan, q_oe, q_a, q_rs, q_z;
    reg  [7:0]  q_exc;
    reg  [3:0]  q_cc, q_ccn;           // condition codes of a special operand, of a compare of numbers
    always @(posedge clk) begin
        q_nan <= sp_nan; q_oe <= sp_oe; q_a <= sp_a; q_rs <= rs_sp; q_z <= sp_z;
        q_exc <= {1'b0, sp_sn, sp_oe, 2'd0, sp_dz & ~sp_nan, 2'd0};
        q_cc  <= sp_nan ? {sp_a ? sa : sb, 3'b001} : sp_oe ? 4'b0001
               : o_cmp ? {sp_lt | (sp_eq & sa), sp_eq, 2'b00} : o_tst ? {sb, zrob, infb, 1'b0} : {rs_sp, sp_z, ~sp_z, 1'b0};
        q_ccn <= {c_lt | (c_eq & sa), c_eq, 2'b00};
    end

    // ---- result, registers and status ------------------------------------------------------------------------------------------------------------------------
    wire        over = ~rz & (rq[64] ? ov1 : ov0);
    wire        rsz = (rz & ~unfl & (o_add | o_sub) & (sa ^ sbe)) ? (rmode == 2'd2) : rs;
    wire        oinf = (rmode == 2'd0) | (rmode[1] & (rs ^ rmode[0]));                 // overflow gives infinity, else the largest number
    reg  [7:0]  x_exc;                 // exceptions of this instruction, its condition codes
    reg  [3:0]  x_cc;
    reg         x_ccw, x_we, x_end, x_qw, x_den;
    // An integer to be stored: does it fit?
    wire        im_s = (fmt == 3'd0) ? i_m[31] : (fmt == 3'd4) ? i_m[15] : i_m[7];
    wire        fit = hz1 & ((fmt == 3'd0) | (hz2 & ((fmt == 3'd4) | hz3))) & (iz | (im_s == sb));
    reg         i_big;                 // (2^33 or more)
    always @(posedge clk) i_big <= infb | (~zrob & ~eb[16] & eb[14] & (eb[13:5] != 9'd0));
    wire        i_ov = i_big | ~fit;
    reg         i_sat;
    wire        hold = (q_exc & fpcr[15:8]) != 8'd0;
    always @(posedge clk) begin
        x_we <= 1'b0; x_end <= 1'b0; x_ccw <= ~o_st; x_qw <= 1'b0;
        wadr <= uw[U_RADR] ? uw[U_RAC +: 9] : {6'd0, cw[9:7]};
        if (uw[U_MWR] | uw[U_SPEC] | uw[U_WR]) begin
            wz <= ~uw[U_MWR] & ~uw[U_SPEC] & rz & ~uw[U_SUBF];
            wo <= ~uw[U_MWR] & ~uw[U_SPEC] & over & ~uw[U_SUBF];
            // (exponents: $7FFF for infinity, else the largest one of the precision, $7FFE, $43FE or $407E)
            wk <= oinf ? 6'b111000 : {b_x | o_sgl, ~b_s | o_sgl, 2'b01, ~p_s | o_sgl, p_x | o_sgl};
        end
        if (uw[U_MWR]) begin
            // B as it is: FMOVEM; an exceptional operand (an infinity's and a zero's other bits are 0), or with another exponent
            x_we <= 1'b1;
            wdr <= {sb, uw[U_SUBF] ? esum & {17{~(unfl ? esum[16] : ~esum[16] & esum[15])}} : eb & {17{~(uw[U_RADR] & zrob)}}, mb & {72{~(uw[U_RADR] & ~uw[U_SUBF] & infb)}}};
        end else if (uw[U_SPEC]) begin
            x_end <= 1'b1; x_exc <= q_exc; x_cc <= q_cc; x_we <= ~hold & ~o_cmp & ~o_tst & ~o_st; x_ccw <= ~hold & ~o_st;
            x_qw <= o_mod & ~q_nan & ~q_oe; x_den <= 1'b0;
            if (q_nan)
                wdr <= q_a ? {sa, 17'h07FFF, ma[71], 1'b1, ma[69:0]} : {sb, 17'h07FFF, mb[71], 1'b1, mb[69:0]};
            else if (q_oe) wdr <= {1'b0, 17'h07FFF, {64{1'b1}}, 8'd0};
            else wdr <= {q_rs, q_z ? 17'd0 : 17'h07FFF, 72'd0};
        end else if (uw[U_CC]) begin
            x_end <= 1'b1; x_exc <= 8'd0; x_cc <= q_ccn;
        end else if (uw[U_WR]) begin
            // (SUBF: the result rounded to 64 bits, without a look at the range, into a temporary)
            x_end <= ~uw[U_SUBF]; x_we <= uw[U_SUBF] | ~o_st; x_qw <= o_mod;
            x_exc <= st_i ? {1'b0, nanb & ~qb, nanb ? qb : i_ov, 3'd0, inx0 & ~nanb & ~i_ov, 1'b0}
                          : {3'b000, over, unfl, 1'b0, (inex & ~rzx) | inx0, 1'b0};
            x_den <= ~rq[64] & ~rq[63]; i_sat <= i_ov;
            wdr[89] <= uw[U_SUBF] ? rs : rsz;
            wdr[88:0] <= {rq[64] ? en + 17'd1 : en, rq[64] | rq[63], rq[62:0], 8'd0};
            x_cc <= {rsz, rz, over & oinf, 1'b0};
        end
    end
    wire        rs_sp = (o_mul | o_div) ? sa ^ sb : (o_mod | o_scl) ? sa : (o_add | o_sub) ? (infa ? sa : sbe) : rs;
    wire        rzx = rz & ~unfl;      // an exact zero (a zero after an underflow is inexact)
    always @* we = x_we;

    wire [7:0]  ax = fpsr[15:8];
    always @(posedge clk) begin
        if (rst) begin fpcr <= 12'd0; fpsr <= 25'd0; fpiar <= 32'd0; end
        else begin
            // (F-10; with the last operand word, so that an instruction that meets a bus error has changed nothing)
            if ((start_i & st_ar & (fpcr[14:8] != 7'd0)) | (cnd_v & cnd_bsun & fpcr[15])) fpiar <= {pc, 1'b0};
            if (cnd_v & cnd_bsun) begin fpsr[15] <= 1'b1; fpsr[7] <= 1'b1; end
            if (x_end) begin
                if (x_ccw) fpsr[27:24] <= x_cc;
                if (x_qw) fpsr[23:16] <= {sa ^ sb, quo};
                fpsr[15:8] <= x_exc;
                fpsr[7:3] <= fpsr[7:3] | {|x_exc[7:5], x_exc[4], x_exc[3] & x_exc[1], x_exc[2], x_exc[4] | x_exc[1] | x_exc[0]};
            end
            if (o_out) begin
                fpsr[15:8] <= {1'b0, nanb & ~qb, 2'b00, ~jb & ~zb & ~xb & (eb == 17'd0), 3'b000};
                fpsr[7] <= fpsr[7] | (nanb & ~qb);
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
    reg  [15:0] lcmd;                  // the last command or predicate, for the state frame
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
        if (rst) begin pend <= 1'b0; null_st <= 1'b1; xev <= 1'b0; xgo <= 1'b0; xph <= 1'b0; lcmd <= 16'd0; end
        else begin
            xev <= (x_end & ~o_st) | x_st;
            if (cmd_v) xph <= 1'b0; else if (xev) xph <= 1'b1;
            xgo <= xev & (ef[6:2] != 5'd0);                                // (nothing to work out for an inexact result)
            if ((start_i & st_ar) | cnd_v) pend <= 1'b0;
            else if (xev) pend <= (ef[6:0] != 7'd0);
            else if (uw[U_CTL] & ~cw[15]) pend <= (cw[8:7] == 2'd2) & ~ow1[27];
            if (uw[U_CTL] & ~cw[15] & ~&cw[8:7]) null_st <= (cw[8:7] == 2'd1);
            else if ((start_i & (cmd_v ? ccls != 3'd1 : cw[15:13] != 3'd1)) | (cmd_v & (ccls == 3'd5)) | cnd_v) null_st <= 1'b0;
            if (cnd_v) lcmd <= {11'd0, cnd_p};
            else if (start_i & st_ar) lcmd <= cmd_v ? cmd : cw;
            else if (uw[U_CTL] & ~cw[15] & (cw[8:7] == 2'd2)) lcmd <= ow2[31:16];
        end
    end
    // SNAN, OPERR, DZ: the source; OVFL, UNFL: the result before its range was looked at, for a store in the store's precision
    assign      ent_x = (ef[6] | ef[5] | (ef[2] & ~ef[4] & ~ef[3])) ? A_X_SRC : ef[4] ? (o_st ? A_X_SOV : A_X_OV) : ~o_st ? A_X_UN : st_x ? A_X_SX : A_X_SUN;
    // The state frames, in long words (provisional, see the top)
    reg  [31:0] fr;
    always @*
        case (q_ix)
            4'd0:    fr = {null_st ? 16'h0038 : 16'h1F38, 16'hFFFF};
            4'd1:    fr = {lcmd, 16'hFFFF};
            4'd10:   fr = {sb, eb[14:0], 16'd0};
            4'd11:   fr = mb[71:40];
            4'd12:   fr = mb[39:8];
            4'd14:   fr = pend ? 32'h770FFFFF : 32'h7F0FFFFF;
            default: fr = 32'd0;
        endcase

    // ---- to the core ---------------------------------------------------------------------------------------------------------------------------------------------
    always @(posedge clk)
        q <= (cw[15:14] == 2'd2) ? ((q_sel[1] ? cw[10] | ~(cw[12] | cw[11]) : 1'b0) ? fpiar
                              : (cw[11] & (q_sel[1] ? 1'b1 : q_sel[0] & cw[10])) ? {4'd0, fpsr, 3'd0} : {16'd0, fpcr, 4'd0})
           : (cw[15:13] == 3'd1) ? fr
           : st_i ? (nanb ? {nt[31:16], (fmt == 3'd4) ? nt[31:16] : {nt[15:8], (fmt == 3'd6) ? nt[31:24] : nt[7:0]}}
                     : i_sat ? {(fmt == 3'd0) ? sb : ~sb, {15{~sb}}, (fmt == 3'd4) ? sb : ~sb, {7{~sb}}, (fmt == 3'd6) ? sb : ~sb, {7{~sb}}} : i_m)
           : f_s ? {wd[89], wd[86] & ~x_den, wd[78:72] & {7{~x_den}}, wd[70:48]}
           : f_d ? (q_sel[0] ? {wd[89], wd[86] & ~x_den, wd[81:72] & {10{~x_den}}, wd[70:51]} : wd[50:19])
           : (q_sel == 2'd0) ? {sb, eb[14:0], 16'd0} : (q_sel == 2'd1) ? {mb[71] & ~(infb & ~cw[15]), mb[70] | (nanb & ~cw[15]), mb[69:40]} : mb[39:8];

    wire [31:0] nt = {mb[71], 1'b1, mb[69:40]};                      // a NaN stored as an integer: its first bits

    always @* case (jc)
        J_ALWAYS:  taken = 1'b1;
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
    wire        ended = uw[U_END] & ~(((jc == J_TINY) & tiny) | ((jc == J_XNN) & nnb));
    wire        tail  = ended & en_q & ~xph & ~cw[15] & (cw[15:13] != 3'd1);
    always @(posedge clk) if (rst | start) tl <= 3'd0; else if (tail) tl <= 3'd7; else if (tl != 3'd0) tl <= tl - 3'd1;
    assign busy_nx = rst | start | (busy & ~(ended & ~tail) & (tl != 3'd1));
    always @(posedge clk) busy <= busy_nx;
endmodule

// Divide, square root and remainder, one bit of the result a clock: what is left, less the divisor (or twice the root so far
// and the next bit); if it is not negative it is kept and the bit is 1.  What is left moves to the left by one each time, so
// the divisor stands still.  Weights: rem[70] and y[70] are 1, as n[71] and d[71]; q[71] is the first bit.
module cr_fdiv (
    input  wire        clk, clr, ld,
    input  wire        one,          // one step that gives no bit of the quotient
    input  wire [71:0] n, d,
    input  wire        sq, md, sgl,
    input  wire [16:0] cnt0,         // steps less one (negative: none)
    output reg         waiting,      // goes low two clocks before the result can be used
    output wire [71:0] out,          // quotient or root; with `md` what is left, times two
    output wire        nz,           // something is left
    output reg         ge,           // the last step's bit
    output reg  [6:0]  q7
);
    reg  [71:0] rem, q, w;
    reg  [16:0] cnt;
    reg         run;
    reg  [71:0] y;                      // what is taken off: the divisor, or the root so far with the bit now tried (half of either)
    wire [72:0] t = {1'b0, rem} - {1'b0, y};
    wire        b = ~t[72];
    always @(posedge clk) begin
        if (ld) rem <= {1'b0, n[71:48], n[47:1] & {47{~sgl}}};
        else if (run | one) rem <= {b ? t[70:0] : rem[70:0], 1'b0};
        if (ld) y <= sq ? {3'd1, 69'd0} : {1'b0, d[71:1]};
        else if (run & sq) y <= {1'b0, q[71:1] | (w[71:1] & {71{b}})} | {3'd0, w[71:3]};
        if (run | one) ge <= b;
        if (clr) begin q <= 72'd0; w <= 72'd0; q7 <= 7'd0; end
        else if (ld) w <= {1'b1, 71'd0};
        else if (run) begin q <= q | (w & {72{b}}); w <= w >> 1; q7 <= {q7[5:0], b}; end
        if (clr) begin run <= 1'b0; waiting <= 1'b0; end
        else if (ld) begin run <= ~cnt0[16]; waiting <= ~cnt0[16]; end
        else begin run <= run & (cnt != 17'd0); waiting <= run & ((cnt[16:2] != 15'd0) | (&cnt[1:0])); end
        cnt <= ld ? cnt0 : cnt - 17'd1;
    end
    assign out = md ? rem : q;
    assign nz = (rem != 72'd0);
endmodule

// 18 x 18 unsigned multiplier with input and output registers (one DSP block)
module cr_umul18 (input wire clk, input wire [17:0] a, b, output wire [35:0] p);
    reg [17:0] ar, br;
    reg [35:0] pr;
    always @(posedge clk) begin ar <= a; br <= b; pr <= ar * br; end
    assign p = pr;
endmodule

`default_nettype wire
