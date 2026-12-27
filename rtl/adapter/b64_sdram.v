// b64_sdram: the SDRAM controller and the write buffer.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md section 12 (which is written from the IS42S16160J
// datasheet) and docs/ADAPTER_ARCH.md section 7.  Three facts are jbilander's,
// from his board (docs/THIRD_PARTY.md): the address arrangement (row, bank,
// column), the inverted clock, and CAS latency 2 at this clock.
//
// The device: IS42S16160J-6, 4 banks x 8,192 rows x 512 columns x 16 bits.  The
// SDRAM's clock is this clock inverted (b64_top.v), so a command that leaves
// the pins' registers at a rising edge here is taken by the SDRAM half a clock
// later.  CAS latency CL (2 at 12x), read bursts of 8 words (sequential, wrapping), one
// word per write command: mode register $223.
//
// Addresses: `la` is a long word's address in the SDRAM, byte address bits
// 24-2.  Row la[22:10], bank la[9:8], column {la[7:0], word}.  The four long
// words with the same la[22:2] are one line of 16 bytes: one burst.
//
// Reads.  `rd_req` with `rd_addr` and `rd_n` asks for rd_n + 1 long words (1 to
// 4), starting with the one at rd_addr and going on inside its line, wrapping.
// A burst shorter than the line is cut with a burst stop command.  Each long
// word is on `rd_data` in the clock in which `rd_beat` is high, with its place
// in the line on `rd_idx`; `rd_done` comes with the last one, and the request
// must go away in the clock after it.  A read starts only when the write buffer
// is empty, so it sees every write made before it.
//
// Writes.  `wb_push` with `wb_din` = {la, byte enables, data} puts one long
// word write into a buffer of 8 (distributed RAM).  `wb_room` says that two
// more entries fit, also counting the one being pushed in this clock; it is a
// register, one clock old, which is safe for a single pusher that pushes at
// most two entries per access.  The controller empties the buffer in order,
// two write commands per entry, bytes by the data mask pins.
//
// One row may stay open in each bank.  A request is first taken into this
// module's own register (S_IDLE); the open-row compare and the command start
// from that register in the next clock (S_SEL).  Clocks between commands (the
// device's limits in clocks of 11.75 ns are in the specification's table):
//   precharge -> activate 2, activate -> read/write 2, last write -> precharge 2,
//   activate -> precharge at least 4 (5 here), refresh -> activate 6,
//   mode register -> next command 2.
// Above 14x (specification 3.2 and 12.5) the first two are T_RP and T_RCD clocks, refresh -> activate T_RC, and a
// write is followed by T_WRX clocks more before anything else: the shortest way from an activate to a precharge
// is through a write, T_RCD + 3 + T_WRX clocks, and that must be tRAS.  With the 12x values (2, 2, 6, 0) every
// clock is as it was.
//
// Refresh: every REF_CLKS clocks, at the next idle moment: precharge all (if a
// row is open), refresh.  It never stops; this module has no reset, because
// the memory must keep its contents through every reset of the Amiga.
//
// Power-up: INIT_CLKS clocks without a command (200 us), precharge all, two
// refreshes, the mode register; then `ready`.
//
// Read data at the pins: `dq_i` is taken at the falling edge of this clock
// (RD_EDGE = 0) or at the rising edge (RD_EDGE = 1), and is in `dq_p` in the
// clock after that.  Which edge fits depends on the delays of the board
// (specification 12.4); the state machine is the same for both.  RD_EDGE = 2
// (above 14x, specification 12.5): the falling edge one clock later than
// RD_EDGE = 0 takes it; the state machine then counts as for a latency one higher.
//
// All pin outputs are registers.
`default_nettype none

module b64_sdram #(
    parameter integer INIT_CLKS = 17100,  // 200 us at 85.13 MHz
    parameter integer REF_CLKS  = 640,
    parameter integer CL        = 2,      // CAS latency, 2 or 3
    parameter         RD_EDGE   = 0,      // 0 falling, 1 rising, 2 falling a clock later
    parameter integer T_RP      = 2,      // clocks: precharge to activate or refresh (tRP)
    parameter integer T_RCD     = 2,      // ... activate to read or write (tRCD)
    parameter integer T_RC      = 6,      // ... refresh to the next command (tRC)
    parameter integer T_WRX     = 0       // ... more behind a write (for tRAS)
) (
    input  wire        clk,
    output reg         ready,
    // reads
    input  wire        rd_req,
    input  wire [22:0] rd_addr,
    input  wire [1:0]  rd_n,
    output reg         rd_beat,
    output reg  [1:0]  rd_idx,
    output wire [31:0] rd_data,
    output reg         rd_done,
    // the write buffer
    input  wire        wb_push,
    input  wire [58:0] wb_din,           // {la[22:0], be[3:0], data[31:0]}; be[3] is the byte at the lowest address
    output reg         wb_room,
    output wire        dbg_ref,          // debug channel: a refresh is due (falls when it is done)
    output wire        wb_idle,          // nothing in the buffer and no write in progress
    // pins
    (* syn_useioff *) output reg  [12:0] sdram_a,
    (* syn_useioff *) output reg  [1:0]  sdram_ba,
    (* syn_useioff *) output reg  [1:0]  sdram_dqm,
    (* syn_useioff *) output reg         sdram_ras_n, sdram_cas_n, sdram_we_n,
    output wire        sdram_cke, sdram_cs_n,
    (* syn_useioff *) output reg  [15:0] dq_o,
    output reg         dq_oe,
`ifdef B64_FAST
    // (F1) the same as !dq_oe, once for each data pin, so that the enable's register is in the pin's own cell
    // as the data's is and both leave the pin together; with one register for all sixteen the enable comes a
    // routed wire later than the data (specification 12.5)
    (* syn_useioff *) output reg [15:0] dq_t,
