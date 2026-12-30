// ide_unit: the IDE board's disk (b64_ide.v) and the SD card's side (b64_sdspi.v) alone, for tb/ide/tb_ide.cpp.
// Original work for the clean-room 68020 project.  The bench plays the data port, the ROM in the SDRAM and the card.
`default_nettype none
module ide_unit #(parameter integer MS = 1000, parameter integer HOLD = 1023, parameter integer NS = 4, parameter integer WFAST = 0) (
    input  wire        clk, amiga_rst, core_rst, start,
    input  wire [15:0] d_addr,
    input  wire [1:0]  d_size,
    input  wire        d_we,
    input  wire [31:0] d_wdata,
    output wire        ld,
    output wire [31:0] ld_data,
    output wire        x_want,
    output wire [13:0] x_addr,
    input  wire        x_beat,
    input  wire [31:0] x_data,
    output wire        sd_clk, sd_mosi, sd_cs_n,
    input  wire        sd_miso,
    output wire        starting, present,
    output wire [1:0]  sess,
    output wire [11:0] sdc_dbg,
    output wire [7:0]  ide_dbg,
    output wire        rest,
    input  wire [31:1] fault,            // [13:1] and [31:23] b64_ide.v, [17:14] and [22:20] b64_sdspi.v ([19:18] are b64_flash.v's)
    input  wire [10:0] fault2            // (session D2) [3:0] b64_ide.v's ring, [10:4] b64_sdspi.v's [13:7]
);
    wire        req, ack, err, bw;
    wire [1:0]  kind;
    wire [2:0]  slot;
    wire [31:0] sectors, lba;
    wire [11:0] ba;
    wire [7:0]  bwd, brd;
`ifdef B64_FAST
    b64_ide #(.HOLD(HOLD)) u_ide (        // (B1) the bound of the held read at a test speed
`else
    b64_ide u_ide (
`endif
        .clk(clk), .amiga_rst(amiga_rst), .core_rst(core_rst),
        .p_start(start), .p_addr(d_addr), .p_size(d_size), .p_we(d_we), .p_wdata(d_wdata), .ld(ld), .ld_data(ld_data),
        .x_want(x_want), .x_addr(x_addr), .x_beat(x_beat), .x_data(x_data),
        .sd_starting(starting), .sd_present(present), .sd_sectors(sectors),
        .sd_req(req), .sd_kind(kind), .sd_lba(lba), .sd_slot(slot), .sd_ack(ack), .sd_err(err), .sd_sess(sess),
        .cb_we(bw), .cb_addr(ba), .cb_wd(bwd), .cb_rd(brd), .dbg(ide_dbg), .rest(rest), .fault(fault[13:1]), .fault_q(fault[31:23]), .fault_r(fault2[3:0]), .fault_a(3'd0));
    b64_sdspi #(.MS(MS), .NS(NS), .WFAST(WFAST)) u_sdc (
        .clk(clk), .starting(starting), .present(present), .sectors(sectors),
        .req(req), .kind(kind), .lba(lba), .slot(slot), .ack(ack), .err(err), .sess(sess),
        .bw(bw), .baddr(ba), .bwd(bwd), .brd(brd),
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_cs_n(sd_cs_n), .sd_miso(sd_miso),
        .dbg(sdc_dbg), .fault({fault2[10:4], fault[22:20], fault[17:14]}));
    wire _unused = &{1'b0, fault[19:18], 1'b0};
endmodule
`default_nettype wire
