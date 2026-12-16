// cr_fpu: the floating-point unit, a 68882 to software (session A10, part 2: the skeleton).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from docs/FPU_SPEC.md and
// docs/FPU_ARCH.md.  No source of any other FPU was read.
//
// What runs: FMOVE, FABS, FNEG, FADD, FSUB, FMUL, FCMP and FTST from a register or from memory in the
// formats B, W, L, S, D and X, in all four rounding modes and three precisions; FMOVE.X to an EA and the
// moves of one control register.  Everything else is not here yet and must not be sent (cr68020.v takes
// the line-F trap for it).  Enabled exceptions are seen in FPSR and hold a result back, but none is reported
// yet.
//
// Numbers inside: sign, 17-bit signed exponent with the bias of extended precision, 72-bit mantissa with the
// integer bit on top.  An exponent field of 0 is nothing special.
//
// Microcode: tools/ucode/fpucode.py.  A jump has one delay slot.

`default_nettype none

module cr_fpu #(parameter UCODE = "gen/fpu_ucode.hex", parameter RFINIT = "gen/fpu_rf.hex") (
    input  wire        clk, rst,
    input  wire        cmd_v,        // `cmd` is a command word that this unit runs
    input  wire [15:0] cmd,
    input  wire [31:1] pc,           // address of the instruction, for FPIAR
    input  wire        op_v,         // an operand word from the core, most significant first
    input  wire        op_last,      // ... and it is the last one
    input  wire [31:0] op_d,         // (bytes and words right-justified)
    output reg         busy,         // the core has to wait
    output wire        busy_nx,      // the same for the next clock (A10: the core keeps it in a register of its own)
    input  wire [1:0]  q_sel,        // which word of the result the core wants: 0 to 2 of an extended number
    output reg  [31:0] q
);
`include "gen/fpu_fields.vh"

    // ---- command ------------------------------------------------------------------------------------------
    reg  [15:0] cw;
    wire [2:0]  ccls = cmd[15:13];
    wire        cmem = (ccls == 3'd2), cctl = (ccls == 3'd4), crd = (ccls == 3'd5);
    wire        cmint = (cmd[12:10] == 3'd0) | (cmd[12:10] == 3'd4) | (cmd[12:10] == 3'd6);
    reg         o_add, o_sub, o_mul, o_cmp, o_tst, o_abs, o_neg, f_rf, f_int, f_s, f_d;
    reg  [2:0]  fmt;
    always @(posedge clk) if (cmd_v) begin
        cw <= cmd;
        o_add <= (cmd[6:0] == 7'h22); o_sub <= (cmd[6:0] == 7'h28); o_mul <= (cmd[6:0] == 7'h23);
        o_cmp <= (cmd[6:0] == 7'h38); o_tst <= (cmd[6:0] == 7'h3A); o_abs <= (cmd[6:0] == 7'h18); o_neg <= (cmd[6:0] == 7'h1A);
        f_rf  <= ~cmem; fmt <= cmd[12:10];
        f_int <= cmint;
        f_s   <= (cmd[12:10] == 3'd1); f_d <= (cmd[12:10] == 3'd5);
    end
    // Where its program starts; a command with operands starts with the last of them.
    function [9:0] entry(input [2:0] cls, input [6:0] op, input isint);
        case (cls)
            3'd3:    entry = A_OUTX;
            3'd4:    entry = A_CTL;
            default:
                case (op)
                    7'h22, 7'h28: entry = cls[1] ? (isint ? A_I_ADD : A_M_ADD) : A_R_ADD;
                    7'h23:        entry = cls[1] ? (isint ? A_I_MUL : A_M_MUL) : A_R_MUL;
                    7'h38:        entry = cls[1] ? (isint ? A_I_CMP : A_M_CMP) : A_R_CMP;
                    7'h3A:        entry = cls[1] ? (isint ? A_I_TST : A_M_TST) : A_R_TST;
                    default:      entry = cls[1] ? (isint ? A_I_MONO : A_M_MONO) : A_R_MONO;
                endcase
        endcase
    endfunction
    wire        start = (cmd_v & ~cmem & ~cctl & ~crd) | (op_v & op_last);
    reg  [9:0]  ent_m;
    always @(posedge clk) if (cmd_v) ent_m <= entry(ccls, cmd[6:0], cmint);

    // ---- sequencer --------------------------------------------------------------------------------------------
    (* ram_style = "block" *) reg [71:0] urom [0:1023];
    initial $readmemh(UCODE, urom);
    reg  [71:0] uo, uw;
    reg  [9:0]  upc;
    wire [3:0]  jc = uw[U_JC +: 4];
    reg         taken;
    reg         start_q;               // the word before the first one of a program still acts: its jump does not
    wire [9:0]  ua = start ? (op_v ? ent_m : entry(ccls, cmd[6:0], cmint)) : (taken & ~start_q) ? uw[U_NEXT +: 10] : upc + 10'd1;
    always @(posedge clk) begin
        uo <= urom[ua];
        uw <= rst ? 72'd0 : uo;
        upc <= rst ? 10'd0 : ua;
        start_q <= start;
    end

    // ---- control registers -----------------------------------------------------------------------------------------
    reg  [15:4] fpcr;
    reg  [27:3] fpsr;
    reg  [31:0] fpiar;
    wire [1:0]  rmode = fpcr[5:4];
    reg         p_x, p_s;                                                  // (3 is double, F-9)
    always @(posedge clk) begin p_x <= (fpcr[7:6] == 2'd0); p_s <= (fpcr[7:6] == 2'd1); end

    // ---- operands from memory: shifted in, so that the last word is always in ow2 -----------------------------------
    reg  [31:0] ow0, ow1, ow2;
    always @(posedge clk) if (op_v) begin ow0 <= ow1; ow1 <= ow2; ow2 <= op_d; end
    wire [31:0] ix = (fmt == 3'd6) ? {{24{ow2[7]}}, ow2[7:0]} : (fmt == 3'd4) ? {{16{ow2[15]}}, ow2[15:0]} : ow2;
    reg         i_s;
    reg  [31:0] i_m;
    always @(posedge clk) if (uw[U_IABS]) begin i_s <= ix[31]; i_m <= (ix ^ {32{ix[31]}}) + {31'd0, ix[31]}; end

    // ---- register file: FP0 to FP7, later constants and temporaries ----------------------------------------------------
    // Read: address, memory, output register.  The source is addressed with the command, the destination after it.
    (* ram_style = "block" *) reg [107:0] rf [0:511];
    initial $readmemh(RFINIT, rf);
    reg  [107:0] rfo, rfq;
    reg          we;
    reg  [8:0]   wadr;
    reg  [89:0]  wd;
    wire [8:0]   radr = uw[U_RADR] ? uw[U_RAC +: 9]
                      : {6'd0, cmd_v ? ((ccls == 3'd3) ? cmd[9:7] : cmd[12:10]) : cw[9:7]};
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
    reg         xb, zb, jb, qb;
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
        end else if (uw[U_WBA]) begin ma <= n; ea <= rz ? 17'h10000 : en; ja <= n[71]; za <= rz; end
        if (uw[U_LDB]) begin
            sb <= f_rf ? rfq[89] : bs; eb <= bie; mb <= bim;
            xb <= xbi; zb <= zbi; jb <= bim[71]; qb <= bim[70];
        end else if (uw[U_WBB]) begin mb <= n; eb <= rz ? 17'h10000 : en; jb <= n[71]; zb <= rz; end
    end
    wire nana = xa & ~za, infa = xa & za, zroa = ~xa & za & ~ja;
    wire nanb = xb & ~zb, infb = xb & zb, zrob = ~xb & zb & ~jb;
    wire sbe = sb ^ o_sub;             // the source's sign in a sum

    // ---- exponents and magnitudes compared ------------------------------------------------------------------------------------
    reg         age, aeq;              // |A| >= |B|, equal
    reg  [16:0] dab, dba, esum;
    wire [89:0] cmpd = {1'b0, ~ea[16], ea[15:0], ma} - {1'b0, ~eb[16], eb[15:0], mb};
    always @(posedge clk) begin
        if (uw[U_CMP]) begin
            // (a zero is the smaller one, whatever its exponent field says)
            age <= zrob | (~zroa & ~cmpd[89]); aeq <= (ea == eb) & (ma == mb);
            dab <= ea - eb; dba <= eb - ea;
        end
        esum <= ea + eb;
    end

    // ---- adder -------------------------------------------------------------------------------------------------------------------
    // Everything goes in shifted right by one, so that a sum has room; R is the value with its point behind bit 70.
    reg  [71:0] r;
    reg         rst_;                  // sticky bit of R
    reg  [16:0] er;
    reg  [64:0] rq;                    // rounded mantissa with its carry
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
        esub <= uo[U_YEN] & (sa ^ sbe); esubh <= uo[U_YEN] & (sa ^ sbe);
    end
    wire [71:0] xv1 = {1'b0, ma[71:1]}, xv2 = {1'b0, mb[71:1]}, xv3 = {1'b0, rq[63:0], 7'd0};
    wire [71:0] xv;
    assign      xv[35:0]  = (xm  == 2'd0) ? xv1[35:0]  : (xm  == 2'd1) ? xv2[35:0]  : (xm  == 2'd2) ? xv3[35:0]  : acc[53:18];
    assign      xv[71:36] = (xmh == 2'd0) ? xv1[71:36] : (xmh == 2'd1) ? xv2[71:36] : (xmh == 2'd2) ? xv3[71:36] : acc[89:54];
    wire        yst = (n[0] | nst) & yen;
    wire [71:0] yv = {{1'b0, n[71:37]} & {36{yenh}}, n[36:1] & {36{yen}}};
    wire [72:0] sum = {xv, 1'b1} + {yv ^ {{36{esubh}}, {36{esub}}}, esub & ~yst};
    always @(posedge clk) if (uw[U_ADD]) begin
        r <= sum[72:1];
        rst_ <= yst | ((xm == 2'd3) & (accst | acc[17:0] != 18'd0));
        er <= (es == ER_MUL) ? esum - 17'd16383 : (es == ER_N) ? en : ((es == ER_BIG) ? ~age : es[0]) ? eb : ea;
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
        else if (uw[U_SH1] & (uw[U_EN +: 2] == EN_B)) rz <= zrob;
        else if (uw[U_SH1] & (uw[U_CNT +: 3] == CNT_TOP)) rz <= zroa | zrob;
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
        emin <= p_x ? 17'd0 : p_s ? 17'h03F81 : 17'h03C01;
        emax <= p_x ? 17'h07FFE : p_s ? 17'h0407E : 17'h043FE;
        tm1 <= emin - 17'd1 - en;
    end
    wire        tiny = ~tm1[16] & ~rz;
    wire [1:0]  sin = uw[U_SIN +: 2];
    wire [2:0]  cs = uw[U_CNT +: 3];
    wire [16:0] dif = age ? dab : dba;
    wire [6:0]  cnt = (cs == CNT_DIFF) ? dif[6:0] : (cs == CNT_LZ) ? lz : (cs == CNT_TINY) ? tm1[6:0] : {6'd0, (cs == CNT_TOP) & ~r[71]};
    wire        far = (cs == CNT_DIFF) ? (dif[16:7] != 10'd0) : (cs == CNT_TINY) & (tm1[16:7] != 10'd0);
    wire        sb_in = (sin == SIN_B) | ((sin == SIN_SMALL) & age);
    wire [71:0] si = sin[1] ? (sin[0] ? {1'b0, n[71:1]} : rev(r)) : sb_in ? mb : ma;
    reg  [71:0] s1;
    reg  [4:0]  sg;                    // what falls out of the first step, by groups
    reg  [3:0]  s2c;
    reg         s_left, s_far, s_st;
    always @(posedge clk) if (uw[U_SH1]) begin
        case (cnt[6:4])
            3'd0: s1 <= si;
            3'd1: s1 <= {16'd0, si[71:16]};
            3'd2: s1 <= {32'd0, si[71:32]};
            3'd3: s1 <= {48'd0, si[71:48]};
            3'd4: s1 <= {64'd0, si[71:64]};
            default: s1 <= 72'd0;
        endcase
        sg <= {(si[71:64] != 8'd0) & (cnt[6:4] > 3'd4), (si[63:48] != 16'd0) & (cnt[6:4] > 3'd3), (si[47:32] != 16'd0) & (cnt[6:4] > 3'd2),
               (si[31:16] != 16'd0) & (cnt[6:4] > 3'd1), (si[15:0] != 16'd0) & (cnt[6:4] > 3'd0)};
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
            case (uw[U_EN +: 2])
                EN_B:    en <= eb;
                EN_NORM: en <= er + 17'd1 - {10'd0, cnt};
                EN_MIN:  en <= emin;
                default: ;
            endcase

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
        mv <= {mv[1:0], uw[U_MGO]}; mf <= {mf[1:0], uw[U_MGO] & (dg == 2'd0)};
        row <= {18'd0, mp2, mp0} + {mp3, mp1, 18'd0};
        if (mv[2]) begin
            acc <= {18'd0, mf[2] ? 72'd0 : acc[89:18]} + row;
            accst <= ~mf[2] & (accst | (acc[17:0] != 18'd0));
        end
    end

    // ---- rounding ----------------------------------------------------------------------------------------------------------------------------------
    reg         rs;                    // sign of the result (a zero sum: see rsz)
    always @(posedge clk) rs <= o_mul ? sa ^ sb : (o_add | o_sub) ? (age ? sa : sbe) : o_abs ? 1'b0 : sb ^ o_neg;
    reg         up, inex, unfl, ov0, ov1;
    wire        or1 = (n[6:0] != 7'd0) | nst;
    wire        or2 = (n[17:7] != 11'd0) | or1;
    wire        or3 = (n[46:18] != 29'd0) | or2;
    wire        gb = p_x ? n[7] : p_s ? n[47] : n[18];
    wire        sk = p_x ? or1 : p_s ? or3 : or2;
    wire        lb = p_x ? n[8] : p_s ? n[48] : n[19];
    wire        upn = (rmode == 2'd0) ? gb & (sk | lb) : (rmode == 2'd1) ? 1'b0 : (gb | sk) & (rs ^ rmode[0]);
    wire        u2 = up & ~uw[U_NORUP];
    always @(posedge clk) begin
        if (cmd_v) unfl <= 1'b0; else if (uw[U_RND1] & uw[U_UNFL]) unfl <= 1'b1;
        if (uw[U_RND1]) begin up <= upn; inex <= gb | sk; end
        if (uw[U_RND2]) begin
            rq <= {1'b0, n[71:48], n[47:19] & {29{~p_s}}, n[18:8] & {11{p_x}}}
                + {24'd0, u2 & p_s, 28'd0, u2 & ~p_s & ~p_x, 10'd0, u2 & p_x};
            ov0 <= ~en[16] & (en[15:0] > emax[15:0]);
            ov1 <= ~en[16] & (en[15:0] >= emax[15:0]);
        end
    end

    // ---- special operands: the result comes from a table ------------------------------------------------------------------------------------------------
    wire        dy = o_add | o_sub | o_mul | o_cmp;
    wire        sp_nan = nanb | (dy & nana);
    wire        sp_sn = (nanb & ~qb) | (dy & nana & ~qa);
    wire        sp_oe = ~sp_nan & ((o_mul & ((infa & zrob) | (zroa & infb))) | ((o_add | o_sub) & infa & infb & (sa ^ sbe)));
    wire        sp_a = dy & nana;                                     // the destination's NaN is the one that stays
    // FCMP: less, equal
    wire        sp_lt = infa ? (infb ? sa & ~sb : sa) : ~sb;
    wire        sp_eq = infa & infb & (sa == sb);
    // FCMP of numbers (both normalised, magnitudes compared)
    wire        c_zz = zroa & zrob;
    wire        c_eq = c_zz | (aeq & (sa == sb));
    wire        c_lt = ~c_eq & ((sa != sb) ? sa : (sa ^ ~age));
    // (A10) All of this through registers: the operands, and the compare, stand for a clock before the word that uses it.
    reg         q_nan, q_oe, q_a, q_rs;
    reg  [7:0]  q_exc;
    reg  [3:0]  q_cc, q_ccn;           // condition codes of a special operand, of a compare of numbers
    always @(posedge clk) begin
        q_nan <= sp_nan; q_oe <= sp_oe; q_a <= sp_a; q_rs <= rs_sp;
        q_exc <= {1'b0, sp_sn, sp_oe, 5'd0};
        q_cc  <= sp_nan ? {sp_a ? sa : sb, 3'b001} : sp_oe ? 4'b0001
               : o_cmp ? {sp_lt | (sp_eq & sa), sp_eq, 2'b00} : o_tst ? {sb, zrob, infb, 1'b0} : {rs_sp, 3'b010};
        q_ccn <= {c_lt | (c_eq & sa), c_eq, 2'b00};
    end

    // ---- result, registers and status ------------------------------------------------------------------------------------------------------------------------
    wire        over = ~rz & (rq[64] ? ov1 : ov0);
    wire        rsz = (rz & ~unfl & (o_add | o_sub) & (sa ^ sbe)) ? (rmode == 2'd2) : rs;
    wire        oinf = (rmode == 2'd0) | (rmode[1] & (rs ^ rmode[0]));                 // overflow gives infinity, else the largest number
    wire [63:0] biggest = {24'hFFFFFF, {29{~p_s}}, {11{p_x}}};
    reg  [7:0]  x_exc;                 // exceptions of this instruction, its condition codes
    reg  [3:0]  x_cc;
    reg         x_ccw, x_we, x_end;
    wire        hold = (q_exc & fpcr[15:8]) != 8'd0;
    always @(posedge clk) begin
        x_we <= 1'b0; x_end <= 1'b0; x_ccw <= 1'b1;
        wadr <= {6'd0, cw[9:7]};
        if (uw[U_SPEC]) begin
            x_end <= 1'b1; x_exc <= q_exc; x_cc <= q_cc; x_we <= ~hold & ~o_cmp & ~o_tst; x_ccw <= ~hold;
            if (q_nan)
                wd <= q_a ? {sa, 17'h07FFF, ma[71], 1'b1, ma[69:0]} : {sb, 17'h07FFF, mb[71], 1'b1, mb[69:0]};
            else if (q_oe) wd <= {1'b0, 17'h07FFF, {64{1'b1}}, 8'd0};
            else wd <= {q_rs, 17'h07FFF, 72'd0};
        end else if (uw[U_CC]) begin
            x_end <= 1'b1; x_exc <= 8'd0; x_cc <= q_ccn;
        end else if (uw[U_WR]) begin
            x_end <= 1'b1; x_we <= 1'b1;
            x_exc <= {3'b000, over, unfl, 1'b0, inex & ~rzx, 1'b0};
            wd[89] <= rsz;
            if (rz) wd[88:0] <= 89'd0;
            else if (over) wd[88:0] <= oinf ? {17'h07FFF, 72'd0} : {emax, biggest, 8'd0};
            else wd[88:0] <= {rq[64] ? en + 17'd1 : en, rq[64] | rq[63], rq[62:0], 8'd0};
            x_cc <= {rsz, rz, over & oinf, 1'b0};
        end
    end
    wire        rs_sp = o_mul ? sa ^ sb : (o_add | o_sub) ? (infa ? sa : sbe) : rs;
    wire        rzx = rz & ~unfl;      // an exact zero (a zero after an underflow is inexact)
    always @* we = x_we;

    wire [7:0]  ax = fpsr[15:8];
    always @(posedge clk) begin
        if (rst) begin fpcr <= 12'd0; fpsr <= 25'd0; fpiar <= 32'd0; end
        else begin
            if (cmd_v & ~ccls[2] & (fpcr[14:8] != 7'd0)) fpiar <= {pc, 1'b0};             // (F-10)
            if (x_end) begin
                if (x_ccw) fpsr[27:24] <= x_cc;
                fpsr[15:8] <= x_exc;
                fpsr[7:3] <= fpsr[7:3] | {|x_exc[7:5], x_exc[4], x_exc[3] & x_exc[1], x_exc[2], x_exc[4] | x_exc[1] | x_exc[0]};
            end
            if (o_out) begin
                fpsr[15:8] <= {1'b0, nanb & ~qb, 2'b00, ~jb & ~zb & ~xb & (eb == 17'd0), 3'b000};
                fpsr[7] <= fpsr[7] | (nanb & ~qb);
            end
            if (uw[U_CTL]) begin
                if (cw[12]) fpcr <= ow2[15:4];
                if (cw[11]) fpsr <= ow2[27:3];
                if (cw[10]) fpiar <= ow2;
            end
        end
    end
    wire        o_out = uw[U_OUT];

    // ---- to the core ---------------------------------------------------------------------------------------------------------------------------------------------
    always @(posedge clk)
        q <= cw[15] ? (cw[12] ? {16'd0, fpcr, 4'd0} : cw[11] ? {4'd0, fpsr, 3'd0} : fpiar)
           : (q_sel == 2'd0) ? {sb, eb[14:0], 16'd0} : (q_sel == 2'd1) ? {mb[71], mb[70] | nanb, mb[69:40]} : mb[39:8];

    always @* case (jc)
        J_ALWAYS:  taken = 1'b1;
        J_SLOW:    taken = xa | xb | (~ja & ~za) | (~jb & ~zb);
        J_SLOWB:   taken = xb | (~jb & ~zb);
        J_TINY:    taken = tiny;
        J_SPECIAL: taken = xa | xb;
        J_SPECB:   taken = xb;
        J_PRECX:   taken = p_x;
        default:   taken = 1'b0;
    endcase
    assign busy_nx = ~rst & (start | (busy & ~(uw[U_END] & ~((jc == J_TINY) & tiny))));
    always @(posedge clk) busy <= busy_nx;
endmodule

// 18 x 18 unsigned multiplier with input and output registers (one DSP block)
module cr_umul18 (input wire clk, input wire [17:0] a, b, output wire [35:0] p);
    reg [17:0] ar, br;
    reg [35:0] pr;
    always @(posedge clk) begin ar <= a; br <= b; pr <= ar * br; end
    assign p = pr;
endmodule

`default_nettype wire
