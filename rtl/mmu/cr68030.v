// cr68030.v: the core as a 68030 with its MMU block, for the benches of the core without the adapter (row A20 of
// docs/PLAN.md, session S5).  The ports are the core's (docs/INTERFACE.md), with physical addresses: what a bench
// of the 68020 core connects, connects here.  In the design (rtl/adapter/b64_top.v) the two parts stand side by
// side in the same way.  Build with CR68030 and without CR68030_STUB.
`default_nettype none

`ifndef CR_ISIDE
`define CR_ISIDE 1     // (T2; docs/MMU_SPEC.md 12.8) 0: the instruction side as it was in revision 10
`endif
module cr68030 (
    input  wire        clk,
    input  wire        rst,
    output wire        i_req,
    output wire [31:2] i_addr,
    output wire        i_super,
    input  wire        i_ack,
    input  wire [31:0] i_rdata,
    input  wire        i_berr,
    output wire        d_req,
    output wire        d_we,
    output wire [31:0] d_addr,
    output wire [1:0]  d_size,
    output wire [31:0] d_wdata,
    output wire [2:0]  d_fc,
    output wire        d_rmw,
    input  wire        d_ack,
    input  wire [31:0] d_rdata,
    input  wire        d_berr,
    input  wire        d_avec,
    input  wire [2:0]  ipl,
    output wire        reset_out,
    output wire        halted,
    output wire        cache_en,
    output wire        cache_frz,
    output wire        cache_clr,
    output wire        cache_clre,
    output wire [31:0] cache_caar,
    output wire        cache_dclr,
    output wire        cache_dclre,
    output wire        cache_wr,   // (C1) one clock: MOVEC has written CACR
    output wire        cache_den,  // (C1) CACR bits 8 and 9: the data cache's enable and freeze
    output wire        cache_dfrz,
    output wire        d_walk,     // the data access is a table search's own
    output wire        tr_on,      // TC's E
    output wire        dbg_insn,
    output wire [31:0] dbg_pc
);
    wire        c_i_req, c_i_super, c_i_spec, c_i_ack, c_i_berr, c_i_ok, c_i_flt, c_d_req, c_d_we, c_d_rmw, c_d_ack, c_d_berr;
    wire        c_i_super_s, c_i_usr;       // (T2; MMU_SPEC 12.8) as in b64_top.v
    assign      c_i_super = (`CR_ISIDE != 0) ? ~c_i_usr : c_i_super_s;
    wire [31:2] c_i_addr;
    wire [31:0] c_d_addr, c_d_wdata, c_d_rdata, mmu_daddr;
    wire [1:0]  c_d_size, c_d_part, mmu_op;
    wire [31:8] c_d_pdata;      // (S6) with a bus error after a part of a read: the bytes already read
    wire [2:0]  c_d_fc, mmu_reg, mmu_mode, mmu_mask, mmu_fc;
    wire        mmu_go, mmu_fd, mmu_rw, mmu_done, mmu_cfg, mmu_aw;
    wire [63:0] mmu_wdata, mmu_rdata;
    cr68020 core (
        .clk(clk), .rst(rst),
        .i_req(c_i_req), .i_addr(c_i_addr), .i_super(c_i_super_s), .i_usr(c_i_usr), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(i_berr),
        .d_req(c_d_req), .d_we(c_d_we), .d_addr(c_d_addr), .d_size(c_d_size), .d_wdata(c_d_wdata), .d_fc(c_d_fc),
        .d_rmw(c_d_rmw), .d_ack(c_d_ack), .d_rdata(c_d_rdata), .d_berr(c_d_berr), .d_avec(d_avec),
        .ipl(ipl), .reset_out(reset_out), .halted(halted), .dbg_insn(dbg_insn), .dbg_pc(dbg_pc),
        .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre), .cache_caar(cache_caar),
        .cache_dclr(cache_dclr), .cache_dclre(cache_dclre), .cache_wr(cache_wr), .cache_den(cache_den), .cache_dfrz(cache_dfrz), .i_spec(c_i_spec), .d_part(c_d_part), .d_pdata(c_d_pdata), .i_ok(c_i_ok), .i_flt(c_i_flt),
        .mmu_go(mmu_go), .mmu_op(mmu_op), .mmu_reg(mmu_reg), .mmu_fd(mmu_fd), .mmu_wdata(mmu_wdata), .mmu_mode(mmu_mode),
        .mmu_mask(mmu_mask), .mmu_fc(mmu_fc), .mmu_rw(mmu_rw), .mmu_rdata(mmu_rdata), .mmu_done(mmu_done),
        .mmu_cfg(mmu_cfg), .mmu_daddr(mmu_daddr), .mmu_aw(mmu_aw));
    cr030_mmu u_mmu (
        .clk(clk), .rst(rst),
        .c_i_req(c_i_req), .c_i_addr(c_i_addr), .c_i_super(c_i_super), .c_i_spec(c_i_spec), .c_i_ack(c_i_ack), .c_i_berr(c_i_berr), .c_i_ok(c_i_ok), .c_i_flt(c_i_flt),
        .c_d_req(c_d_req), .c_d_we(c_d_we), .c_d_addr(c_d_addr), .c_d_size(c_d_size), .c_d_wdata(c_d_wdata), .c_d_fc(c_d_fc),
        .c_d_rmw(c_d_rmw), .c_d_ack(c_d_ack), .c_d_berr(c_d_berr), .c_d_part(c_d_part), .c_d_rdata(c_d_rdata), .c_d_pdata(c_d_pdata),
        .mmu_go(mmu_go), .mmu_op(mmu_op), .mmu_reg(mmu_reg), .mmu_fd(mmu_fd), .mmu_wdata(mmu_wdata), .mmu_mode(mmu_mode),
        .mmu_mask(mmu_mask), .mmu_fc(mmu_fc), .mmu_rw(mmu_rw), .mmu_rdata(mmu_rdata), .mmu_done(mmu_done),
        .mmu_cfg(mmu_cfg), .mmu_daddr(mmu_daddr), .mmu_aw(mmu_aw),
        .a_i_req(i_req), .a_i_addr(i_addr), .a_i_xa(), .a_i_xs(), .a_i_super(i_super), .a_i_ack(i_ack), .a_i_berr(i_berr),
        .a_d_req(d_req), .a_d_we(d_we), .a_d_addr(d_addr), .a_d_size(d_size), .a_d_wdata(d_wdata), .a_d_fc(d_fc),
        .a_d_rmw(d_rmw), .a_d_walk(d_walk), .a_d_ack(d_ack), .a_d_berr(d_berr), .a_d_rdata(d_rdata),
        .x_own(), .x_low(), .x_adr(), .x_chg(), .tr_on(tr_on), .pd_req(), .pd_fl(), .pi_req(), .pi_fl(), .pi_en(), .pd_go(),
        .c_d_nak(), .c_d_fnx());      // (S9b: for the adapter's registers; here the block's own gate answers)
endmodule
`default_nettype wire
