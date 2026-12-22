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
`default_nettype none

module b64_top #(
    // The system clock in multiples of 7M.  12: the board's clock as it comes.  14: made by a PLL
    // (b64_clk.v; specification 3.1).  Everything that counts clocks follows from it.
    parameter integer MUL = 12,
    parameter integer PWRUP_BIT = (MUL == 12) ? 25 : 26,    // power-up hold, 394 ms: 2^25 clocks at 12x;
    parameter integer PWRUP_FROM = (PWRUP_BIT == 26) ? 67108864 - 2796202 * MUL : 0,   // above it from here to 2^26
    parameter [3:0]   PHASE_OFS = (MUL == 12) ? 4'd3 : 4'd8,   // b64_grid.v; above 12x it belongs to REF_STEP
    parameter [3:0]   OFS12 = 4'd3,      // ... of the 12x grid in front of the PLL (b64_clk.v)
    parameter integer REF_STEP = 4,      // b64_clk.v: where the new clock stands against 7M
    parameter integer LOCK_BIT = 16,     // b64_clk.v
    parameter [3:0]   DTACK_LAT = 4'd3,
    parameter [1:0]   IPL_SETTLE = 2'd3, // b64_bus.v
    parameter integer SD_INIT = 1425 * MUL,   // b64_sdram.v: clocks before the SDRAM's first command (200 us)
    parameter integer SD_REF = (160 * MUL) / 3,   // ... between two refreshes (7.52 us)
    parameter integer SD_CL = (MUL == 12) ? 2 : 3,   // ... CAS latency (2 needs a period of 10 ns)
    parameter         SD_RD_EDGE = (MUL != 12),     // b64_sdram.v: read data taken at the falling (0) or rising (1) edge
    parameter         PLAIN = 0,         // 1: a 68000 replacement and nothing else: no boards, no fast RAM
    parameter         DEBUG = 1,         // the debug channel on the serial pins (b64_dbg.v)
    parameter integer DBG_BAUD = (MUL == 12) ? 739 : (MUL == 14) ? 862 : 985,    // ... clocks per bit (115,200 baud)
    parameter integer DBG_SEC = (85130000 / 12) * MUL + 85130000 % 12, // ... clocks per second
`ifdef B64_IDE
    parameter integer SDC_MS = (85130 * MUL) / 12,          // b64_sdspi.v: system clocks in a millisecond
`endif
    parameter integer DBG_WD = 26        // ... its watchdog: 2^26 clocks without a bus cycle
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
    inout  wire [15:0] sdram_dq,
    output wire [1:0]  sdram_dqm,
    output wire        sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n,
`ifdef B64_IDE
    // the SD socket in SPI mode: the clock, the data to the card (the socket's CMD), the card's data
    // (DAT0; DAT1 and DAT2 are not used) and the chip select (DAT3, ball G12)
    output wire        sd_clk, sd_cmd, sd_cs_n,
    input  wire [2:0]  sd_d,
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
        b64_clk #(.MUL(MUL), .OFS12(OFS12), .REF_STEP(REF_STEP), .LOCK_BIT(LOCK_BIT)) u_clk (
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
`ifdef B64_IDE
    // the same for the IDE board (tb/ide/README.md): [13:1] b64_ide.v, [17:14] b64_sdspi.v, [19:18] b64_flash.v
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
    b64_flash u_flash (
        .clk(clk), .sd_ready(sd_ready), .done(fl_done), .ok(fl_ok), .wb_push(fl_push), .wb_din(fl_din),
        .cs_n(flash_cs_n), .mosi(flash_mosi), .sck(fl_sck), .sck_ts(fl_ts), .miso(flash_miso), .fault(tb_fault2[19:18]));
    USRMCLK u_mclk (.USRMCLKI(fl_sck), .USRMCLKTS(fl_ts));
`endif
    wire [15:0] sd_dq_o;
    wire        dbg_ref;
    b64_sdram #(.INIT_CLKS(SD_INIT), .REF_CLKS(SD_REF), .CL(SD_CL), .RD_EDGE(SD_RD_EDGE)) u_sdram (
        .clk(clk), .ready(sd_ready),
        .rd_req(sd_rd_req), .rd_addr(sd_rd_addr), .rd_n(sd_rd_n), .rd_beat(sd_rd_beat), .rd_idx(sd_rd_idx),
        .rd_data(sd_rd_data), .rd_done(sd_rd_done),
        .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room), .wb_idle(wb_idle), .dbg_ref(dbg_ref),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .dq_o(sd_dq_o), .dq_oe(sd_dq_oe), .dq_i(sdram_dq), .fault(tb_fault[10:8]));
    assign sdram_dq = sd_dq_oe ? sd_dq_o : 16'bz;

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
    wire        cache_en, cache_frz, cache_clr, cache_clre;
    wire [31:0] cache_caar, d_addr, d_wdata, dbg_pc, i_rdata, d_rdata;
    wire [31:2] i_addr;
    wire [1:0]  d_size;
    wire [2:0]  d_fc;
    wire        i_ack, i_berr, d_ack, d_berr, d_avec;
