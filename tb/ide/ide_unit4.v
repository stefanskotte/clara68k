// ide_unit (revision 12): the IDE board's disk (b64_ide.v) and the SD card's side with all the card's lines
// (b64_sdc.v) alone, for tb/ide/tb_ide.cpp, tb_ide_time.cpp and tb_sd4.cpp built with SD4.
// Original work for the clean-room 68020 project.  The bench plays the data port, the ROM in the SDRAM and the card.
`default_nettype none
module ide_unit #(parameter integer MS = 1000, parameter integer HOLD = 1023, parameter integer NS = 4, parameter integer WFAST = 0,
                  parameter integer OWN = 1, parameter integer RA = 1, parameter integer T_RD = 200 * MS) (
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
    output wire        sd_clk, cmd_o, cmd_t,
    input  wire        cmd_i,
    output wire [3:0]  dat_o, dat_t,
    input  wire [3:0]  dat_i,
    output wire        starting, present,
    output wire [1:0]  sess,
    output wire [15:0] sdc_dbg,
    output wire [7:0]  ide_dbg,
    output wire        rest,
    output wire        sd_req,           // (for the bench's own counts)
    output wire        sd_ack,
    output wire        sd_err,
    output wire [1:0]  sd_kind,
    input  wire [31:1] fault,            // [13:1] and [31:23] b64_ide.v, [17:14] and [22:20] b64_sdc.v ([19:18] are b64_flash.v's)
    input  wire [17:0] fault2            // [3:0] b64_ide.v's ring, [10:4] b64_sdc.v's [13:7], [14:11] b64_sdc.v's [17:14], [17:15] b64_ide.v's reading ahead
);
    wire        req, ack, err, bw;
    wire [1:0]  kind;
    wire [2:0]  slot;
    wire [31:0] sectors, lba;
    wire [11:0] ba;
    wire [7:0]  bwd, brd;
    assign sd_req = req; assign sd_ack = ack; assign sd_err = err; assign sd_kind = kind;
`ifdef B64_FAST
    b64_ide #(.HOLD(HOLD), .RA(RA)) u_ide (
`else
    b64_ide #(.RA(RA)) u_ide (
`endif
        .clk(clk), .amiga_rst(amiga_rst), .core_rst(core_rst),
        .p_start(start), .p_addr(d_addr), .p_size(d_size), .p_we(d_we), .p_wdata(d_wdata), .ld(ld), .ld_data(ld_data),
        .x_want(x_want), .x_addr(x_addr), .x_beat(x_beat), .x_data(x_data),
        .sd_starting(starting), .sd_present(present), .sd_sectors(sectors),
        .sd_req(req), .sd_kind(kind), .sd_lba(lba), .sd_slot(slot), .sd_ack(ack), .sd_err(err), .sd_sess(sess),
        .cb_we(bw), .cb_addr(ba), .cb_wd(bwd), .cb_rd(brd), .dbg(ide_dbg), .rest(rest), .fault(fault[13:1]), .fault_q(fault[31:23]),
        .fault_r(fault2[3:0]), .fault_a(fault2[17:15]));
    b64_sdc #(.MS(MS), .NS(NS), .WFAST(WFAST), .OWN(OWN), .T_RD(T_RD)) u_sdc (
        .clk(clk), .starting(starting), .present(present), .sectors(sectors),
        .req(req), .kind(kind), .lba(lba), .slot(slot), .ack(ack), .err(err), .sess(sess),
        .bw(bw), .baddr(ba), .bwd(bwd), .brd(brd),
        .sd_clk(sd_clk), .cmd_o(cmd_o), .cmd_t(cmd_t), .cmd_i(cmd_i), .dat_o(dat_o), .dat_t(dat_t), .dat_i(dat_i),
        .dbg(sdc_dbg), .fault({fault2[14:4], fault[22:20], fault[17:14]}));
    wire _unused = &{1'b0, fault[19:18], 1'b0};
endmodule
`default_nettype wire
