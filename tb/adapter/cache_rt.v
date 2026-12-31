// cache_rt: the caches without the core, for the random test (tb_cache_rt.cpp).
//
// Written from scratch for this project.  The two ports of b64_ports.v are
// driven by the bench as the core would drive them; behind them are the real
// decoders, the real SDRAM controller (b64_sdram.v) with the bench's model of
// the SDRAM at its pins, and a stand-in for the bus master: every access to
// the Amiga bus ends after 3 clocks, and a read gives a number made from the
// address ($A5000000 + the address; a fetch's address is its long word's).
//
// The fast RAM board is configured at $200000 (8 MB) and the control board
// (b64_ctl.v, the real one) at $E90000: the bench changes the MapROM bits and
// the strict mode bit by writing its registers through the data port, as a
// program does, with fetches in flight.  `map_chg` is made as b64_top.v makes
// it.  `amiga_rst` is the Amiga's RESET line (it clears the load bit).
`default_nettype none

module cache_rt #(
    parameter integer SD_CL = 2, SD_REF = 640,
    // (F1) the controller's read edge and waits, as b64_top.v passes them at the test speeds
    parameter integer SD_RD_EDGE = 0, SD_TRP = 2, SD_TRCD = 2, SD_TRC = 6, SD_TWRX = 0
`ifdef B64_SD32
    , parameter integer SD_TRAS = 4, SD32_SEQ = 2, SD32_WHOLD = 0
`endif
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        i_req,
    input  wire [31:2] i_addr,
    output wire        i_ack,
    output wire [31:0] i_rdata,
    output wire        i_berr,
    input  wire        d_req,
    input  wire        d_we,
    input  wire [31:0] d_addr,
    input  wire [1:0]  d_size,
    input  wire [31:0] d_wdata,
    output wire        d_ack,
    output wire [31:0] d_rdata,
    output wire        d_berr,
    input  wire        cache_en, cache_frz, cache_clr, cache_clre,
    input  wire [31:0] cache_caar,
    input  wire        cache_wr,         // (C1) CACR is written
    input  wire        sw_rst,           // (C1) the RESET instruction is executed
    input  wire        amiga_rst,
    input  wire [31:0] fault,
    input  wire [11:0] fault_c,
    input  wire [3:0]  fault4,           // (F1) b64_sdram.v's fault[6:3]: the waits of the test speeds
    output wire [10:0] ev,
    output wire        ready, wb_idle,
    output wire [12:0] sdram_a,
    output wire [1:0]  sdram_ba,
`ifdef B64_SD32                           // (SI1) the SoftIce module's memory: 32 data lines, four byte masks
    output wire [3:0]  sdram_dqm,
    output wire [31:0] dq_o,
    output wire        dq_oe,
    input  wire [31:0] dq_i,
    input  wire [2:0]  fault5,
