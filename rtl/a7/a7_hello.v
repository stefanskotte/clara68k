// a7_hello: bench step 0a (docs/PLAN.md, "A7, step by step"): the module alone
// on USB.  LEDs in a known order and one serial line a second, from the
// module's own 25 MHz oscillator.  It answers three questions: which colour is
// which pin, whether a high pin is a lit LED, and whether the serial port of
// the module's USB programmer shows up on the owner's computer.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).
//
// Only five pins exist in this design (syn/a7/a7_0.lpf).  Every other pin of
// the FPGA, the whole carrier connector among them, is left unconfigured.
//
//   second 0  led_r high          3  all three high
//          1  led_g high          4  all low
//          2  led_b high          5  all low, then from the start
`default_nettype none
module a7_hello #(
    parameter integer SEC  = 25000000,   // clocks in a second
    parameter integer BAUD = 217         // clocks in a serial bit: 115,200 baud
) (
    input  wire clk_25m,
    output wire led_r, led_g, led_b,
    output wire uart_tx
);
    wire clk = clk_25m;
    reg [24:0] t = 25'd0;
    reg [2:0]  ph = 3'd0;
    reg [15:0] line = 16'd0;
    reg [2:0]  led = 3'b001;             // {b, g, r}
    reg [5:0]  ci = 6'd0;                // the character to send
    reg        sending = 1'b1;
    assign {led_b, led_g, led_r} = led;

    localparam integer LEN = 42;
    function [7:0] hex(input [3:0] v); hex = v < 4'd10 ? 8'h30 + {4'd0, v} : 8'h37 + {4'd0, v}; endfunction
    // the text is LEN characters; '#' stands for the line number, '@' for the six letters of the state
    wire [8*LEN-1:0] text = {"a7_0_hello  line ####  high now: @@@@@@", 8'h20, 8'h0D, 8'h0A};
    wire [47:0] name = ph == 3'd0 ? "led_r " : ph == 3'd1 ? "led_g " : ph == 3'd2 ? "led_b " :
                       ph == 3'd3 ? "all 3 " : "none  ";
    wire [7:0] raw = text[8*(LEN-1-ci) +: 8];
    wire [7:0] ch  = raw == "#" ? hex(line[4*(6'd20-ci) +: 4]) :
                     raw == "@" ? name[8*(6'd38-ci) +: 8] : raw;
    wire busy;
    wire go = sending && !busy;
    a7_uart_tx #(.DIV(BAUD)) u_tx (.clk(clk), .start(go), .data(ch), .busy(busy), .tx(uart_tx));

    always @(posedge clk) begin
        if (go) begin if (ci == LEN - 1) begin ci <= 6'd0; sending <= 1'b0; end else ci <= ci + 6'd1; end
        if (t == SEC - 1) begin
            t <= 25'd0; ph <= ph == 3'd5 ? 3'd0 : ph + 3'd1; line <= line + 16'd1; sending <= 1'b1; ci <= 6'd0;
        end else t <= t + 25'd1;
        case (ph)
            3'd0: led <= 3'b001;
            3'd1: led <= 3'b010;
            3'd2: led <= 3'b100;
            3'd3: led <= 3'b111;
            default: led <= 3'b000;
        endcase
    end
endmodule
`default_nettype wire