`ifdef B64_MMU
    // (the 68030 timing trial, docs/TRIAL_68030.md: thrown away)  c_*: the data port as the core drives it, with
    // logical addresses.  d_*: what the adapter sees: the core's access, or the stand-in MMU's (b64_mmu.v).
    wire        c_req, c_we, c_rmw, c_ack, c_berr;
    wire [31:0] c_addr, c_wdata;
    wire [1:0]  c_size;
    wire [2:0]  c_fc;
    wire        m_own, m_desc, m_req_r, m_we, c_en, lgc, ack_blk, m_cberr, x_ok, x_wok, lmiss, mmu_act, mmu_chg;
    wire [31:0] m_addr, m_wdata, m_rdata;
    wire        m_rd;
    wire [14:0] nmask;
    wire        xi_req, xi_super, xi_done, xi_berr, xi_same, xi_id, x_bus, x_sd;
    wire [31:2] xi_addr, xi_pq;
    wire [31:8] xi_pa;
    wire [22:0] x_sda;
    assign d_addr  = m_own ? m_addr : c_addr;                 // the choice in front of the data port
    assign d_we    = m_desc ? m_we : c_we;
    assign d_size  = m_desc ? 2'd2 : c_size;
    assign d_wdata = m_desc ? m_wdata : c_wdata;
    assign d_fc    = m_desc ? 3'b101 : c_fc;
    assign d_rmw   = c_rmw && !m_desc;
    assign d_req   = (c_req && c_en) || m_req_r;
`endif
    wire [2:0]  ipl;
    wire        ipl_gate, ipl7;
    // no interrupt is shown while an access that can take a request away is in progress (b64_ports.v).
    // Level 7 is passed on: the core takes it on its edge, and a gap would make a second edge.
    wire [2:0]  ipl_core = (ipl_gate && !ipl7 && !tb_fault[2]) ? 3'd0 : ipl;
    // The core is synthesized as a unit of its own (measured in session A2: flattened into the
    // adapter, its logic came out up to two levels deeper).
    // (A14b, the branch predictor: no jump into the ROM space, $F80000-$FFFFFF and $E00000-$E7FFFF, is guessed, so
    // that no word of it is fetched before the program goes there: requirement W-1, docs/ADAPTER_SPEC.md 8.1.  That
    // holds with MapROM active too, when those addresses are SDRAM: the core does not know the map.)
    (* keep_hierarchy *) cr68020 #(
        .PRED_X0M(16'hFFF8), .PRED_X0V(16'h00F8), .PRED_X1M(16'hFFF8), .PRED_X1V(16'h00E0)
    ) core (
        .clk(clk), .rst(core_rst),
        .i_req(i_req), .i_addr(i_addr), .i_super(i_super), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(i_berr),
`ifdef B64_MMU
        .d_req(c_req), .d_we(c_we), .d_addr(c_addr), .d_size(c_size), .d_wdata(c_wdata), .d_fc(c_fc),
        .d_rmw(c_rmw), .d_ack(c_ack), .d_rdata(d_rdata), .d_berr(c_berr), .d_avec(d_avec),
`else
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(d_fc),
        .d_rmw(d_rmw), .d_ack(d_ack), .d_rdata(d_rdata), .d_berr(d_berr), .d_avec(d_avec),
`endif
        .ipl(ipl_core), .reset_out(reset_out), .halted(halted), .dbg_insn(dbg_insn), .dbg_pc(dbg_pc),
        .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre),
        .cache_caar(cache_caar));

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
`ifdef B64_MMU
        // (remedy 2) the boards take what the core shows: the last address byte is never translated, and a descriptor's access never comes here
        .rd_a(c_addr[7:1]), .rd_w(ac_rd_w), .wr(ac_wr), .wr_a(c_addr[7:1]), .wr_byte(ac_wr_byte),
`else
        .rd_a(d_addr[7:1]), .rd_w(ac_rd_w), .wr(ac_wr), .wr_a(d_addr[7:1]), .wr_byte(ac_wr_byte),
`endif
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
`ifdef B64_MMU
        .d_addr({d_addr[15:8], c_addr[7:0]}), .d_size(c_size), .d_we(c_we), .d_wdata(c_wdata[15:0]),
`else
        .d_addr(d_addr[15:0]), .d_size(d_size), .d_we(d_we), .d_wdata(d_wdata[15:0]),
`endif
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
`ifdef B64_MMU
    assign ide_hit = dz_ideon && (m_own ? m_addr[23:16] == dz_ide : c_addr[23:16] == dz_ide);
`else
    assign ide_hit = dz_ideon && d_addr[23:16] == dz_ide;
`endif
`endif
`ifdef B64_MMU
    // (remedy 2 of the trial) Two decoders, one on the core's address and one on the MMU's (a register), and the
    // choice behind them: the core's address reaches its decoder as in the 68020.  A descriptor of the search is
    // never read from the adapter's own boards: there it reads as zero.
    wire        c_bus, c_sd, c_own, c_acfg, c_iack, c_none, c_sdw, c_chipq, c_ami;
    wire        n_bus, n_sd, n_own, n_acfg, n_iack, n_none, n_sdw, n_chipq, n_ami;
    wire [22:0] c_sda, n_sda;
    b64_decode #(.PLAIN(PLAIN)) u_ddec (
        .addr(c_addr), .we(c_we), .fc(c_fc),
        .z2_map(dz_map), .z2_base(dz_base), .acfg_on(dz_acfg), .io_on(dz_ion), .io_base(dz_io),
`ifdef B64_IDE
        .ide_on(dz_ideon), .ide_base(dz_ide),
`endif
        .maprom_load(maprom_load | (tb_fault[25] & maprom_on)), .maprom_on(maprom_on), .vec(rst_vec),
        .sel_bus(c_bus), .sel_sdram(c_sd), .sel_own(c_own), .sel_acfg(c_acfg), .sel_iack(c_iack), .sel_none(c_none), .sdw(c_sdw), .chipq(c_chipq), .ami(c_ami), .sd_addr(c_sda));
    b64_decode #(.PLAIN(PLAIN)) u_mdec (
        .addr(m_addr), .we(d_we), .fc(d_fc),
        .z2_map(dz_map), .z2_base(dz_base), .acfg_on(dz_acfg), .io_on(dz_ion), .io_base(dz_io),
