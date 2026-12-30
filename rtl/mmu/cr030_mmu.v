// cr030_mmu.v: the MMU block at the core's ports (row A20 of docs/PLAN.md, session S5; docs/MMU_SPEC.md 12.2).
// Clean-room: written from docs/MMU_SPEC.md and docs/INTERFACE.md ("The 68030 build").
//
// The block of session S4 (cr_mmu.v) with the core's own names on the core's side.  It takes the place of the
// registers-only stub (rtl/cr_mmu_stub.v) at the core's MMU control port and stands between the core's two memory
// ports (c_*: logical addresses) and the adapter's (a_*: physical).  What is here beside the block is the control
// port's translation, nothing else:
//   - the core's one-clock `mmu_go` becomes the block's level `k_req`, held until `k_done`;
//   - the operation and the register numbers are the core's on one side and the block's on the other;
//   - the core has a value right-justified in 64 bits, the block has TC, TT0, TT1 and MMUSR in the upper long word;
//   - the value has a register here (`kwd`), and the block's request comes a clock after it: in the design the way
//     from the core's registers through the choice of the value into the block's check of TC was a clock too long.
`default_nettype none

module cr030_mmu #(
    parameter SPEC_NOSEARCH = 1,
    parameter FAST = 15             // cr_mmu.v: the faster form
) (
    input  wire        clk,
    input  wire        rst,
    // the core's instruction port
    input  wire        c_i_req,
    input  wire [29:0] c_i_addr,
    input  wire        c_i_super,
    input  wire        c_i_spec,
    output wire        c_i_ack,
    output wire        c_i_berr,
    output wire        c_i_ok,      // the two parts of c_i_ack and c_i_berr (see cr_mmu.v)
    output wire        c_i_flt,
    // the core's data port
    input  wire        c_d_req,
    input  wire        c_d_we,
    input  wire [31:0] c_d_addr,
    input  wire [1:0]  c_d_size,
    input  wire [31:0] c_d_wdata,
    input  wire [2:0]  c_d_fc,
    input  wire        c_d_rmw,
    output wire        c_d_ack,
    output wire        c_d_berr,
    output wire [1:0]  c_d_part,
    output wire [31:0] c_d_rdata,
    output wire [31:8] c_d_pdata,
    // the core's MMU control port (docs/INTERFACE.md); the command's address is c_d_addr
    input  wire        mmu_go,
    input  wire [1:0]  mmu_op,      // 0 PMOVE to a register, 1 PFLUSH, 2 PLOAD, 3 PTEST
    input  wire [2:0]  mmu_reg,     // 0 TC, 1 TT0, 2 TT1, 3 MMUSR, 4 SRP, 5 CRP
    input  wire        mmu_fd,
    input  wire [63:0] mmu_wdata,
    input  wire [2:0]  mmu_mode,    // PFLUSH: 1 all, 4 by function code, 6 and by address; PTEST: the level
    input  wire [2:0]  mmu_mask,
    input  wire [2:0]  mmu_fc,
    input  wire        mmu_rw,
    output wire [63:0] mmu_rdata,
    output wire        mmu_done,
    output wire        mmu_cfg,
    output wire [31:0] mmu_daddr,
    output wire        mmu_aw,
    // the adapter's instruction port
    output wire        a_i_req,
    output wire [29:0] a_i_addr,
    output wire [29:0] a_i_xa,      // (T2) cr_mmu.v's ai_xa and ai_xs
    output wire        a_i_xs,
    output wire        a_i_super,
    input  wire        a_i_ack,
    input  wire        a_i_berr,
    // the adapter's data port
    output wire        a_d_req,
    output wire        a_d_we,
    output wire [31:0] a_d_addr,
    output wire [1:0]  a_d_size,
    output wire [31:0] a_d_wdata,
    output wire [2:0]  a_d_fc,
    output wire        a_d_rmw,
    output wire        a_d_walk,
    input  wire        a_d_ack,
    input  wire        a_d_berr,
    input  wire [31:0] a_d_rdata,
    output wire        x_own,
    output wire        x_low,
    output wire [31:0] x_adr,
    output wire        x_chg,
    output wire        tr_on,
    output wire        pd_req,      // (S9) the faster form: see cr_mmu.v
    output wire        pd_fl,
    output wire        pi_req,
    output wire        pi_fl,
    output wire        pi_en,
    output wire        pd_go,
    output wire        c_d_nak,     // (S9b) the parts of the gate on the data port's answers: see cr_mmu.v
    output wire        c_d_fnx
);
    reg         kq = 1'b0;
    wire        k_done;
    reg         kq2 = 1'b0;
    reg  [63:0] kwd = 64'd0;
    always @(posedge clk) begin
        kq  <= !rst && (mmu_go || (kq && !k_done));
        kq2 <= !rst && kq && !k_done;
        kwd <= mmu_reg[2] ? mmu_wdata : {mmu_wdata[31:0], 32'd0};
    end
    wire [2:0]  k_op  = mmu_op == 2'd0 ? 3'd0 : mmu_op == 2'd2 ? 3'd4 : mmu_op == 2'd3 ? 3'd5
                      : mmu_mode == 3'd6 ? 3'd3 : mmu_mode == 3'd4 ? 3'd2 : 3'd1;
    wire        r64   = mmu_reg[2];
    wire [2:0]  k_reg = mmu_reg == 3'd0 ? 3'd0 : mmu_reg == 3'd1 ? 3'd4 : mmu_reg == 3'd2 ? 3'd5
                      : mmu_reg == 3'd3 ? 3'd1 : mmu_reg == 3'd4 ? 3'd2 : 3'd3;
    // (S6, O-183) The command goes to the block through a register: its fields are sums over the core's extension
    // word, and the block's first use of them was the longest path of the build.  The core holds the fields from
    // mmu_go to mmu_done and the request (kq2) comes two clocks after mmu_go, so the registered fields are already
    // the command's when it comes: the register costs no clock.
    reg  [2:0]  k_op_r = 3'd0, k_reg_r = 3'd0, k_fc_r = 3'd0, k_mask_r = 3'd0, k_level_r = 3'd0;
    reg         k_fd_r = 1'b0, k_wr_r = 1'b0;
    always @(posedge clk) begin
        k_op_r <= k_op; k_reg_r <= k_reg; k_fc_r <= mmu_fc; k_mask_r <= mmu_mask; k_level_r <= mmu_mode;
        k_fd_r <= mmu_fd; k_wr_r <= !mmu_rw;
    end
    wire [63:0] k_rdata;
    assign mmu_rdata = r64 ? k_rdata : {32'd0, k_rdata[63:32]};
    assign mmu_done  = k_done;
    cr_mmu #(.SPEC_NOSEARCH(SPEC_NOSEARCH), .FAST(FAST)) u_blk (
        .clk(clk), .rst(rst),
        .ci_req(c_i_req), .ci_addr(c_i_addr), .ci_super(c_i_super), .ci_spec(c_i_spec), .ci_ack(c_i_ack), .ci_berr(c_i_berr), .ci_ok(c_i_ok), .ci_flt(c_i_flt),
        .cd_req(c_d_req), .cd_we(c_d_we), .cd_addr(c_d_addr), .cd_size(c_d_size), .cd_wdata(c_d_wdata), .cd_fc(c_d_fc),
        .cd_rmw(c_d_rmw), .cd_ack(c_d_ack), .cd_berr(c_d_berr), .cd_part(c_d_part), .cd_rdata(c_d_rdata), .cd_pdata(c_d_pdata),
        .k_req(kq2), .k_op(k_op_r), .k_reg(k_reg_r), .k_fd(k_fd_r), .k_wr(k_wr_r), .k_fc(k_fc_r), .k_mask(k_mask_r),
        .k_level(k_level_r), .k_addr(c_d_addr), .k_wdata(kwd),
        .k_done(k_done), .k_inv(mmu_cfg), .k_rdata(k_rdata), .k_a(mmu_daddr), .k_aw(mmu_aw),
        .ai_req(a_i_req), .ai_addr(a_i_addr), .ai_xa(a_i_xa), .ai_xs(a_i_xs), .ai_super(a_i_super), .ai_ack(a_i_ack), .ai_berr(a_i_berr),
        .ad_req(a_d_req), .ad_we(a_d_we), .ad_addr(a_d_addr), .ad_size(a_d_size), .ad_wdata(a_d_wdata), .ad_fc(a_d_fc),
        .ad_rmw(a_d_rmw), .ad_walk(a_d_walk), .ad_ack(a_d_ack), .ad_berr(a_d_berr), .ad_rdata(a_d_rdata),
        .x_own(x_own), .x_low(x_low), .x_adr(x_adr), .x_chg(x_chg), .tr_on(tr_on),
        .pd_req(pd_req), .pd_fl(pd_fl), .pi_req(pi_req), .pi_fl(pi_fl), .pi_en(pi_en), .pd_go(pd_go),
        .cd_nak(c_d_nak), .cd_fnx(c_d_fnx));
endmodule
`default_nettype wire
