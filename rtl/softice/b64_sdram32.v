// b64_sdram32: the SDRAM controller and the write buffer for a memory with 32 data lines.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from docs/SOFTICE.md section 3 (which
// is written from the IS42S32160F data sheet) and from this project's own controller for the 16-bit memory
// (b64_sdram.v), whose ports to the rest of the adapter it keeps.  NO BOARD WITH THIS MEMORY EXISTS YET: this
// file has run in simulation only.
//
// The device: IS42S32160F-6, 4 banks x 8,192 rows x 512 columns x 32 bits, 64 MB.  Its clock is this clock
// inverted (b64_top.v), so a command that leaves the pins' registers at a rising edge here is taken by the
// memory half a clock later.  CAS latency CL (2 at 12x, 3 above).  Mode register: bursts of ONE location for
// reads and writes ($220 with latency 2, $230 with 3).
//
// Addresses: `la` is a long word's address in the memory, byte address bits 24-2 (23 bits: 32 MB of the 64 are
// used in this step; the row's top bit is zero).  Row {0, la[22:11]}, bank la[10:9], column la[8:0].  The four
// long words with the same la[22:2] are one line of 16 bytes and lie in one row.
//
// Reads.  As b64_sdram.v: `rd_req` with `rd_addr` and `rd_n` asks for rd_n + 1 long words (1 to 4), starting
// with the one at rd_addr and going on inside its line, wrapping.  Each long word is one read command with its
// own column; the commands are two clocks apart, or one clock apart if `rd_seq` is high with the request.  So
// the long words come two clocks apart, as the 16-bit memory's do (the instruction cache hands each to the core
// as it comes, and the core fetches one in two clocks), or in successive clocks (a data line is in the cache
// three clocks sooner).  Each is on `rd_data` in the clock in which `rd_beat` is high, with its place in the
// line on `rd_idx`; `rd_done` comes with the last one.  The first long word comes one clock sooner than from
// the 16-bit memory, which needs two words for it.  No burst stop is needed.
//
// Writes.  `wb_push` with `wb_din` = {la, byte enables, data}, a buffer of 8, `wb_room`: as b64_sdram.v.  One
// entry is one write command, its bytes chosen by the four data mask pins.  With the row open an entry takes
// two clocks (S_IDLE, S_SEL), where the 16-bit controller takes four or five.
//
// The waits, in clocks (the device's limits are in docs/SOFTICE.md 3.2): precharge to activate or refresh
// T_RP, activate to read or write T_RCD, refresh to the next command T_RC.  Activate to precharge is T_RAS,
// kept by a counter of its own that every activate loads: a precharge waits until it has run out.  (The 16-bit
// controller keeps that time by a rest behind every write; here a write has none.)  Last write data to
// precharge is two clocks: a precharge that would follow a write command at once waits one clock (`wr_q`).
//
// Refresh, power-up, the write buffer and its head register, the open rows and their compares: as b64_sdram.v.
// During the power-up wait the four data masks are high, as the data sheet asks.
//
// The pins.  Every register at a pin of the memory is in that pin's own cell, at every speed: addresses,
// commands, masks and write data, an output enable of its own for each of the 32 data pins (`dq_t`, through
// the pin's buffer cell in b64_top.v), and the register that takes each data pin, at the edge RD_EDGE says:
// 0 the falling edge, 1 the rising edge, 2 the falling edge a clock later (above 12x).  The data are in `dq_p`
// in the clock after; the state machine is the same for all three (it counts a latency one higher for 2).
`default_nettype none

module b64_sdram32 #(
    parameter integer INIT_CLKS = 17100,  // 200 us at 85.13 MHz
    parameter integer REF_CLKS  = 640,
    parameter integer CL        = 2,      // CAS latency, 2 or 3
    parameter         RD_EDGE   = 1,      // 0 falling, 1 rising, 2 falling a clock later
    parameter integer T_RP      = 2,      // clocks: precharge to activate or refresh (tRP)
    parameter integer T_RCD     = 2,      // ... activate to read or write (tRCD)
    parameter integer T_RC      = 6,      // ... refresh to the next command (tRC)
    parameter integer T_RAS     = 4,      // ... activate to precharge (tRAS)
    parameter integer W_HOLD    = 0       // 1: one clock of rest behind every write (measured in session SI1, not used)
) (
    input  wire        clk,
    output reg         ready,
    // reads
    input  wire        rd_req,
    input  wire [22:0] rd_addr,
    input  wire [1:0]  rd_n,
    input  wire        rd_seq,           // with rd_req: the long words in successive clocks (else two clocks apart)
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
    (* syn_useioff *) output reg  [3:0]  sdram_dqm,       // [3]: data lines 31-24, the byte at the lowest address
    (* syn_useioff *) output reg         sdram_ras_n, sdram_cas_n, sdram_we_n,
    output wire        sdram_cke, sdram_cs_n,
    (* syn_useioff *) output reg  [31:0] dq_o,
    output reg         dq_oe,
    (* syn_useioff *) output reg  [31:0] dq_t,            // !dq_oe, once for each data pin, in the pin's own cell
    input  wire [31:0] dq_i,
    input  wire [9:0]  fault             // test bench only (b64_top.v); zero in a real build.  [0] tRP a clock short, [1] refresh at
                                         // half the rate, [2] reads overtake buffered writes, [3] tRCD a clock short, [4] tRC a clock
                                         // short, [5] the precharge does not wait for tRAS, [6] with RD_EDGE 2: the data counted a
                                         // clock early, [7] the masks of the two middle bytes exchanged, [8] a precharge straight
                                         // behind a write (tDPL), [9] the second long word of a read from the first one's column
);
    localparam [2:0] C_NOP = 3'b111, C_RD = 3'b101, C_WR = 3'b100,
                     C_ACT = 3'b011, C_PRE = 3'b010, C_REF = 3'b001, C_MRS = 3'b000;
    localparam [3:0] S_INIT = 4'd0, S_IDLE = 4'd1, S_SEL = 4'd2, S_PRE = 4'd3, S_ACT = 4'd4, S_RDW = 4'd5,
                     S_WRR = 4'd7, S_PALL = 4'd8, S_REF = 4'd9;
    localparam [12:0] MODE = {6'b000_1_00, CL[2:0], 4'b0_000};   // single-location writes, CAS latency CL, sequential, bursts of 1

    reg  [3:0]  st = S_INIT;
    reg  [15:0] init_cnt = 16'd0;
    reg  [3:0]  t = 4'd0;                 // clocks to wait
    localparam [3:0] W_RP = T_RP - 1, W_RP_F = T_RP - 2, W_RCD = T_RCD - 1, W_RCD_F = T_RCD - 2,
                     W_RC = T_RC - 3, W_RC_F = T_RC - 4;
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
    reg         cur_seq;
    reg  [3:0]  rc;                       // clocks since the first read command was at the pins
    reg  [1:0]  bno;                      // long words delivered
    reg  [1:0]  cno;                      // read commands sent
    reg  [1:0]  nidx;                     // the next read command's place in the line
    reg         more, ph;                 // read commands are left to send; the clock between two of them
    // tRAS: clocks left until a precharge may be at the pins; ras_ok says that none are
    reg  [3:0]  ras = 4'd0;
    reg         ras_ok = 1'b1;
    reg         wr_q = 1'b0;              // a write command is at the pins in this clock
    initial begin
        ready = 1'b0; rd_beat = 1'b0; rd_done = 1'b0; dq_oe = 1'b0; wb_room = 1'b1; dq_t = 32'hFFFFFFFF;
        sdram_ras_n = 1'b1; sdram_cas_n = 1'b1; sdram_we_n = 1'b1; sdram_dqm = 4'b1111;
    end
    assign dbg_ref = ref_due;
    assign sdram_cke = 1'b1;
    assign sdram_cs_n = 1'b0;

    // the write buffer (b64_sdram.v says why the head is a register and why all four bits are compared)
    reg  [58:0] wb [0:7];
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

    // read data: the register that takes the pin is in the pin's own cell, whichever edge it is
    wire [31:0] dq_p;
    generate if (RD_EDGE == 1) begin : g_rise
        (* syn_useioff *) reg [31:0] cap;
        always @(posedge clk) cap <= dq_i;
        assign dq_p = cap;
    end else begin : g_fall
        (* syn_useioff *) reg [31:0] cap;
        reg [31:0] p;
        always @(negedge clk) cap <= dq_i;
        always @(posedge clk) p <= cap;
        assign dq_p = p;
    end endgenerate
    // the read latency as the state machine counts it: 2, 3, or 4 (latency 3 taken a clock later)
    localparam integer RL = CL + ((RD_EDGE == 2) ? 1 : 0);
    assign rd_data = dq_p;

    wire [1:0]  cur_b   = cur_a[10:9];
    // Is the row open?  Compared in the clock in which the request is taken, into registers (b64_sdram.v).
    // `cur_hit` and `cur_bopen` count in S_SEL only; they are loaded in every clock outside it and held in it.
    reg         cur_hit, cur_bopen;
    wire [1:0]  w_b     = wb_head[46:45];
    wire        w_hit   = open_row[w_b] == {1'b0, wb_head[58:47]};
    wire [1:0]  r_b     = rd_addr[10:9];
    wire        r_hit   = open_row[r_b] == {1'b0, rd_addr[22:11]};
    // a read is taken only when every write before it is in the memory
    wire        rd_go   = rd_req && ((wb_empty && !wb_push) || fault[2]);
    wire        sel_w   = !wb_empty && !(fault[2] && rd_req);    // the write buffer goes first
    // a precharge before a refresh must wait for tRAS and, straight behind a write, one clock for tDPL
    wire        pre_ok  = (ras_ok || fault[5]) && (!wr_q || fault[8]);
    assign wb_take = st == S_IDLE && !ref_due && !wb_empty && !(fault[2] && rd_req);

    // the moments of the power-up sequence, each compared one clock early into a register
    reg         in_pre = 1'b0, in_ref = 1'b0, in_mrs = 1'b0, in_end = 1'b0;
    always @(posedge clk) begin
        in_pre <= init_cnt == INIT_CLKS - 1;
        in_ref <= init_cnt == INIT_CLKS + T_RP - 1 || init_cnt == INIT_CLKS + T_RP + T_RC - 1;
        in_mrs <= init_cnt == INIT_CLKS + T_RP + 2 * T_RC - 1;
        in_end <= init_cnt == INIT_CLKS + T_RP + 2 * T_RC + 1;
    end

    // The address pins are set by the state and the row compare alone, in every clock, as ANDs and ORs
    // (b64_sdram.v says why).  While a read's commands go out (S_RDW) they hold the column of the next one.
    // A10 is high in every other state: precharge means all banks.
    wire        a_row   = (st == S_SEL && !cur_hit) || st == S_PRE;
    wire        a_colm  = (st == S_SEL && cur_hit) || st == S_ACT;
    wire        a_coln  = st == S_RDW;
    wire        a_mode  = st == S_INIT && in_mrs;
    wire        a_pall  = !a_row && !a_colm && !a_coln && !a_mode;
    wire [12:0] row_a   = {1'b0, cur_a[22], cur_a[21] && !(st == S_SEL && cur_bopen), cur_a[20:11]};
    wire [12:0] a_nx    = ({13{a_row}} & row_a) | ({13{a_colm}} & {4'b0000, cur_a[8:0]}) |
                          ({13{a_coln}} & {4'b0000, cur_a[8:2], nidx}) |
                          ({13{a_mode}} & MODE) | {2'b00, a_pall, 10'd0};
    always @(posedge clk) sdram_a <= a_nx;

    // a long word of the read is in dq_p in the next clock: the first when rc is 3, the others two clocks or
    // one clock apart
    wire        beat_nx = st == S_RDW && !rd_done && rc >= 4'd2 && rc < 4'd13 && (cur_seq || !rc[0]);

    (* keep *)                           // (the 32 registers of dq_t are the same and must stay 32)
    always @(posedge clk) begin
        {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_NOP;
        rd_beat <= 1'b0; rd_done <= 1'b0; dq_oe <= 1'b0; sdram_dqm <= 4'b0000; wr_q <= 1'b0;
        dq_t <= 32'hFFFFFFFF;
        if (t != 4'd0) t <= t - 4'd1;
        if (ras != 4'd0) ras <= ras - 4'd1;
        ras_ok <= ras <= 4'd2;
        if (ref_cnt == ((fault[1] ? 2 * REF_CLKS : REF_CLKS) - 1)) begin ref_cnt <= {RW{1'b0}}; ref_due <= 1'b1; end
        else ref_cnt <= ref_cnt + {{(RW-1){1'b0}}, 1'b1};
        rc <= rc + 4'd1;

        // (S_SEL lasts longer than a clock when a precharge waits for tRAS: the two bits stay what they were for
        // the access that was taken, while the buffer's head has moved on)
        if (st != S_SEL) begin
            if (sel_w) begin cur_hit <= row_open[w_b] && w_hit; cur_bopen <= row_open[w_b]; end
            else       begin cur_hit <= row_open[r_b] && r_hit; cur_bopen <= row_open[r_b]; end
        end

        case (st)
        // 200 us without a command, the masks high; precharge all; T_RP; refresh; T_RC; refresh; T_RC; mode register; 2
        S_INIT: begin
            init_cnt <= init_cnt + 16'd1;
            sdram_dqm <= 4'b1111;
            if (in_pre) begin {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_PRE; end
            if (in_ref) {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_REF;
            if (in_mrs) begin {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_MRS; sdram_ba <= 2'b00; end
            if (in_end) begin ready <= 1'b1; st <= S_IDLE; end
        end

        S_IDLE: begin
            cur_we <= 1'b0;
            if (ref_due) begin
                if (row_open != 4'd0) begin
                    if (pre_ok) begin
                        {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_PRE;
                        row_open <= 4'd0; t <= W_RP; st <= S_PALL;
                    end
                end else begin
                    {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_REF; ref_due <= 1'b0; t <= fault[4] ? W_RC_F : W_RC; st <= S_REF;
                end
            end else if (!wb_empty && !(fault[2] && rd_req)) begin
                cur_we <= 1'b1; cur_a <= wb_head[58:36]; cur_be <= wb_head[35:32]; cur_d <= wb_head[31:0];
                st <= S_SEL;                                     // (wb_take: the head moves on)
            end else if (rd_go) begin
                cur_a <= rd_addr; cur_n <= rd_n; cur_seq <= rd_seq; st <= S_SEL;
            end
        end

        // the row: open (go on), another row open in the bank (precharge it, when tRAS allows), or none (activate)
        S_SEL: begin
            sdram_ba <= cur_b;
            if (cur_hit) begin
                start;
            end else if (cur_bopen) begin
                if (ras_ok || fault[5]) begin
                    {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_PRE;       // (A10 low: this bank)
                    row_open[cur_b] <= 1'b0; t <= fault[0] ? W_RP_F : W_RP; st <= S_PRE;
                end
            end else begin
                activate;
            end
        end
        S_PRE: if (t == 4'd0) activate;
        S_ACT: if (t == 4'd0) start;

        // The first read command was at the pins in the clock in which rc was 0 (with latency 3 rc is one
        // behind, with RD_EDGE 2 two: the data are counted, not the commands).  The other commands follow it
        // one clock apart (cur_seq) or two (`ph` is high in the clock between).
        S_RDW: begin
            ph <= ~ph;
            if (more && (cur_seq || ph)) begin
                {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_RD;
                cno <= cno + 2'd1; nidx <= nidx + 2'd1;
                if (cno == cur_n) more <= 1'b0;
            end
            if (beat_nx) begin
                rd_beat <= 1'b1; rd_idx <= cur_a[1:0] + bno; bno <= bno + 2'd1;
                if (bno == cur_n) rd_done <= 1'b1;
            end
            if (rd_done) st <= S_IDLE;
        end

        // (only with W_HOLD) one clock of rest behind a write
        S_WRR: st <= S_IDLE;

        S_PALL: if (t == 4'd0) begin
            {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_REF; ref_due <= 1'b0; t <= fault[4] ? W_RC_F : W_RC; st <= S_REF;
        end
        S_REF: if (t == 4'd0) st <= S_IDLE;
        default: st <= S_IDLE;
        endcase
    end

    task activate; begin
        {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_ACT;
        open_row[cur_b] <= {1'b0, cur_a[22:11]}; row_open[cur_b] <= 1'b1; t <= fault[3] ? W_RCD_F : W_RCD; st <= S_ACT;
        // the activate is at the pins in the next clock; a precharge may be there T_RAS clocks after it
        ras <= T_RAS; ras_ok <= 1'b0;
    end endtask

    // the first read command, or the write
    task start; begin
        if (cur_we) begin
            {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_WR;
            dq_o <= cur_d; dq_oe <= 1'b1; dq_t <= 32'h00000000;
            sdram_dqm <= fault[7] ? ~{cur_be[3], cur_be[1], cur_be[2], cur_be[0]} : ~cur_be;
            wr_q <= 1'b1;
            st <= (W_HOLD != 0) ? S_WRR : S_IDLE;
        end else begin
            {sdram_ras_n, sdram_cas_n, sdram_we_n} <= C_RD;
            rc <= (RL == 4) ? (fault[6] ? 4'd15 : 4'd14) : (RL == 3) ? 4'd15 : 4'd0; bno <= 2'd0;
            cno <= 2'd1; nidx <= fault[9] ? cur_a[1:0] : cur_a[1:0] + 2'd1; more <= cur_n != 2'd0; ph <= 1'b0;
            st <= S_RDW;   // (rc is 0 in the clock in which the command is at the pins)
        end
    end endtask
endmodule
`default_nettype wire