`ifdef B64_IDE
        .ide_on(dz_ideon), .ide_base(dz_ide),
`endif
        .maprom_load(maprom_load | (tb_fault[25] & maprom_on)), .maprom_on(maprom_on), .vec(rst_vec),
        .sel_bus(n_bus), .sel_sdram(n_sd), .sel_own(n_own), .sel_acfg(n_acfg), .sel_iack(n_iack), .sel_none(n_none), .sdw(n_sdw), .chipq(n_chipq), .ami(n_ami), .sd_addr(n_sda));
    assign d_bus   = m_own ? n_bus : c_bus;
    assign d_sd    = m_own ? n_sd : c_sd;
    assign d_own   = m_own ? n_own && !m_desc : c_own;
    assign d_acfg  = m_own ? n_acfg && !m_desc : c_acfg;
    assign d_iack  = m_own ? n_iack : c_iack;
    assign d_none  = m_own ? n_none || (m_desc && (n_own || n_acfg)) : c_none;
    assign d_sdw   = m_own ? n_sdw : c_sdw;
    assign d_chipq = m_own ? n_chipq : c_chipq;
    assign d_ami   = m_own ? n_ami : c_ami;
    assign d_sda   = m_own ? n_sda : c_sda;
`else
    b64_decode #(.PLAIN(PLAIN)) u_ddec (
        .addr(d_addr), .we(d_we), .fc(d_fc),
        .z2_map(dz_map), .z2_base(dz_base), .acfg_on(dz_acfg), .io_on(dz_ion), .io_base(dz_io),
`ifdef B64_IDE
        .ide_on(dz_ideon), .ide_base(dz_ide),