`endif
    input  wire [15:0] dq_i,
    input  wire [6:0]  fault             // test bench only (b64_top.v); zero in a real build.  [0] tRP a clock short, [1] refresh at half
                                         // the rate, [2] reads overtake buffered writes; (F1) [3] tRCD a clock short, [4] tRC a clock
                                         // short, [5] nothing more behind a write (tRAS), [6] with RD_EDGE 2: the data counted a clock early
);
    localparam [2:0] C_NOP = 3'b111, C_BST = 3'b110, C_RD = 3'b101, C_WR = 3'b100,
                     C_ACT = 3'b011, C_PRE = 3'b010, C_REF = 3'b001, C_MRS = 3'b000;
    localparam [3:0] S_INIT = 4'd0, S_IDLE = 4'd1, S_SEL = 4'd2, S_PRE = 4'd3, S_ACT = 4'd4, S_RDW = 4'd5,
                     S_WR1 = 4'd6, S_WRR = 4'd7, S_PALL = 4'd8, S_REF = 4'd9;
    localparam [12:0] MODE = {6'b000_1_00, CL[2:0], 4'b0_011};   // single-location writes, CAS latency CL, sequential, bursts of 8

    reg  [3:0]  st = S_INIT;
    reg  [15:0] init_cnt = 16'd0;
    reg  [2:0]  t = 3'd0;                 // clocks to wait
    // (F1) the waits as what `t` is loaded with.  Where a wait has its 12x length the bench's fault for it is
    // not built: the 12x and 14x controllers are then the text of before, cell for cell (syn/fast/isonet.py).
    localparam [2:0] W_RP = T_RP - 1, W_RP_F = T_RP - 2, W_RCD = T_RCD - 1, W_RCD_F = T_RCD - 2,
                     W_RC = T_RC - 3, W_RC_F = T_RC - 4, W_WRX = T_WRX;
    localparam integer RW = (REF_CLKS > 1023) ? 12 : 11;   // (the bench's fault[1] counts to twice REF_CLKS)
    reg  [RW-1:0] ref_cnt = 0;
    reg         ref_due = 1'b0;
    (* mem2reg *) reg  [12:0] open_row [0:3];   // registers: the two compares below each have their own read of them
    reg  [3:0]  row_open = 4'd0;
    reg         cur_we = 1'b0;
    reg  [22:0] cur_a;
    reg  [31:0] cur_d;
    reg  [3:0]  cur_be;
    reg  [1:0]  cur_n;
    reg  [3:0]  rc;                       // clocks since the read command was at the pins
    reg  [1:0]  bno;                      // long words delivered
    initial begin
        ready = 1'b0; rd_beat = 1'b0; rd_done = 1'b0; dq_oe = 1'b0; wb_room = 1'b1;
        sdram_ras_n = 1'b1; sdram_cas_n = 1'b1; sdram_we_n = 1'b1; sdram_dqm = 2'b00;
    end
    assign dbg_ref = ref_due;
    assign sdram_cke = 1'b1;
    assign sdram_cs_n = 1'b0;

    // the write buffer
    reg  [58:0] wb [0:7];
    // The entry at the head is kept in a register (`wb_head`): the choice of the next command and
    // the open-row compare start from that register, not from the memory's read port.
    // (A9) It follows the registered read pointer: the first entry goes straight into it, and after
    // the head is taken (in S_IDLE only) the next one is there two clocks later, when the write just
    // taken has not left S_SEL yet; the soonest S_IDLE is four clocks after the take.
    // (`wb_empty` compares all four bits of the pointers.  With the three address bits Yosys would see
    // a transparent memory port and move this register to the memory's address.)
    reg  [3:0]  wb_wp = 4'd0, wb_rp = 4'd0;
    reg  [58:0] wb_head;
    wire        wb_take;                  // the head entry is taken in this clock
    wire [3:0]  wb_cnt   = wb_wp - wb_rp;
    wire        wb_empty = wb_wp == wb_rp;
    assign wb_idle = wb_empty && !wb_push && !cur_we;
    always @(posedge clk) begin
        if (wb_push) begin wb[wb_wp[2:0]] <= wb_din; wb_wp <= wb_wp + 4'd1; end
        if (wb_take) wb_rp <= wb_rp + 4'd1;
        wb_head <= (wb_push && wb_empty) ? wb_din : wb[wb_rp[2:0]];
        wb_room <= ({1'b0, wb_cnt} + {4'd0, wb_push}) <= 5'd6;
    end

    // read data: pin, (falling-edge register,) rising-edge register; two words make a long word
`ifdef B64_FAST
    // (F1) the register that takes the pin is in the pin's own cell, whichever edge it is
    wire [15:0] dq_p;
    reg  [15:0] hi_r;
    initial dq_t = 16'hFFFF;
    generate if (RD_EDGE == 1) begin : g_rise
        (* syn_useioff *) reg [15:0] cap;
        always @(posedge clk) cap <= dq_i;
        assign dq_p = cap;
    end else begin : g_fall
        (* syn_useioff *) reg [15:0] cap;
        reg [15:0] p;
        always @(negedge clk) cap <= dq_i;
        always @(posedge clk) p <= cap;
        assign dq_p = p;
    end endgenerate
    always @(posedge clk) hi_r <= dq_p;
