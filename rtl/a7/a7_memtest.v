// a7_memtest: the SDRAM memory test of bench step 0b and hardware step 2
// (docs/PLAN.md, "A7, step by step").  The core, the two ports with both
// caches and the SDRAM controller are the adapter's own modules, unchanged and
// connected as b64_top.v connects them.  In the place of the Amiga bus master
// there is a block RAM of 8 KB with the test program (fw/memtest.s) and a few
// registers.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).
//
// Map for the core:
//   $00000000-$00001FFF  the block RAM; writes only to $1800-$1FFF
//   $00F00000-$00F0001F  registers (below); long word accesses only
//   $08000000-$09FFFFFF  all 32 MB of the SDRAM, linear (the adapter's own
//                        decoder shows 24.5 MB in three pieces; this one is the test's)
//   other addresses below $01000000: bus error.  Everything else: zero.
// The block RAM takes every size at every address, as the Amiga bus does (the
// core's exception frames hold long words at addresses of the form 4n + 2).
//
//   $F00000 w  a character for the serial port     r  bit 0: the port is busy
//   $F00004 w  bit 0 green, bit 1 red
//   $F00008 r  clocks since the start, 32 bits
//   $F0000C r  bytes of SDRAM to test
//   $F00010 w  the program is alive: the watchdog starts again, blue may change
//   $F00014 r  bits 3-0: which bitstream (parameter ID); bit 4: the capture edge
//
// Instruction cache: in strict mode, so the program switches it with CACR.
// Watchdog: 2^WD_BIT clocks without a write to $F00010 give interrupt level 7.
// LEDs: green and red as the program sets them, red also when the core has
// halted; blue changes about five times a second while the program is alive
// and stands still when it is not.
`default_nettype none
module a7_memtest #(
    parameter         SD_RD_EDGE = 0,
    parameter integer SD_INIT    = 17100,
    parameter integer BAUD       = 738,
    parameter [3:0]   ID         = 4'd0,
    parameter [31:0]  MEM_BYTES  = 32'h02000000,
    parameter integer RST_BIT    = 17,           // the core's reset: 2^17 clocks, 1.5 ms
    parameter integer WD_BIT     = 29,           // 6.3 s
    parameter integer BLUE_BIT   = 24            // blue changes at most every 2^24 clocks (0.2 s)
`ifdef B64_FAST
    // (F1) the test speeds (rtl/fast/fast_sdram.v, built with the define B64_FAST): the SDRAM controller's
    // settings for the speed, as b64_top.v has them.  Without the define this module is the text of before.
    , parameter integer SD_CL = 3, SD_REF = 853, SD_TRP = 3, SD_TRCD = 3, SD_TRC = 7, SD_TWRX = 0
`endif
) (
    input  wire        clk,
    output wire [12:0] sdram_a,
    output wire [1:0]  sdram_ba,
    output wire [1:0]  sdram_dqm,
    output wire        sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n,
    output wire [15:0] dq_o,
    output wire        dq_oe,
`ifdef B64_FAST
    output wire [15:0] dq_t,
`endif
    input  wire [15:0] dq_i,
    output wire        led_r, led_g, led_b,
    output wire        uart_tx
);
    // ---------------------------------------------------------------- SDRAM
    wire        sd_ready, sd_rd_req, sd_rd_beat, sd_rd_done, wb_push, wb_room, wb_idle;
    wire [22:0] sd_rd_addr;
    wire [1:0]  sd_rd_n, sd_rd_idx;
    wire [31:0] sd_rd_data;
    wire [58:0] wb_din;
`ifdef B64_FAST
    b64_sdram #(.INIT_CLKS(SD_INIT), .REF_CLKS(SD_REF), .CL(SD_CL), .RD_EDGE(SD_RD_EDGE),
                .T_RP(SD_TRP), .T_RCD(SD_TRCD), .T_RC(SD_TRC), .T_WRX(SD_TWRX)) u_sdram (
`else
    b64_sdram #(.INIT_CLKS(SD_INIT), .RD_EDGE(SD_RD_EDGE)) u_sdram (
`endif
        .clk(clk), .ready(sd_ready),
        .rd_req(sd_rd_req), .rd_addr(sd_rd_addr), .rd_n(sd_rd_n), .rd_beat(sd_rd_beat), .rd_idx(sd_rd_idx),
        .rd_data(sd_rd_data), .rd_done(sd_rd_done),
        .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room), .wb_idle(wb_idle),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
