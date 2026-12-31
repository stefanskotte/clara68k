// b64_top: top level of the cr68020 adapter for jbilander's Base64 Rev C
// with the iCESugar-Pro module (LFE5U-25F-6BG256C).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).  The
// port names are those of syn/adapter/base64_revc.lpf; the pins and their
// balls are described in docs/ADAPTER_SPEC.md section 2.
//
// Sessions A2 to A5: the core, the grid and E, reset, the decoder, the port
// logic, the Amiga bus master with interrupts, bus arbitration and the Chip
// RAM write queue, the SDRAM controller with its write buffer, the fast RAM
// (16 MB at $08000000 and the Zorro II board found by autoconfig), and the
// instruction and data caches in front of the SDRAM.  Session A6: the control
// board with the boot ROM, the MapROM bits and the mode bit (b64_ctl.v).  Session
// A7: the debug channel (b64_dbg.v) and the PLAIN build.  Row A12 (a build with
// B64_IDE defined, and nothing of it in any other build): the IDE board, an ATA
// disk on the module's SD card (b64_ide.v, b64_sdspi.v), with its ROM fetched
// from the configuration flash into the SDRAM (b64_flash.v); docs/IDE_SPEC.md.
// Session SI1 (a build with B64_SD32, and nothing of it in any other build): the memory with 32 data lines of
// the SoftIce module (rtl/softice/b64_sdram32.v under rtl/softice/si_top.v; docs/SOFTICE.md).  With B64_SOFTICE
// the disk's ROM is fetched from another place of the flash and is checked before it is shown.
`ifndef CR_ISIDE
`define CR_ISIDE 1     // (T2; docs/MMU_SPEC.md 12.8) 0: the instruction side as it was in revision 10
`endif
`default_nettype none

module b64_top #(
    // The system clock in multiples of 7M.  12: the board's clock as it comes.  14: made by a PLL
    // (b64_clk.v; specification 3.1).  16, 20, 22: the test speeds of session F1, by the same PLL (specification
    // 3.2: outside the design rule for the core's own paths; every constant below is a time and follows from MUL).
    parameter integer MUL = 12,
    parameter integer PWRUP_BIT = (MUL == 12) ? 25 : 26,    // power-up hold, 394 ms: 2^25 clocks at 12x;
    parameter integer PWRUP_FROM = (PWRUP_BIT == 26) ? 67108864 - 2796202 * MUL : 0,   // above it from here to 2^26
    // PHASE_OFS and DTACK_LAT at 12x: 1 and 3 since 26 December 2026 (docs/ADAPTER_SPEC.md 4.4; docs/LOG.md of that
    // day and of 24 December).  With 3 and 3, the pair until then, a DTACK that a 68000 still takes was missed on
    // real A500s; 1 and 3 takes it in the 68000's clock, was run on the owner's board, and costs no cells (the look
    // stays registered).  This is the one place for every 12x build: the 68020 and the 68030, with and without the
    // FPU and the IDE board; syn/busdef.sh checks that no build script or bench sets another pair unlisted.
    // At 14x nothing has changed (8 and 3 behind a 12x grid with 3; not tried on a board).  At 16x, 20x and 22x the
    // 12x grid in front of the PLL has the proven 1, and REF_STEP, M7_DLY, PHASE_OFS and DTACK_LAT belong together:
    // specification 3.2 has the table of settings and tools/fast/clkplan.py computes it.
    parameter [3:0]   PHASE_OFS = (MUL == 12) ? 4'd1 : (MUL == 14) ? 4'd8 : (MUL == 16) ? 4'd3 : 4'd5,   // b64_grid.v; above 12x it belongs to REF_STEP
    parameter [3:0]   OFS12 = (MUL == 14) ? 4'd3 : 4'd1,      // ... of the 12x grid in front of the PLL (b64_clk.v)
    parameter integer REF_STEP = (MUL == 14) ? 4 : (MUL == 22) ? 3 : 5,      // b64_clk.v: where the new clock stands against 7M
    parameter integer M7_DLY = (MUL == 16) ? 7 : (MUL == 20) ? 8 : (MUL == 22) ? 10 : 0,   // b64_clk.v: 7M's copy behind the reference
    parameter integer LOCK_BIT = 16,     // b64_clk.v
    parameter [3:0]   DTACK_LAT = (MUL == 16) ? 4'd4 : (MUL == 20) ? 4'd5 : (MUL == 22) ? 4'd6 : 4'd3,   // b64_bus.v, b64_grid.v; with PHASE_OFS (above)
    parameter [1:0]   IPL_SETTLE = 2'd3, // b64_bus.v
    parameter integer SD_INIT = 1425 * MUL,   // b64_sdram.v: clocks before the SDRAM's first command (200 us)
    parameter integer SD_REF = (160 * MUL) / 3,   // ... between two refreshes (7.52 us)
    parameter integer SD_CL = (MUL == 12) ? 2 : 3,   // ... CAS latency (2 needs a period of 10 ns)
    // b64_sdram.v: read data taken at the falling (0) or rising (1) edge, or (2) at the falling edge a clock later
    parameter         SD_RD_EDGE = (MUL != 12),
    // ... its waits in clocks (specification 3.2 and 12.5): tRP and tRCD (18 ns), tRC (60 ns), and a clock more behind a write (tRAS, 42 ns)
    parameter integer SD_TRP = (MUL > 14) ? 3 : 2,
    parameter integer SD_TRCD = (MUL > 14) ? 3 : 2,
    parameter integer SD_TRC = (MUL == 16) ? 7 : (MUL == 20) ? 9 : (MUL == 22) ? 10 : 6,
    parameter integer SD_TWRX = (MUL >= 20) ? 1 : 0,
    parameter         PLAIN = 0,         // 1: a 68000 replacement and nothing else: no boards, no fast RAM
    parameter         DEBUG = 1,         // the debug channel on the serial pins (b64_dbg.v)
    parameter integer DBG_BAUD = (MUL == 12) ? 739 : (MUL == 14) ? 862 : (MUL == 16) ? 985 : (MUL == 20) ? 1232 : 1355,    // ... clocks per bit (115,200 baud)
    parameter integer DBG_SEC = (85130000 / 12) * MUL + 85130000 % 12, // ... clocks per second