`else
    reg  [15:0] dq_n, dq_p, hi_r;
    always @(negedge clk) dq_n <= dq_i;
    always @(posedge clk) begin dq_p <= (RD_EDGE == 1) ? dq_i : dq_n; hi_r <= dq_p; end
`endif
    // the read latency as the state machine counts it: 2, 3, or 4 (latency 3 taken a clock later)
    localparam integer RL = CL + ((RD_EDGE == 2) ? 1 : 0);
    assign rd_data = {hi_r, dq_p};

    wire [1:0]  cur_b   = cur_a[9:8];
    // Is the row open?  Compared in the clock in which the request is taken (from the write
    // buffer's head or the read address), into registers: the next clock's choice of command,
    // which ends in the pins' flip-flops, starts from them.
    reg         cur_hit, cur_bopen;
    wire [1:0]  w_b     = wb_head[45:44];
    wire        w_hit   = open_row[w_b] == wb_head[58:46];
    wire [1:0]  r_b     = rd_addr[9:8];
    wire        r_hit   = open_row[r_b] == rd_addr[22:10];
    // a read is taken only when every write before it is in the memory
    wire        rd_go   = rd_req && ((wb_empty && !wb_push) || fault[2]);
`ifdef CR68020_FPU
    wire        sel_w   = !wb_empty && !(fault[2] && rd_req);    // the write buffer goes first
`endif
    assign wb_take = st == S_IDLE && !ref_due && !wb_empty && !(fault[2] && rd_req);

    // The moments of the power-up sequence, each compared one clock early into a register: the
    // commands end in the pins' flip-flops and must not wait for a compare of 16 bits.
    reg         in_pre = 1'b0, in_ref = 1'b0, in_mrs = 1'b0, in_end = 1'b0;
    always @(posedge clk) begin
        in_pre <= init_cnt == INIT_CLKS - 1;
        in_ref <= init_cnt == INIT_CLKS + T_RP - 1 || init_cnt == INIT_CLKS + T_RP + T_RC - 1;
        in_mrs <= init_cnt == INIT_CLKS + T_RP + 2 * T_RC - 1;
        in_end <= init_cnt == INIT_CLKS + T_RP + 2 * T_RC + 1;
    end

    // The address pins are set by the state and the row compare alone, also in a clock without a command: the
    // memory looks at them only with one, and the timer stays out of 13 pins (A9).  (A10) They are set in
    // every clock, and are written as ANDs and ORs: with "keep the last value" or a multiplexer here, the
    // synthesis makes an enable or a reset of it, and that signal went from this state machine to pins on
    // three sides of the device.  A10 is high in every other state: precharge means all banks.
    wire        a_row   = (st == S_SEL && !cur_hit) || st == S_PRE;
    wire        a_colm  = (st == S_SEL && cur_hit) || st == S_ACT || st == S_WR1;
    wire        a_mode  = st == S_INIT && in_mrs;
    wire        a_pall  = !a_row && !a_colm && !a_mode;
    wire [12:0] row_a   = {cur_a[22:21], cur_a[20] && !(st == S_SEL && cur_bopen), cur_a[19:10]};
    wire [12:0] a_nx    = ({13{a_row}} & row_a) | ({13{a_colm}} & {4'b0000, cur_a[7:0], st == S_WR1}) |
                          ({13{a_mode}} & MODE) | {2'b00, a_pall, 10'd0};
    always @(posedge clk) sdram_a <= a_nx;

`ifdef B64_FAST
    (* keep *)                           // (the sixteen registers of dq_t are the same and must stay sixteen)
`endif
    always @(posedge clk) begin
        {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_NOP;
        rd_beat <= 1'b0; rd_done <= 1'b0; dq_oe <= 1'b0; sdram_dqm <= 2'b00;
`ifdef B64_FAST
        dq_t <= 16'hFFFF;
`endif
        if (t != 3'd0) t <= t - 3'd1;
        if (ref_cnt == ((fault[1] ? 2 * REF_CLKS : REF_CLKS) - 1)) begin ref_cnt <= {RW{1'b0}}; ref_due <= 1'b1; end
        else ref_cnt <= ref_cnt + {{(RW-1){1'b0}}, 1'b1};
        rc <= rc + 4'd1;

`ifdef CR68020_FPU
        // (A10) `cur_hit` and `cur_bopen` count in S_SEL only, the clock after S_IDLE, so they are loaded in
        // every clock: the state, the refresh and the request stay out of them.
        if (sel_w) begin cur_hit <= row_open[w_b] && w_hit; cur_bopen <= row_open[w_b]; end
        else       begin cur_hit <= row_open[r_b] && r_hit; cur_bopen <= row_open[r_b]; end
`endif

        case (st)
        // 200 us without a command; precharge all; 2 clocks (T_RP); refresh; 6 (T_RC); refresh; 6; mode register; 2
        S_INIT: begin
            init_cnt <= init_cnt + 16'd1;
            if (in_pre) begin {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_PRE; end
            if (in_ref) {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_REF;
            if (in_mrs) begin {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_MRS; sdram_ba <= 2'b00; end
            if (in_end) begin ready <= 1'b1; st <= S_IDLE; end
        end

        S_IDLE: begin
            cur_we <= 1'b0;
            if (ref_due) begin
                if (row_open != 4'd0) begin
                    {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_PRE;
                    row_open <= 4'd0; t <= W_RP; st <= S_PALL;
                end else begin
                    {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_REF; ref_due <= 1'b0; t <= (T_RC == 6) ? W_RC : (fault[4] ? W_RC_F : W_RC); st <= S_REF;
                end
            end else if (!wb_empty && !(fault[2] && rd_req)) begin
                cur_we <= 1'b1; cur_a <= wb_head[58:36]; cur_be <= wb_head[35:32]; cur_d <= wb_head[31:0];
`ifndef CR68020_FPU
                cur_hit <= row_open[w_b] && w_hit; cur_bopen <= row_open[w_b];
`endif
                st <= S_SEL;                                     // (wb_take: the head moves on)
            end else if (rd_go) begin
                cur_a <= rd_addr; cur_n <= rd_n; st <= S_SEL;
`ifndef CR68020_FPU
                cur_hit <= row_open[r_b] && r_hit; cur_bopen <= row_open[r_b];
`endif
            end
        end

        // the row: open (go on), another row open in the bank (precharge it), or none (activate)
        S_SEL: begin
            sdram_ba <= cur_b;
            if (cur_hit) begin
                start;
            end else if (cur_bopen) begin
                {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_PRE;       // (A10 low: this bank)
                row_open[cur_b] <= 1'b0; t <= fault[0] ? W_RP_F : W_RP; st <= S_PRE;
            end else begin
                activate;
            end
        end
        S_PRE: if (t == 3'd0) activate;
        S_ACT: if (t == 3'd0) start;

        // (CAS latency 2; with 3 every word is one clock later, and so is rc, but for the burst stop.  With
        // RD_EDGE 2 one clock more: rc starts at 14, and the burst stop stands where latency 3 has it.)
        // The read command was at the pins in the clock in which rc was 0.  Word i of the burst is
        // in dq_p in the clock in which rc is 3 + i, so a long word is complete when rc is 4, 6, 8,
        // 10.  The burst stop goes to the pins when rc is 2 * cur_n + 2.
        S_RDW: begin
            if (cur_n != 2'd3 && rc == ((RL == 4) ? {1'b0, cur_n, 1'b0} - 4'd1 : (RL == 3) ? {1'b0, cur_n, 1'b0} : {1'b0, cur_n, 1'b1})) {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_BST;
            if (rc[0] && rc >= 4'd3 && (RL == 2 || rc != 4'd15)) begin
                rd_beat <= 1'b1; rd_idx <= cur_a[1:0] + bno; bno <= bno + 2'd1;
                if (bno == cur_n) rd_done <= 1'b1;
            end
            if (rd_done) st <= S_IDLE;
        end

        // the second word of a write
        S_WR1: begin
            {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_WR;
            dq_o <= cur_d[15:0]; dq_oe <= 1'b1; sdram_dqm <= ~cur_be[1:0];
`ifdef B64_FAST
            dq_t <= 16'h0000;
`endif
            if (T_WRX != 0) t <= fault[5] ? 3'd0 : W_WRX;
            st <= S_WRR;
        end
        // one clock (and T_WRX more): a precharge may follow two clocks after the last data
        S_WRR: if (T_WRX == 0) st <= S_IDLE; else if (t == 3'd0) st <= S_IDLE;

        S_PALL: if (t == 3'd0) begin
            {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_REF; ref_due <= 1'b0; t <= (T_RC == 6) ? W_RC : (fault[4] ? W_RC_F : W_RC); st <= S_REF;
        end
        S_REF: if (t == 3'd0) st <= S_IDLE;
        default: st <= S_IDLE;
        endcase
    end

    task activate; begin
        {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_ACT;
        open_row[cur_b] <= cur_a[22:10]; row_open[cur_b] <= 1'b1; t <= (T_RCD == 2) ? W_RCD : (fault[3] ? W_RCD_F : W_RCD); st <= S_ACT;
    end endtask

    // the read command, or the first word of a write
    task start; begin
        if (cur_we) begin
            {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_WR;
            dq_o <= cur_d[31:16]; dq_oe <= 1'b1; sdram_dqm <= ~cur_be[3:2];
`ifdef B64_FAST
            dq_t <= 16'h0000;
`endif
            st <= S_WR1;
        end else begin
            {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_RD;
            rc <= (RL == 4) ? (fault[6] ? 4'd15 : 4'd14) : (RL == 3) ? 4'd15 : 4'd0; bno <= 2'd0; st <= S_RDW;   // (rc is 0 in the clock in which the command is at the pins)
        end
    end endtask
endmodule
`default_nettype wire