`endif
        .maprom_load(maprom_load | (tb_fault[25] & maprom_on)), .maprom_on(maprom_on), .vec(rst_vec),
        .sel_bus(d_bus), .sel_sdram(d_sd), .sel_own(d_own), .sel_acfg(d_acfg), .sel_iack(d_iack), .sel_none(d_none), .sdw(d_sdw), .chipq(d_chipq), .ami(d_ami), .sd_addr(d_sda));
`endif

    // -------------------------------------------------------- cache control
    // The map of addresses to the SDRAM changes when a board is configured or reset and when
    // the control board's registers are written: the instruction cache's address registers are
    // emptied.  `map_chg` is high in the first clock in which the decoders see the new state
    // (b64_ctl.v; docs/ADAPTER_ARCH.md R-17), or earlier.
    reg         map_chg = 1'b0;
    wire [9:0]  cache_ev;                 // for the bench only
`ifdef B64_MMU
    always @(posedge clk) map_chg <= amiga_rst | ac_wr | ctl_chg | mmu_chg;
    // the stand-in MMU.  Its registers are written and read by data accesses with function code 4 at $FCxxxxxx
    // (the trial's hook: the core has no PMOVE); nothing in the regressions makes one.
    wire        m_hook = c_req && c_fc == 3'b100 && c_addr[31:24] == 8'hFC;
    reg         m_hook_q = 1'b0;
    always @(posedge clk) m_hook_q <= m_hook && !core_rst;
    (* keep_hierarchy *) b64_mmu u_mmu (
        .clk(clk), .rst(core_rst),
        .reg_wr_i(m_hook && !m_hook_q && c_we), .reg_sel(c_addr[5:2]), .reg_wd_i(c_wdata), .reg_rd(m_rdata),
        .c_req(c_req), .c_we(c_we), .c_rmw(c_rmw), .c_addr(c_addr), .c_fc(c_fc),
        .lmiss(lmiss), .p_ack(d_ack), .p_berr(d_berr), .p_rdata(d_rdata),
        .m_own(m_own), .m_desc(m_desc), .m_req_r(m_req_r), .m_addr(m_addr), .m_we(m_we), .m_wdata(m_wdata),
        .c_en(c_en), .lgc(lgc), .ack_blk(ack_blk), .m_cberr(m_cberr), .x_ok(x_ok), .x_wok(x_wok),
        .xi_req(xi_req), .xi_addr(xi_addr), .xi_super(xi_super), .xi_done(xi_done), .xi_berr(xi_berr), .xi_pa(xi_pa),
        .xi_same(xi_same), .xi_id(xi_id),
        .mmu_act(mmu_act), .mmu_chg(mmu_chg), .nmask(nmask));
    assign m_rd = m_hook_q;
    // the place of a translated fetch (the instruction cache's register of its physical address)
    b64_decode #(.PLAIN(PLAIN)) u_xdec (
        .addr({xi_pq, 2'b00}), .we(1'b0), .fc(3'b110),
        .z2_map(z2_map), .z2_base(z2_base), .acfg_on(1'b0), .io_on(1'b0), .io_base(8'd0),
`ifdef B64_IDE
        .ide_on(1'b0), .ide_base(8'd0),
