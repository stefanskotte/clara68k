// ============================================================================
// Session A1 SKELETON of the Base64 adapter.  For size and timing only.
//
// This file exists to measure cells and the worst path of the whole top level
// (core + caches + SDRAM controller + 68000 bus master + autoconfig) on the
// LFE5U-25F with the board's pin constraints, before the real adapter is
// written.  The fast paths (cache hits, acknowledges into the core, the pin
// registers) are meant to be the real structure of docs/ADAPTER_ARCH.md.  The
// slow paths are plausible but simplified, and NOTHING here has been
// simulated: do not grow this file into the adapter.  Sessions A2 onwards
// write the real modules under rtl/adapter/ with test benches.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).
// ============================================================================
`default_nettype none

// ----------------------------------------------------------------------------
// SDRAM controller: IS42S16160, 85.13 MHz, CAS latency 2, read burst of 8
// words (one 16-byte cache line, wrapping), single-location writes, one open
// row per bank, refresh every 640 clocks.
// ----------------------------------------------------------------------------
module sk_sdram (
    input  wire        clk, rst,
    output reg         ready,
    // line read: 4 long words, starting with the one at rd_addr
    input  wire        rd_req,
    input  wire [22:0] rd_addr,          // long-word address in the SDRAM
    output reg         rd_beat,          // rd_data holds the next long word
    output reg  [1:0]  rd_idx,           // which long word of the line
    output reg  [31:0] rd_data,
    output reg         rd_done,
    // long-word write with byte enables
    input  wire        wr_req,
    input  wire [22:0] wr_addr,
    input  wire [31:0] wr_data,
    input  wire [3:0]  wr_be,
    output reg         wr_done,
    // pins
    output reg  [12:0] sdram_a,
    output reg  [1:0]  sdram_ba,
    inout  wire [15:0] sdram_dq,
    output reg  [1:0]  sdram_dqm,
    output wire        sdram_cke,
    output wire        sdram_cs_n,
    output reg         sdram_ras_n, sdram_cas_n, sdram_we_n
);
    localparam [2:0] C_NOP = 3'b111, C_ACT = 3'b011, C_RD = 3'b101, C_WR = 3'b100,
                     C_PRE = 3'b010, C_REF = 3'b001, C_MRS = 3'b000;
    localparam [3:0] S_INIT = 0, S_IDLE = 1, S_PRE = 2, S_ACT = 3, S_RD = 4, S_RDW = 5,
                     S_WR0 = 6, S_WR1 = 7, S_WRR = 8, S_REF = 9, S_PALL = 10;
    reg  [3:0]  st;
    reg  [14:0] init_cnt;
    reg  [3:0]  t;                        // wait counter
    reg  [9:0]  ref_cnt; reg ref_due;
    reg  [12:0] open_row [0:3]; reg [3:0] row_open;
    reg         cur_we;
    reg  [22:0] cur_a; reg [31:0] cur_d; reg [3:0] cur_be;
    reg  [15:0] dq_o; reg dq_oe;
    (* syn_useioff *) reg [15:0] dq_i;
    reg  [15:0] dq_hi;
    reg  [3:0]  beat;
    reg  [2:0]  init_step;
    assign sdram_cke = 1'b1;
    assign sdram_cs_n = 1'b0;
    assign sdram_dq = dq_oe ? dq_o : 16'bz;
    // word address = {row[12:0], bank[1:0], col[8:0]}, long address = word address >> 1
    wire [22:0] sel_a   = wr_req ? wr_addr : rd_addr;
    wire [12:0] sel_row = sel_a[22:10];
    wire [1:0]  sel_bnk = sel_a[9:8];
    wire        sel_hit = row_open[sel_bnk] && open_row[sel_bnk] == sel_row;
    task cmd(input [2:0] c); begin {sdram_ras_n, sdram_cas_n, sdram_we_n} <= c; end endtask
    always @(posedge clk) begin
        cmd(C_NOP); rd_beat <= 1'b0; rd_done <= 1'b0; wr_done <= 1'b0;
        dq_i <= sdram_dq; dq_oe <= 1'b0; sdram_dqm <= 2'b00;
        if (t != 0) t <= t - 4'd1;
        ref_cnt <= ref_cnt + 10'd1;
        if (ref_cnt == 10'd640) begin ref_cnt <= 0; ref_due <= 1'b1; end
        case (st)
        S_INIT: begin
            init_cnt <= init_cnt + 15'd1;
            if (init_cnt == 15'd17100) begin cmd(C_PRE); sdram_a[10] <= 1'b1; end          // 200 us
            if (init_cnt[14:4] == 11'd1069 && init_cnt[3:0] == 4'd8) begin init_step <= init_step + 3'd1; end
            if (init_cnt == 15'd17108 || init_cnt == 15'd17116) cmd(C_REF);
            if (init_cnt == 15'd17124) begin cmd(C_MRS); sdram_ba <= 2'b00; sdram_a <= 13'b000_1_00_010_0_011; end
            if (init_cnt == 15'd17128) begin st <= S_IDLE; ready <= 1'b1; end
        end
        S_IDLE: if (t == 0) begin
            if (ref_due && (row_open != 0)) begin cmd(C_PRE); sdram_a[10] <= 1'b1; row_open <= 0; t <= 4'd1; st <= S_PALL; end
            else if (ref_due) begin cmd(C_REF); ref_due <= 1'b0; t <= 4'd5; st <= S_REF; end
            else if (wr_req || rd_req) begin
                cur_we <= wr_req; cur_a <= sel_a; cur_d <= wr_data; cur_be <= wr_be;
                sdram_ba <= sel_bnk;
                if (sel_hit) st <= wr_req ? S_WR0 : S_RD;
                else if (row_open[sel_bnk]) begin cmd(C_PRE); sdram_a[10] <= 1'b0; row_open[sel_bnk] <= 1'b0; t <= 4'd1; st <= S_PRE; end
                else begin cmd(C_ACT); sdram_a <= sel_row; open_row[sel_bnk] <= sel_row; row_open[sel_bnk] <= 1'b1; t <= 4'd1; st <= S_ACT; end
            end
        end
        S_PALL: if (t == 0) begin cmd(C_REF); ref_due <= 1'b0; t <= 4'd5; st <= S_REF; end
        S_REF:  if (t == 0) st <= S_IDLE;
        S_PRE:  if (t == 0) begin cmd(C_ACT); sdram_a <= cur_a[22:10]; open_row[cur_a[9:8]] <= cur_a[22:10]; row_open[cur_a[9:8]] <= 1'b1; t <= 4'd1; st <= S_ACT; end
        S_ACT:  if (t == 0) st <= cur_we ? S_WR0 : S_RD;
        S_RD: begin cmd(C_RD); sdram_a <= {4'b0000, cur_a[7:0], 1'b0}; beat <= 4'd0; t <= 4'd2; st <= S_RDW; end
        S_RDW: if (t == 0) begin
            // dq_i holds word `beat` of the burst in this clock
            beat <= beat + 4'd1;
            if (!beat[0]) dq_hi <= dq_i;
            else begin rd_data <= {dq_hi, dq_i}; rd_idx <= cur_a[1:0] + beat[2:1]; rd_beat <= 1'b1; end
            if (beat == 4'd7) begin rd_done <= 1'b1; t <= 4'd0; st <= S_IDLE; end
        end
        S_WR0: begin cmd(C_WR); sdram_a <= {4'b0000, cur_a[7:0], 1'b0}; dq_o <= cur_d[31:16]; dq_oe <= 1'b1; sdram_dqm <= ~cur_be[3:2]; st <= S_WR1; end
        S_WR1: begin cmd(C_WR); sdram_a <= {4'b0000, cur_a[7:0], 1'b1}; dq_o <= cur_d[15:0];  dq_oe <= 1'b1; sdram_dqm <= ~cur_be[1:0]; wr_done <= 1'b1; t <= 4'd1; st <= S_WRR; end
        S_WRR: if (t == 0) st <= S_IDLE;
        default: st <= S_IDLE;
        endcase
        if (rst) begin st <= S_INIT; init_cnt <= 0; ready <= 1'b0; row_open <= 0; ref_due <= 1'b0; t <= 0; init_step <= 0; end
    end
endmodule

// ----------------------------------------------------------------------------
// The 68000 bus master: the 7M grid, synchronisers, E, the S0..S7 machine with
// 6800-style (VPA) cycles and the interrupt acknowledge, the split of a core
// access into 16-bit cycles, bus arbitration and reset.
// ----------------------------------------------------------------------------
module sk_amiga #(parameter integer PWRUP_BIT = 25, parameter [3:0] PHASE_OFS = 4'd2, parameter [2:0] DTACK_LAT = 3'd4) (
    input  wire        clk, clk_7m,
    // request: one core access, 1 to 4 bytes at any address
    input  wire        req,
    input  wire [23:0] addr,
    input  wire [1:0]  size,             // 0 byte, 1 word, 2 long, 3 three bytes
    input  wire        we,
    input  wire [31:0] wdata,
    input  wire [2:0]  fc,
    input  wire        lock,             // d_rmw: no bus grant
    output reg         done, berr, avec,
    output reg  [31:0] rdata,
    output wire        idle,
    // interrupts and reset towards the core
    output reg  [2:0]  ipl,
    output reg         core_rst,
    output reg         slave_rst,
    input  wire        core_reset_out, core_halted,
    output wire        tick_r_o,
    // pins
    inout  wire [23:1] cpu_a,
    inout  wire [15:0] cpu_d,
    inout  wire        cpu_as_n, cpu_uds_n, cpu_lds_n, cpu_rw,
    output wire [2:0]  cpu_fc,
    output wire        cpu_vma_n, cpu_e, cpu_bg_n,
    input  wire        cpu_dtack_n, cpu_vpa_n, cpu_berr_n, cpu_br_n, cpu_bgack_n,
    input  wire [2:0]  cpu_ipl_n,
    inout  wire        cpu_reset_n, cpu_halt_n,
    output reg         bus_enable,
    output wire        led_run, led_fault
);
    // power-up hold and cold reset
    reg [PWRUP_BIT:0] pwrup = 0;
    wire pwrup_done = pwrup[PWRUP_BIT];
    always @(posedge clk) if (!pwrup_done) pwrup <= pwrup + 1'b1;
    // synchronisers
    reg s7f; always @(negedge clk) s7f <= clk_7m;
    reg [2:0] s7; reg [1:0] s_dtack, s_vpa, s_berr, s_br, s_bgack, s_rst, s_halt; reg [2:0] s_ipl_a, s_ipl_b;
    always @(posedge clk) begin
        s7 <= {s7[1:0], s7f};
        s_dtack <= {s_dtack[0], cpu_dtack_n}; s_vpa <= {s_vpa[0], cpu_vpa_n}; s_berr <= {s_berr[0], cpu_berr_n};
        s_br <= {s_br[0], cpu_br_n}; s_bgack <= {s_bgack[0], cpu_bgack_n};
        s_rst <= {s_rst[0], cpu_reset_n}; s_halt <= {s_halt[0], cpu_halt_n};
        s_ipl_a <= cpu_ipl_n; s_ipl_b <= s_ipl_a;
    end
    wire edge7 = s7[1] & ~s7[2];
    // the 7M grid: 12 clocks, locked to the rising edge of the Amiga clock
    reg [3:0] ph = 0; reg [1:0] slip = 0; reg locked = 0;
    always @(posedge clk) begin
        ph <= (ph == 4'd11) ? 4'd0 : ph + 4'd1;
        if (edge7) begin
            if (ph == PHASE_OFS) begin slip <= 0; locked <= 1'b1; end
            else if (!locked || slip == 2'd3) begin ph <= PHASE_OFS + 4'd1; slip <= 0; end
            else slip <= slip + 2'd1;
        end
        if (!pwrup_done) locked <= 1'b0;
    end
    reg tick_r, tick_f;
    always @(posedge clk) begin tick_r <= (ph == 4'd11); tick_f <= (ph == 4'd5); end
    assign tick_r_o = tick_r;
    // E: 6 clocks low, 4 high, free running
    reg [3:0] e_cnt = 0; reg e_pin = 0;
    always @(posedge clk) if (tick_r) begin e_cnt <= (e_cnt == 4'd9) ? 4'd0 : e_cnt + 4'd1; e_pin <= (e_cnt >= 4'd5 && e_cnt != 4'd9); end
    // interrupt level: two equal samples on the 7M grid, active high for the core
    reg [2:0] ipl_g;
    always @(posedge clk) if (tick_r) begin ipl_g <= s_ipl_b; if (ipl_g == s_ipl_b) ipl <= ~ipl_g; end
    // reset: both lines low resets the core; RESET alone resets the internal slaves
    reg cold_armed = 1'b1; reg [9:0] rst_cnt = 0; reg rst_stretch = 0;
    reg [23:0] retry_cnt = 0; reg retry_rst = 0; reg [3:0] retry_n = 0;
    wire cold_rst = ~pwrup_done;
    wire ext_reset = (~s_rst[1] & ~s_halt[1]) | ~pwrup_done | cold_armed;
    always @(posedge clk) begin
        if (cold_armed && pwrup_done && s_rst[1] && s_halt[1]) cold_armed <= 1'b0;
        core_rst <= ext_reset; slave_rst <= ext_reset | ~s_rst[1];
        if (core_reset_out) begin rst_stretch <= 1'b1; rst_cnt <= 0; end
        else if (rst_stretch && tick_r) begin if (rst_cnt == 10'd132) rst_stretch <= 1'b0; else rst_cnt <= rst_cnt + 10'd1; end
        retry_cnt <= retry_cnt + 24'd1;
        if (retry_rst) begin if (retry_cnt[19]) begin retry_rst <= 1'b0; retry_cnt <= 0; end end
        else if (core_halted && retry_cnt[23] && retry_n != 4'd15) begin retry_rst <= 1'b1; retry_n <= retry_n + 4'd1; retry_cnt <= 0; end
        else if (!core_halted && retry_cnt[23]) retry_cnt <= retry_cnt;
        if (!pwrup_done) begin rst_stretch <= 1'b0; retry_rst <= 1'b0; retry_n <= 0; retry_cnt <= 0; end
    end
    assign cpu_reset_n = (rst_stretch | cold_rst | retry_rst) ? 1'b0 : 1'bz;
    assign cpu_halt_n  = (core_halted | cold_rst | retry_rst) ? 1'b0 : 1'bz;
    assign led_run = ~ext_reset; assign led_fault = core_halted | (slip != 0);

    // arbitration
    reg bg_n = 1'b1; reg owned = 1'b1;
    // the cycle machine
    localparam [3:0] B_IDLE = 0, B_S0 = 1, B_S1 = 2, B_S2 = 3, B_S3 = 4, B_S4 = 5, B_S5 = 6, B_S6 = 7, B_S7 = 8,
                     B_VW = 9, B_VE = 10, B_VH = 11, B_VX = 12, B_GR = 13;
    reg [3:0] st = B_IDLE;
    assign idle = (st == B_IDLE) && !req;
    (* syn_useioff *) reg [23:1] p_a; (* syn_useioff *) reg [15:0] p_d; (* syn_useioff *) reg [15:0] d_in;
    reg p_as_n = 1, p_uds_n = 1, p_lds_n = 1, p_rw = 1, p_vma_n = 1, p_d_oe = 0; reg [2:0] p_fc = 0;
    reg [1:0] pos;                       // bytes of the access already done
    reg [2:0] smp; reg term, sync_go, berr_go, iack;
    wire [2:0] nbytes = (size == 2'd0) ? 3'd1 : (size == 2'd1) ? 3'd2 : (size == 2'd3) ? 3'd3 : 3'd4;
    wire [23:0] cur   = addr + {22'd0, pos};
    wire [2:0] left   = nbytes - {1'b0, pos};
    wire       odd    = cur[0];
    wire       two    = !odd && left >= 3'd2;          // a word cycle
    wire [1:0] step   = two ? 2'd2 : 2'd1;
    // byte i of the access (0 = lowest address) sits in wdata[8*(nbytes-1-i) +: 8]
    wire [2:0] sh     = left - 3'd1;                    // index from the right of the first byte of this cycle
    wire [7:0] wb0    = wdata[{sh[1:0], 3'b000} +: 8];
    wire [7:0] wb1    = wdata[{sh[1:0] - 2'd1, 3'b000} +: 8];
    wire [15:0] wword = two ? {wb0, wb1} : {wb0, wb0};
    wire uds_n = odd, lds_n = !(odd || two);
    always @(posedge clk) begin
        done <= 1'b0; d_in <= cpu_d;
        if (smp != 0) begin
            smp <= smp - 3'd1;
            if (smp == 3'd1) begin
                if (!s_berr[1]) begin berr_go <= 1'b1; term <= 1'b1; end
                else if (!s_dtack[1]) term <= 1'b1;
                else if (!s_vpa[1]) begin if (iack) begin term <= 1'b1; avec <= 1'b1; end else sync_go <= 1'b1; end
            end
        end
        case (st)
        B_IDLE: if (tick_r) begin
            if (!s_br[1] && !lock && owned) begin bg_n <= 1'b0; st <= B_GR; end
            else if (req && owned && !rst_stretch && !done) begin
                p_fc <= fc; p_rw <= 1'b1; iack <= (fc == 3'b111) && !we; term <= 0; sync_go <= 0; berr_go <= 0;
                if (pos == 0) begin berr <= 1'b0; avec <= 1'b0; end
                st <= B_S0;
            end
        end
        B_S0: if (tick_f) begin p_a <= cur[23:1]; st <= B_S1; end
        B_S1: if (tick_r) begin p_as_n <= 1'b0; p_rw <= ~we; if (!we) begin p_uds_n <= uds_n; p_lds_n <= lds_n; end st <= B_S2; end
        B_S2: if (tick_f) begin if (we) begin p_d <= wword; p_d_oe <= 1'b1; end st <= B_S3; end
        B_S3: if (tick_r) begin if (we) begin p_uds_n <= uds_n; p_lds_n <= lds_n; end st <= B_S4; end
        B_S4: if (tick_f) begin smp <= DTACK_LAT; st <= B_S5; end
        B_S5: if (tick_r) st <= B_S6;
        B_S6: if (tick_f) begin
            if (term) begin p_as_n <= 1'b1; p_uds_n <= 1'b1; p_lds_n <= 1'b1; st <= B_S7; end
            else if (sync_go) st <= B_VW;
            else begin smp <= DTACK_LAT; st <= B_S5; end
        end
        B_S7: if (tick_r) begin
            p_rw <= 1'b1; p_d_oe <= 1'b0;
            // collect the bytes read: shift them in from the right
            if (!we) rdata <= two ? {rdata[15:0], d_in} : {rdata[23:0], odd ? d_in[7:0] : d_in[15:8]};
            if (berr_go) berr <= 1'b1;
            if (berr_go || left == {1'b0, step}) begin done <= 1'b1; pos <= 0; end else pos <= pos + step;
            st <= B_IDLE;
        end
        B_VW: if (tick_r && e_cnt == 4'd1) begin p_vma_n <= 1'b0; st <= B_VE; end
        B_VE: if (tick_f && e_cnt == 4'd9) st <= B_VH;
        B_VH: if (tick_r) st <= B_VX;
        B_VX: if (tick_f) begin p_vma_n <= 1'b1; p_as_n <= 1'b1; p_uds_n <= 1'b1; p_lds_n <= 1'b1; st <= B_S7; end
        B_GR: begin
            if (!s_bgack[1]) owned <= 1'b0;
            if (!owned && s_bgack[1] && tick_r) begin bg_n <= 1'b1; owned <= 1'b1; st <= B_IDLE; end
            if (owned && s_br[1] && s_bgack[1] && tick_r) begin bg_n <= 1'b1; st <= B_IDLE; end
        end
        default: st <= B_IDLE;
        endcase
        bus_enable <= pwrup_done & owned;
        if (core_rst) begin st <= B_IDLE; p_as_n <= 1; p_uds_n <= 1; p_lds_n <= 1; p_rw <= 1; p_vma_n <= 1; p_d_oe <= 0; pos <= 0; smp <= 0; bg_n <= 1; owned <= 1; end
    end
    assign cpu_a     = owned ? p_a     : 23'bz;
    assign cpu_as_n  = owned ? p_as_n  : 1'bz;
    assign cpu_uds_n = owned ? p_uds_n : 1'bz;
    assign cpu_lds_n = owned ? p_lds_n : 1'bz;
    assign cpu_rw    = owned ? p_rw    : 1'bz;
    assign cpu_fc    = owned ? p_fc    : 3'bz;
    assign cpu_vma_n = owned ? p_vma_n : 1'bz;
    assign cpu_d     = (owned & p_d_oe) ? p_d : 16'bz;
    assign cpu_e     = e_pin;
    assign cpu_bg_n  = bg_n;
endmodule

// one byte lane of the data cache: 4096 x 8, two block RAMs of 4096 x 4
module sk_ram8 (input wire clk, input wire [11:0] ra, output reg [7:0] q, input wire we, input wire [11:0] wa, input wire [7:0] d);
    reg [7:0] mem [0:4095];
    always @(posedge clk) begin q <= mem[ra]; if (we) mem[wa] <= d; end
endmodule

// ----------------------------------------------------------------------------
// Top level
// ----------------------------------------------------------------------------
module b64_skel_top #(parameter integer PWRUP_BIT = 25) (
    input  wire        clk_12x, clk_7m,
    inout  wire [23:1] cpu_a,
    inout  wire [15:0] cpu_d,
    inout  wire        cpu_as_n, cpu_uds_n, cpu_lds_n, cpu_rw,
    output wire [2:0]  cpu_fc,
    output wire        cpu_vma_n, cpu_e, cpu_bg_n,
    input  wire        cpu_dtack_n, cpu_vpa_n, cpu_berr_n, cpu_br_n, cpu_bgack_n,
    input  wire [2:0]  cpu_ipl_n,
    inout  wire        cpu_reset_n, cpu_halt_n,
    input  wire        cfgin_n,
    output wire        cfgout_n,
    output wire        cbt_oe_d0_7_n, cbt_oe_d8_15_n, cbt_oe_ctl_hi_n, cbt_oe_a8_17_n, cbt_oe_a1_7_n,
    output wire [12:0] sdram_a,
    output wire [1:0]  sdram_ba,
    inout  wire [15:0] sdram_dq,
    output wire [1:0]  sdram_dqm,
    output wire        sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n,
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_d,
    output wire        led_r, led_g, led_b,
    output wire        uart_tx,
    input  wire        uart_rx
);
    wire clk = clk_12x;
    ODDRX1F u_sdclk (.D0(1'b0), .D1(1'b1), .SCLK(clk), .RST(1'b0), .Q(sdram_clk));
    assign sd_clk = 1'b0; assign sd_cmd = 1'bz; assign sd_d = 4'bzzzz; assign uart_tx = 1'b1;

    // ------------------------------------------------------------------ core
    wire        i_req, i_super, d_req, d_we, d_rmw, reset_out, halted, dbg_insn;
    wire        cache_en, cache_frz, cache_clr, cache_clre;
    wire [31:0] cache_caar, d_addr, d_wdata, dbg_pc;
    wire [31:2] i_addr;
    wire [1:0]  d_size;
    wire [2:0]  d_fc;
    reg         i_ack, d_ack, d_berr, d_avec;
    wire [31:0] i_rdata, d_rdata;
    wire [2:0]  ipl;
    wire        core_rst, slave_rst;
    cr68020 core (
        .clk(clk), .rst(core_rst),
        .i_req(i_req), .i_addr(i_addr), .i_super(i_super), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(1'b0),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(d_fc),
        .d_rmw(d_rmw), .d_ack(d_ack), .d_rdata(d_rdata), .d_berr(d_berr), .d_avec(d_avec),
        .ipl(ipl), .reset_out(reset_out), .halted(halted), .dbg_insn(dbg_insn), .dbg_pc(dbg_pc),
        .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre), .cache_caar(cache_caar));

    // ------------------------------------------------ configuration (Zorro II)
    // board 1: fast RAM, 8 MB at $200000 (the size fallback is not in the skeleton);
    // board 2: 64 KB, the DiagArea ROM and the control registers.
    reg        z_cfg1, z_cfg2, maprom_on, maprom_load, cache_force;
    reg [7:0]  z_base2;
    reg [7:0]  z_slots;                              // 1 MB slots owned at $200000 + n MB
    wire       z_sel   = d_addr[31:16] == 16'h00E8 && !cfgin_s[1] && !(z_cfg1 && z_cfg2);
    reg  [1:0] cfgin_s;
    assign cfgout_n = ~(z_cfg1 & z_cfg2);
    reg  [3:0] z_nib;
    always @(*) begin
        case ({z_cfg1, d_addr[6:1]})
        7'h00: z_nib = 4'hE;  7'h01: z_nib = 4'h0;  7'h02: z_nib = 4'hF;  7'h03: z_nib = 4'h2;
        7'h04: z_nib = 4'h7;  7'h08: z_nib = 4'hE;  7'h09: z_nib = 4'hB;  7'h0A: z_nib = 4'hB;  7'h0B: z_nib = 4'h5;
        7'h40: z_nib = 4'hD;  7'h41: z_nib = 4'h1;  7'h42: z_nib = 4'hF;  7'h43: z_nib = 4'h1;
        7'h44: z_nib = 4'h3;  7'h48: z_nib = 4'hE;  7'h49: z_nib = 4'hB;  7'h4A: z_nib = 4'hB;  7'h4B: z_nib = 4'h5;
        7'h56: z_nib = 4'hD;  7'h20, 7'h21, 7'h60, 7'h61: z_nib = 4'h0;
        default: z_nib = 4'hF;
        endcase
    end
    wire z_io = z_cfg2 && d_addr[31:16] == {8'h00, z_base2};
    reg  [15:0] diag_rom [0:1023];                   // the DiagArea ROM (one block RAM)
    initial $readmemh("syn/adapter/skel_rom.hex", diag_rom);
    reg  [15:0] diag_q;
    always @(posedge clk) diag_q <= diag_rom[d_addr[10:1]];

    // ------------------------------------------------------- address classes
    // SDRAM-backed: the 16 MB at $08000000, the Zorro II slots, the MapROM image
    function sd_ok(input [31:0] a, input wr);
        sd_ok = (a[31:24] == 8'h08) ||
                (a[31:24] == 8'h00 && a[23:20] >= 4'h2 && a[23:20] <= 4'h9 && z_slots[a[22:20] - 3'd2]) ||
                (a[31:19] == 13'h001F && (wr ? maprom_load : maprom_on));
    endfunction
    // long-word address in the SDRAM
    function [22:0] sd_la(input [31:0] a);
        sd_la = a[27] ? {1'b1, a[23:2]} : (a[23:19] == 5'h1F) ? {6'b010000, a[18:2]} : {2'b00, a[22:20] - 3'd2, a[19:2]};
    endfunction
    wire [31:0] i_a   = {i_addr, 2'b00};
    wire        i_sd  = sd_ok(i_a, 1'b0);
    wire        d_sd  = sd_ok(d_addr, d_we) && d_fc != 3'b111;
    wire        d_x4  = ({1'b0, d_addr[1:0]} + {1'b0, d_size == 2'd3 ? 2'd2 : d_size == 2'd2 ? 2'd3 : d_size}) > 3'd3;   // crosses a long word
    wire        d_xl  = d_x4 && d_addr[3:2] == 2'b11;                                                                   // ... and a cache line

    // ---------------------------------------------------------------- SDRAM
    wire        sd_ready, sd_rd_beat, sd_rd_done, sd_wr_done;
    wire [1:0]  sd_rd_idx;
    wire [31:0] sd_rd_data;
    reg         sd_rd_req; reg [22:0] sd_rd_addr; reg sd_rd_for_i;
    // write buffer: 8 long-word writes
    reg  [59:0] wb [0:7]; reg [3:0] wb_wp, wb_rp;
    wire        wb_empty = wb_wp == wb_rp, wb_full = (wb_wp ^ wb_rp) == 4'b1000;
    wire [59:0] wb_head = wb[wb_rp[2:0]];
    reg         wb_push; reg [59:0] wb_din;
    always @(posedge clk) begin
        if (wb_push) begin wb[wb_wp[2:0]] <= wb_din; wb_wp <= wb_wp + 4'd1; end
        if (sd_wr_done) wb_rp <= wb_rp + 4'd1;
        if (slave_rst) begin wb_wp <= 0; wb_rp <= 0; end
    end
    sk_sdram u_sdram (.clk(clk), .rst(slave_rst), .ready(sd_ready),
        .rd_req(sd_rd_req && wb_empty), .rd_addr(sd_rd_addr), .rd_beat(sd_rd_beat), .rd_idx(sd_rd_idx), .rd_data(sd_rd_data), .rd_done(sd_rd_done),
        .wr_req(!wb_empty && !sd_wr_done), .wr_addr(wb_head[58:36]), .wr_data(wb_head[31:0]), .wr_be(wb_head[35:32]), .wr_done(sd_wr_done),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dq(sdram_dq), .sdram_dqm(sdram_dqm), .sdram_cke(sdram_cke),
        .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n));

    // ----------------------------------------------------------- Amiga bus
    reg         ab_req; reg [23:0] ab_addr; reg [1:0] ab_size; reg ab_we; reg [31:0] ab_wdata; reg [2:0] ab_fc; reg ab_for;   // ab_for: 0 I, 1 D, (queue uses 1)
    reg         ab_q;                                 // the access comes from the write queue
    wire        ab_done, ab_berr, ab_avec, ab_idle, bus_enable, tick_r;
    wire [31:0] ab_rdata;
    sk_amiga #(.PWRUP_BIT(PWRUP_BIT)) u_amiga (.clk(clk), .clk_7m(clk_7m),
        .req(ab_req), .addr(ab_addr), .size(ab_size), .we(ab_we), .wdata(ab_wdata), .fc(ab_fc), .lock(d_rmw),
        .done(ab_done), .berr(ab_berr), .avec(ab_avec), .rdata(ab_rdata), .idle(ab_idle),
        .ipl(ipl), .core_rst(core_rst), .slave_rst(slave_rst), .core_reset_out(reset_out), .core_halted(halted), .tick_r_o(tick_r),
        .cpu_a(cpu_a), .cpu_d(cpu_d), .cpu_as_n(cpu_as_n), .cpu_uds_n(cpu_uds_n), .cpu_lds_n(cpu_lds_n), .cpu_rw(cpu_rw),
        .cpu_fc(cpu_fc), .cpu_vma_n(cpu_vma_n), .cpu_e(cpu_e), .cpu_bg_n(cpu_bg_n),
        .cpu_dtack_n(cpu_dtack_n), .cpu_vpa_n(cpu_vpa_n), .cpu_berr_n(cpu_berr_n), .cpu_br_n(cpu_br_n), .cpu_bgack_n(cpu_bgack_n),
        .cpu_ipl_n(cpu_ipl_n), .cpu_reset_n(cpu_reset_n), .cpu_halt_n(cpu_halt_n), .bus_enable(bus_enable),
        .led_run(led_b), .led_fault(led_r));
    reg cbt_d_off;
    assign cbt_oe_d0_7_n = ~bus_enable | cbt_d_off; assign cbt_oe_d8_15_n = ~bus_enable | cbt_d_off;
    assign cbt_oe_ctl_hi_n = ~bus_enable; assign cbt_oe_a8_17_n = ~bus_enable; assign cbt_oe_a1_7_n = ~bus_enable;
    always @(posedge clk) cbt_d_off <= 1'b0;
    // Chip RAM write queue: 8 core writes
    reg  [57:0] cq [0:7]; reg [3:0] cq_wp, cq_rp;
    wire        cq_empty = cq_wp == cq_rp, cq_full = (cq_wp ^ cq_rp) == 4'b1000;
    wire [57:0] cq_head = cq[cq_rp[2:0]];
    reg         cq_push;

    // ====================================================== instruction port
    // data: 4096 long words; tags: 1024 lines of 4 long words
    reg  [31:0] ic_mem [0:4095];
    reg  [11:0] it_mem [0:1023];                     // {valid, a27, a[23:14]}
    reg  [11:0] it_snoop [0:1023];                   // a copy for the data port's writes
    reg  [31:0] ic_q; reg [11:0] it_q, is_q;
    reg         ic_we; reg [11:0] ic_wa; reg [31:0] ic_wd;
    reg         it_we; reg [9:0] it_wa; reg [11:0] it_wd;
    always @(posedge clk) begin
        if (i_req) ic_q <= ic_mem[i_addr[13:2]];
        it_q <= it_mem[i_ack ? nx_la[9:0] : i_addr[13:4]];   // in the clock of an acknowledge: look the next line up
        is_q <= it_snoop[d_addr[13:4]];
        if (ic_we) ic_mem[ic_wa] <= ic_wd;
        if (it_we) begin it_mem[it_wa] <= it_wd; it_snoop[it_wa] <= it_wd; end
    end
    // recent lines (4) and the next sequential line
    wire [27:0] i_la = i_addr[31:4];
    reg  [27:0] im_la [0:3]; reg [3:0] im_v; reg [1:0] im_next;
    reg  [27:0] in_la; reg in_v;                      // next line, looked up ahead
    reg  [27:0] nx_la; reg nx_chk;
    wire [3:0]  im_hit = {im_v[3] && im_la[3] == i_la, im_v[2] && im_la[2] == i_la, im_v[1] && im_la[1] == i_la, im_v[0] && im_la[0] == i_la};
    wire        i_fast = i_req && !i_ack && !i_busy && (|im_hit || (in_v && in_la == i_la));
    reg  [31:2] i_aq; reg i_look;                     // the address of the slow path
    reg  [2:0]  ist;
    localparam [2:0] I_IDLE = 0, I_TAG = 1, I_FILL = 2, I_BUS = 3, I_CLR = 4, I_NXT = 5, I_T2 = 6;
    wire        i_busy = ist == I_CLR;
    reg  [31:0] ib_data; reg ib_sel;
    assign i_rdata = ib_sel ? ib_data : ic_q;
    // RULE: a block RAM's output (5.8 ns after the clock) goes into a register and nowhere else.
    // The tag compare is made from that register in the next clock, into a register of its own.
    wire        i_hi_ok  = i_aq[31:28] == 4'd0 && i_aq[26:24] == 3'd0;
    reg         in_m, nx_chk2, nx_chk3; reg [11:0] it_qr, it_xi, it_xn;
    reg  [9:0]  clr_cnt;
    reg         i_first, it_m;
    always @(posedge clk) begin
        it_qr <= it_q; it_xi <= {1'b1, i_aq[27], i_aq[23:14]}; it_xn <= {1'b1, nx_la[23], nx_la[19:10]};
        it_m <= it_qr == it_xi; in_m <= it_qr == it_xn;
    end
    always @(posedge clk) begin
        i_ack <= 1'b0; ic_we <= 1'b0; it_we <= 1'b0; ib_sel <= 1'b0;
        nx_chk <= i_ack;
        nx_chk2 <= nx_chk; nx_chk3 <= nx_chk2;
        if (nx_chk3) begin in_la <= nx_la; in_v <= in_m && nx_la[27:24] == 4'd0 && nx_la[22:20] == 3'd0; end
        if (i_fast) begin
            i_ack <= 1'b1; nx_la <= i_la + 28'd1;
            if (in_v && in_la == i_la) begin im_la[im_next] <= i_la; im_v[im_next] <= 1'b1; im_next <= im_next + 2'd1; in_v <= 1'b0; end
        end
        case (ist)
        I_IDLE: if (i_req && !i_fast && !i_ack && !i_busy) begin
            i_aq <= i_addr;
            ist <= i_sd ? I_TAG : I_BUS;
        end
        I_TAG: ist <= I_T2;                                    // the tag RAM's output is registered in this clock
        I_T2:  ist <= I_NXT;                                   // and compared in this one
        I_NXT: begin
            if (i_addr != i_aq) ist <= I_IDLE;
            else if (it_m && i_hi_ok) begin i_ack <= 1'b1; nx_la <= i_aq[31:4] + 28'd1; im_la[im_next] <= i_aq[31:4]; im_v[im_next] <= 1'b1; im_next <= im_next + 2'd1; ist <= I_IDLE; end
            else if (!sd_rd_req && sd_ready) begin sd_rd_req <= 1'b1; sd_rd_for_i <= 1'b1; sd_rd_addr <= sd_la({i_aq, 2'b00}); i_first <= 1'b1; ist <= I_FILL; end
        end
        I_FILL: begin
            if (sd_rd_beat && sd_rd_for_i) begin
                ic_we <= 1'b1; ic_wa <= {i_aq[13:4], sd_rd_idx}; ic_wd <= sd_rd_data;
                if (i_first) begin ib_data <= sd_rd_data; if (i_addr == i_aq && i_req) begin ib_sel <= 1'b1; i_ack <= 1'b1; end i_first <= 1'b0; end
            end
            if (sd_rd_done && sd_rd_for_i) begin
                sd_rd_req <= 1'b0; it_we <= 1'b1; it_wa <= i_aq[13:4]; it_wd <= {1'b1, i_aq[27], i_aq[23:14]};
                im_la[im_next] <= i_aq[31:4]; im_v[im_next] <= 1'b1; im_next <= im_next + 2'd1;
                ist <= I_IDLE;
            end
        end
        I_BUS: if (ab_done && !ab_for) begin
            ib_data <= ab_rdata;
            if (i_addr == i_aq && i_req) begin ib_sel <= 1'b1; i_ack <= 1'b1; end
            ist <= I_IDLE;
        end
        I_CLR: begin it_we <= 1'b1; it_wa <= clr_cnt; it_wd <= 12'd0; clr_cnt <= clr_cnt + 10'd1; if (&clr_cnt) ist <= I_IDLE; end
        default: ist <= I_IDLE;
        endcase
        // a fill or a clear at an index drops the recent entries of that index
        if (it_we) begin : drop
            integer k;
            for (k = 0; k < 4; k = k + 1) if (im_la[k][9:0] == it_wa && !(ist == I_FILL)) im_v[k] <= 1'b0;
            if (in_la[9:0] == it_wa) in_v <= 1'b0;
        end
        if (core_rst || cache_clr || z_flush) begin ist <= I_CLR; clr_cnt <= 0; im_v <= 0; in_v <= 1'b0; if (core_rst) sd_rd_req <= 1'b0; end
        // ------------------------------------------------ data port (below) shares sd_rd_req
        d_side;
    end

    // ============================================================= data port
    // two halves (even and odd long words) of 2048 long words each, written by byte
    reg  [11:0] dt_mem [0:1023];
    wire [31:0] dc_q; reg [11:0] dt_q;
    wire [11:0] d_k   = d_addr[13:2];                 // long word in the cache
    reg         d_second;                             // the second long word of an access that crosses
    wire [11:0] dc_ra = d_k + {11'd0, d_second};
    reg  [3:0]  dc_we; reg [11:0] dc_wa; reg [31:0] dc_wd;
    reg         dt_we; reg [9:0] dt_wa; reg [11:0] dt_wd;
    genvar g;
    generate for (g = 0; g < 4; g = g + 1) begin : lanes
        sk_ram8 u (.clk(clk), .ra(dc_ra), .q(dc_q[8*g +: 8]), .we(dc_we[g]), .wa(dc_wa), .d(dc_wd[8*g +: 8]));
    end endgenerate
    always @(posedge clk) begin
        dt_q <= dt_mem[d_addr[13:4]];
        if (dt_we) dt_mem[dt_wa] <= dt_wd;
    end
    // the 8 bytes starting at the long word of d_addr, then the bytes of the access
    // The RAM's output is late in the clock (5.8 ns) and the core puts a multiplexer level between
    // d_rdata and its register, so the RAM cannot drive d_rdata.  Its output passes one 4-way choice
    // per byte into the register db_data, which is the only source of d_rdata: a data hit takes 3
    // clocks.  Which byte of the long word goes to which byte of d_rdata is decided from the address
    // and size ahead of time (4 = none: zero).
    reg  [1:0]  d_off_q, d_size_q;
    reg  [2:0]  s0, s1, s2, s3;
    wire [1:0]  d_nb1 = d_size == 2'd0 ? 2'd0 : d_size == 2'd1 ? 2'd1 : d_size == 2'd3 ? 2'd2 : 2'd3;   // bytes - 1
    wire [2:0]  d_end = {1'b0, d_addr[1:0]} + {1'b0, d_nb1};
    function [7:0] pick(input [2:0] sel, input [31:0] q);
        pick = sel[2] ? 8'd0 : sel[1:0] == 2'd0 ? q[31:24] : sel[1:0] == 2'd1 ? q[23:16] : sel[1:0] == 2'd2 ? q[15:8] : q[7:0];
    endfunction
    reg  [31:0] db_data; reg db_sel;
    wire [31:0] d_picked = {pick(s3, dc_q), pick(s2, dc_q), pick(s1, dc_q), pick(s0, dc_q)};
    assign d_rdata = d_pick_sel ? d_pick_r : db_data;
    reg         d_pk;                                 // the RAM's output is the answer: next clock
    reg  [31:0] d_xb;
    reg  [31:0] d_xa;                                 // first long word of a crossing read
    wire [63:0] d_xw = {d_xa, d_xb} >> {3'd7 - d_end, 3'b000};
    // recent lines (4)
    wire [27:0] d_la = d_addr[31:4];
    reg  [27:0] dm_la [0:3]; reg [3:0] dm_v; reg [1:0] dm_next;
    wire [3:0]  dm_hit = {dm_v[3] && dm_la[3] == d_la, dm_v[2] && dm_la[2] == d_la, dm_v[1] && dm_la[1] == d_la, dm_v[0] && dm_la[0] == d_la};
    reg         d_seen;                                // the request has been taken (waits for d_req to fall)
    wire        d_new   = d_req && !d_ack && !d_berr && !d_seen;
    wire        d_frd   = d_new && !d_we && |dm_hit && !d_x4 && dst == D_IDLE && !d_wpend;
    wire        d_fwr   = d_new && d_we && d_sd && !d_x4 && !wb_full && !wb_push && dst == D_IDLE && !d_wpend && !d_rmw;
    wire        d_cq    = d_new && d_we && d_addr[31:21] == 11'd0 && !cq_full && !d_rmw && dst == D_IDLE;
    // a write in flight: the cache is updated in the clocks after the acknowledge
    reg         d_wpend, d_whit; reg [31:0] d_wa_q, d_wd_q; reg [3:0] d_wbe_q;
    wire [3:0]  d_be0 = (d_size == 2'd0 ? 4'b1000 : d_size == 2'd1 ? 4'b1100 : d_size == 2'd3 ? 4'b1110 : 4'b1111) >> d_addr[1:0];
    wire [31:0] d_wal = (d_size == 2'd0 ? {d_wdata[7:0], 24'd0} : d_size == 2'd1 ? {d_wdata[15:0], 16'd0} :
                         d_size == 2'd3 ? {d_wdata[23:0], 8'd0} : d_wdata) >> {d_addr[1:0], 3'b000};
    localparam [3:0] D_IDLE = 0, D_TAG = 1, D_FILL = 2, D_BUS = 3, D_INT = 4, D_SPLIT = 5, D_WAITQ = 6, D_TAG2 = 7, D_X1 = 8, D_X2 = 9, D_X3 = 10, D_T1 = 11;
    reg         dt_m, d_wpend2, d_hit2, is_m2; reg [13:2] d_wa2; reg [31:0] d_wd2; reg [3:0] d_wbe2;
    reg  [3:0]  dst; reg d_part;
    reg         dt_mr, is_mr, d_pick_sel; reg [31:0] d_pick_r; reg [11:0] dt_qr, is_qr, dt_x; reg d_wpend3;
    wire        d_hi_ok = d_wa_q[31:28] == 4'd0 && d_wa_q[26:24] == 3'd0;
    always @(posedge clk) begin
        dt_qr <= dt_q; is_qr <= is_q; dt_x <= {1'b1, d_wa_q[27], d_wa_q[23:14]};
        dt_mr <= dt_qr == dt_x; is_mr <= is_qr == dt_x;
        d_pick_r <= d_picked;                          // the data RAM's output: one choice per byte, one register
    end
    reg         z_flush;
    task d_side; begin
        d_ack <= 1'b0; d_berr <= 1'b0; d_avec <= 1'b0; db_sel <= 1'b0; wb_push <= 1'b0; cq_push <= 1'b0;
        dc_we <= 0; dt_we <= 1'b0; z_flush <= 1'b0; d_pk <= 1'b0;
        d_pick_sel <= d_pk;
        if (d_pk) d_ack <= 1'b1;
        cfgin_s <= {cfgin_s[0], cfgin_n};
        d_off_q <= d_addr[1:0]; d_size_q <= d_size;
        begin
            s0 <= {1'b0, d_end[1:0]};
            s1 <= d_nb1 >= 2'd1 ? {1'b0, d_end[1:0] - 2'd1} : 3'd4;
            s2 <= d_nb1 >= 2'd2 ? {1'b0, d_end[1:0] - 2'd2} : 3'd4;
            s3 <= d_nb1 == 2'd3 ? 3'd0 : 3'd4;
        end
        if (!d_req) d_seen <= 1'b0;
        if (d_frd) begin d_pk <= 1'b1; d_seen <= 1'b1; end
        if (d_fwr) begin
            d_ack <= 1'b1; d_seen <= 1'b1;
            wb_push <= 1'b1; wb_din <= {1'b0, sd_la(d_addr), d_be0, d_wal};
            d_wpend <= 1'b1; d_whit <= |dm_hit; d_wa_q <= d_addr; d_wd_q <= d_wal; d_wbe_q <= d_be0;
        end
        if (d_cq && !d_fwr) begin d_ack <= 1'b1; d_seen <= 1'b1; cq_push <= 1'b1; end
        if (cq_push) begin cq[cq_wp[2:0]] <= {d_size_q, d_wa_q[23:0], d_wd_q}; cq_wp <= cq_wp + 4'd1; end
        if (d_cq) begin d_wa_q <= d_addr; d_wd_q <= d_wdata; end
        // the cache follows the write: the line is known (recent) or the tag tells
        // (two clocks: the tag RAMs' outputs go to one register each, the writes follow from those)
        d_wpend2 <= d_wpend; d_wpend3 <= d_wpend2;
        if (d_wpend) begin
            d_wpend <= 1'b0;
            d_hit2 <= d_whit; d_wa2 <= d_wa_q[13:2]; d_wd2 <= d_wd_q; d_wbe2 <= d_wbe_q;
        end
        if (d_wpend3) begin
            if (d_hit2 || dt_mr) begin
                dc_we <= d_wbe2; dc_wa <= d_wa2[13:2]; dc_wd <= d_wd2;
            end
            // the instruction cache drops a line that is written
            if (is_mr) begin it_we <= 1'b1; it_wa <= d_wa2[13:4]; it_wd <= 12'd0; end
        end
        if (dst == D_IDLE) d_wa_q <= d_addr;          // (not a function of the hit: that path is long)
        case (dst)
        D_IDLE: if (d_new && !d_frd && !d_fwr && !d_cq && !d_wpend) begin
            d_part <= 1'b0; d_seen <= 1'b1;
            if (z_sel || z_io)                                   dst <= D_INT;
            else if (d_sd && !d_we && |dm_hit && d_x4 && !d_xl) begin d_second <= 1'b1; dst <= D_X1; end
            else if (d_sd && !d_we)                              dst <= D_TAG;
            else if (d_sd)                                       dst <= D_SPLIT;
            else                                                 dst <= D_WAITQ;
        end
        D_TAG: dst <= D_T1;                                   // the tag RAM's output is registered in this clock
        D_T1:  dst <= D_TAG2;                                 // and compared in this one
        D_TAG2: begin
            // (a read that crosses a line looks up both lines in the real design)
            if (dt_mr && d_hi_ok && d_x4) begin d_second <= 1'b1; dst <= D_X1; end
            else if (dt_mr && d_hi_ok) begin d_pk <= 1'b1; dm_la[dm_next] <= d_wa_q[31:4]; dm_v[dm_next] <= 1'b1; dm_next <= dm_next + 2'd1; dst <= D_IDLE; end
            else if (!sd_rd_req && sd_ready) begin sd_rd_req <= 1'b1; sd_rd_for_i <= 1'b0; sd_rd_addr <= sd_la(d_wa_q); dst <= D_FILL; end
        end
        D_FILL: begin
            if (sd_rd_beat && !sd_rd_for_i) begin
                dc_we <= 4'b1111; dc_wa <= {d_wa_q[13:4], sd_rd_idx}; dc_wd <= sd_rd_data;
            end
            if (sd_rd_done && !sd_rd_for_i) begin
                sd_rd_req <= 1'b0; dt_we <= 1'b1; dt_wa <= d_wa_q[13:4]; dt_wd <= {1'b1, d_wa_q[27], d_wa_q[23:14]};
                dm_la[dm_next] <= d_wa_q[31:4]; dm_v[dm_next] <= 1'b1; dm_next <= dm_next + 2'd1;
                d_seen <= 1'b0; dst <= D_IDLE;
            end
        end
        D_SPLIT: if (!wb_full && !wb_push) begin
            // a write over two long words: two entries
            wb_push <= 1'b1;
            if (!d_part) begin wb_din <= {1'b0, sd_la(d_addr), d_be0, d_wal}; d_part <= 1'b1; end
            else begin
                wb_din <= {1'b0, sd_la(d_addr + 32'd4), ~d_be0 & {d_size != 2'd0, d_size != 2'd0, d_size[1], 1'b0} , d_wdata << {~d_addr[1:0] + 2'd1, 3'b000}};
                d_ack <= 1'b1; dst <= D_IDLE; dm_v <= 0;      // (the real design updates both lines)
            end
        end
        D_WAITQ: if (cq_empty && !ab_req) begin
            ab_req <= 1'b1; ab_for <= 1'b1; ab_addr <= d_addr[23:0]; ab_size <= d_size; ab_we <= d_we; ab_wdata <= d_wdata; ab_fc <= d_fc;
            dst <= D_BUS;
        end
        D_BUS: if (ab_done && ab_for && !ab_q) begin
            ab_req <= 1'b0; db_data <= ab_rdata; db_sel <= 1'b1;
            d_ack <= !ab_berr; d_berr <= ab_berr; d_avec <= ab_avec; dst <= D_IDLE;
        end
        D_INT: begin
            db_data <= z_sel ? {4{z_nib ^ {4{d_addr[6:1] != 6'h00 && d_addr[6:1] != 6'h01 && d_addr[6:1] < 6'h20}}, 4'hF}} :
                       d_addr[15:12] == 4'hF ? {4{14'd0, maprom_on, maprom_load}} : {diag_q, diag_q};
            db_sel <= 1'b1; d_ack <= 1'b1; dst <= D_IDLE;
            if (d_we && z_sel && d_addr[6:1] == 6'h24) begin
                if (!z_cfg1) begin z_cfg1 <= 1'b1; z_slots <= 8'hFF; z_flush <= 1'b1; end
                else begin z_cfg2 <= 1'b1; z_base2 <= d_wdata[7:0]; end
            end
            if (d_we && z_sel && d_addr[6:1] == 6'h26) begin if (!z_cfg1) z_cfg1 <= 1'b1; else z_cfg2 <= 1'b1; end
            if (d_we && z_io && d_addr[15:12] == 4'hF && d_wdata[15:8] == 8'h5A) begin {cache_force, maprom_on, maprom_load} <= d_wdata[2:0]; z_flush <= 1'b1; end
        end
        // a read over two long words: two reads of the RAM (the real design checks the second line's tag too)
        D_X1: begin d_xa <= dc_q; dst <= D_X2; end
        D_X2: begin d_xb <= dc_q; dst <= D_X3; end
        D_X3: begin
            db_data <= d_size == 2'd1 ? {16'd0, d_xw[15:0]} : d_size == 2'd3 ? {8'd0, d_xw[23:0]} : d_xw[31:0];
            d_ack <= 1'b1; d_second <= 1'b0; dst <= D_IDLE;
        end
        default: dst <= D_IDLE;
        endcase
        // fetches from the Amiga bus and the write queue share the bus master with the data port
        if (!ab_req && dst != D_WAITQ && dst != D_BUS) begin
            if (!cq_empty) begin
                ab_req <= 1'b1; ab_for <= 1'b1; ab_q <= 1'b1; ab_addr <= cq_head[55:32]; ab_size <= cq_head[57:56]; ab_we <= 1'b1; ab_wdata <= cq_head[31:0]; ab_fc <= 3'b101;
            end else if (ist == I_BUS && !ab_done) begin
                ab_req <= 1'b1; ab_for <= 1'b0; ab_q <= 1'b0; ab_addr <= {i_aq[23:2], 2'b00}; ab_size <= 2'd2; ab_we <= 1'b0; ab_fc <= {i_super, 2'b10};
            end
        end
        if (ab_done && ab_q) begin ab_req <= 1'b0; ab_q <= 1'b0; cq_rp <= cq_rp + 4'd1; end
        if (ab_done && !ab_for) ab_req <= 1'b0;
        if (dt_we) begin : ddrop
            integer k;
            for (k = 0; k < 4; k = k + 1) if (dm_la[k][9:0] == dt_wa && dst != D_FILL) dm_v[k] <= 1'b0;
        end
        if (slave_rst) begin z_cfg1 <= 1'b0; z_cfg2 <= 1'b0; z_slots <= 0; end
        if (core_rst) begin
            dst <= D_IDLE; d_wpend <= 1'b0; d_seen <= 1'b0; ab_req <= 1'b0; ab_q <= 1'b0; cq_wp <= 0; cq_rp <= 0; dm_v <= 0;
            maprom_load <= 1'b0;
        end
    end endtask
    assign led_g = cache_en | cache_frz | cache_clre | cache_force | (^cache_caar) | (^dbg_pc) | dbg_insn | uart_rx | tick_r | ab_idle;
endmodule
`default_nettype wire
