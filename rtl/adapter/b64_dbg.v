// b64_dbg: the debug channel of the adapter: counts, a trace of the last 512
// cycles of the Amiga bus, and a serial port that prints them.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md section 15.1, which lists every line it prints, what
// stops the trace and the commands.
//
// It only watches.  Its one output is `tx`.  Every input goes into a register
// here first (x_...), so a tapped signal gets one more load and no logic.
//
// Inputs from the bus master (b64_bus.v): `beg` is high in the clock in which
// a cycle puts its address out, with a, we, uds_n, lds_n and fc; `cap` in the
// clock in which the cycle's data is on `d`; `fin` in the clock in which the
// cycle ends, with `how`: 0 DTACK, 1 VPA, 2 BERR, 3 cut short by a reset.
//
// The text is a table in a block RAM (fw/dbgtext.py makes it): characters,
// and fields that stand for a value.  Fields 0 to 15 are the counts, 16 to 26
// words of 32 bits printed as hexadecimal digits, 28 to 31 single characters.
// A build with B64_IDE has one word more (field 27, the IDE board) and its own
// table, fw/dbgtext_ide.hex, whose S line ends with that word's items.
`default_nettype none

module b64_dbg #(
    parameter [15:0]  ID   = 16'h0000,
    parameter [7:0]   BUILD = 8'h00,     // the item `b` of the heading and of the S line (specification 15.1, version 2)
    parameter integer BAUD = 739,        // clocks per bit: 85.13 MHz / 115,200
    parameter integer SEC  = 85130000,   // clocks per second
    parameter integer REF  = 640,        // clocks a refresh may wait before it counts as late (one refresh interval)
    parameter integer WD   = 26          // the watchdog: 2^WD clocks without a new bus cycle (0.79 s)
) (
    input  wire        clk,
    // the bus master
    input  wire        tick_r, beg, cap, fin,
    input  wire [1:0]  how,
    input  wire [23:1] a,
    input  wire        we, uds_n, lds_n,
    input  wire [2:0]  fc,
    input  wire [15:0] d,
    input  wire [2:0]  ipl,
    input  wire        own,
    // states
    input  wire        locked, slipped, core_rst, halted, ri, amiga_rst,
    input  wire [4:0]  pins,             // RESET, HALT, BR, BGACK, CFGIN, straight from the pins
    input  wire        z2_on,
    input  wire [3:0]  z2_base, z2_mbs,
    input  wire        io_on,
    input  wire [7:0]  io_base,
    input  wire        acfg_on,
    input  wire [2:0]  map,              // strict, active, load
    input  wire        sd_ready, ref_due, sd_rd_req, q_full,
    input  wire [31:2] fa,               // a recent fetch address
`ifdef B64_IDE
    input  wire [31:0] ide,              // the IDE board's state (b64_top.v): field 27
`endif
    // the serial port
    input  wire        rx,
    output wire        tx
);
    // ------------------------------------------------------------- the taps
    reg         x_tick = 1'b0, x_beg = 1'b0, x_cap = 1'b0, x_fin = 1'b0, x_we, x_uds_n, x_lds_n, x_own = 1'b0;
    reg  [1:0]  x_how;
    reg  [23:1] x_a;
    reg  [2:0]  x_fc, x_ipl = 3'd0;
    reg  [15:0] x_d;
    reg         x_lock = 1'b0, x_slip = 1'b0, x_crst = 1'b1, x_halt = 1'b0, x_ri = 1'b0, x_arst = 1'b1;
    reg  [4:0]  x_pin0 = 5'd0, x_pin = 5'd0;
    reg  [20:0] x_cfg = 21'd0;           // z2_on, z2_base, z2_mbs, io_on, io_base, map
    reg         x_ac = 1'b0, x_rdy = 1'b0, x_ref = 1'b0, x_sdr = 1'b0, x_qf = 1'b0;
    reg  [31:2] x_fa = 30'd0;
`ifdef B64_IDE
    reg  [31:0] x_ide = 32'd0;
    always @(posedge clk) x_ide <= ide;