`ifdef B64_IDE
    parameter integer SDC_MS = (85130 * MUL) / 12,          // b64_sdspi.v: system clocks in a millisecond
    parameter integer IDE_HOLD = (MUL > 14) ? (1023 * MUL + 11) / 12 : 1023,   // b64_ide.v: the most clocks a read of the status is held: 12.02 us at every speed (used with B64_FAST)
    parameter integer GRN_BIT = 22,      // the green LED's own bit of that divider (a period of 1.18 s)
    parameter integer LED_BIT = 19,      // the disk light's frame is a period of this bit of the green LED's divider
    parameter integer SDC_OWN = 1,                          // b64_sdc.v: 1 the card's own mode is tried first (revision 12); 0 SPI mode only, as revision 11
    parameter integer IDE_RA = 1,                           // b64_ide.v: 1 the read stream stays open and the card's side reads ahead (revision 12)
    parameter integer SDC_NS = (MUL > 14) ? 8 : 4,          // ... clocks in a bit of the card's slow clock (25 MHz at most; the fast clock is twice that)
    parameter integer SDC_WFAST = 1,                        // ... 1: sectors are written at the fast clock too, with a card that took CMD59 (D2: 1 since bench test 0g passed on the board, 28 December 2026; 0: writes at the slow clock, as in set 5)
    parameter integer FL_Q = (MUL > 14) ? 2 : 1,            // b64_flash.v: a quarter of a bit, 1 or 2 clocks
`endif
`ifdef B64_SD32
    // (SI1; docs/SOFTICE.md section 3) b64_sdram32.v: clocks from an activate to a precharge (tRAS, 42 ns)
    parameter integer SD_TRAS = (MUL == 12) ? 4 : (MUL <= 16) ? 5 : 7,
    // ... how the long words of a read follow each other: 0 two clocks apart, 1 in successive clocks, 2 in
    // successive clocks for the data cache and two apart for the instruction cache (the form that was kept)
    parameter integer SD32_SEQ = 2,
    parameter integer SD32_WHOLD = 0,    // ... 1: a clock of rest behind every write (measured, not used)
`endif
    parameter integer DBG_WD = (MUL >= 20) ? 27 : 26        // ... its watchdog: 2^26 clocks without a bus cycle (2^27 from 20x on)
) (
    input  wire        clk_12x, clk_7m,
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
`ifdef B64_SD32
    inout  wire [31:0] sdram_dq,
    output wire [3:0]  sdram_dqm,
`else
    inout  wire [15:0] sdram_dq,
    output wire [1:0]  sdram_dqm,
`endif
    output wire        sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n,
`ifdef B64_IDE
    // the SD socket (revision 12: the card's own mode): the clock, the command line and the four data lines, each
    // driven only while this side sends on it (b64_sdc.v).  In a simulation every line is three ports (what is
    // driven, the line let go, the level at the pin); in a build it is the pin
    output wire        sd_clk,
`ifdef SYNTHESIS
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_d,
`else
    output wire        sd_cmd_o, sd_cmd_t,
    input  wire        sd_cmd_i,
    output wire [3:0]  sd_d_o, sd_d_t,
    input  wire [3:0]  sd_d_i,
`endif
    // the configuration flash after configuration; its clock leaves through USRMCLK
    output wire        flash_cs_n, flash_mosi,
    input  wire        flash_miso,
`else
    output wire        sd_clk,
    input  wire        sd_cmd,           // inputs until the SD stage: an inout that is only ever 1'bz
                                         // comes out of the synthesis as an output that is constantly low
    input  wire [3:0]  sd_d,
`endif
    output wire        led_r, led_g, led_b,
    output wire        uart_tx,
    input  wire        uart_rx
);
    wire clk, pin_7m, slip12;
    generate if (MUL == 12) begin : g_12x
        assign clk = clk_12x; assign pin_7m = clk_7m; assign slip12 = 1'b0;
    end else begin : g_pll
        wire s12;
        reg  [1:0] s = 2'b00;
`ifdef B64_FAST
        b64_clk #(.MUL(MUL), .OFS12(OFS12), .REF_STEP(REF_STEP), .M7_DLY(M7_DLY), .LOCK_BIT(LOCK_BIT)) u_clk (
`else
        b64_clk #(.MUL(MUL), .OFS12(OFS12), .REF_STEP(REF_STEP), .LOCK_BIT(LOCK_BIT)) u_clk (
`endif
            .clk_12x(clk_12x), .clk_7m(clk_7m), .clk(clk), .m7(pin_7m), .slip12(s12));
        always @(posedge clk) s <= {s[0], s12};
        assign slip12 = s[1];
    end endgenerate

    // Test bench only.  A build with B64_FAULTS defined has a register the bench can set; each bit
    // breaks one rule of the adapter, so that the regression can show that its checks notice
    // (tb/adapter/README.md lists the bits).  In every other build it is the constant zero.
`ifdef B64_FAULTS
    reg  [31:0] tb_fault = 32'd0;
`else
    wire [31:0] tb_fault = 32'd0;
`endif
    // (C1) the same for the cache switch (tb/adapter/README.md, "The cache switch"; b64_ports.v `fault_c`)
`ifdef B64_FAULTS
    reg  [11:0] tb_fault3 = 12'd0;
`else
    wire [11:0] tb_fault3 = 12'd0;
`endif
    // (F1) The test speeds are built with the define B64_FAST, which hands the SDRAM controller, the card's side
    // and the flash loader their settings for the speed.  Without it the three are instantiated with the text of
    // before, so a 12x or 14x build is the same circuit as before the test speeds, cell for cell (Yosys names a
    // module after its parameter list and maps in the order of the names: syn/fast/same12net.sh).  A speed above
    // 14x without the define does not build: the module below does not exist.
`ifndef B64_FAST
    generate if (MUL > 14) begin : g_need_fast
        b64_top_above_14x_needs_the_define_B64_FAST u_refused ();
    end endgenerate
`endif
    // (F1; B1: its own register, `fault4=` of the bench, since the cache switch has the third) one for the rules
    // of the test speeds: [3:0] b64_sdram.v (tRCD, tRC, tRAS, the late read), [4] b64_flash.v and [6:5]
    // b64_sdspi.v (its clocks); (D2) [24:20] b64_sdspi.v's check sums and search, [28:25] b64_ide.v's ring;
    // [31:29] the disk light (b64_led below; tb/led/README.md);
    // (R1; B1: [19:15], since D2 has bit 20) the bus master's rules of docs/ADAPTER_SPEC.md 4.11 (b64_bus.v `fault_r`)
`ifdef B64_FAULTS
    reg  [31:0] tb_fault4 = 32'd0;
`else
    wire [31:0] tb_fault4 = 32'd0;
`endif
`ifdef B64_IDE
    // the same for the IDE board (tb/ide/README.md): [13:1] and [31:23] b64_ide.v, [17:14] and [22:20] b64_sdspi.v,
    // [19:18] b64_flash.v
`ifdef B64_FAULTS
    reg  [31:0] tb_fault2 = 32'd0;
`else
    wire [31:0] tb_fault2 = 32'd0;
`endif
`endif

