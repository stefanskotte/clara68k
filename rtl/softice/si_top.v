// si_top: top level of the design for the SoftIce module (LFE5UM-45F-8BG381C, one 32-bit SDRAM).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from the module's pin file and
// specification (CLAUDE.md lists them) and docs/SOFTICE.md.  NO SOFTICE BOARD EXISTS: nothing of this file
// has run on hardware.
//
// The design is b64_top.v, the one of the present module, unchanged in what it does on the 68000 socket.
// This file is what differs at the pins (docs/SOFTICE.md section 2):
//   - the port names are those of the module's pin file;
//   - the three lights are lit by a LOW pin;
//   - the debug channel's serial lines are exp[0] (out) and exp[1] (in) of the expansion header;
//   - the flash's data lines are fl_d[0] (to the flash) and fl_d[1] (from it);
//   - the memory has 32 data lines and four byte masks.  Without the define B64_SD32 the controller is the
//     present one: it uses the lower 16 lines, and the upper 16 are masked in every clock and never driven by
//     the memory (first figures, session SI1); with it b64_top.v has the 32-bit controller (b64_sdram32.v);
//   - what the design does not use is kept at rest: the display transmitter's inputs low, the radio's clock
//     low and its other lines inputs, the auxiliary channel's driver low, exp[2] and exp[3] inputs, and the
//     microcontroller's link inputs but for mcu_miso, which is driven HIGH: a low level there, while mcu_cs_n
//     is high, calls the microcontroller, and the pin file pulls the line down.
// An input that nothing reads has a buffer of its own with a `keep`, so that the pin gets the pin file's
// settings and is not left to the tools' defaults.  An inout that is only ever 1'bz would come out of the
// synthesis as a constant low driver, so no such port is written here.
`default_nettype none

module si_top #(
    parameter integer MUL = 12,
    parameter         SD_RD_EDGE = (MUL != 12)
) (
    input  wire        clk_12x, clk_7m, clk_25m,
    inout  wire [23:1] cpu_a,
    inout  wire [15:0] cpu_d,
    inout  wire        cpu_as_n, cpu_uds_n, cpu_lds_n, cpu_rw,
    inout  wire [2:0]  cpu_fc,
    inout  wire        cpu_vma_n,
    output wire        cpu_e, cpu_bg_n,
    input  wire        cpu_dtack_n, cpu_vpa_n, cpu_berr_n, cpu_br_n, cpu_bgack_n,
    input  wire [2:0]  cpu_ipl_n,
    inout  wire        cpu_reset_n, cpu_halt_n,
    input  wire        cfgin_n,
    output wire        cfgout_n,
    output wire        cbt_oe_d0_7_n, cbt_oe_d8_15_n, cbt_oe_ctl_hi_n, cbt_oe_a8_17_n, cbt_oe_a1_7_n,
    output wire [12:0] sdram_a,
    output wire [1:0]  sdram_ba,
    inout  wire [31:0] sdram_dq,
    output wire [3:0]  sdram_dqm,
    output wire        sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n,
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_d,
    output wire        fl_cs_n,
    inout  wire [1:0]  fl_d,
    output wire        led_r, led_g, led_b,
    inout  wire [3:0]  exp,
    // not used by this design
    input  wire        mcu_cs_n, mcu_mosi, mcu_sck,
    output wire        mcu_miso,
    output wire        hd_clk, hd_de, hd_hs, hd_vs,
    output wire [11:0] hd_d,
    output wire        wl_clk,
    input  wire        wl_cmd,
    input  wire [3:0]  wl_d,
    input  wire        aux_rx_p,
    output wire        aux_tx_p
);
    wire b_led_r, b_led_g, b_led_b, dbg_tx, dbg_rx, fl_mosi, fl_miso;

    b64_top #(.MUL(MUL), .SD_RD_EDGE(SD_RD_EDGE)) u (
        .clk_12x(clk_12x), .clk_7m(clk_7m),
        .cpu_a(cpu_a), .cpu_d(cpu_d), .cpu_as_n(cpu_as_n), .cpu_uds_n(cpu_uds_n), .cpu_lds_n(cpu_lds_n), .cpu_rw(cpu_rw),
        .cpu_fc(cpu_fc), .cpu_vma_n(cpu_vma_n), .cpu_e(cpu_e), .cpu_bg_n(cpu_bg_n),
        .cpu_dtack_n(cpu_dtack_n), .cpu_vpa_n(cpu_vpa_n), .cpu_berr_n(cpu_berr_n), .cpu_br_n(cpu_br_n), .cpu_bgack_n(cpu_bgack_n),
        .cpu_ipl_n(cpu_ipl_n), .cpu_reset_n(cpu_reset_n), .cpu_halt_n(cpu_halt_n),
        .cfgin_n(cfgin_n), .cfgout_n(cfgout_n),
        .cbt_oe_d0_7_n(cbt_oe_d0_7_n), .cbt_oe_d8_15_n(cbt_oe_d8_15_n), .cbt_oe_ctl_hi_n(cbt_oe_ctl_hi_n),
        .cbt_oe_a8_17_n(cbt_oe_a8_17_n), .cbt_oe_a1_7_n(cbt_oe_a1_7_n),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba),
`ifdef B64_SD32
        .sdram_dq(sdram_dq), .sdram_dqm(sdram_dqm),