`endif
    // the values of the clock before, for edges
    reg         q_lock = 1'b0, q_crst = 1'b1, q_halt = 1'b0, q_ri = 1'b0, q_arst = 1'b1, q_ref = 1'b0, q_sdr = 1'b0, q_qf = 1'b0, q_own = 1'b0;
    reg  [20:0] q_cfg = 21'd0;
    always @(posedge clk) begin
        x_tick <= tick_r; x_beg <= beg; x_cap <= cap; x_fin <= fin; x_how <= how; x_a <= a; x_we <= we;
        x_uds_n <= uds_n; x_lds_n <= lds_n; x_fc <= fc; x_d <= d; x_ipl <= ipl; x_own <= own;
        x_lock <= locked; x_slip <= slipped; x_crst <= core_rst; x_halt <= halted; x_ri <= ri; x_arst <= amiga_rst;
        x_pin0 <= pins; x_pin <= x_pin0;
        x_cfg <= {z2_on, z2_base, z2_mbs, io_on, io_base, map};
        x_ac <= acfg_on; x_rdy <= sd_ready; x_ref <= ref_due; x_sdr <= sd_rd_req; x_qf <= q_full; x_fa <= fa;
        q_lock <= x_lock; q_crst <= x_crst; q_halt <= x_halt; q_ri <= x_ri; q_arst <= x_arst; q_ref <= x_ref;
        q_sdr <= x_sdr; q_qf <= x_qf; q_cfg <= x_cfg; q_own <= x_own;
    end

    // ------------------------------------------------- the cycle in progress
    reg         in_cyc = 1'b0;
    reg  [23:1] c_a = 23'd0, c_flt = 23'd0;
    reg         c_we, c_uds_n, c_lds_n;
    reg  [2:0]  c_fc;
    reg  [15:0] c_d;
    reg  [11:0] gap = 12'd0;             // clocks of 7M since the last cycle ended
    reg  [7:0]  len = 8'd0;              // the cycle's length in clocks of 7M, so far
    reg  [15:0] col = 16'd0;
    reg  [7:0]  pra = 8'd0;
    reg  [5:0]  vec = 6'd0;
    wire [7:0]  len_n = (&len) ? len : len + {7'd0, x_tick};
    wire        iack  = c_fc == 3'd7;
    wire        e_rd  = x_fin && x_how == 2'd0 && !c_we && !iack;
    wire        e_wr  = x_fin && x_how == 2'd0 &&  c_we && !iack;
    wire        e_be  = x_fin && x_how == 2'd2 && !iack;
    // a long word read of an exception vector begins with the word at 4 x vector
    wire        e_vec = e_rd && c_fc == 3'd5 && c_a[23:8] == 16'd0 && !c_a[1] && !c_uds_n && !c_lds_n;
    wire        e_v23 = e_vec && c_a[7:3] == 5'd1;                            // vectors 2 and 3
    always @(posedge clk) begin
        if (x_tick && !in_cyc && !(&gap)) gap <= gap + 12'd1;
        if (x_beg) begin
            in_cyc <= 1'b1; c_a <= x_a; c_we <= x_we; c_uds_n <= x_uds_n; c_lds_n <= x_lds_n; c_fc <= x_fc; len <= 8'd0; c_d <= 16'd0;
        end else if (in_cyc) len <= len_n;
        if (x_cap) c_d <= x_d;
        if (x_fin) begin in_cyc <= 1'b0; gap <= 12'd0; end
        if (e_be) c_flt <= c_a;
        if (e_wr && c_a == 23'h6FF8C0) col <= c_d;                            // $DFF180
        if (x_fin && x_how == 2'd1 && c_we && c_a == 23'h5FF000 && !c_lds_n) pra <= c_d[7:0];   // $BFE001
        if (e_vec && c_a[7:2] >= 6'd2 && c_a[7:2] <= 6'd23) vec <= c_a[7:2];
    end

    // ----------------------------------------------------------- the counts
    // an event sets its flip-flop; `si` goes round the 16 places and adds it. Reads of the SDRAM (place 13)
    // can be closer together than 16 clocks: they have a small count of their own
    reg  [23:0] cnt [0:15];
    reg  [3:0]  si = 4'd0, sq = 4'd0;
    reg  [15:0] pend = 16'd0;
    reg  [1:0]  ps = 2'd0;
    reg  [4:0]  clr = 5'd16;             // places still to be set to zero
    reg  [23:0] cnt_q = 24'd0, cval = 24'd0;
    reg         cmd_clr = 1'b0;
    reg  [1:0]  inc_q = 2'd0;
    reg         clr_q = 1'b1;
    wire [15:0] ev = {x_cfg != q_cfg, e_v23 && c_a[2], x_sdr && !q_sdr, !x_ref && q_ref,
                      !x_lock && q_lock, !x_own && q_own, x_qf && !q_qf, x_ri && !q_ri,
                      x_crst && !q_crst, e_rd && c_fc[1:0] == 2'd2, x_fin && x_how == 2'd3, e_be,
                      x_fin && iack && x_how != 2'd3, x_fin && x_how == 2'd1 && !iack, e_wr, e_rd};
    wire [23:0] cnt_r = cnt[si];
    always @(posedge clk) begin
        si <= si + 4'd1; sq <= si; cnt_q <= cnt_r;
        // (A10: written one clock after it is read, so that the sum starts from registers; a place comes
        // round again after 16 clocks)
        inc_q <= (si == 4'd13) ? ps : {1'b0, pend[si]}; clr_q <= clr != 5'd0;
        cnt[sq] <= clr_q ? 24'd0 : cnt_q + {22'd0, inc_q};
        pend <= (pend & ~(16'd1 << si)) | ev;
        ps <= ((si == 4'd13) ? 2'd0 : ps) + {1'b0, ev[13]};
        if (cmd_clr) clr <= 5'd16; else if (clr != 5'd0) clr <= clr - 5'd1;
    end

    // ------------------------------------------------- time, refresh, watchdog
    // (F1) three counters are a bit wider where a faster clock's numbers need it: at 12x they are as they were
    localparam integer SCW = (SEC > 134217728) ? 28 : 27, RLW = (REF > 1023) ? 11 : 10, RCW = (BAUD > 1024) ? 11 : 10;
    reg  [SCW-1:0] sc = 0;
    reg         sec = 1'b0;
    reg  [15:0] t = 16'd0;               // seconds, four decimal digits
    reg  [RLW-1:0] rl = 0;
    reg         late = 1'b0;
    reg  [WD:0] wd = 0;
    always @(posedge clk) begin
        sec <= sc == SEC - 1;
        sc  <= (sc == SEC - 1) ? {SCW{1'b0}} : sc + {{(SCW-1){1'b0}}, 1'b1};
        if (sec) begin
            if (t[3:0] != 4'd9) t[3:0] <= t[3:0] + 4'd1;
            else begin
                t[3:0] <= 4'd0;
                if (t[7:4] != 4'd9) t[7:4] <= t[7:4] + 4'd1;
                else begin
                    t[7:4] <= 4'd0;
                    if (t[11:8] != 4'd9) t[11:8] <= t[11:8] + 4'd1;
                    else begin t[11:8] <= 4'd0; t[15:12] <= (t[15:12] == 4'd9) ? 4'd0 : t[15:12] + 4'd1; end
                end
            end
        end
        if (!x_rdy || !x_ref) rl <= {RLW{1'b0}}; else if (rl != REF) rl <= rl + {{(RLW-1){1'b0}}, 1'b1}; else late <= 1'b1;
        if (x_crst || x_beg) wd <= 0; else if (!wd[WD]) wd <= wd + 1'b1;
    end

    // ------------------------------------------------------------ the trace
    // {valid, kind (0 to 3 as `how`, 4 not ended, 5 RESET changed, 6 a board or MapROM changed,
    //  7 the trace runs again: what is older is from before it stopped),
    //  gap 12, len 8, ipl 3, fc 3, we, uds_n, lds_n, address 23, data 16}; a change of the boards has the
    //  last bit of its six digits in lds_n
    localparam [1:0] TR_RUN = 2'd0, TR_POST = 2'd1, TR_STOP = 2'd2;
    reg  [71:0] tm [0:511];
    reg  [71:0] tq0, tq, w_d;            // (a register behind the block RAM: its own output is late)
    reg         w_en = 1'b0;
    reg  [8:0]  wp = 9'd0;
    reg  [1:0]  tr = TR_RUN;
    reg  [4:0]  post = 5'd0;             // entries still to come
    reg  [7:0]  why = "R";
    reg         p_rst = 1'b0, p_cfg = 1'b0, p_new = 1'b0, stop_now = 1'b0;
    reg         cmd_stop = 1'b0, cmd_run = 1'b0, rearm = 1'b0;
    wire        hit_h = x_halt && !q_halt, hit_w = wd[WD];
    wire [2:0]  kind  = x_fin ? {1'b0, x_how} : (hit_w && in_cyc) ? 3'd4 : p_rst ? 3'd5 : p_cfg ? 3'd6 : 3'd7;
    wire        w_go  = tr != TR_STOP && (x_fin || (hit_w && in_cyc) || p_rst || p_cfg || p_new);
    integer k;
    initial for (k = 0; k < 512; k = k + 1) tm[k] = 72'd0;
    reg  [8:0]  age = 9'd0;
    wire [8:0]  ra = wp - 9'd1 - age;
    always @(posedge clk) begin
        if (w_en) tm[wp] <= w_d;
        tq0 <= tm[ra]; tq <= tq0;
    end
    always @(posedge clk) begin
        w_en <= w_go;
        w_d <= {1'b1, kind, gap, len_n, x_ipl,
                kind == 3'd5 ? {29'd0, 15'd0, x_arst} :
                kind == 3'd6 ? {5'd0, x_cfg[3], {3'd0, x_cfg[20]}, x_cfg[19:12], {3'd0, x_cfg[11]}, x_cfg[10:4], {13'd0, x_cfg[2:0]}} :
                kind == 3'd7 ? 45'd0 : {c_fc, c_we, c_uds_n, c_lds_n, c_a, c_d}};
        if (w_en) wp <= wp + 9'd1;
        if (tr == TR_STOP) begin p_rst <= 1'b0; p_cfg <= 1'b0; end
        else if (w_go && !x_fin && !(hit_w && in_cyc)) begin if (p_rst) p_rst <= 1'b0; else if (p_cfg) p_cfg <= 1'b0; else p_new <= 1'b0; end
        if (tr != TR_STOP && x_arst != q_arst) p_rst <= 1'b1;
        if (tr != TR_STOP && x_cfg != q_cfg) p_cfg <= 1'b1;

        stop_now <= 1'b0;
        case (tr)
        TR_RUN:
            if (hit_h)              begin tr <= TR_STOP; why <= "H"; stop_now <= 1'b1; end
            else if (hit_w)         begin tr <= TR_STOP; why <= in_cyc ? "S" : !x_own ? "G" : "W"; stop_now <= 1'b1; end
            else if (cmd_stop)      begin tr <= TR_STOP; why <= "C"; stop_now <= 1'b1; end
            else if (e_be || e_v23) begin tr <= TR_POST; why <= e_be ? "B" : "E"; post <= 5'd31; end
        TR_POST:
            if (hit_h || hit_w || cmd_stop || (w_go && post == 5'd0)) begin tr <= TR_STOP; stop_now <= 1'b1; if (hit_h) why <= "H"; end
            else if (w_go) post <= post - 5'd1;
        default: if (cmd_run || rearm) begin tr <= TR_RUN; why <= "R"; p_new <= 1'b1; end
        endcase
    end

    // ----------------------------------------------------- the serial receiver
    reg  [2:0]  rs = 3'b111;
    reg  [RCW-1:0] rc = 0;
    reg  [3:0]  rn = 4'd0;               // 0: idle; 1: start bit; 2 to 9: data; 10: stop bit
    reg  [7:0]  rb = 8'd0;
    reg         rgot = 1'b0;
    always @(posedge clk) begin
        rs <= {rs[1:0], rx}; rgot <= 1'b0;
        if (rn == 4'd0) begin
            if (rs[2:1] == 2'b10) begin rn <= 4'd1; rc <= BAUD / 2 - 1; end
        end else if (rc != {RCW{1'b0}}) rc <= rc - {{(RCW-1){1'b0}}, 1'b1};
        else begin
            rc <= BAUD - 1; rn <= rn + 4'd1;
            if (rn == 4'd1) begin if (rs[1]) rn <= 4'd0; end
            else if (rn == 4'd10) begin rgot <= rs[1]; rn <= 4'd0; end
            else rb <= {rs[1], rb[7:1]};
        end
    end

    // ---------------------------------------------------------- the fields
    reg  [4:0]  fld = 5'd0;              // the field wanted; it stays for 32 clocks before the value is used
    reg  [31:0] m0, m1, m2, fv;
    reg  [7:0]  chr;
    wire [2:0]  tk = tq[70:68];
    wire        tcy = tk <= 3'd4;        // a bus cycle, not an event
    always @(posedge clk) begin
        if (sq == fld[3:0]) cval <= cnt_q;
        case (fld[1:0])
        2'd0: begin m0 <= {t, ID};                       m1 <= {3'd0, x_lock, 3'd0, x_slip, 3'd0, !x_crst, 3'd0, x_halt,
                                                                3'd0, x_pin[4], 3'd0, x_pin[3], 3'd0, x_pin[2], 3'd0, x_pin[1]};
                    m2 <= {3'd0, age, tq[67:56], tq[55:48]}; chr <= !tcy ? "-" : tq[41] ? "W" : "R"; end
        2'd1: begin m0 <= {col, pra, 2'd0, vec};         m1 <= {3'd0, x_pin[0], 1'b0, x_ipl, 3'd0, x_own, 3'd0, x_ac,
                                                                1'b0, x_cfg[2:0], 3'd0, x_rdy, 3'd0, late, 4'd0};
                    m2 <= {tq[38:16], tk == 3'd6 && tq[39], 1'b0, tq[44:42], 1'b0, tq[47:45]}; chr <= !tcy ? "-" : tq[40:39] == 2'b00 ? "w" : tq[40] ? "l" : "u"; end
        2'd2: begin m0 <= {x_fa, 2'b00};                 m1 <= {3'd0, x_cfg[20], x_cfg[19:12], 3'd0, x_cfg[11], x_cfg[10:3], BUILD};
                    m2 <= {tq[15:0], 16'd0};
                    chr <= !tq[71] ? "." : tk == 3'd0 ? "D" : tk == 3'd1 ? "V" : tk == 3'd2 ? "B" : tk == 3'd3 ? "X" :
                           tk == 3'd4 ? "?" : tk == 3'd5 ? "r" : tk == 3'd6 ? "c" : "n"; end
`ifdef B64_IDE
        default: begin m0 <= {c_a, 1'b0, 8'd0};          m1 <= {c_flt, 1'b0, 8'd0};  m2 <= x_ide; chr <= why; end