`endif
        .maprom_load(1'b0), .maprom_on(maprom_on), .vec(1'b0),
        .sel_bus(x_bus), .sel_sdram(x_sd), .sel_own(), .sel_acfg(), .sel_iack(), .sel_none(), .sdw(), .chipq(), .ami(), .sd_addr(x_sda));
`else
    always @(posedge clk) map_chg <= amiga_rst | ac_wr | ctl_chg;
`endif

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
    wire [1:0]  sdc_kind, sdc_slot, sdc_sess;
    wire [10:0] sdc_ba;
    wire [7:0]  sdc_bwd, sdc_brd;
    wire [24:0] sdc_dbg;
    wire [19:0] ide_dbg;
`ifdef A20_R3
    reg         ide_st_q = 1'b0, ide_we_q;
    reg  [15:0] ide_a_q;
    reg  [1:0]  ide_sz_q;
    reg  [31:0] ide_wd_q;
    always @(posedge clk) begin
        ide_st_q <= ctl_start && ide_hit;
        ide_a_q <= {d_addr[15:8], c_addr[7:0]}; ide_sz_q <= c_size; ide_we_q <= c_we; ide_wd_q <= c_wdata;
    end
`endif
    b64_ide u_ide (
        .clk(clk), .amiga_rst(amiga_rst), .core_rst(core_rst),
`ifdef B64_MMU
`ifdef A20_R3
        // (remedy 3 of the trial) the IDE board takes its access from registers, one clock later
        .start(ide_st_q), .d_addr(ide_a_q), .d_size(ide_sz_q), .d_we(ide_we_q), .d_wdata(ide_wd_q),
`else
        .start(ctl_start && ide_hit), .d_addr({d_addr[15:8], c_addr[7:0]}), .d_size(c_size), .d_we(c_we), .d_wdata(c_wdata),
`endif
`else
        .start(ctl_start && ide_hit), .d_addr(d_addr[15:0]), .d_size(d_size), .d_we(d_we), .d_wdata(d_wdata),