`else
        .sdram_dq(sdram_dq[15:0]), .sdram_dqm(sdram_dqm[1:0]),
`endif
        .sdram_clk(sdram_clk), .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_d(sd_d),
        .flash_cs_n(fl_cs_n), .flash_mosi(fl_mosi), .flash_miso(fl_miso),
        .led_r(b_led_r), .led_g(b_led_g), .led_b(b_led_b),
        .uart_tx(dbg_tx), .uart_rx(dbg_rx));

`ifndef B64_SD32
    // the upper half of the memory's data lines: masked, so the memory never drives them; held low from here
    assign sdram_dqm[3:2] = 2'b11;
    assign sdram_dq[31:16] = 16'h0000;
`endif

    // the lights: lit when low
    assign led_r = ~b_led_r;
    assign led_g = ~b_led_g;
    assign led_b = ~b_led_b;

    // the flash: fl_d[0] to it, fl_d[1] from it
    OB u_fl0 (.I(fl_mosi), .O(fl_d[0]));
    IB u_fl1 (.I(fl_d[1]), .O(fl_miso));

    // the expansion header: the debug channel on exp[0] (out) and exp[1] (in); exp[2] and exp[3] inputs
    wire [1:0] exp_nc;
    OB u_exp0 (.I(dbg_tx), .O(exp[0]));
    IB u_exp1 (.I(exp[1]), .O(dbg_rx));
    (* keep *) IB u_exp2 (.I(exp[2]), .O(exp_nc[0]));
    (* keep *) IB u_exp3 (.I(exp[3]), .O(exp_nc[1]));

    // the microcontroller's link: not used; its data line out stays high (low would call the microcontroller)
    assign mcu_miso = 1'b1;
    wire [2:0] mcu_nc;
    (* keep *) IB u_mcu0 (.I(mcu_cs_n), .O(mcu_nc[0]));
    (* keep *) IB u_mcu1 (.I(mcu_mosi), .O(mcu_nc[1]));
    (* keep *) IB u_mcu2 (.I(mcu_sck),  .O(mcu_nc[2]));

    // the display transmitter: every input of it low
    assign hd_clk = 1'b0;
    assign hd_de  = 1'b0;
    assign hd_hs  = 1'b0;
    assign hd_vs  = 1'b0;
    assign hd_d   = 12'd0;

    // the radio: its clock low, the other lines inputs (the pin file's pull-ups hold them)
    assign wl_clk = 1'b0;
    wire [4:0] wl_nc;
    (* keep *) IB u_wl0 (.I(wl_cmd), .O(wl_nc[0]));
    genvar g;
    generate for (g = 0; g < 4; g = g + 1) begin : g_wl
        (* keep *) IB u_ib (.I(wl_d[g]), .O(wl_nc[g + 1]));
    end endgenerate

    // the auxiliary channel: the receiver is listened to by nothing, the driver stands still (low)
    wire aux_nc, c25_nc;
    (* keep *) IB u_aux (.I(aux_rx_p), .O(aux_nc));
    assign aux_tx_p = 1'b0;

    // the module's 25 MHz: not used
    (* keep *) IB u_c25 (.I(clk_25m), .O(c25_nc));

    wire _unused = &{1'b0, exp_nc, mcu_nc, wl_nc, aux_nc, c25_nc, 1'b0};
endmodule
`default_nettype wire