`else
    output wire [1:0]  sdram_dqm,
    output wire        sdram_ras_n, sdram_cas_n, sdram_we_n, sdram_cke, sdram_cs_n,
    output wire [15:0] dq_o,
    output wire        dq_oe,
    input  wire [15:0] dq_i
`endif
);
    wire        d_none;
    wire        i_bus, i_sd, d_bus, d_sd, d_sdw, d_chipq, d_ami, d_avec;
    wire [22:0] i_sda, d_sda;
    wire        d_own, ctl_start, ctl_ld, ctl_chg, maprom_load, maprom_on, strict, rst_vec;
    wire [31:0] ctl_ld_data;
    reg         map_chg = 1'b0;
    b64_ctl u_ctl (
        .clk(clk), .amiga_rst(amiga_rst), .core_rst(rst),
        .start(ctl_start), .d_addr(d_addr[15:0]), .d_size(d_size), .d_we(d_we), .d_wdata(d_wdata[15:0]),
        .d_done(d_ack | d_berr), .ld(ctl_ld), .ld_data(ctl_ld_data),
        .maprom_load(maprom_load), .maprom_on(maprom_on), .strict(strict), .vec(rst_vec), .chg(ctl_chg),
        .fault(fault[25:20]));
    always @(posedge clk) map_chg <= amiga_rst | ctl_chg;
    b64_decode u_idec (
        .addr({i_addr, 2'b00}), .we(1'b0), .fc(3'b110),
        .z2_map(16'h03FC), .z2_base(4'h2), .acfg_on(1'b0), .io_on(1'b0), .io_base(8'd0),
        .maprom_load(1'b0), .maprom_on(maprom_on), .vec(1'b0),
        .sel_bus(i_bus), .sel_sdram(i_sd), .sel_own(), .sel_acfg(), .sel_iack(), .sel_none(), .sdw(), .chipq(), .ami(), .sd_addr(i_sda));
    b64_decode u_ddec (
        .addr(d_addr), .we(d_we), .fc(3'b101),
        .z2_map(16'h03FC), .z2_base(4'h2), .acfg_on(1'b0), .io_on(1'b1), .io_base(8'hE9),
        .maprom_load(maprom_load | (fault[25] & maprom_on)), .maprom_on(maprom_on), .vec(rst_vec),
        .sel_bus(d_bus), .sel_sdram(d_sd), .sel_own(d_own), .sel_acfg(), .sel_iack(), .sel_none(d_none), .sdw(d_sdw), .chipq(d_chipq), .ami(d_ami), .sd_addr(d_sda));

    wire        sd_rd_req, sd_rd_beat, sd_rd_done, wb_push, wb_room;
    wire [22:0] sd_rd_addr;
    wire [1:0]  sd_rd_n, sd_rd_idx;
    wire [31:0] sd_rd_data;
    wire [58:0] wb_din;
`ifdef B64_SD32
    wire        sd_rd_d;
    wire [31:0] dq_t_nc;
    b64_sdram32 #(.CL(SD_CL), .REF_CLKS(SD_REF), .RD_EDGE(SD_RD_EDGE), .T_RP(SD_TRP), .T_RCD(SD_TRCD), .T_RC(SD_TRC), .T_RAS(SD_TRAS), .W_HOLD(SD32_WHOLD)) u_sdram (
        .clk(clk), .ready(ready),
        .rd_req(sd_rd_req), .rd_addr(sd_rd_addr), .rd_n(sd_rd_n), .rd_seq(SD32_SEQ == 1 || (SD32_SEQ == 2 && sd_rd_d)),
        .rd_beat(sd_rd_beat), .rd_idx(sd_rd_idx), .rd_data(sd_rd_data), .rd_done(sd_rd_done),
        .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room), .dbg_ref(), .wb_idle(wb_idle),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .dq_o(dq_o), .dq_oe(dq_oe), .dq_t(dq_t_nc), .dq_i(dq_i), .fault({fault5, fault4, fault[10:8]}));
`else
    b64_sdram #(.CL(SD_CL), .REF_CLKS(SD_REF), .RD_EDGE(SD_RD_EDGE), .T_RP(SD_TRP), .T_RCD(SD_TRCD), .T_RC(SD_TRC), .T_WRX(SD_TWRX)) u_sdram (
        .clk(clk), .ready(ready),
        .rd_req(sd_rd_req), .rd_addr(sd_rd_addr), .rd_n(sd_rd_n), .rd_beat(sd_rd_beat), .rd_idx(sd_rd_idx),
        .rd_data(sd_rd_data), .rd_done(sd_rd_done),
        .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room), .wb_idle(wb_idle),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .dq_o(dq_o), .dq_oe(dq_oe), .dq_i(dq_i), .fault({fault4, fault[10:8]}));
`endif

    // the stand-in for the bus master
    wire        ab_req, ab_we, ab_iack, ab_stl, ipl_gate, quiet, ac_wr;
    wire [23:0] ab_addr;
    wire [1:0]  ab_size;
    wire [31:0] ab_wdata;
    wire [2:0]  ab_fc;
    wire [7:0]  ac_wr_byte;
    reg         ab_done = 1'b0;
    reg  [1:0]  ab_cnt = 2'd0;
    reg  [31:0] ab_rdata;
    always @(posedge clk) begin
        ab_done <= 1'b0;
        if (!ab_req || ab_done) ab_cnt <= 2'd0;
        else begin
            ab_cnt <= ab_cnt + 2'd1;
            if (ab_cnt == 2'd2) begin ab_done <= 1'b1; ab_rdata <= {8'hA5, ab_addr}; end
        end
    end

    b64_ports u_ports (
        .clk(clk), .rst(rst),
        .i_req(i_req), .i_addr(i_addr), .i_super(1'b1), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(i_berr),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(3'b101), .d_rmw(1'b0),
        .d_ack(d_ack), .d_rdata(d_rdata), .d_berr(d_berr), .d_avec(d_avec),
        .i_bus(i_bus), .d_bus(d_bus), .d_iack(1'b0), .d_none(d_none), .d_chipq(d_chipq), .d_ami(d_ami),
        .i_sd(i_sd), .i_sda(i_sda), .d_sd(d_sd), .d_sdw(d_sdw), .d_sda(d_sda), .d_acfg(1'b0),
        .hold_new(1'b0), .quiet(quiet),
        .strict(strict), .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre),
        .cache_caar(cache_caar), .map_chg(map_chg), .fault({fault[31:28], 1'b0, fault[23:0]}), .ev(ev), .own(1'b1),
        .cache_wr(cache_wr), .sw_rst(sw_rst), .fault_c(fault_c),
`ifdef CR68030
        .cache_den(1'b0), .cache_dfrz(1'b0),
        // (the 68030's faster form of translation needs the MMU block: its inputs are quiet here)
        .d_pk(1'b0), .d_pkf(1'b0), .d_pkg(1'b0), .i_pk(1'b0), .i_pkf(1'b0), .i_pke(1'b0), .pk_clr(1'b0),
`endif
        .sd_rd_req(sd_rd_req), .sd_rd_addr(sd_rd_addr), .sd_rd_n(sd_rd_n), .sd_rd_beat(sd_rd_beat), .sd_rd_done(sd_rd_done),
`ifdef B64_SD32
        .sd_rd_d(sd_rd_d),
`endif
        .sd_rd_data(sd_rd_data), .sd_rd_idx(sd_rd_idx),
        .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room),
        .ac_rd_w(16'hFFFF), .ac_wr(ac_wr), .ac_wr_byte(ac_wr_byte),
        .d_own(d_own), .ctl_start(ctl_start), .ctl_ld(ctl_ld), .ctl_ld_data(ctl_ld_data),
        .ab_req(ab_req), .ab_addr(ab_addr), .ab_size(ab_size), .ab_we(ab_we), .ab_wdata(ab_wdata), .ab_fc(ab_fc),
        .ab_iack(ab_iack), .ab_stl(ab_stl), .ipl_gate(ipl_gate),
        .ab_done(ab_done), .ab_ok_nx(ab_req && !ab_done && ab_cnt == 2'd2), .ab_berr(1'b0), .ab_avec(1'b0), .ab_rdata(ab_rdata));
    wire _unused = &{1'b0, d_avec, ab_we, ab_iack, ab_stl, ipl_gate, quiet, ac_wr, ab_size, ab_wdata, ab_fc, ac_wr_byte, 1'b0};
endmodule
`default_nettype wire