`else
        default: begin m0 <= {c_a, 1'b0, 8'd0};          m1 <= {c_flt, 1'b0, 8'd0};  m2 <= 32'd0; chr <= why; end
`endif
        endcase
    end

    // ------------------------------------------------------------ the text
    localparam [9:0] P_BAN = 10'd0, P_ST = 10'd128, P_TRG = 10'd704, P_LINE = 10'd768, P_END = 10'd896;
    localparam [2:0] E_IDLE = 3'd0, E_RD = 3'd1, E_DEC = 3'd2, E_WAIT = 3'd3, E_SKIP = 3'd4, E_DIG = 3'd5, E_PUT = 3'd6, E_RD2 = 3'd7;
    reg  [15:0] rom [0:1023];
`ifdef B64_IDE
    initial $readmemh("fw/dbgtext_ide.hex", rom);
`else
    initial $readmemh("fw/dbgtext.hex", rom);
`endif
    reg  [15:0] rq0 = 16'd0, rq = 16'd0;
    reg  [9:0]  pc = 10'd0;
    always @(posedge clk) begin rq0 <= rom[pc]; rq <= rq0; end
    reg  [2:0]  es = E_IDLE;
    reg  [4:0]  ew = 5'd0;
    reg  [3:0]  dn = 4'd0;               // digits to print after this one
    reg  [3:0]  sk = 4'd0;
    reg         digits = 1'b0;
    reg  [7:0]  ch = 8'd0;
    reg         put = 1'b0;
    wire        busy;
    reg         j_ban = 1'b1, j_trg = 1'b0, j_st = 1'b0, j_dump = 1'b0;
    reg  [9:0]  left = 10'd0;            // lines of the trace still to print
    reg         big = 1'b0;              // all 512 were asked for
    wire [3:0]  nib = fv[31:28];
    a7_uart_tx #(.DIV(BAUD)) u_tx (.clk(clk), .start(put), .data(ch), .busy(busy), .tx(tx));
    always @(posedge clk) begin
        put <= 1'b0; cmd_stop <= 1'b0; cmd_run <= 1'b0; cmd_clr <= 1'b0;
        // requests
        if ((sec && !j_trg && !j_dump) || x_crst != q_crst) j_st <= 1'b1;
        if (stop_now) begin j_trg <= 1'b1; j_dump <= 1'b0; end
        rearm <= x_crst && tr == TR_STOP && !stop_now && !j_trg && !j_dump && es == E_IDLE;
        case (es)
        E_IDLE: if (!stop_now) begin
            es <= E_RD;
            if (j_ban)       begin pc <= P_BAN; j_ban <= 1'b0; end
            else if (j_trg)  begin pc <= P_TRG; j_trg <= 1'b0; j_st <= 1'b1; j_dump <= 1'b1; left <= big ? 10'd512 : 10'd64; big <= 1'b0; end
            else if (j_st)   begin pc <= P_ST;  j_st <= 1'b0; end
            else if (j_dump && left != 10'd0) begin pc <= P_LINE; left <= left - 10'd1; age <= left[8:0] - 9'd1; end
            else if (j_dump) begin pc <= P_END; j_dump <= 1'b0; end
            else es <= E_IDLE;
        end
        E_RD:  es <= E_RD2;                                      // the table's two registers
        E_RD2: es <= E_DEC;
        E_DEC: begin
            pc <= pc + 10'd1; ew <= 5'd31; digits <= 1'b0;
            if (rq[15]) begin fld <= rq[4:0]; dn <= {rq[14:12] == 3'd0, rq[14:12]}; sk <= rq[11:8]; es <= E_WAIT; end
            else if (rq == 16'd0) es <= E_IDLE;
            else begin ch <= rq[7:0]; es <= E_PUT; end
        end
        E_WAIT: begin
            ew <= ew - 5'd1;
            fv <= !fld[4] ? {8'd0, cval} : fld[3:2] == 2'd0 ? m0 : fld[3:2] == 2'd1 ? m1 : m2;
            if (ew == 5'd0) begin
                if (fld[4:2] == 3'b111) begin ch <= chr; es <= E_PUT; end else es <= E_SKIP;
            end
        end
        E_SKIP: if (sk != 4'd0) begin fv <= {fv[27:0], 4'd0}; sk <= sk - 4'd1; end else es <= E_DIG;
        E_DIG: begin
            ch <= (nib < 4'd10) ? 8'h30 + {4'd0, nib} : 8'h37 + {4'd0, nib};
            fv <= {fv[27:0], 4'd0}; dn <= dn - 4'd1; digits <= dn != 4'd1; es <= E_PUT;
        end
        E_PUT: if (!busy && !put) begin put <= 1'b1; es <= digits ? E_DIG : E_RD; end
        default: es <= E_IDLE;
        endcase
        // commands
        if (rgot) case (rb)
            "s": j_st <= 1'b1;
            "?": j_ban <= 1'b1;
            "c": cmd_clr <= 1'b1;
            "r": begin cmd_run <= 1'b1; j_trg <= 1'b0; j_dump <= 1'b0; end
            "d", "D": begin
                big <= rb[5] == 1'b0;
                if (tr == TR_STOP) begin j_trg <= 1'b1; j_dump <= 1'b0; end else cmd_stop <= 1'b1;
            end
            default: ;
        endcase
    end
endmodule
`default_nettype wire
