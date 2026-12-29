// b64_grid: the 7M grid and the E clock of the Base64 adapter.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md sections 3 and 4.5.
//
// The system clock is MUL times the Amiga's 7M clock (12, 14, 16, 20 or 22) and locked to it.
// The numbers below are those of 12x; with another MUL there are MUL steps, and
// 7M falls at step MUL / 2.  (Above 12x `clk_7m` is not the pin but b64_clk.v's copy.)  7M is
// never used as a clock: it is sampled (on the falling edge of the system
// clock, then through two flip-flops) and a counter 0..11, the grid, follows
// its rising edge.
//
// Convention used by every module of the adapter: the value of `ph` that is
// visible in a clock period names the grid step of the clock edge that ends
// the period.  A register written under "ph == 0" (or under tick_r, which is
// the same condition from a register) therefore loads at grid step 0, the
// edge at which a pin's output register must change for the pin to change
// just after 7M's rising edge at the socket.  tick_f is grid step 6, the
// falling edge of 7M.
//
// PHASE_OFS is the value `ph` must show in the period in which the sampled
// edge is seen.  It holds the board's delays (the Schmitt buffer, the clock
// multiplier's skew, the FPGA's clock delay) and is confirmed on hardware.
//
// E: 7M divided by 10, low for 6 clocks and high for 4, changing at the
// falling edge of 7M as the 68000's does.  It starts with the first clock
// after configuration and nothing ever stops or restarts it.
`default_nettype none

module b64_grid #(
    parameter integer MUL = 12,
    parameter [3:0] PHASE_OFS = 4'd3,
    parameter [3:0] DTACK_LAT = 4'd3     // 2..7: see b64_bus.v (2 needs its CAP_NOW)
) (
    input  wire       clk,
    input  wire       clk_7m,            // pin
    output reg        tick_r,            // the coming edge is grid step 0
    output reg        tick_f,            // the coming edge is grid step 6
    output reg        tick_s,            // the coming edge is where DTACK, VPA and BERR are captured
    output reg        locked,            // the grid agrees with 7M
    output reg        slipped,           // the grid had to be set again after it was locked (stays set)
    (* syn_useioff *) output reg        e_o,               // E, for the pin's flip-flop
    output wire       e_vma,             // with tick_f: the coming edge starts E clock 1
    output wire       e_end              // with tick_f: at the coming edge E falls
);
    // the sample: falling edge first, because 7M's edges are close to the rising edge
    reg s7n = 1'b0;
    always @(negedge clk) s7n <= clk_7m;
    reg s7a = 1'b0, s7b = 1'b0, s7c = 1'b0;
    always @(posedge clk) begin s7a <= s7n; s7b <= s7a; s7c <= s7b; end
    // the three flip-flops start at 0: a 7M that is high at configuration must not look like an edge
    reg [2:0] start = 3'd0;
    always @(posedge clk) if (start != 3'd7) start <= start + 3'd1;
    wire edge7 = s7b & ~s7c & (start == 3'd7);

    localparam integer PW = (MUL > 16) ? 5 : 4;     // the grid counter's bits
    reg [PW-1:0] ph = 0;
    reg [1:0] miss = 2'd0;               // edges in a row found at another step
    localparam integer LB = (MUL > 12) ? 5 : 4;
    localparam [LB-1:0] LOST = MUL + 3;
    reg [LB-1:0] lost = 0;               // clocks since the last edge
    initial begin locked = 1'b0; slipped = 1'b0; tick_r = 1'b0; tick_f = 1'b0; tick_s = 1'b0; e_o = 1'b0; end

    localparam [PW-1:0] PH_MAX = MUL - 1, PH_HALF = MUL / 2, PH_OFS = PHASE_OFS;
    localparam [PW-1:0] PH_SET = (PH_OFS == PH_MAX) ? 0 : PH_OFS + 1;
    // the capture edge is DTACK_LAT - 2 clocks before step 6 (MUL / 2); tick_s is raised one period ahead
    localparam [PW-1:0] PH_S = PH_HALF + 1 - DTACK_LAT;

    always @(posedge clk) begin
        ph <= (ph == PH_MAX) ? {PW{1'b0}} : ph + {{(PW-1){1'b0}}, 1'b1};
        if (edge7) begin
            lost <= 0;
            if (ph == PH_OFS) begin miss <= 2'd0; locked <= 1'b1; end
            else if (!locked || miss == 2'd3) begin
                // not locked yet, or four edges in a row at the wrong step: follow the edge
                ph <= PH_SET; miss <= 2'd0;
                if (locked) slipped <= 1'b1;
                locked <= 1'b0;
            end else miss <= miss + 2'd1;
        end else if (lost != LOST) lost <= lost + 1'b1;
        else locked <= 1'b0;             // 7M has stopped
        tick_r <= (ph == PH_MAX);
        tick_f <= (ph == PH_HALF - {{(PW-1){1'b0}}, 1'b1});
        tick_s <= (ph == PH_S);
    end

    // E clock n of 0..9 begins at a falling edge of 7M; E is high in clocks 6 to 9
    reg [3:0] e_cnt = 4'd0;
    always @(posedge clk) if (tick_f) begin
        e_cnt <= (e_cnt == 4'd9) ? 4'd0 : e_cnt + 4'd1;
        e_o   <= (e_cnt >= 4'd5) && (e_cnt != 4'd9);
    end
    assign e_vma = (e_cnt == 4'd0);
    assign e_end = (e_cnt == 4'd9);
endmodule
`default_nettype wire