`ifndef B64_IDE
    // ------------------------------------------------------ not used yet
    assign sd_clk = 1'b0;
`endif

    // ---------------------------------------------------------------- SDRAM
    // the SDRAM's clock is the system clock inverted (specification 12.4)
    ODDRX1F u_sdclk (.D0(1'b0), .D1(1'b1), .SCLK(clk), .RST(1'b0), .Q(sdram_clk));
    wire        sd_ready, sd_rd_req, sd_rd_beat, sd_rd_done, wb_push, wb_room, wb_idle, sd_dq_oe;
    wire [22:0] sd_rd_addr;
    wire [1:0]  sd_rd_n, sd_rd_idx;
    wire [31:0] sd_rd_data;
    wire [58:0] wb_din;
`ifdef B64_IDE
    // (the write buffer is the loader's until it is done; the core is in reset for that long)
    wire        p_wb_push, fl_done, fl_ok, fl_push, fl_sck, fl_ts;
    wire [58:0] p_wb_din, fl_din;
    assign wb_push = p_wb_push | fl_push;
    assign wb_din  = fl_push ? fl_din : p_wb_din;
`ifdef B64_SOFTICE                       // (SI1) the SoftIce module: the ROM behind a larger configuration, and checked
    b64_flash #(.Q(FL_Q), .ADDR(32'h0018_0000)) u_flash (
`elsif B64_FAST
    b64_flash #(.Q(FL_Q)) u_flash (
`else
    b64_flash u_flash (
`endif
        .clk(clk), .sd_ready(sd_ready), .done(fl_done), .ok(fl_ok), .wb_push(fl_push), .wb_din(fl_din),
        .cs_n(flash_cs_n), .mosi(flash_mosi), .sck(fl_sck), .sck_ts(fl_ts), .miso(flash_miso), .fault({tb_fault4[4], tb_fault2[19:18]}));
    USRMCLK u_mclk (.USRMCLKI(fl_sck), .USRMCLKTS(fl_ts));
`endif
`ifdef B64_SD32
    // (SI1) the memory with 32 data lines: one controller for every speed, every register at a pin of the memory
    // in the pin's own cell (docs/SOFTICE.md section 3)
`ifdef B64_FAULTS
    reg  [2:0]  tb_fault5 = 3'd0;        // test bench only: b64_sdram32.v's fault[9:7]
`else
    wire [2:0]  tb_fault5 = 3'd0;
`endif
    wire [31:0] sd_dq_o, sd_dq_t, sd_dq_in;
    wire        dbg_ref, sd_rd_d;
    b64_sdram32 #(.INIT_CLKS(SD_INIT), .REF_CLKS(SD_REF), .CL(SD_CL), .RD_EDGE(SD_RD_EDGE),
                  .T_RP(SD_TRP), .T_RCD(SD_TRCD), .T_RC(SD_TRC), .T_RAS(SD_TRAS), .W_HOLD(SD32_WHOLD)) u_sdram (
        .clk(clk), .ready(sd_ready),
        .rd_req(sd_rd_req), .rd_addr(sd_rd_addr), .rd_n(sd_rd_n), .rd_seq(SD32_SEQ == 1 || (SD32_SEQ == 2 && sd_rd_d)),
        .rd_beat(sd_rd_beat), .rd_idx(sd_rd_idx), .rd_data(sd_rd_data), .rd_done(sd_rd_done),
        .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room), .wb_idle(wb_idle), .dbg_ref(dbg_ref),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .dq_o(sd_dq_o), .dq_oe(sd_dq_oe), .dq_t(sd_dq_t), .dq_i(sd_dq_in), .fault({tb_fault5, tb_fault4[3:0], tb_fault[10:8]}));
    genvar gdq;
    generate for (gdq = 0; gdq < 32; gdq = gdq + 1) begin : g_dq
        BB u_bb (.I(sd_dq_o[gdq]), .T(sd_dq_t[gdq]), .O(sd_dq_in[gdq]), .B(sdram_dq[gdq]));
    end endgenerate
`else
    wire [15:0] sd_dq_o;
    wire        dbg_ref;
`ifdef B64_FAST
    wire [15:0] sd_dq_t, sd_dq_in;
    b64_sdram #(.INIT_CLKS(SD_INIT), .REF_CLKS(SD_REF), .CL(SD_CL), .RD_EDGE(SD_RD_EDGE),
                .T_RP(SD_TRP), .T_RCD(SD_TRCD), .T_RC(SD_TRC), .T_WRX(SD_TWRX)) u_sdram (
`else
    b64_sdram #(.INIT_CLKS(SD_INIT), .REF_CLKS(SD_REF), .CL(SD_CL), .RD_EDGE(SD_RD_EDGE)) u_sdram (
`endif
        .clk(clk), .ready(sd_ready),
        .rd_req(sd_rd_req), .rd_addr(sd_rd_addr), .rd_n(sd_rd_n), .rd_beat(sd_rd_beat), .rd_idx(sd_rd_idx),
        .rd_data(sd_rd_data), .rd_done(sd_rd_done),
        .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room), .wb_idle(wb_idle), .dbg_ref(dbg_ref),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
`ifdef B64_FAST
        .dq_o(sd_dq_o), .dq_oe(sd_dq_oe), .dq_t(sd_dq_t), .dq_i(sd_dq_in), .fault({tb_fault4[3:0], tb_fault[10:8]}));
    // each data pin's enable from its own register in the pin's cell (b64_sdram.v), through the pin's buffer
    // itself, so that nothing stands between the pin and its three registers (out, enable, in)
    genvar gdq;
    generate for (gdq = 0; gdq < 16; gdq = gdq + 1) begin : g_dq
        BB u_bb (.I(sd_dq_o[gdq]), .T(sd_dq_t[gdq]), .O(sd_dq_in[gdq]), .B(sdram_dq[gdq]));
    end endgenerate
`else
        .dq_o(sd_dq_o), .dq_oe(sd_dq_oe), .dq_i(sdram_dq), .fault({tb_fault4[3:0], tb_fault[10:8]}));
    assign sdram_dq = sd_dq_oe ? sd_dq_o : 16'bz;
`endif
`endif

    // -------------------------------------------------------------- grid, E
    wire tick_r, tick_f, tick_s, locked, slip_g, e_q, e_vma, e_end;
    wire slipped = slip_g | slip12;
    b64_grid #(.MUL(MUL), .PHASE_OFS(PHASE_OFS), .DTACK_LAT(DTACK_LAT)) u_grid (
        .clk(clk), .clk_7m(pin_7m), .tick_r(tick_r), .tick_f(tick_f), .tick_s(tick_s),
        .locked(locked), .slipped(slip_g), .e_o(e_q), .e_vma(e_vma), .e_end(e_end));
    assign cpu_e = e_q;

    // ---------------------------------------------------------------- reset
    wire reset_drv, halt_drv, pwr_ok, core_rst, amiga_rst, bus_hold, halt_hold, ri_active, bus_idle;
    wire q_quiet;                        // the Chip RAM queue is empty and the ports have nothing with the bus master
    wire reset_out, halted;
`ifdef CR68020_FPU
    wire core_rst_b;                     // (a copy for the bus master; the build without the FPU stays as it was)
`else
    wire core_rst_b = core_rst;
`endif
    b64_reset #(.PWRUP_BIT(PWRUP_BIT), .PWRUP_FROM(PWRUP_FROM)) u_reset (
        .clk(clk), .tick_r(tick_r), .reset_n_i(cpu_reset_n), .halt_n_i(cpu_halt_n),
`ifdef B64_IDE
        .ld_done(fl_done),
`endif
        .reset_drv(reset_drv), .halt_drv(halt_drv), .core_reset_out(reset_out), .core_halted(halted),
        .bus_idle(bus_idle && q_quiet), .pwr_ok(pwr_ok), .core_rst(core_rst),
`ifdef CR68020_FPU
        .core_rst_b(core_rst_b),
