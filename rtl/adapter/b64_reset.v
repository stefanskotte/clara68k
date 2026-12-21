// b64_reset: power-up hold, reset in both directions, HALT.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md section 7.  Two numbers are jbilander's, measured on
// the board (docs/THIRD_PARTY.md): the power-up hold of about 394 ms (2^25
// system clocks) and the 132 clocks of 7M for the RESET instruction.
//
//  - After configuration RESET and HALT are driven low for 2^PWRUP_BIT
//    clocks.  (A build with B64_IDE: and for as long as the IDE board's ROM is
//    on its way from the flash into the SDRAM.  The count stops at its half
//    until `ld_done`; the loader takes 13 ms, so on the board it never stops.)  Then both are let go, and the core leaves reset 16 clocks of
//    7M after both are seen high.
//  - RESET low from outside: the core is in reset for as long as the line is
//    low and 16 clocks of 7M more.
//  - The core's RESET instruction: once the bus master is idle, RESET (not
//    HALT) is driven low for 132 clocks of 7M.  The core is not reset.  No
//    bus access starts until the line is seen high again.  A line that stays
//    low for 32 clocks of 7M after it was let go is somebody else's reset.
//  - The core's `halted`: HALT is driven low until a reset.
//  - HALT low from outside, RESET high: no new bus access starts.
//
// RESET and HALT are open drain: the pin is driven low or not at all.
`default_nettype none

module b64_reset #(
    parameter integer PWRUP_BIT = 25,
    parameter integer PWRUP_FROM = 0     // the counter starts here (above 12x: the same time in more clocks)
) (
    input  wire clk,
    input  wire tick_r,
`ifdef B64_IDE
    input  wire ld_done,                 // b64_flash.v has finished
`endif
    input  wire reset_n_i, halt_n_i,     // pins
    output reg  reset_drv, halt_drv,     // 1: drive the pin low
    input  wire core_reset_out,
    input  wire core_halted,
    input  wire bus_idle,
    output wire pwr_ok,                  // the power-up hold is over
    output reg  core_rst,                // reset of the core and of everything that serves its ports
`ifdef CR68020_FPU
    (* keep *) output reg core_rst_b,    // (A10) the same once more, for the bus master: it stands at the pins
`endif
    output reg  amiga_rst,               // the RESET line is low, whoever drives it (autoconfig starts again)
    output reg  bus_hold,                // start no bus access
    output reg  halt_hold,               // HALT is low (whoever drives it): start no bus cycle
    output wire ri_active                // a RESET instruction's pulse is pending or running
);
    reg [PWRUP_BIT:0] pwrup = PWRUP_FROM;
    assign pwr_ok = pwrup[PWRUP_BIT];
`ifdef B64_IDE
    always @(posedge clk) if (!pwr_ok && (ld_done || !pwrup[PWRUP_BIT-1])) pwrup <= pwrup + 1'b1;
`else
    always @(posedge clk) if (!pwr_ok) pwrup <= pwrup + 1'b1;
`endif

    reg [1:0] s_rst = 2'b00, s_halt = 2'b00;
    always @(posedge clk) begin s_rst <= {s_rst[0], reset_n_i}; s_halt <= {s_halt[0], halt_n_i}; end
    wire rst_low = ~s_rst[1], halt_low = ~s_halt[1];

    // the RESET instruction
    reg       ro_q = 1'b0;
    reg       ri_pend = 1'b0, ri_drv = 1'b0, ri_rel = 1'b0;
    reg [7:0] ri_cnt = 8'd0;
    assign ri_active = ri_pend;
    wire      ext_low = rst_low & pwr_ok & ~ri_drv & ~ri_rel;

    reg [4:0] rc = 5'd16;                // clocks of 7M the core stays in reset after the lines are high
    initial begin reset_drv = 1'b1; halt_drv = 1'b1; core_rst = 1'b1; amiga_rst = 1'b1; bus_hold = 1'b1; halt_hold = 1'b1; end

`ifdef CR68020_FPU
    initial core_rst_b = 1'b1;
`endif

    always @(posedge clk) begin
        ro_q <= core_reset_out;
        if (core_reset_out && !ro_q) ri_pend <= 1'b1;
        if (tick_r) begin
            if (ri_pend && !ri_drv && !ri_rel && bus_idle) begin ri_drv <= 1'b1; ri_cnt <= 8'd131; end
            else if (ri_drv) begin
                if (ri_cnt == 8'd0) begin ri_drv <= 1'b0; ri_rel <= 1'b1; ri_cnt <= 8'd31; end
                else ri_cnt <= ri_cnt - 8'd1;
            end else if (ri_rel) begin
                // the line rises through the motherboard's pull-up
                if (!rst_low || ri_cnt == 8'd0) begin ri_rel <= 1'b0; ri_pend <= 1'b0; end
                else ri_cnt <= ri_cnt - 8'd1;
            end
        end
        if (!pwr_ok || ext_low) rc <= 5'd16;
        else if (tick_r && rc != 5'd0 && !rst_low && !halt_low) rc <= rc - 5'd1;
        core_rst  <= !pwr_ok || ext_low || rc != 5'd0;
`ifdef CR68020_FPU
        core_rst_b <= !pwr_ok || ext_low || rc != 5'd0;
`endif
        amiga_rst <= !pwr_ok || rst_low;
        bus_hold  <= ri_pend || halt_low || !pwr_ok;
        halt_hold <= halt_low;
        reset_drv <= !pwr_ok || ri_drv;
        halt_drv  <= !pwr_ok || core_halted;
        if (core_rst) begin ri_pend <= 1'b0; ri_drv <= 1'b0; ri_rel <= 1'b0; end
    end
endmodule
`default_nettype wire