`ifdef B64_FAST
        .dq_o(dq_o), .dq_oe(dq_oe), .dq_t(dq_t), .dq_i(dq_i), .fault(7'd0));
`else
        .dq_o(dq_o), .dq_oe(dq_oe), .dq_i(dq_i), .fault(3'd0));
`endif

    // ---------------------------------------------------------------- reset
    reg [RST_BIT:0] rcnt = 0;
    reg             rst  = 1'b1;
    always @(posedge clk) begin
        if (!rcnt[RST_BIT]) rcnt <= rcnt + 1'b1;
        rst <= !(rcnt[RST_BIT] && sd_ready);
    end

    // ----------------------------------------------------------------- core
    wire        i_req, i_super, d_req, d_we, d_rmw, dbg_insn, reset_out, halted;
    wire        cache_en, cache_frz, cache_clr, cache_clre;
    wire [31:0] cache_caar, d_addr, d_wdata, dbg_pc, i_rdata, d_rdata;
    wire [31:2] i_addr;
    wire [1:0]  d_size;
    wire [2:0]  d_fc;
    wire        i_ack, i_berr, d_ack, d_berr, d_avec;
    wire        p_ack, p_berr;           // the ports' answers to a fetch
    wire [31:0] p_rdata;
    reg         wd_irq = 1'b0;
    (* keep_hierarchy *) cr68020 core (
        .clk(clk), .rst(rst),
        .i_req(i_req), .i_addr(i_addr), .i_super(i_super), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(i_berr),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(d_fc),
        .d_rmw(d_rmw), .d_ack(d_ack), .d_rdata(d_rdata), .d_berr(d_berr), .d_avec(d_avec),
        .ipl({3{wd_irq}}), .reset_out(reset_out), .halted(halted), .dbg_insn(dbg_insn), .dbg_pc(dbg_pc),
        .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre),
        .cache_caar(cache_caar));

    // -------------------------------------------------------------- decoder
    wire i_sd   = i_addr[31:25] == 7'b0000100;
    wire i_bus  = i_addr[31:24] == 8'd0;
    wire i_rom  = i_addr[31:13] == 19'd0;
    wire d_iack = d_fc == 3'b111 && !d_we && d_addr[31:4] == 28'hFFFFFFF;
    wire d_sd   = !d_iack && d_addr[31:25] == 7'b0000100;
    wire d_bus  = !d_iack && d_addr[31:24] == 8'd0;
    wire d_chipq = d_bus && d_we && d_addr[23:21] == 3'b000;

    // ---------------------------------------------------------------- ports
    wire        ab_req, ab_we, ab_iack;
    reg         ab_done = 1'b0, ab_berr = 1'b0, ab_avec = 1'b0;
    wire [23:0] ab_addr;
    wire [1:0]  ab_size;
    wire [31:0] ab_wdata;
    reg  [31:0] ab_rdata;
    b64_ports u_ports (
        .clk(clk), .rst(rst),
        .i_req(i_req && !i_rom), .i_addr(i_addr), .i_super(i_super), .i_ack(p_ack), .i_rdata(p_rdata), .i_berr(p_berr),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(d_fc),
        .d_rmw(d_rmw), .d_ack(d_ack), .d_rdata(d_rdata), .d_berr(d_berr), .d_avec(d_avec),
        .i_bus(i_bus), .d_bus(d_bus), .d_iack(d_iack), .d_none(!d_iack && !d_sd && !d_bus), .d_chipq(d_chipq), .d_ami(d_bus),
        .i_sd(i_sd), .i_sda(i_addr[24:2]), .d_sd(d_sd), .d_sdw(d_sd), .d_sda(d_addr[24:2]), .d_acfg(1'b0),
        .hold_new(1'b0), .quiet(), .fault(29'd0), .ev(), .own(1'b1),
        .sd_rd_req(sd_rd_req), .sd_rd_addr(sd_rd_addr), .sd_rd_n(sd_rd_n), .sd_rd_beat(sd_rd_beat), .sd_rd_done(sd_rd_done),
        .sd_rd_data(sd_rd_data), .sd_rd_idx(sd_rd_idx),
        .strict(1'b1), .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre),
        .cache_caar(cache_caar), .map_chg(1'b0), .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room),
        .ac_rd_w(16'hFFFF), .ac_wr(), .ac_wr_byte(),
        .d_own(1'b0), .ctl_start(), .ctl_ld(1'b0), .ctl_ld_data(32'd0),
        .ab_req(ab_req), .ab_addr(ab_addr), .ab_size(ab_size), .ab_we(ab_we), .ab_wdata(ab_wdata), .ab_fc(),
        .ab_iack(ab_iack), .ab_stl(), .ipl_gate(), .ab_done(ab_done),
        .ab_ok_nx(ab_req && !ab_done && ac == 3'd5 && (ab_iack || is_mem || (is_io && ab_size == 2'd2 && ab_addr[1:0] == 2'd0))), .ab_berr(ab_berr), .ab_avec(ab_avec), .ab_rdata(ab_rdata));

    // ------------------------------------- the block RAM and the registers
    (* ram_style = "block" *) reg [31:0] mem [0:2047];
`ifdef B64_FAST
    initial $readmemh("fw/memtest_fast.hex", mem);     // the same program with the speed in its first line
`else
    initial $readmemh("fw/memtest.hex", mem);
`endif
    // An access of 1 to 4 bytes at any address is done as two long words of the RAM, at ab_addr and
    // behind it.  Clock (ac) 0, 1: the two reads; 3, 4: the two writes; 5: the answer.
    reg  [2:0]  ac = 3'd0;
    reg  [31:0] mq, r0, r1;              // the RAM's output, and the two long words
    reg  [63:0] rs, ws;                  // read data, its first byte on top; write data in its place
    reg  [7:0]  wbe;                     // the bytes to write
    reg  [10:0] ma;
    wire        is_mem = ab_addr[23:13] == 11'd0;
    wire        is_io  = ab_addr[23:5] == 19'h78000;
    wire [63:0] wl   = {ab_size == 2'd2 ? ab_wdata : ab_size == 2'd3 ? {ab_wdata[23:0], 8'd0} :
                        ab_size == 2'd1 ? {ab_wdata[15:0], 16'd0} : {ab_wdata[7:0], 24'd0}, 32'd0};
    wire [7:0]  bl   = ab_size == 2'd2 ? 8'hF0 : ab_size == 2'd3 ? 8'hE0 : ab_size == 2'd1 ? 8'hC0 : 8'h80;
    wire [31:0] mw   = ac == 3'd3 ? ws[63:32] : ws[31:0];
    reg  [3:0]  mwe  = 4'd0;             // set in the clock before the write
    reg         msel = 1'b0;             // the second long word
    integer     b;
    always @(posedge clk) begin
        msel <= (ab_req && !ab_done && ac == 3'd0) || ac == 3'd3;
        ws   <= wl >> {ab_addr[1:0], 3'b000};
        wbe  <= bl >> ab_addr[1:0];
        mwe  <= !(ab_req && ab_we && !ab_iack && is_mem) ? 4'd0 : ac == 3'd2 ? wbe[7:4] : ac == 3'd3 ? wbe[3:0] : 4'd0;
        if (ac == 3'd1) r0 <= mq;
        if (ac == 3'd2) r1 <= mq;
        rs   <= {r0, r1} << {ab_addr[1:0], 3'b000};
    end
    always @* ma = ab_addr[12:2] + {10'd0, msel};
    always @(posedge clk) begin
        // (writes only to the upper 2 KB: the program cannot overwrite itself)
        for (b = 0; b < 4; b = b + 1) if (mwe[b] && ma[10:9] == 2'b11) mem[ma][8*b +: 8] <= mw[8*b +: 8];
        mq <= mem[ma];
    end

    // Fetches from the block RAM do not go through the ports: the RAM's second port answers them in
    // 2 clocks, so that the test's loops are fast and the SDRAM is kept busy.  Fetches from the SDRAM
    // (test 7) go through the ports and the instruction cache as in the adapter.
    reg  [31:0] fq;
    reg         f_ack = 1'b0;
    always @(posedge clk) begin
        fq    <= mem[i_addr[12:2]];
        f_ack <= i_req && i_rom && !f_ack && !rst;
    end
    assign i_ack   = f_ack | p_ack;
    assign i_berr  = p_berr;
    assign i_rdata = f_ack ? fq : p_rdata;

    reg  [1:0]  led = 2'b00;
    reg  [31:0] clocks = 32'd0;
    reg  [WD_BIT:0]   wdog = 0;
    reg  [BLUE_BIT:0] bcnt = 0;
    reg         blue = 1'b1;
    wire        tx_busy;
    wire        io_go   = ab_req && !ab_done && ac == 3'd5 && !ab_iack && is_io && ab_size == 2'd2;
    wire        io_wr   = io_go && ab_we;
    wire        tx_go   = io_wr && ab_addr[4:2] == 3'd0;
    wire        alive   = io_wr && ab_addr[4:2] == 3'd4;
    a7_uart_tx #(.DIV(BAUD)) u_tx (.clk(clk), .start(tx_go), .data(ab_wdata[7:0]), .busy(tx_busy), .tx(uart_tx));
    wire [31:0] io_q = ab_addr[4:2] == 3'd0 ? {31'd0, tx_busy} : ab_addr[4:2] == 3'd2 ? clocks :
`ifdef B64_FAST
                       ab_addr[4:2] == 3'd3 ? MEM_BYTES : ab_addr[4:2] == 3'd5 ? {26'd0, SD_RD_EDGE == 2, SD_RD_EDGE == 1, ID} : 32'd0;   // (bit 5: the falling edge a clock later)
`else
                       ab_addr[4:2] == 3'd3 ? MEM_BYTES : ab_addr[4:2] == 3'd5 ? {27'd0, SD_RD_EDGE ? 1'b1 : 1'b0, ID} : 32'd0;
`endif
    reg  [31:0] io_r;

    always @(posedge clk) begin
        ab_done <= 1'b0; ab_berr <= 1'b0; ab_avec <= 1'b0;
        clocks <= clocks + 32'd1;
        io_r   <= io_q;
        if (!ab_req || ab_done) ac <= 3'd0;
        else begin
            ac <= ac + 3'd1;
            if (ac == 3'd5) begin
                ab_done  <= 1'b1;
                ab_avec  <= ab_iack;
                ab_berr  <= !ab_iack && !(is_mem || (is_io && ab_size == 2'd2 && ab_addr[1:0] == 2'd0));
                ab_rdata <= is_io ? io_r : ab_size == 2'd2 ? rs[63:32] : ab_size == 2'd3 ? {8'd0, rs[63:40]} :
                            ab_size == 2'd1 ? {16'd0, rs[63:48]} : {24'd0, rs[63:56]};
            end
        end
        if (io_wr && ab_addr[4:2] == 3'd1) led <= ab_wdata[1:0];

        if (alive || rst) wdog <= 0; else if (!wdog[WD_BIT]) wdog <= wdog + 1'b1;
        wd_irq <= wdog[WD_BIT];
        if (!bcnt[BLUE_BIT]) bcnt <= bcnt + 1'b1;
        else if (alive) begin bcnt <= 0; blue <= !blue; end
    end
    assign led_g = led[0];
    assign led_r = led[1] | halted;
    assign led_b = blue;

    wire _unused = &{1'b0, cache_caar, dbg_insn, dbg_pc, reset_out, wb_idle, 1'b0};
endmodule
`default_nettype wire
