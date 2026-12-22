// Place-and-route wrapper for the MMU block alone: size and timing measurements only (session S4 of
// docs/MMU_SPEC.md section 16), in the manner of syn/pnr_top.v.  The block has more signals than the package has
// pins, so its inputs come from a shift register and its outputs are folded into one registered pin.  Every
// input and output of the block passes through a flip-flop here, so the reported paths are the block's own.
// The block is kept as a module of its own, so that Yosys counts its cells apart from this wrapper's.
module pnr_mmu (input wire clk, input wire sin, output reg sout);
    reg [255:0] sr;
    always @(posedge clk) sr <= {sr[254:0], sin};
    wire        ci_ack, ci_berr, cd_ack, cd_berr, k_done, k_inv, k_aw, ai_req, ai_super, ad_req, ad_we, ad_rmw, ad_walk, x_own, x_low, x_chg, tr_on;
    wire [1:0]  cd_part, ad_size;
    wire [31:0] cd_rdata, k_a, ad_addr, ad_wdata, x_adr;
    wire [31:8] cd_pdata;
    wire [63:0] k_rdata;
    wire [29:0] ai_addr;
    wire [2:0]  ad_fc;
    (* keep_hierarchy *) cr_mmu mmu (
        .clk(clk), .rst(sr[0]),
        .ci_req(sr[1]), .ci_addr(sr[31:2]), .ci_super(sr[32]), .ci_spec(sr[33]), .ci_ack(ci_ack), .ci_berr(ci_berr),
        .cd_req(sr[34]), .cd_we(sr[35]), .cd_addr(sr[67:36]), .cd_size(sr[69:68]), .cd_wdata(sr[101:70]), .cd_fc(sr[104:102]),
        .cd_rmw(sr[105]), .cd_ack(cd_ack), .cd_berr(cd_berr), .cd_part(cd_part), .cd_rdata(cd_rdata), .cd_pdata(cd_pdata),
        .k_req(sr[106]), .k_op(sr[109:107]), .k_reg(sr[112:110]), .k_fd(sr[113]), .k_wr(sr[114]), .k_fc(sr[117:115]),
        .k_mask(sr[120:118]), .k_level(sr[123:121]), .k_addr(sr[155:124]), .k_wdata(sr[219:156]),
        .k_done(k_done), .k_inv(k_inv), .k_rdata(k_rdata), .k_a(k_a), .k_aw(k_aw),
        .ai_req(ai_req), .ai_addr(ai_addr), .ai_super(ai_super), .ai_ack(sr[220]), .ai_berr(sr[221]),
        .ad_req(ad_req), .ad_we(ad_we), .ad_addr(ad_addr), .ad_size(ad_size), .ad_wdata(ad_wdata), .ad_fc(ad_fc),
        .ad_rmw(ad_rmw), .ad_walk(ad_walk), .ad_ack(sr[222]), .ad_berr(sr[223]), .ad_rdata(sr[255:224]),
        .x_own(x_own), .x_low(x_low), .x_adr(x_adr), .x_chg(x_chg), .tr_on(tr_on));
    reg [301:0] o;
    always @(posedge clk) begin
        o <= {ci_ack, ci_berr, cd_ack, cd_berr, cd_part, cd_rdata, cd_pdata, k_done, k_inv, k_rdata, k_a, k_aw,
              ai_req, ai_addr, ai_super, ad_req, ad_we, ad_addr, ad_size, ad_wdata, ad_fc, ad_rmw, ad_walk,
              x_own, x_low, x_adr, x_chg, tr_on};
        sout <= ^o;
    end
endmodule