`endif
        .amiga_rst(amiga_rst),
        .bus_hold(bus_hold), .halt_hold(halt_hold), .ri_active(ri_active));
    assign cpu_reset_n = reset_drv ? 1'b0 : 1'bz;
    assign cpu_halt_n  = halt_drv  ? 1'b0 : 1'bz;

    // ----------------------------------------------------------------- core
    wire        i_req, i_super, d_req, d_we, d_rmw, dbg_insn;
    wire        cache_en, cache_frz, cache_clr, cache_clre, cache_wr;
`ifdef CR68030
    wire        cache_den, cache_dfrz;
    wire        cache_dclr, cache_dclre, mmu_go, mmu_fd, mmu_rw, mmu_done, mmu_cfg;
    wire [1:0]  mmu_op;
    wire [2:0]  mmu_reg, mmu_mode, mmu_mask, mmu_fc;
    wire [63:0] mmu_wdata, mmu_rdata;
    wire [31:0] mmu_daddr;
    // (S5) the core's own ports, with logical addresses: the MMU block stands between them and the adapter's, which
    // keep their names (i_*, d_*) and are physical from here on
    wire        c_i_req, c_i_super, c_i_spec, c_i_ack, c_i_berr, c_i_ok, c_i_flt, c_d_req, c_d_we, c_d_rmw, c_d_ack, c_d_berr, mmu_aw;
    wire [31:2] c_i_addr;
    wire [31:0] c_d_addr, c_d_wdata, c_d_rdata;
    // (T2; docs/MMU_SPEC.md 12.8) the block's supervisor bit comes from the core's flip-flop for the fetch port (1: user)
    wire        c_i_super_s, c_i_usr;
    wire [31:2] i_xa;           // the block's address register and its choice, for the instruction cache's compares
    wire        i_xs;
    assign      c_i_super = (`CR_ISIDE != 0) ? ~c_i_usr : c_i_super_s;
    wire [1:0]  c_d_size, c_d_part;
    wire [31:8] c_d_pdata;      // (S6) with a bus error after a part of a read: the bytes already read
    wire [2:0]  c_d_fc;
    wire        d_walk, mmu_tr_on;
    wire        mmu_chg, pd_req, pd_fl, pi_req, pi_fl, pi_en, pd_go;      // (S9) the faster form: the block's words for the caches
    // (S9b, O-242) The data port's acknowledge and bus error reach the core from two registers of b64_ports.v
    // (c_d_ack, c_d_berr), not through the block's gate behind the adapter's own (g_d_ack, g_d_berr: still made by the
    // block, and compared with the registers in every clock of a simulation, below).
    wire        g_d_ack, g_d_berr, c_d_nak, c_d_fnx;
`endif
    wire [31:0] cache_caar, d_addr, d_wdata, dbg_pc, i_rdata, d_rdata;
    wire [31:2] i_addr;
    wire [1:0]  d_size;
    wire [2:0]  d_fc;
    wire        i_ack, i_berr, d_ack, d_berr, d_avec;
    wire [2:0]  ipl;
    wire        ipl_gate, ipl7;
    // no interrupt is shown while an access that can take a request away is in progress (b64_ports.v).
    // Level 7 is passed on: the core takes it on its edge, and a gap would make a second edge.
`ifdef CR68030
    // (S5) With the MMU block between the core and the adapter, an access reaches the adapter some clocks after
    // the core asked for it (the look-up of a translation, or a search of the tables), and the core runs on in
    // those clocks: a handler's move to the status register can execute while its write that takes the request
    // away is still inside the block, where b64_ports.v does not see it yet.  The level is therefore hidden
    // from the core's own request on: `ipl_blk` covers an access from the clock in which the core asks to the
    // clock in which the block shows it to the adapter (a table search's own accesses do not count), and from
    // there b64_ports.v hides it as before.  Without translation (`mmu_tr_on` low) `ipl_blk` stays low and nothing
    // changes.
    reg         c_dq = 1'b0, ipl_blk_r = 1'b0;
    wire        d_shown  = d_req && !d_walk;
    // (from registers only: the block's own request, which comes late in the clock, is not on the way to the core.
    // With TC's E set a request that the block passes in the same clock is hidden for that one clock by b64_ports.v too)
    wire        c_drise  = c_d_req && !c_dq && mmu_tr_on;
    wire        ipl_blk  = c_drise || ipl_blk_r;
    always @(posedge clk) begin
        c_dq      <= c_d_req && !core_rst;
        ipl_blk_r <= (c_drise || ipl_blk_r) && !d_shown && !c_d_ack && !c_d_berr && !core_rst;
    end
    wire [2:0]  ipl_core = ((ipl_gate || ipl_blk) && !ipl7 && !tb_fault[2]) ? 3'd0 : ipl;
`else
    wire [2:0]  ipl_core = (ipl_gate && !ipl7 && !tb_fault[2]) ? 3'd0 : ipl;
`endif
    // The core is synthesized as a unit of its own (measured in session A2: flattened into the
    // adapter, its logic came out up to two levels deeper).
    // (A14b, the branch predictor: no jump into the ROM space, $F80000-$FFFFFF and $E00000-$E7FFFF, is guessed, so
    // that no word of it is fetched before the program goes there: requirement W-1, docs/ADAPTER_SPEC.md 8.1.  That
    // holds with MapROM active too, when those addresses are SDRAM: the core does not know the map.)
    (* keep_hierarchy *) cr68020 #(
        .PRED_X0M(16'hFFF8), .PRED_X0V(16'h00F8), .PRED_X1M(16'hFFF8), .PRED_X1V(16'h00E0)
    ) core (
        .clk(clk), .rst(core_rst),
`ifdef CR68030
        .i_req(c_i_req), .i_addr(c_i_addr), .i_super(c_i_super_s), .i_usr(c_i_usr), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(i_berr),
        .d_req(c_d_req), .d_we(c_d_we), .d_addr(c_d_addr), .d_size(c_d_size), .d_wdata(c_d_wdata), .d_fc(c_d_fc),
        .d_rmw(c_d_rmw), .d_ack(c_d_ack), .d_rdata(c_d_rdata), .d_berr(c_d_berr), .d_avec(d_avec),
`else
        .i_req(i_req), .i_addr(i_addr), .i_super(i_super), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(i_berr),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(d_fc),
        .d_rmw(d_rmw), .d_ack(d_ack), .d_rdata(d_rdata), .d_berr(d_berr), .d_avec(d_avec),
`endif
        .ipl(ipl_core), .reset_out(reset_out), .halted(halted), .dbg_insn(dbg_insn), .dbg_pc(dbg_pc),
        .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre),
        .cache_caar(cache_caar), .cache_wr(cache_wr)
`ifdef CR68030
        // the core as a 68030 (docs/MMU_SPEC.md section 16, session S3): its MMU control port
        , .cache_den(cache_den), .cache_dfrz(cache_dfrz), .cache_dclr(cache_dclr), .cache_dclre(cache_dclre), .i_spec(c_i_spec), .d_part(c_d_part), .d_pdata(c_d_pdata), .mmu_aw(mmu_aw), .i_ok(c_i_ok), .i_flt(c_i_flt),
        .mmu_go(mmu_go), .mmu_op(mmu_op), .mmu_reg(mmu_reg), .mmu_fd(mmu_fd), .mmu_wdata(mmu_wdata), .mmu_mode(mmu_mode),
        .mmu_mask(mmu_mask), .mmu_fc(mmu_fc), .mmu_rw(mmu_rw), .mmu_rdata(mmu_rdata), .mmu_done(mmu_done),
        .mmu_cfg(mmu_cfg), .mmu_daddr(mmu_daddr)
`endif
        );
`ifdef CR68030
    // The MMU block (rtl/mmu/, docs/MMU_SPEC.md section 12; session S5), in the simple form: between the core's two
    // ports and everything of the adapter.  With TC's E clear both ports pass in the request's own clock, through
    // one choice whose selects are registers.  The adapter behind it is the 68020 build's and sees physical
    // addresses only.  The data cache is never stale, so the two pulses of CACR's CD and CED bits are not used.
    // A search's own accesses (d_walk) go where their addresses say, like any access (O-102 is not answered).
    cr030_mmu u_mmu (
        .clk(clk), .rst(core_rst),
        .c_i_req(c_i_req), .c_i_addr(c_i_addr), .c_i_super(c_i_super), .c_i_spec(c_i_spec), .c_i_ack(c_i_ack), .c_i_berr(c_i_berr), .c_i_ok(c_i_ok), .c_i_flt(c_i_flt),
        .c_d_req(c_d_req), .c_d_we(c_d_we), .c_d_addr(c_d_addr), .c_d_size(c_d_size), .c_d_wdata(c_d_wdata), .c_d_fc(c_d_fc),
        .c_d_rmw(c_d_rmw), .c_d_ack(g_d_ack), .c_d_berr(g_d_berr), .c_d_part(c_d_part), .c_d_rdata(c_d_rdata), .c_d_pdata(c_d_pdata),
        .mmu_go(mmu_go), .mmu_op(mmu_op), .mmu_reg(mmu_reg), .mmu_fd(mmu_fd), .mmu_wdata(mmu_wdata), .mmu_mode(mmu_mode),
        .mmu_mask(mmu_mask), .mmu_fc(mmu_fc), .mmu_rw(mmu_rw), .mmu_rdata(mmu_rdata), .mmu_done(mmu_done),
        .mmu_cfg(mmu_cfg), .mmu_daddr(mmu_daddr), .mmu_aw(mmu_aw),
        .a_i_req(i_req), .a_i_addr(i_addr), .a_i_xa(i_xa), .a_i_xs(i_xs), .a_i_super(i_super), .a_i_ack(i_ack), .a_i_berr(i_berr),
        .a_d_req(d_req), .a_d_we(d_we), .a_d_addr(d_addr), .a_d_size(d_size), .a_d_wdata(d_wdata), .a_d_fc(d_fc),
        .a_d_rmw(d_rmw), .a_d_walk(d_walk), .a_d_ack(d_ack), .a_d_berr(d_berr), .a_d_rdata(d_rdata),
        .x_own(), .x_low(), .x_adr(), .x_chg(mmu_chg), .tr_on(mmu_tr_on),
        .pd_req(pd_req), .pd_fl(pd_fl), .pi_req(pi_req), .pi_fl(pi_fl), .pi_en(pi_en), .pd_go(pd_go),
        .c_d_nak(c_d_nak), .c_d_fnx(c_d_fnx));
    wire _unused3 = &{1'b0, cache_dclr, cache_dclre, d_walk, mmu_tr_on, g_d_ack, g_d_berr, 1'b0};
`ifndef SYNTHESIS
    // (S9b; in simulation only) every bench stops in the clock in which the core's acknowledge or bus error, from the
    // registers of b64_ports.v, is not what the block's gate behind the adapter's answers gives
    always @(posedge clk)
        if (!core_rst && (c_d_ack !== g_d_ack || c_d_berr !== g_d_berr)) begin
            $display("b64_top: the data port's answer from the registers (ack %b, berr %b) is not the block's gate's (%b, %b)",
                     c_d_ack, c_d_berr, g_d_ack, g_d_berr);
            $stop;
        end