`endif
        .ld(ide_ld), .ld_data(ide_ld_data),
        .x_want(ide_xw), .x_addr(ide_xa), .x_beat(ide_xb), .x_data(sd_rd_data),
        .sd_starting(sdc_starting), .sd_present(sdc_present), .sd_sectors(sdc_sectors),
        .sd_req(sdc_req), .sd_kind(sdc_kind), .sd_lba(sdc_lba), .sd_slot(sdc_slot), .sd_ack(sdc_ack), .sd_err(sdc_err),
        .sd_sess(sdc_sess), .cb_we(sdc_bw), .cb_addr(sdc_ba), .cb_wd(sdc_bwd), .cb_rd(sdc_brd),
        .dbg(ide_dbg), .fault(tb_fault2[13:1]));
    b64_sdspi #(.MS(SDC_MS)) u_sdc (
        .clk(clk), .starting(sdc_starting), .present(sdc_present), .sectors(sdc_sectors),
        .req(sdc_req), .kind(sdc_kind), .lba(sdc_lba), .slot(sdc_slot), .ack(sdc_ack), .err(sdc_err), .sess(sdc_sess),
        .bw(sdc_bw), .baddr(sdc_ba), .bwd(sdc_bwd), .brd(sdc_brd),
        .sd_clk(sd_clk), .sd_mosi(sd_cmd), .sd_cs_n(sd_cs_n), .sd_miso(sd_d[0]),
        .dbg(sdc_dbg), .fault({tb_fault2[22:20], tb_fault2[17:14]}));
    // the debug channel's item `ide` (specification 15.1): the ROM is there, the board is configured, a card is
    // there, the card is still starting; the board's base; the last command; where the card's start-up stopped,
    // under three bits that say whether a read, a write or a wait has failed; commands refused
    wire [31:0] dbg_ide = {fl_ok, ide_on, sdc_present, sdc_starting, ide_base, ide_dbg[7:0],
                           sdc_dbg[11:8] != 4'd0, sdc_dbg[7:4] != 4'd0, sdc_dbg[3:0] != 4'd0, sdc_dbg[24:20], ide_dbg[19:16]};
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
        .strict(mode_strict), .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre),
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
`ifdef B64_MMU
        .c_req(c_req), .c_we(c_we), .c_hi(c_addr[31:8]), .k_fc(c_fc & {3{mmu_act}}), .lgc(lgc), .ack_blk(ack_blk), .m_cberr(m_cberr),
        .x_ok(x_ok), .x_wok(x_wok), .m_rd(m_rd), .m_rdata(m_rdata), .c_ack(c_ack), .c_berr(c_berr), .lmiss(lmiss),
        .mmu_act(mmu_act), .nmask(nmask), .xi_req(xi_req), .xi_addr(xi_addr), .xi_super(xi_super), .xi_done(xi_done),
        .xi_berr(xi_berr), .xi_pa(xi_pa), .xi_same(xi_same), .xi_id(xi_id), .xi_pq(xi_pq), .xd_bus(x_bus), .xd_sd(x_sd), .xd_sda(x_sda),
`endif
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
    b64_bus #(.IPL_SETTLE(IPL_SETTLE), .CAP_NOW(DTACK_LAT == 4'd2)) u_bus (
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
        .dbg_lds_n(dbg_lds_n), .dbg_d(dbg_d), .fault({tb_fault[26], tb_fault[7:0]}));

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
    assign led_g = blink[22];
    assign led_r = halted | slipped;
    assign led_b = ~core_rst;

    // ------------------------------------------------------- debug channel
    // It only looks: its one output is the serial pin (specification section 15.1).
    // The item `b` (version 2 of the lines): first digit DBG_REV, the design's revision; second digit 1 with the FPU.
    // DBG_REV is raised here, by hand, each time bitstreams of changed RTL are built for the board
    // (the list is in specification 15.1).  1: the timing round of 20 December 2026.
    // 2: the IDE board (a build with B64_IDE), 21 December 2026; the builds without it stay 1.
    // 3: the IDE board with the card's start-up limit at 1.5 s (b64_sdspi.v), the same day.
    // 4: the IDE board reads the card's status after every write (b64_sdspi.v, b64_ide.v), the same day.
`ifdef B64_IDE
    localparam [3:0] DBG_REV = 4'd4;
`else
    localparam [3:0] DBG_REV = 4'd1;
`endif
`ifdef CR68020_FPU
    localparam       DBG_FPU = 1'b1;
`else
    localparam       DBG_FPU = 1'b0;
`endif
    generate if (DEBUG) begin : g_dbg
        (* keep_hierarchy *) b64_dbg #(
            .ID({PHASE_OFS, DTACK_LAT, IPL_SETTLE, SD_RD_EDGE != 0, PLAIN != 0, (MUL == 12) ? 4'd4 : (MUL == 14) ? 4'd5 : 4'd6}),
            .BUILD({DBG_REV, 3'd0, DBG_FPU}),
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
    wire _unused2 = &{1'b0, sd_d[2:1], sdc_dbg, ide_dbg, tb_fault2, 1'b0};
    wire _unused = &{1'b0, cache_ev,
`else
    wire _unused = &{1'b0, sd_cmd, sd_d, cache_ev,
`endif dbg_insn, dbg_pc, uart_rx, ri_active, sd_ready, wb_idle, 1'b0};
endmodule
`default_nettype wire
