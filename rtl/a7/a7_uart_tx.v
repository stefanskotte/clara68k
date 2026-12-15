// a7_uart_tx: a serial transmitter, 8 data bits, no parity, one stop bit.
// Written from scratch for this project (clean-room rule in CLAUDE.md).
// `start` is taken when `busy` is low; `busy` is high from the next clock on.
`default_nettype none
module a7_uart_tx #(
    parameter integer DIV = 738          // clocks per bit
) (
    input  wire       clk,
    input  wire       start,
    input  wire [7:0] data,
    output wire       busy,
    output wire       tx
);
    reg [9:0]  sh  = 10'h3FF;            // the bits still to send, the next one in bit 0
    reg [3:0]  n   = 4'd0;               // how many
    reg [15:0] cnt = 16'd0;
    assign busy = n != 4'd0;
    assign tx   = sh[0];
    always @(posedge clk)
        if (!busy) begin
            if (start) begin sh <= {1'b1, data, 1'b0}; n <= 4'd10; cnt <= DIV - 1; end
        end else if (cnt != 16'd0) cnt <= cnt - 16'd1;
        else begin sh <= {1'b1, sh[9:1]}; n <= n - 4'd1; cnt <= DIV - 1; end
endmodule
`default_nettype wire