`endif
`endif

    // ------------------------------------------------- the adapter's boards
    wire        acfg_on, z2_on, ac_wr;
    wire        own;                     // the adapter owns the Amiga bus (the bus master, below)
    wire [3:0]  z2_base, z2_mbs;
    wire [15:0] z2_map;
    wire [7:0]  ac_wr_byte, io_base;
    wire        io_on;
    wire [15:0] ac_rd_w;
`ifdef B64_IDE
    wire        ide_on, ide_hit, ide_ld;
    wire [7:0]  ide_base;
    wire [31:0] ide_ld_data;
`endif
    b64_zorro u_zorro (
        .clk(clk), .amiga_rst(amiga_rst), .cfgin_n(cfgin_n | (PLAIN != 0)), .cfgout_n(cfgout_n),
        .rd_a(d_addr[7:1]), .rd_w(ac_rd_w), .wr(ac_wr), .wr_a(d_addr[7:1]), .wr_byte(ac_wr_byte),
        .acfg_on(acfg_on), .z2_on(z2_on), .z2_base(z2_base), .z2_mbs(z2_mbs), .z2_map(z2_map),
`ifdef B64_IDE
        .rom_ok(fl_ok), .ide_on(ide_on), .ide_base(ide_base),
`endif
        .io_on(io_on), .io_base(io_base));

    // the control board: boot ROM, MapROM bits, the mode bit
    wire        d_own, ctl_start, ctl_ld, ctl_chg, maprom_load, maprom_on, mode_strict, rst_vec;
    wire [31:0] ctl_ld_data;
    b64_ctl u_ctl (
        .clk(clk), .amiga_rst(amiga_rst), .core_rst(core_rst),
`ifdef B64_IDE
        .start(ctl_start && !ide_hit),
`else
        .start(ctl_start),
`endif
        .d_addr(d_addr[15:0]), .d_size(d_size), .d_we(d_we), .d_wdata(d_wdata[15:0]),
        .d_done(d_ack | d_berr), .ld(ctl_ld), .ld_data(ctl_ld_data),
        .maprom_load(maprom_load), .maprom_on(maprom_on), .strict(mode_strict), .vec(rst_vec), .chg(ctl_chg),
        .fault(tb_fault[25:20]));

    // -------------------------------------------------------------- decoder
    // (an instruction fetch from $E80000 while a board waits there, or from the control board,
    // goes to the Amiga bus: nothing runs code from the autoconfig registers, and the boot ROM's
    // code is run from the copy that the system makes of it)
    wire        i_bus, d_bus, d_iack, d_chipq, d_ami, i_sd, d_sd, d_sdw, d_acfg, d_none;
    wire [22:0] i_sda, d_sda;
    b64_decode #(.PLAIN(PLAIN)) u_idec (
        .addr({i_addr, 2'b00}), .we(1'b0), .fc({i_super, 2'b10}),
        .z2_map(z2_map), .z2_base(z2_base), .acfg_on(1'b0), .io_on(1'b0), .io_base(8'd0),
`ifdef B64_IDE
        .ide_on(1'b0), .ide_base(8'd0),
`endif
        .maprom_load(1'b0), .maprom_on(maprom_on), .vec(1'b0),
        .sel_bus(i_bus), .sel_sdram(i_sd), .sel_own(), .sel_acfg(), .sel_iack(), .sel_none(), .sdw(), .chipq(), .ami(), .sd_addr(i_sda));
    // (A10) The data decoder has the boards' places in registers of its own: those of b64_zorro.v stand where
    // the configuration is written, and the decoder belongs between the core and the ports.  They follow one
    // clock later; the write that changes them is an access itself, and the next one is further away.
    (* keep *) reg [15:0] dz_map = 16'd0;
    (* keep *) reg [3:0]  dz_base = 4'd0;
    (* keep *) reg [7:0]  dz_io = 8'd0;
    (* keep *) reg        dz_acfg = 1'b0, dz_ion = 1'b0;
    always @(posedge clk) begin dz_map <= z2_map; dz_base <= z2_base; dz_io <= io_base; dz_acfg <= acfg_on; dz_ion <= io_on; end
`ifdef B64_IDE
    (* keep *) reg [7:0]  dz_ide = 8'd0;
    (* keep *) reg        dz_ideon = 1'b0;
    always @(posedge clk) begin dz_ide <= ide_base; dz_ideon <= ide_on; end
    // an access to the adapter's own 64 KB (sel_own) is the IDE board's if its address is that board's
    assign ide_hit = dz_ideon && d_addr[23:16] == dz_ide;
`endif
    b64_decode #(.PLAIN(PLAIN)) u_ddec (
        .addr(d_addr), .we(d_we), .fc(d_fc),
        .z2_map(dz_map), .z2_base(dz_base), .acfg_on(dz_acfg), .io_on(dz_ion), .io_base(dz_io),
`ifdef B64_IDE
        .ide_on(dz_ideon), .ide_base(dz_ide),
`endif
        .maprom_load(maprom_load | (tb_fault[25] & maprom_on)), .maprom_on(maprom_on), .vec(rst_vec),
        .sel_bus(d_bus), .sel_sdram(d_sd), .sel_own(d_own), .sel_acfg(d_acfg), .sel_iack(d_iack), .sel_none(d_none), .sdw(d_sdw), .chipq(d_chipq), .ami(d_ami), .sd_addr(d_sda));

    // -------------------------------------------------------- cache control
    // The map of addresses to the SDRAM changes when a board is configured or reset and when
    // the control board's registers are written: the instruction cache's address registers are
    // emptied.  `map_chg` is high in the first clock in which the decoders see the new state
    // (b64_ctl.v; docs/ADAPTER_ARCH.md R-17), or earlier.
    reg         map_chg = 1'b0;
    wire [10:0] cache_ev;                 // for the bench only
    always @(posedge clk) map_chg <= amiga_rst | ac_wr | ctl_chg;

    // ---------------------------------------------------------------- ports
    wire        ab_req, ab_we, ab_done, ab_ok_nx, ab_berr, ab_iack, ab_avec, ab_stl;
    wire [23:0] ab_addr;
    wire [1:0]  ab_size;
    wire [31:0] ab_wdata, ab_rdata;
    wire [2:0]  ab_fc;
    wire        dbg_qf;
    wire [31:2] dbg_fa;
`ifdef B64_IDE
    // ------------------------------------------- the IDE board and its disk
    wire        ide_xw, ide_xb;
    wire [13:0] ide_xa;
    wire        sdc_starting, sdc_present, sdc_req, sdc_ack, sdc_err, sdc_bw;
    wire [31:0] sdc_sectors, sdc_lba;
    wire [1:0]  sdc_kind, sdc_sess;
    wire [2:0]  sdc_slot;
    wire [11:0] sdc_ba;
    wire [7:0]  sdc_bwd, sdc_brd;
    wire [15:0] sdc_dbg;
    wire [7:0]  ide_dbg;
    wire        sdc_cmd_o, sdc_cmd_t, sdc_cmd_i;
    wire [3:0]  sdc_dat_o, sdc_dat_t, sdc_dat_i;
`ifdef B64_FAST
    b64_ide #(.HOLD(IDE_HOLD), .RA(IDE_RA)) u_ide (
`else
    b64_ide #(.RA(IDE_RA)) u_ide (
`endif
        .clk(clk), .amiga_rst(amiga_rst), .core_rst(core_rst),
        .p_start(ctl_start && ide_hit), .p_addr(d_addr[15:0]), .p_size(d_size), .p_we(d_we), .p_wdata(d_wdata),
        .ld(ide_ld), .ld_data(ide_ld_data),
        .x_want(ide_xw), .x_addr(ide_xa), .x_beat(ide_xb), .x_data(sd_rd_data),
        .sd_starting(sdc_starting), .sd_present(sdc_present), .sd_sectors(sdc_sectors),
        .sd_req(sdc_req), .sd_kind(sdc_kind), .sd_lba(sdc_lba), .sd_slot(sdc_slot), .sd_ack(sdc_ack), .sd_err(sdc_err),
        .sd_sess(sdc_sess), .cb_we(sdc_bw), .cb_addr(sdc_ba), .cb_wd(sdc_bwd), .cb_rd(sdc_brd),
        .dbg(ide_dbg), .rest(), .fault(tb_fault2[13:1]), .fault_q(tb_fault2[31:23]), .fault_r(tb_fault4[28:25]),
        .fault_a({tb_fault2[0], tb_fault4[14:13]}));
    b64_sdc #(.MS(SDC_MS), .NS(SDC_NS), .WFAST(SDC_WFAST), .OWN(SDC_OWN)) u_sdc (
        .clk(clk), .starting(sdc_starting), .present(sdc_present), .sectors(sdc_sectors),
        .req(sdc_req), .kind(sdc_kind), .lba(sdc_lba), .slot(sdc_slot), .ack(sdc_ack), .err(sdc_err), .sess(sdc_sess),
        .bw(sdc_bw), .baddr(sdc_ba), .bwd(sdc_bwd), .brd(sdc_brd),
        .sd_clk(sd_clk), .cmd_o(sdc_cmd_o), .cmd_t(sdc_cmd_t), .cmd_i(sdc_cmd_i), .dat_o(sdc_dat_o), .dat_t(sdc_dat_t), .dat_i(sdc_dat_i),
        .dbg(sdc_dbg), .fault({tb_fault4[12:9], tb_fault4[24:20], tb_fault4[6:5], tb_fault2[22:20], tb_fault2[17:14]}));
`ifdef SYNTHESIS
    BB u_bb_cmd (.I(sdc_cmd_o), .T(sdc_cmd_t), .O(sdc_cmd_i), .B(sd_cmd));
    genvar gsd;
    generate for (gsd = 0; gsd < 4; gsd = gsd + 1) begin : g_sdd
        BB u_bb (.I(sdc_dat_o[gsd]), .T(sdc_dat_t[gsd]), .O(sdc_dat_i[gsd]), .B(sd_d[gsd]));
    end endgenerate
`else
    assign sd_cmd_o = sdc_cmd_o;
    assign sd_cmd_t = sdc_cmd_t;
    assign sdc_cmd_i = sd_cmd_i;
    assign sd_d_o = sdc_dat_o;
    assign sd_d_t = sdc_dat_t;
    assign sdc_dat_i = sd_d_i;
`endif
    // the debug channel's item `ide` (specification 15.1): the ROM is there, the board is configured, a card is
    // there, the card is still starting; the board's base; the last command; three bits that say whether a read,
    // a write or a wait has failed; the fast clock's sampling point (without a card: where its start-up stopped);
    // the card's clock (D2, revision 9: 8 the fast clock is in use, 4 the card has switched to high speed, 2 a
    // transfer went wrong at the fast clock and the slow one is used since, 1 the card checks check sums).
    // Revision 12 (S4): with a card, the sampling point's five bits are 16 for four data lines plus the point (0
    // to 15); the card's clock's bit 1 says that the card is in its own mode (0: SPI mode)
    wire [4:0]  dbg_sdc5 = (sdc_present || sdc_starting) ? {sdc_dbg[14], sdc_dbg[6:3]} : sdc_dbg[7:3];
    wire [31:0] dbg_ide = {fl_ok, ide_on, sdc_present, sdc_starting, ide_base, ide_dbg,
                           sdc_dbg[2:0], dbg_sdc5, sdc_dbg[11:9], sdc_dbg[15]};
`endif
    b64_ports u_ports (
        .clk(clk), .rst(core_rst),
        .i_req(i_req), .i_addr(i_addr), .i_super(i_super), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(i_berr),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(d_fc),
        .d_rmw(d_rmw), .d_ack(d_ack), .d_rdata(d_rdata), .d_berr(d_berr), .d_avec(d_avec),
        .i_bus(i_bus), .d_bus(d_bus), .d_iack(d_iack), .d_none(d_none), .d_chipq(d_chipq), .d_ami(d_ami),
        .i_sd(i_sd), .i_sda(i_sda), .d_sd(d_sd), .d_sdw(d_sdw), .d_sda(d_sda), .d_acfg(d_acfg),
        .hold_new(ri_active), .quiet(q_quiet), .fault({tb_fault[31:28], tb_fault[27], tb_fault[23:0]}), .dbg_qf(dbg_qf), .dbg_fa(dbg_fa), .ev(cache_ev), .own(own),
        .sd_rd_req(sd_rd_req), .sd_rd_addr(sd_rd_addr), .sd_rd_n(sd_rd_n), .sd_rd_beat(sd_rd_beat), .sd_rd_done(sd_rd_done),
        .sd_rd_data(sd_rd_data), .sd_rd_idx(sd_rd_idx),
`ifdef B64_SD32
        .sd_rd_d(sd_rd_d),
`endif
        .strict(mode_strict), .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre),
        // (C1) the cache switch: every write of CACR, and the RESET instruction while the core executes it
        .cache_wr(cache_wr), .sw_rst(reset_out), .fault_c(tb_fault3),
`ifdef CR68030
        .cache_den(cache_den), .cache_dfrz(cache_dfrz),
        // (the marks go when the translation changes and when the map of addresses to the SDRAM does)
        .d_pk(pd_req), .d_pkf(pd_fl), .d_pkg(pd_go), .i_pk(pi_req), .i_pkf(pi_fl), .i_pke(pi_en), .i_ca(c_i_addr), .i_xa(i_xa), .i_xs(i_xs), .pk_clr(mmu_chg | map_chg),
        .g_nak(c_d_nak), .g_walk(d_walk), .g_fnx(c_d_fnx), .c_ack(c_d_ack), .c_berr(c_d_berr),
`endif
`ifdef B64_IDE
        .cache_caar(cache_caar), .map_chg(map_chg), .wb_push(p_wb_push), .wb_din(p_wb_din), .wb_room(wb_room),
        .ac_rd_w(ac_rd_w), .ac_wr(ac_wr), .ac_wr_byte(ac_wr_byte),
        .d_own(d_own), .ctl_start(ctl_start), .ctl_ld(ctl_ld | ide_ld), .ctl_ld_data(ide_ld ? ide_ld_data : ctl_ld_data),
        .x_rd_want(ide_xw), .x_rd_addr(ide_xa), .x_rd_beat(ide_xb),
`else
        .cache_caar(cache_caar), .map_chg(map_chg), .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room),
        .ac_rd_w(ac_rd_w), .ac_wr(ac_wr), .ac_wr_byte(ac_wr_byte),
        .d_own(d_own), .ctl_start(ctl_start), .ctl_ld(ctl_ld), .ctl_ld_data(ctl_ld_data),
`endif
        .ab_req(ab_req), .ab_addr(ab_addr), .ab_size(ab_size), .ab_we(ab_we), .ab_wdata(ab_wdata), .ab_fc(ab_fc),
        .ab_iack(ab_iack), .ab_stl(ab_stl), .ipl_gate(ipl_gate), .ab_done(ab_done), .ab_ok_nx(ab_ok_nx), .ab_berr(ab_berr), .ab_avec(ab_avec), .ab_rdata(ab_rdata));

    // ----------------------------------------------------------- bus master
    wire [23:1] a_q;
    wire [15:0] d_q;
    wire        d_oe, as_q, uds_q, lds_q, rw_q, vma_q, dsw_on, bg_q;
    wire [2:0]  fc_q;
    reg         hold_q = 1'b1;
    // The RESET instruction does not hold the bus master any more: the ports take nothing new
    // while it waits (hold_new), the queue drains, and the pulse starts when all is quiet.
    always @(posedge clk) hold_q <= ~pwr_ok | ~locked;
    wire        dbg_beg, dbg_cap, dbg_fin, dbg_uds_n, dbg_lds_n;
    wire [1:0]  dbg_how;
    wire [23:1] dbg_a;
    wire [15:0] dbg_d;
    // (R1) LATE: how late after the rising edge of 7M an access may still begin (docs/ADAPTER_SPEC.md 4.11): the
    // system clocks that leave the function code 100 ns before AS (41 ns of a clock of 7M's 141)
    localparam [3:0] BUS_LATE = (MUL * 41) / 141;
    b64_bus #(.IPL_SETTLE(IPL_SETTLE), .CAP_NOW(DTACK_LAT == 4'd2), .LATE(BUS_LATE)) u_bus (
        .clk(clk), .tick_r(tick_r), .tick_f(tick_f), .tick_s(tick_s), .e_vma(e_vma), .e_end(e_end),
        .req(ab_req), .addr(ab_addr), .size(ab_size), .we(ab_we), .wdata(ab_wdata), .fc(ab_fc), .iack(ab_iack), .stl(ab_stl),
        .done(ab_done), .ok_nx(ab_ok_nx), .berr(ab_berr), .avec(ab_avec), .rdata(ab_rdata), .hold(hold_q), .halt(halt_hold), .lock(d_rmw), .en(pwr_ok),
        .abort(core_rst_b), .idle(bus_idle),
        .a_o(a_q), .d_o(d_q), .d_oe(d_oe), .d_i(cpu_d), .as_n_o(as_q), .uds_n_o(uds_q), .lds_n_o(lds_q),
        .rw_o(rw_q), .vma_n_o(vma_q), .fc_o(fc_q),
        .dtack_n_i(cpu_dtack_n), .vpa_n_i(cpu_vpa_n), .berr_n_i(cpu_berr_n), .dsw_on(dsw_on),
        .br_n_i(cpu_br_n), .bgack_n_i(cpu_bgack_n), .bg_n_o(bg_q), .own(own),
        .ipl_n_i(cpu_ipl_n), .ipl(ipl), .ipl7(ipl7),
        .dbg_beg(dbg_beg), .dbg_cap(dbg_cap), .dbg_fin(dbg_fin), .dbg_how(dbg_how), .dbg_a(dbg_a), .dbg_uds_n(dbg_uds_n),
        .dbg_lds_n(dbg_lds_n), .dbg_d(dbg_d), .fault({tb_fault[26], tb_fault[7:0]}), .fault_r(tb_fault4[19:15]));

    // The adapter drives the bus while it owns it: from the end of the power-up hold on, and not
    // while the bus is granted to another master.  `own` falls one clock before the BG pin goes
    // low.  The switch enables come from registers, one clock after `own` (so with the BG pin):
    // the pins stop driving one clock before the switches go off, and drive their idle levels
    // one clock before the switches go on.
    assign cpu_bg_n = bg_q;
    wire drv = own;
    reg  asw_n = 1'b1, dsw_n = 1'b1;
    always @(posedge clk) begin asw_n <= ~own; dsw_n <= ~(own & dsw_on); end
    assign cpu_a     = drv ? a_q   : 23'bz;
    assign cpu_as_n  = drv ? as_q  : 1'bz;
    assign cpu_uds_n = drv ? uds_q : 1'bz;
    assign cpu_lds_n = drv ? lds_q : 1'bz;
    assign cpu_rw    = drv ? rw_q  : 1'bz;
    assign cpu_fc    = drv ? fc_q  : 3'bz;
    assign cpu_vma_n = drv ? vma_q : 1'bz;
    assign cpu_d     = (drv & d_oe) ? d_q : 16'bz;
    assign cbt_oe_d0_7_n = dsw_n; assign cbt_oe_d8_15_n = dsw_n;
    assign cbt_oe_ctl_hi_n = asw_n; assign cbt_oe_a8_17_n = asw_n; assign cbt_oe_a1_7_n = asw_n;

    // ----------------------------------------------------------------- LEDs
    // green: blinks while 7M is there; red: the core has halted or the grid slipped; blue: the core runs
    reg [22:0] blink = 23'd0;
    always @(posedge clk) if (tick_r && locked) blink <= blink + 23'd1;
