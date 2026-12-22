// cr_mmu_stub.v -- the 68030's MMU as registers only (docs/MMU_SPEC.md section 16, session S3)
//
// What stands at the core's MMU control port (docs/INTERFACE.md, "The 68030 build") until the MMU block of
// session S4 (rtl/mmu/) takes its place in session S5.  It has the six registers with the bits the
// chip keeps (MMU_SPEC 2.1), the reset rule, and the check that ends in the configuration exception
// (MMU_SPEC 4.2).  It translates nothing: it has no translation cache and makes no search.  So
// PFLUSH and PLOAD do nothing, and PTEST answers "invalid" (MMUSR = $0400, I) at every level and
// gives 0 as the descriptor's address.
//
// Clean-room: written from docs/MMU_SPEC.md alone.
`default_nettype none

module cr_mmu_stub (
    input  wire        clk,
    input  wire        rst,
    input  wire        go,         // one clock: do what the other inputs say; they are held until done
    input  wire [1:0]  op,         // 0 PMOVE to a register, 1 PFLUSH, 2 PLOAD, 3 PTEST
    input  wire [2:0]  rsel,       // 0 TC, 1 TT0, 2 TT1, 3 MMUSR, 4 SRP, 5 CRP
    input  wire        fd,         // (PMOVE: no flush; there is nothing to flush here)
    input  wire [63:0] wdata,
    input  wire [2:0]  mode,
    input  wire [2:0]  mask,
    input  wire [2:0]  fc,
    input  wire        rw,
    input  wire [31:0] addr,
    output reg  [63:0] rdata,      // the register rsel names, right-justified
    output reg         done,       // one clock, two clocks after go
    output reg         cfg,        // with and after done: the value was refused
    output wire [31:0] daddr
);
    reg  [31:0] tc, tt0, tt1;
    reg  [63:0] crp, srp;
    reg  [15:0] mmusr;
    assign daddr = 32'd0;
    always @* begin
        case (rsel)
            3'd0:    rdata = {32'd0, tc};
            3'd1:    rdata = {32'd0, tt0};
            3'd2:    rdata = {32'd0, tt1};
            3'd3:    rdata = {48'd0, mmusr};
            3'd4:    rdata = srp;
            default: rdata = crp;
        endcase
    end
    // TC with E set: the page size is 8 to 15, and page size, initial shift and the index fields make 32, where
    // the sum of the index fields stops at the first one that is zero
    wire [3:0]  ps = wdata[23:20], is = wdata[19:16], ta = wdata[15:12], tb = wdata[11:8], tcf = wdata[7:4], td = wdata[3:0];
    wire [6:0]  sum = {3'd0, ps} + {3'd0, is} + {3'd0, ta}
                    + ((ta != 4'd0) ? {3'd0, tb} : 7'd0)
                    + ((ta != 4'd0 && tb != 4'd0) ? {3'd0, tcf} : 7'd0)
                    + ((ta != 4'd0 && tb != 4'd0 && tcf != 4'd0) ? {3'd0, td} : 7'd0);
    // The check takes a clock of its own: the sum is registered in the clock of go and compared in the next one,
    // where the register is written (wdata to the registers through the sum in one clock was the build's worst
    // path: 11.43 ns of 11.75 on one of eight placements, docs/LOG.md).
    reg  [6:0]  sum_q;
    reg         go_q;
    wire        tc_bad = wdata[31] & ~(ps[3] & (sum_q == 7'd32));
    initial begin go_q = 1'b0; done = 1'b0; sum_q = 7'd0; tc = 32'd0; tt0 = 32'd0; tt1 = 32'd0; crp = 64'd0; srp = 64'd0; mmusr = 16'd0; end
    always @(posedge clk) begin
        go_q  <= go & ~rst;
        done  <= go_q & ~rst;
        sum_q <= sum;
        if (rst) begin
            // a reset clears the E bits and nothing else
            tc[31] <= 1'b0; tt0[15] <= 1'b0; tt1[15] <= 1'b0; cfg <= 1'b0;
        end else if (go_q) begin
            cfg <= 1'b0;
            if (op == 2'd0) begin
                case (rsel)
                    3'd0:    begin tc <= {wdata[31] & ~tc_bad, 5'd0, wdata[25:0]}; cfg <= tc_bad; end
                    3'd1:    tt0 <= wdata[31:0] & 32'hFFFF8777;
                    3'd2:    tt1 <= wdata[31:0] & 32'hFFFF8777;
                    3'd3:    mmusr <= wdata[15:0] & 16'hEE47;
                    3'd4:    begin srp <= wdata; cfg <= (wdata[33:32] == 2'd0); end
                    default: begin crp <= wdata; cfg <= (wdata[33:32] == 2'd0); end
                endcase
            end
            if (op == 2'd3) mmusr <= 16'h0400;
        end
    end
    wire _unused = &{1'b0, fd, mode, mask, fc, rw, addr};
endmodule

`default_nettype wire
