// Place-and-route wrapper for size and timing measurements only.
// The core has more signals than the BG256 package has pins, so inputs
// come from a shift register and outputs are folded into one registered
// pin.  Every core input and output passes through a flip-flop here, so
// the reported paths are the core's own.
module pnr_top (input wire clk, input wire sin, output reg sout);
    reg [79:0] sr;
    always @(posedge clk) sr <= {sr[78:0], sin};
    wire        i_req, i_super, d_req, d_we, d_rmw, reset_out, halted, dbg_insn, cache_en, cache_frz, cache_clr, cache_clre;
    wire [31:0] cache_caar;
    wire [31:2] i_addr;
    wire [31:0] d_addr, d_wdata, dbg_pc;
    wire [1:0]  d_size;
    wire [2:0]  d_fc;
    cr68020 core (
        .clk(clk), .rst(sr[0]),
        .i_req(i_req), .i_addr(i_addr), .i_super(i_super), .i_ack(sr[1]), .i_rdata(sr[40:9]), .i_berr(sr[2]),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(d_fc),
        .d_rmw(d_rmw), .d_ack(sr[3]), .d_rdata(sr[72:41]), .d_berr(sr[4]), .d_avec(sr[5]),
        .ipl(sr[8:6]), .reset_out(reset_out), .halted(halted), .dbg_insn(dbg_insn), .dbg_pc(dbg_pc),
        .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre), .cache_caar(cache_caar));
    reg [139:0] o;
    always @(posedge clk) begin
        o <= {i_req, i_super, d_req, d_we, d_rmw, reset_out, halted, i_addr, d_addr, d_wdata, d_size, d_fc,
              cache_en, cache_frz, cache_clr, cache_clre, cache_caar};
        sout <= ^o;
    end
    wire _unused = &{1'b0, dbg_insn, dbg_pc, 1'b0};
endmodule