`ifdef B64_IDE
    // green blinks four times after the FPGA is loaded and is dark from then on (specification 15.3; b64_green is
    // at the end of this file)
    b64_green u_green (.clk(clk), .ph(blink[GRN_BIT]), .led(led_g), .fault(tb_fault4[8:7]));
    // red is the disk light as well (specification 15.2; b64_led is at the end of this file): it only listens
    b64_led u_led (.clk(clk), .ph(blink[LED_BIT]), .act(sdc_req), .steady(halted | slipped), .led(led_r), .fault(tb_fault4[31:29]));
`else
    assign led_g = blink[22];
    assign led_r = halted | slipped;
`endif
    assign led_b = ~core_rst;

    // ------------------------------------------------------- debug channel
    // It only looks: its one output is the serial pin (specification section 15.1).
    // The item `b` (version 2 of the lines): first digit DBG_REV, the design's revision; second digit 1 with the FPU,
    // and 2 more for the 68030 (below).
    // DBG_REV is raised here, by hand, each time bitstreams of changed RTL are built for the board
    // (the list is in specification 15.1).  1: the timing round of 20 December 2026.
    // 2: the IDE board (a build with B64_IDE), 21 December 2026; the builds without it stay 1.
    // 3: the IDE board with the card's start-up limit at 1.5 s (b64_sdspi.v), the same day.
    // 4: the IDE board reads the card's status after every write (b64_sdspi.v, b64_ide.v), the same day.
    // 5: the IDE board's inputs behind registers, one clock more per access to it (b64_ide.v; O-100), 22 December 2026.
    // 6: the IDE board shows its ROM at every address from RESET until the first write to a register (b64_ide.v),
    //    26 December 2026: the board of revision 5 did not boot by itself.
    // 7: used twice, by two sessions that ran side by side, for two different designs, neither with the other's
    //    part: on the 12x files of session D1 it says that the IDE board holds a read of the status register while
    //    BSY is set, 1,023 clocks at most (b64_ide.v; docs/IDE_SPEC.md section 2), 27 December 2026; on the files
    //    of session F1 (16x, 20x, 22x) it says only that the file is one of the test speeds, without that hold.
    // 8: the one design with everything (session B1, 28 December 2026), at every speed: the held read of the
    //    status (12.02 us at most at every speed: IDE_HOLD above), the disk light, the cache switch (CACR's enable
    //    and freeze bits switch the caches; docs/CACHE_SWITCH.md) and, in a build with B64_FAST, the test speeds.
    // 9: the disk of session D2 (28 December 2026; docs/IDE_SPEC.md revision 9): the card's clock doubled where
    //    the search finds a sampling point, check sums on every command and block, two buffers as a ring of eight
    //    sectors; the `ide` item's last digit is now `sp`, the card's clock.
    // 10: the one design of 29 December 2026 (session B1, branch b1-one): revision 9's disk with writes at the
    //    fast clock, the faster Chip RAM of session R1 (docs/ADAPTER_SPEC.md 4.11) and, in the 68030, session
    //    X1's repair of the restart behind a bus error (rhold in cr68020.v).  b=A3 with the 68030 and the FPU.
    // 11: revision 10 with the instruction side's registers from shorter cones (session T2, 29 December 2026;
    //    docs/MMU_SPEC.md 12.8): the same behaviour in every clock.  b=B3 with the 68030 and the FPU.
`ifdef B64_IDE
    // 12: the disk of session S4 (29 December 2026; docs/IDE_SPEC.md revision 12): the card in its own mode with
    //    four data lines where it will (b64_sdc.v), the read stream that stays open with eight sectors read
    //    ahead (b64_ide.v).  b=C3 with the 68030 and the FPU.
    localparam [3:0] DBG_REV = 4'd12;
`else
    localparam [3:0] DBG_REV = 4'd1;
`endif
`ifdef CR68020_FPU
    localparam       DBG_FPU = 1'b1;
`else
    localparam       DBG_FPU = 1'b0;
`endif
    // (26 December 2026) the second digit also says which processor the build has: 2 is added for the 68030 with its
    // MMU (CR68030), so 0 and 1 are the 68020 without and with the FPU, 2 and 3 the 68030 without and with it.
`ifdef CR68030
    localparam       DBG_030 = 1'b1;
`else
    localparam       DBG_030 = 1'b0;
`endif
    // (F1) the id's last digit: 4 12x, 5 14x, 6 16x, 7 20x, 8 22x; 3 more (9, A, B) when the SDRAM's read data are taken
    // at the falling edge a clock later (SD_RD_EDGE 2; the edge bit is then 0)
    localparam [3:0] DBG_SPD = ((MUL == 12) ? 4'd4 : (MUL == 14) ? 4'd5 : (MUL == 16) ? 4'd6 : (MUL == 20) ? 4'd7 : 4'd8) +
                               ((SD_RD_EDGE == 2) ? 4'd3 : 4'd0);
    generate if (DEBUG) begin : g_dbg
        (* keep_hierarchy *) b64_dbg #(
            .ID({PHASE_OFS, DTACK_LAT, IPL_SETTLE, SD_RD_EDGE == 1, PLAIN != 0, DBG_SPD}),
            .BUILD({DBG_REV, 2'd0, DBG_030, DBG_FPU}),
            .BAUD(DBG_BAUD), .SEC(DBG_SEC), .REF(SD_REF), .WD(DBG_WD)) u_dbg (
            .clk(clk), .tick_r(tick_r), .beg(dbg_beg), .cap(dbg_cap), .fin(dbg_fin), .how(dbg_how),
            .a(dbg_a), .we(ab_we), .uds_n(dbg_uds_n), .lds_n(dbg_lds_n), .fc(ab_fc), .d(dbg_d), .ipl(ipl), .own(own),
            .locked(locked), .slipped(slipped), .core_rst(core_rst), .halted(halted), .ri(ri_active), .amiga_rst(amiga_rst),
            .pins({cpu_reset_n, cpu_halt_n, cpu_br_n, cpu_bgack_n, cfgin_n}),
            .z2_on(z2_on), .z2_base(z2_base), .z2_mbs(z2_mbs), .io_on(io_on), .io_base(io_base), .acfg_on(acfg_on),
            .map({mode_strict, maprom_on, maprom_load}),
            .sd_ready(sd_ready), .ref_due(dbg_ref), .sd_rd_req(sd_rd_req), .q_full(dbg_qf), .fa(dbg_fa),
`ifdef B64_IDE
            .ide(dbg_ide),
`endif
            .rx(uart_rx), .tx(uart_tx));
    end else begin : g_nodbg
        assign uart_tx = 1'b1;
    end endgenerate

`ifdef B64_IDE
    wire _unused2 = &{1'b0, sdc_dbg, ide_dbg, tb_fault2, 1'b0};
    wire _unused = &{1'b0, cache_ev,
`else
    wire _unused = &{1'b0, sd_cmd, sd_d, cache_ev,
`endif tb_fault4[14:9], dbg_insn, dbg_pc, uart_rx, ri_active, sd_ready, wb_idle, 1'b0};
endmodule
`default_nettype wire

`ifdef B64_IDE
// b64_led: the disk light (docs/ADAPTER_SPEC.md section 15.2; session L1, 28 December 2026).  Only in a build
// with B64_IDE.  Written from scratch for this project (clean-room rule in CLAUDE.md).
//
// The module's red LED, which is steady while the core is halted or the grid has slipped (`steady`), flashes
// besides while the disk asks the card for something (`act`: the request line from b64_ide.v to b64_sdspi.v, a
// register's output).  `ph` is a bit of the divider that blinks the green LED; a frame is one period of it and
// begins where it falls.  Activity is remembered (`seen`) until the frame ends; at the start of a frame it is
// taken over (`show`) and the light is on for the frame's first half, the half in which `ph` is low, here
// counted on `ph_q` so that the half begins with what was taken over and not one clock before.  So one access
// of any length gives a flash of half a frame, and activity without end gives half a frame on and half a frame
// dark.  `steady` wins in every clock.
//
// It only listens: nothing reads its registers but the LED's pin.  Three flip-flops.
`default_nettype none
module b64_led (
    input  wire       clk,
    input  wire       ph,
    input  wire       act,
    input  wire       steady,
    output wire       led,
    input  wire [2:0] fault              // test bench only (the constant zero in every build for a board): 1 the light
                                         // is always on, 2 never on, 3 a flash hides the steady light, 4 the light
                                         // follows the request line itself (no fixed length), 5 it does not go dark
                                         // in the second half, 6 activity in the first clock of a frame is lost,
                                         // 7 activity is never forgotten
);
    reg  ph_q = 1'b0, seen = 1'b0, show = 1'b0;
    wire nf = ph_q & ~ph;                // the first clock of a frame
    always @(posedge clk) begin
        ph_q <= ph;
        if (nf) begin show <= seen | (act && fault != 3'd6); seen <= fault == 3'd7 ? (seen | act) : 1'b0; end
        else if (act) seen <= 1'b1;
    end
    wire flash = show & ~ph_q;
    assign led = fault == 3'd1 ? 1'b1 : fault == 3'd2 ? 1'b0 : fault == 3'd3 ? (show ? ~ph_q : steady) :
                 fault == 3'd4 ? (steady | act) : fault == 3'd5 ? (steady | show) : (steady | flash);
endmodule
`default_nettype wire

// b64_green: the green LED (docs/ADAPTER_SPEC.md section 15.3; session D2, 28 December 2026; the owner's decision
// passed on by the coordinator that day).  Only in a build with B64_IDE.  Written from scratch for this project.
//
// `ph` is the bit of the divider that used to be the green LED itself: it counts periods of 7M while the PLL is
// locked.  Green shows it for its first four periods (four flashes of 0.59 s in the 4.7 s after the FPGA is
// loaded and 7M is there) and is dark from then on.  There is no reset input: nothing but loading the FPGA
// begins the four flashes again.  Four flip-flops.
`default_nettype none
module b64_green (
    input  wire       clk,
    input  wire       ph,
    output wire       led,
    input  wire [1:0] fault              // test bench only (the constant zero in every build for a board): 1 it
                                         // blinks for ever (the light until this session), 2 it stops after two
                                         // flashes, 3 it stays lit when it stops
);
    reg       ph_q = 1'b0;
    reg [2:0] n = 3'd0;                  // periods that are over; 4: done
    wire      done = fault == 2'd2 ? (n[2] | n[1]) : n[2];
    always @(posedge clk) begin
        ph_q <= ph;
        if (ph_q && !ph && !done) n <= n + 3'd1;
    end
    assign led = fault == 2'd1 ? ph : fault == 2'd3 ? (ph | done) : (ph & ~done);
endmodule
`default_nettype wire
`endif
