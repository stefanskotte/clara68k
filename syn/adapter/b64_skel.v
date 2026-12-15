// ============================================================================
// Session A1 SKELETON of the Base64 adapter.  For size and timing only.
//
// This file exists to measure cells and the worst path of the whole top level
// (core + caches + SDRAM controller + 68000 bus master + autoconfig) on the
// LFE5U-25F with the board's pin constraints, before the real adapter is
// written.  The fast paths (cache hits, acknowledges into the core, the pin
// registers) are meant to be the real structure of docs/ADAPTER_ARCH.md.  The
// slow paths are plausible but simplified, and NOTHING here has been
// simulated: do not grow this file into the adapter.  Sessions A2 onwards
// write the real modules under rtl/adapter/ with test benches.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).
// ============================================================================
`default_nettype none

// ----------------------------------------------------------------------------
// The SDRAM controller with its write buffer is the real one since session A4
// (rtl/adapter/b64_sdram.v), and so are the fast RAM board's autoconfig
// (b64_zorro.v) and the address decoder (b64_decode.v).  What is left of the
// skeleton is the caches and the control board, which sessions A5 and A6 write.
// ----------------------------------------------------------------------------

// ----------------------------------------------------------------------------
// The Amiga side.  Since session A2 this is the real RTL: rtl/adapter/b64_grid.v,
// b64_reset.v and b64_bus.v, wired as in rtl/adapter/b64_top.v (since session A3
// with the bus master's interrupt level filter, acknowledge cycle and bus
// arbitration).
// ----------------------------------------------------------------------------
module sk_amiga #(parameter integer PWRUP_BIT = 25) (
    input  wire        clk, clk_7m,
    input  wire        req,
    input  wire [23:0] addr,
    input  wire [1:0]  size,
    input  wire        we,
    input  wire [31:0] wdata,
    input  wire [2:0]  fc,
    input  wire        lock,             // d_rmw: no bus grant
    output wire        done, berr,
    output wire        avec,
    output wire [31:0] rdata,
    output wire        idle,
    output wire [2:0]  ipl,
    output wire        core_rst,
    output wire        slave_rst,
    input  wire        core_reset_out, core_halted,
    output wire        tick_r_o,
    inout  wire [23:1] cpu_a,
    inout  wire [15:0] cpu_d,
    inout  wire        cpu_as_n, cpu_uds_n, cpu_lds_n, cpu_rw,
    output wire [2:0]  cpu_fc,
    output wire        cpu_vma_n, cpu_e, cpu_bg_n,
    input  wire        cpu_dtack_n, cpu_vpa_n, cpu_berr_n, cpu_br_n, cpu_bgack_n,
    input  wire [2:0]  cpu_ipl_n,
    inout  wire        cpu_reset_n, cpu_halt_n,
    output reg         bus_enable,
    output wire        dsw_on,
    output wire        led_run, led_fault
);
    wire tick_r, tick_f, tick_s, locked, slipped, e_q, e_vma, e_end;
    b64_grid u_grid (.clk(clk), .clk_7m(clk_7m), .tick_r(tick_r), .tick_f(tick_f), .tick_s(tick_s),
        .locked(locked), .slipped(slipped), .e_o(e_q), .e_vma(e_vma), .e_end(e_end));
    assign cpu_e = e_q; assign tick_r_o = tick_r;
    wire reset_drv, halt_drv, pwr_ok, amiga_rst, bus_hold, halt_hold, ri_active, own;
    b64_reset #(.PWRUP_BIT(PWRUP_BIT)) u_reset (
        .clk(clk), .tick_r(tick_r), .reset_n_i(cpu_reset_n), .halt_n_i(cpu_halt_n),
        .reset_drv(reset_drv), .halt_drv(halt_drv), .core_reset_out(core_reset_out), .core_halted(core_halted),
        .bus_idle(idle), .pwr_ok(pwr_ok), .core_rst(core_rst), .amiga_rst(amiga_rst),
        .bus_hold(bus_hold), .halt_hold(halt_hold), .ri_active(ri_active));
    assign slave_rst = amiga_rst;
    assign cpu_reset_n = reset_drv ? 1'b0 : 1'bz;
    assign cpu_halt_n  = halt_drv  ? 1'b0 : 1'bz;
    wire [23:1] a_q; wire [15:0] d_q; wire d_oe, as_q, uds_q, lds_q, rw_q, vma_q; wire [2:0] fc_q;
    reg hold_q = 1'b1; wire drv = own;
    always @(posedge clk) begin hold_q <= bus_hold | ~locked; bus_enable <= own; end
    b64_bus u_bus (
        .clk(clk), .tick_r(tick_r), .tick_f(tick_f), .tick_s(tick_s), .e_vma(e_vma), .e_end(e_end),
        .req(req), .addr(addr), .size(size), .we(we), .wdata(wdata), .fc(fc),
        .iack(fc == 3'b111 && !we && size == 2'd0 && addr[23:4] == 20'hFFFFF),
        .stl(addr[23:21] == 3'b101 || (we && addr[23:16] == 8'hDF && addr[8:3] == 6'b010011)),
        .done(done), .berr(berr), .avec(avec), .rdata(rdata), .hold(hold_q), .halt(halt_hold), .lock(lock), .en(pwr_ok),
        .abort(core_rst), .idle(idle),
        .a_o(a_q), .d_o(d_q), .d_oe(d_oe), .d_i(cpu_d), .as_n_o(as_q), .uds_n_o(uds_q), .lds_n_o(lds_q),
        .rw_o(rw_q), .vma_n_o(vma_q), .fc_o(fc_q),
        .dtack_n_i(cpu_dtack_n), .vpa_n_i(cpu_vpa_n), .berr_n_i(cpu_berr_n), .dsw_on(dsw_on),
        .br_n_i(cpu_br_n), .bgack_n_i(cpu_bgack_n), .bg_n_o(cpu_bg_n), .own(own),
        .ipl_n_i(cpu_ipl_n), .ipl(ipl), .fault(8'd0));
    assign cpu_a     = drv ? a_q   : 23'bz;
    assign cpu_as_n  = drv ? as_q  : 1'bz;
    assign cpu_uds_n = drv ? uds_q : 1'bz;
    assign cpu_lds_n = drv ? lds_q : 1'bz;
    assign cpu_rw    = drv ? rw_q  : 1'bz;
    assign cpu_fc    = drv ? fc_q  : 3'bz;
    assign cpu_vma_n = drv ? vma_q : 1'bz;
    assign cpu_d     = (drv & d_oe) ? d_q : 16'bz;
    assign led_run = ~core_rst; assign led_fault = core_halted | slipped;
    wire _unused = &{1'b0, ri_active, 1'b0};
endmodule

// one byte lane of the data cache: 4096 x 8, two block RAMs of 4096 x 4
module sk_ram8 (input wire clk, input wire [11:0] ra, output reg [7:0] q, input wire we, input wire [11:0] wa, input wire [7:0] d);
    reg [7:0] mem [0:4095];
    always @(posedge clk) begin q <= mem[ra]; if (we) mem[wa] <= d; end
endmodule

// ----------------------------------------------------------------------------
// Top level
// ----------------------------------------------------------------------------
module b64_skel_top #(parameter integer PWRUP_BIT = 25) (
    input  wire        clk_12x, clk_7m,
    inout  wire [23:1] cpu_a,
    inout  wire [15:0] cpu_d,
    inout  wire        cpu_as_n, cpu_uds_n, cpu_lds_n, cpu_rw,
    output wire [2:0]  cpu_fc,
    output wire        cpu_vma_n, cpu_e, cpu_bg_n,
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
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_d,
    output wire        led_r, led_g, led_b,
    output wire        uart_tx,
    input  wire        uart_rx
);
    wire clk = clk_12x;
    ODDRX1F u_sdclk (.D0(1'b0), .D1(1'b1), .SCLK(clk), .RST(1'b0), .Q(sdram_clk));
    assign sd_clk = 1'b0; assign sd_cmd = 1'bz; assign sd_d = 4'bzzzz; assign uart_tx = 1'b1;

    // ------------------------------------------------------------------ core
    wire        i_req, i_super, d_req, d_we, d_rmw, reset_out, halted, dbg_insn;
    wire        cache_en, cache_frz, cache_clr, cache_clre;
    wire [31:0] cache_caar, d_addr, d_wdata, dbg_pc;
    wire [31:2] i_addr;
    wire [1:0]  d_size;
    wire [2:0]  d_fc;
    reg         i_ack, d_ack, d_berr, d_avec;
    wire [31:0] i_rdata, d_rdata;
    wire [2:0]  ipl;
    wire        core_rst, slave_rst;
    // the core is synthesized as a unit of its own: the adapter around it cannot change its logic
    (* keep_hierarchy *) cr68020 core (
        .clk(clk), .rst(core_rst),
        .i_req(i_req), .i_addr(i_addr), .i_super(i_super), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(1'b0),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(d_fc),
        .d_rmw(d_rmw), .d_ack(d_ack), .d_rdata(d_rdata), .d_berr(d_berr), .d_avec(d_avec),
        .ipl(ipl), .reset_out(reset_out), .halted(halted), .dbg_insn(dbg_insn), .dbg_pc(dbg_pc),
        .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre), .cache_caar(cache_caar));

    // ------------------------------------------------ configuration (Zorro II)
    // board 1: fast RAM, 8 MB at $200000 (the size fallback is not in the skeleton);
    // board 2: 64 KB, the DiagArea ROM and the control registers.
    reg        z_cfg2, maprom_on, maprom_load, cache_force;
    wire       z_cfg1, zo_cfgout_n, z2_on;           // board 1 is b64_zorro.v; z_cfg1: it is configured or has given up
    wire [3:0] z2_base, z2_mbs;
    wire [15:0] zo_rd_w;
    reg        zo_wr;
    assign     z_cfg1 = ~zo_cfgout_n;
    reg [31:0] d_wa_q;                               // the data port's registered address (see the data port)
    reg [7:0]  z_base2;
    wire       z_sel   = d_wa_q[31:16] == 16'h00E8 && !cfgin_s[1] && !(z_cfg1 && z_cfg2);   // (decoded from the registered address)
    reg  [1:0] cfgin_s;
    assign cfgout_n = ~(z_cfg1 & z_cfg2);
    reg  [3:0] z_nib;
    always @(*) begin
        case ({1'b1, d_wa_q[6:1]})
        7'h40: z_nib = 4'hD;  7'h41: z_nib = 4'h1;  7'h42: z_nib = 4'hF;  7'h43: z_nib = 4'h1;
        7'h44: z_nib = 4'h3;  7'h48: z_nib = 4'hE;  7'h49: z_nib = 4'hB;  7'h4A: z_nib = 4'hB;  7'h4B: z_nib = 4'h5;
        7'h56: z_nib = 4'hD;  7'h60, 7'h61: z_nib = 4'h0;
        default: z_nib = 4'hF;
        endcase
    end
    wire z_io = z_cfg2 && d_wa_q[31:16] == {8'h00, z_base2};
    reg  [15:0] diag_rom [0:1023];                   // the DiagArea ROM (one block RAM)
    initial $readmemh("syn/adapter/skel_rom.hex", diag_rom);
    reg  [15:0] diag_q;
    always @(posedge clk) diag_q <= diag_rom[d_addr[10:1]];

    // ------------------------------------------------------- address classes
    // SDRAM-backed: the 16 MB at $08000000, the fast RAM board, the MapROM image (the real decoder)
    wire [31:0] i_a   = {i_addr, 2'b00};
    wire        i_sd, d_sd;
    b64_decode u_idec (.addr(i_a), .we(1'b0), .fc({i_super, 2'b10}), .z2_on(z2_on), .z2_base(z2_base), .z2_mbs(z2_mbs),
        .acfg_on(1'b0), .io_on(1'b0), .io_base(8'd0), .maprom_load(maprom_load), .maprom_on(maprom_on), .sel_sdram(i_sd));
    b64_decode u_ddec (.addr(d_addr), .we(d_we), .fc(d_fc), .z2_on(z2_on), .z2_base(z2_base), .z2_mbs(z2_mbs),
        .acfg_on(1'b0), .io_on(1'b0), .io_base(8'd0), .maprom_load(maprom_load), .maprom_on(maprom_on), .sel_sdram(d_sd));
    // long-word address in the SDRAM (as the decoder's sd_addr, for the registered addresses used here)
    function [22:0] sd_la(input [31:0] a);
        reg [3:0] o;
        begin
            o = a[23:20] - z2_base;
            sd_la = a[27] ? {1'b1, a[23:2]} : (a[23:19] == 5'h1F) ? {6'b010000, a[18:2]} : {2'b00, o[2:0], a[19:2]};
        end
    endfunction
    wire        d_x4  = ({1'b0, d_addr[1:0]} + {1'b0, d_size == 2'd3 ? 2'd2 : d_size == 2'd2 ? 2'd3 : d_size}) > 3'd3;   // crosses a long word
    wire        d_xl  = d_x4 && d_addr[3:2] == 2'b11;                                                                   // ... and a cache line

    // ---------------------------------------------------------------- SDRAM
    wire        sd_ready, sd_rd_beat, sd_rd_done, wb_room, wb_idle, sd_dq_oe;
    wire [1:0]  sd_rd_idx;
    wire [31:0] sd_rd_data;
    wire [15:0] sd_dq_o;
    reg         sd_rd_req; reg [22:0] sd_rd_addr; reg sd_rd_for_i;
    reg         wb_push; reg [59:0] wb_din;
    wire        wb_full = !wb_room;
    b64_sdram u_sdram (.clk(clk), .ready(sd_ready),
        .rd_req(sd_rd_req), .rd_addr(sd_rd_addr), .rd_n(2'd3), .rd_beat(sd_rd_beat), .rd_idx(sd_rd_idx), .rd_data(sd_rd_data), .rd_done(sd_rd_done),
        .wb_push(wb_push), .wb_din(wb_din[58:0]), .wb_room(wb_room), .wb_idle(wb_idle),
        .sdram_a(sdram_a), .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm), .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .dq_o(sd_dq_o), .dq_oe(sd_dq_oe), .dq_i(sdram_dq), .fault(3'b000));
    assign sdram_dq = sd_dq_oe ? sd_dq_o : 16'bz;
    b64_zorro u_zorro (.clk(clk), .amiga_rst(slave_rst), .cfgin_n(cfgin_n), .cfgout_n(zo_cfgout_n),
        .rd_a(d_wa_q[7:1]), .rd_w(zo_rd_w), .wr(zo_wr), .wr_a(d_wa_q[7:1]),
        .wr_nib(d_size == 2'd0 ? d_wdata[7:4] : d_size == 2'd1 ? d_wdata[15:12] : d_wdata[31:28]),
        .acfg_on(), .z2_on(z2_on), .z2_base(z2_base), .z2_mbs(z2_mbs));

    // ----------------------------------------------------------- Amiga bus
    reg         ab_req; reg [23:0] ab_addr; reg [1:0] ab_size; reg ab_we; reg [31:0] ab_wdata; reg [2:0] ab_fc; reg ab_for;   // ab_for: 0 I, 1 D, (queue uses 1)
    reg         ab_q;                                 // the access comes from the write queue
    wire        ab_done, ab_berr, ab_avec, ab_idle, bus_enable, tick_r, dsw_on;
    wire [31:0] ab_rdata;
    sk_amiga #(.PWRUP_BIT(PWRUP_BIT)) u_amiga (.clk(clk), .clk_7m(clk_7m),
        .req(ab_req), .addr(ab_addr), .size(ab_size), .we(ab_we), .wdata(ab_wdata), .fc(ab_fc), .lock(d_rmw),
        .done(ab_done), .berr(ab_berr), .avec(ab_avec), .rdata(ab_rdata), .idle(ab_idle),
        .ipl(ipl), .core_rst(core_rst), .slave_rst(slave_rst), .core_reset_out(reset_out), .core_halted(halted), .tick_r_o(tick_r),
        .cpu_a(cpu_a), .cpu_d(cpu_d), .cpu_as_n(cpu_as_n), .cpu_uds_n(cpu_uds_n), .cpu_lds_n(cpu_lds_n), .cpu_rw(cpu_rw),
        .cpu_fc(cpu_fc), .cpu_vma_n(cpu_vma_n), .cpu_e(cpu_e), .cpu_bg_n(cpu_bg_n),
        .cpu_dtack_n(cpu_dtack_n), .cpu_vpa_n(cpu_vpa_n), .cpu_berr_n(cpu_berr_n), .cpu_br_n(cpu_br_n), .cpu_bgack_n(cpu_bgack_n),
        .cpu_ipl_n(cpu_ipl_n), .cpu_reset_n(cpu_reset_n), .cpu_halt_n(cpu_halt_n), .bus_enable(bus_enable), .dsw_on(dsw_on),
        .led_run(led_b), .led_fault(led_r));
    reg cbt_d_off;
    assign cbt_oe_d0_7_n = cbt_d_off; assign cbt_oe_d8_15_n = cbt_d_off;
    assign cbt_oe_ctl_hi_n = ~bus_enable; assign cbt_oe_a8_17_n = ~bus_enable; assign cbt_oe_a1_7_n = ~bus_enable;
    always @(posedge clk) cbt_d_off <= ~(bus_enable & dsw_on);
    // Chip RAM write queue: 8 core writes
    reg  [57:0] cq [0:7]; reg [3:0] cq_wp, cq_rp;
    wire        cq_empty = cq_wp == cq_rp, cq_full = (cq_wp ^ cq_rp) == 4'b1000;
    wire [57:0] cq_head = cq[cq_rp[2:0]];
    reg         cq_push;

    // ====================================================== instruction port
    // data: 4096 long words; tags: 1024 lines of 4 long words
    reg  [31:0] ic_mem [0:4095];
    reg  [11:0] it_mem [0:1023];                     // {valid, a27, a[23:14]}
    reg  [11:0] it_snoop [0:1023];                   // a copy for the data port's writes
    reg  [31:0] ic_q; reg [11:0] it_q, is_q;
    reg         ic_we; reg [11:0] ic_wa; reg [31:0] ic_wd;
    reg         it_we; reg [9:0] it_wa; reg [11:0] it_wd;
    always @(posedge clk) begin
        if (i_req) ic_q <= ic_mem[i_addr[13:2]];
        it_q <= it_mem[i_ack ? nx_la[9:0] : i_addr[13:4]];   // in the clock of an acknowledge: look the next line up
        is_q <= it_snoop[d_addr[13:4]];
        if (ic_we) ic_mem[ic_wa] <= ic_wd;
        if (it_we) begin it_mem[it_wa] <= it_wd; it_snoop[it_wa] <= it_wd; end
    end
    // recent lines (4) and the next sequential line
    wire [27:0] i_la = i_addr[31:4];
    reg  [27:0] im_la [0:3]; reg [3:0] im_v; reg [1:0] im_next;
    reg  [27:0] in_la; reg in_v;                      // next line, looked up ahead
    reg  [27:0] nx_la; reg nx_chk;
    wire [3:0]  im_hit = {im_v[3] && im_la[3] == i_la, im_v[2] && im_la[2] == i_la, im_v[1] && im_la[1] == i_la, im_v[0] && im_la[0] == i_la};
    wire        i_fast = i_req && !i_ack && !i_busy && (|im_hit || (in_v && in_la == i_la));
    reg  [31:2] i_aq; reg i_look;                     // the address of the slow path
    reg  [2:0]  ist;
    localparam [2:0] I_IDLE = 0, I_TAG = 1, I_FILL = 2, I_BUS = 3, I_CLR = 4, I_NXT = 5, I_T2 = 6;
    wire        i_busy = ist == I_CLR;
    reg  [31:0] ib_data; reg ib_sel;
    assign i_rdata = ib_sel ? ib_data : ic_q;
    // RULE: a block RAM's output (5.8 ns after the clock) goes into a register and nowhere else.
    // The tag compare is made from that register in the next clock, into a register of its own.
    wire        i_hi_ok  = i_aq[31:28] == 4'd0 && i_aq[26:24] == 3'd0;
    reg         in_m, nx_chk2, nx_chk3; reg [11:0] it_qr, it_xi, it_xn;
    reg  [9:0]  clr_cnt;
    reg         i_first, it_m;
    always @(posedge clk) begin
        it_qr <= it_q; it_xi <= {1'b1, i_aq[27], i_aq[23:14]}; it_xn <= {1'b1, nx_la[23], nx_la[19:10]};
        it_m <= it_qr == it_xi; in_m <= it_qr == it_xn;
    end
    always @(posedge clk) begin
        i_ack <= 1'b0; ic_we <= 1'b0; it_we <= 1'b0; ib_sel <= 1'b0;
        nx_chk <= i_ack;
        nx_chk2 <= nx_chk; nx_chk3 <= nx_chk2;
        if (nx_chk3) begin in_la <= nx_la; in_v <= in_m && nx_la[27:24] == 4'd0 && nx_la[22:20] == 3'd0; end
        if (i_fast) begin
            i_ack <= 1'b1; nx_la <= i_la + 28'd1;
            if (in_v && in_la == i_la) begin im_la[im_next] <= i_la; im_v[im_next] <= 1'b1; im_next <= im_next + 2'd1; in_v <= 1'b0; end
        end
        case (ist)
        I_IDLE: if (i_req && !i_fast && !i_ack && !i_busy) begin
            i_aq <= i_addr;
            ist <= i_sd ? I_TAG : I_BUS;
        end
        I_TAG: ist <= I_T2;                                    // the tag RAM's output is registered in this clock
        I_T2:  ist <= I_NXT;                                   // and compared in this one
        I_NXT: begin
            if (i_addr != i_aq) ist <= I_IDLE;
            else if (it_m && i_hi_ok) begin i_ack <= 1'b1; nx_la <= i_aq[31:4] + 28'd1; im_la[im_next] <= i_aq[31:4]; im_v[im_next] <= 1'b1; im_next <= im_next + 2'd1; ist <= I_IDLE; end
            else if (!sd_rd_req && sd_ready) begin sd_rd_req <= 1'b1; sd_rd_for_i <= 1'b1; sd_rd_addr <= sd_la({i_aq, 2'b00}); i_first <= 1'b1; ist <= I_FILL; end
        end
        I_FILL: begin
            if (sd_rd_beat && sd_rd_for_i) begin
                ic_we <= 1'b1; ic_wa <= {i_aq[13:4], sd_rd_idx}; ic_wd <= sd_rd_data;
                if (i_first) begin ib_data <= sd_rd_data; if (i_addr == i_aq && i_req) begin ib_sel <= 1'b1; i_ack <= 1'b1; end i_first <= 1'b0; end
            end
            if (sd_rd_done && sd_rd_for_i) begin
                sd_rd_req <= 1'b0; it_we <= 1'b1; it_wa <= i_aq[13:4]; it_wd <= {1'b1, i_aq[27], i_aq[23:14]};
                im_la[im_next] <= i_aq[31:4]; im_v[im_next] <= 1'b1; im_next <= im_next + 2'd1;
                ist <= I_IDLE;
            end
        end
        I_BUS: if (ab_done && !ab_for) begin
            ib_data <= ab_rdata;
            if (i_addr == i_aq && i_req) begin ib_sel <= 1'b1; i_ack <= 1'b1; end
            ist <= I_IDLE;
        end
        I_CLR: begin it_we <= 1'b1; it_wa <= clr_cnt; it_wd <= 12'd0; clr_cnt <= clr_cnt + 10'd1; if (&clr_cnt) ist <= I_IDLE; end
        default: ist <= I_IDLE;
        endcase
        // a fill or a clear at an index drops the recent entries of that index
        if (it_we) begin : drop
            integer k;
            for (k = 0; k < 4; k = k + 1) if (im_la[k][9:0] == it_wa && !(ist == I_FILL)) im_v[k] <= 1'b0;
            if (in_la[9:0] == it_wa) in_v <= 1'b0;
        end
        if (core_rst || cache_clr || z_flush) begin ist <= I_CLR; clr_cnt <= 0; im_v <= 0; in_v <= 1'b0; if (core_rst) sd_rd_req <= 1'b0; end
        // ------------------------------------------------ data port (below) shares sd_rd_req
        d_side;
    end

    // ============================================================= data port
    // two halves (even and odd long words) of 2048 long words each, written by byte
    reg  [11:0] dt_mem [0:1023];
    wire [31:0] dc_q; reg [11:0] dt_q;
    wire [11:0] d_k   = d_addr[13:2];                 // long word in the cache
    reg         d_second;                             // the second long word of an access that crosses
    reg  [11:0] d_k1;                                 // the next long word, from the registered address
    wire [11:0] dc_ra = d_second ? d_k1 : d_k;        // (no adder between the core and the RAM's address pins)
    reg  [3:0]  dc_we; reg [11:0] dc_wa; reg [31:0] dc_wd;
    reg         dt_we; reg [9:0] dt_wa; reg [11:0] dt_wd;
    genvar g;
    generate for (g = 0; g < 4; g = g + 1) begin : lanes
        sk_ram8 u (.clk(clk), .ra(dc_ra), .q(dc_q[8*g +: 8]), .we(dc_we[g]), .wa(dc_wa), .d(dc_wd[8*g +: 8]));
    end endgenerate
    always @(posedge clk) begin
        dt_q <= dt_mem[d_addr[13:4]];
        if (dt_we) dt_mem[dt_wa] <= dt_wd;
    end
    // the 8 bytes starting at the long word of d_addr, then the bytes of the access
    // The RAM's output is late in the clock (5.8 ns) and the core puts a multiplexer level between
    // d_rdata and its register, so the RAM cannot drive d_rdata.  Its output passes one 4-way choice
    // per byte into the register db_data, which is the only source of d_rdata: a data hit takes 3
    // clocks.  Which byte of the long word goes to which byte of d_rdata is decided from the address
    // and size ahead of time (4 = none: zero).
    reg  [1:0]  d_off_q, d_size_q;
    reg  [2:0]  s0, s1, s2, s3;
    wire [1:0]  d_nb1 = d_size == 2'd0 ? 2'd0 : d_size == 2'd1 ? 2'd1 : d_size == 2'd3 ? 2'd2 : 2'd3;   // bytes - 1
    wire [2:0]  d_end = {1'b0, d_addr[1:0]} + {1'b0, d_nb1};
    function [7:0] pick(input [2:0] sel, input [31:0] q);
        pick = sel[2] ? 8'd0 : sel[1:0] == 2'd0 ? q[31:24] : sel[1:0] == 2'd1 ? q[23:16] : sel[1:0] == 2'd2 ? q[15:8] : q[7:0];
    endfunction
    reg  [31:0] db_data; reg db_sel;
    wire [31:0] d_picked = {pick(s3, dc_q), pick(s2, dc_q), pick(s1, dc_q), pick(s0, dc_q)};
    assign d_rdata = d_pick_sel ? d_pick_r : db_data;
    reg         d_pk;                                 // the RAM's output is the answer: next clock
    reg  [31:0] d_xb;
    reg  [31:0] d_xa;                                 // first long word of a crossing read
    wire [63:0] d_xw = {d_xa, d_xb} >> {3'd7 - d_end, 3'b000};
    // recent lines (4)
    // RULE (session A2): the core's data address goes into d_wa_q, the RAMs' address pins and the
    // short decode of a write (d_sd, d_cq), and nowhere else.  The recent-line compare and the
    // choice of the path are made in the next clock (D_CHK) from d_wa_q, while the RAMs are read.
    // A read hit still takes 3 clocks: request, D_CHK (the RAM's output goes to d_pick_r), data.
    wire [27:0] d_la = d_wa_q[31:4];
    reg  [27:0] dm_la [0:3]; reg [3:0] dm_v; reg [1:0] dm_next;
    reg         dq_we, dq_x4, dq_xl, dq_sd;            // the request's properties, registered with d_wa_q
    wire [3:0]  dm_hit = {dm_v[3] && dm_la[3] == d_la, dm_v[2] && dm_la[2] == d_la, dm_v[1] && dm_la[1] == d_la, dm_v[0] && dm_la[0] == d_la};
    reg         d_seen;                                // the request has been taken (waits for d_req to fall)
    wire        d_new   = d_req && !d_ack && !d_berr && !d_seen;
    wire        d_fwr   = d_new && d_we && d_sd && !wb_full && !wb_push && dst == D_IDLE && !d_wpend && !d_rmw;
    wire        d_cq    = d_new && d_we && d_addr[31:21] == 11'd0 && !cq_full && !d_rmw && dst == D_IDLE;
    // a write in flight: the cache is updated in the clocks after the acknowledge
    reg         d_wpend; reg [31:0] d_wd_q; reg [3:0] d_wbe_q;
    wire [3:0]  d_be0 = (d_size == 2'd0 ? 4'b1000 : d_size == 2'd1 ? 4'b1100 : d_size == 2'd3 ? 4'b1110 : 4'b1111) >> d_addr[1:0];
    wire [31:0] d_wal = (d_size == 2'd0 ? {d_wdata[7:0], 24'd0} : d_size == 2'd1 ? {d_wdata[15:0], 16'd0} :
                         d_size == 2'd3 ? {d_wdata[23:0], 8'd0} : d_wdata) >> {d_addr[1:0], 3'b000};
    localparam [3:0] D_IDLE = 0, D_TAG = 1, D_FILL = 2, D_BUS = 3, D_INT = 4, D_SPLIT = 5, D_WAITQ = 6, D_TAG2 = 7, D_X1 = 8, D_X2 = 9, D_X3 = 10, D_T1 = 11, D_CHK = 12;
    reg         dt_m, d_wpend2, d_hit2, is_m2; reg [13:2] d_wa2; reg [31:0] d_wd2; reg [3:0] d_wbe2;
    reg  [3:0]  dst; reg d_part;
    reg         dt_mr, is_mr, d_pick_sel; reg [31:0] d_pick_r; reg [11:0] dt_qr, is_qr, dt_x; reg d_wpend3;
    wire        d_hi_ok = d_wa_q[31:28] == 4'd0 && d_wa_q[26:24] == 3'd0;
    always @(posedge clk) begin
        dt_qr <= dt_q; is_qr <= is_q; dt_x <= {1'b1, d_wa_q[27], d_wa_q[23:14]};
        dt_mr <= dt_qr == dt_x; is_mr <= is_qr == dt_x;
        d_pick_r <= d_picked;                          // the data RAM's output: one choice per byte, one register
    end
    reg         z_flush;
    task d_side; begin
        d_ack <= 1'b0; d_berr <= 1'b0; d_avec <= 1'b0; db_sel <= 1'b0; wb_push <= 1'b0; cq_push <= 1'b0; zo_wr <= 1'b0;
        dc_we <= 0; dt_we <= 1'b0; z_flush <= 1'b0; d_pk <= 1'b0;
        d_pick_sel <= d_pk;
        if (d_pk) d_ack <= 1'b1;
        cfgin_s <= {cfgin_s[0], cfgin_n};
        d_off_q <= d_addr[1:0]; d_size_q <= d_size; d_k1 <= d_wa_q[13:2] + 12'd1;
        begin
            s0 <= {1'b0, d_end[1:0]};
            s1 <= d_nb1 >= 2'd1 ? {1'b0, d_end[1:0] - 2'd1} : 3'd4;
            s2 <= d_nb1 >= 2'd2 ? {1'b0, d_end[1:0] - 2'd2} : 3'd4;
            s3 <= d_nb1 == 2'd3 ? 3'd0 : 3'd4;
        end
        if (!d_req) d_seen <= 1'b0;
        if (d_fwr) begin
            // a write over two long words: the first entry now, the second in the next clock (D_SPLIT)
            d_ack <= !d_x4; d_seen <= 1'b1; if (d_x4) begin d_part <= 1'b1; dst <= D_SPLIT; end
            wb_push <= 1'b1; wb_din <= {1'b0, sd_la(d_addr), d_be0, d_wal};
            d_wpend <= 1'b1; d_wa_q <= d_addr; d_wd_q <= d_wal; d_wbe_q <= d_be0;
        end
        if (d_cq && !d_fwr) begin d_ack <= 1'b1; d_seen <= 1'b1; cq_push <= 1'b1; end
        if (cq_push) begin cq[cq_wp[2:0]] <= {d_size_q, d_wa_q[23:0], d_wd_q}; cq_wp <= cq_wp + 4'd1; end
        if (d_cq) begin d_wa_q <= d_addr; d_wd_q <= d_wdata; end
        // the cache follows the write: the line is known (recent) or the tag tells
        // (two clocks: the tag RAMs' outputs go to one register each, the writes follow from those)
        d_wpend2 <= d_wpend; d_wpend3 <= d_wpend2;
        if (d_wpend) begin
            d_wpend <= 1'b0;
            d_hit2 <= |dm_hit; d_wa2 <= d_wa_q[13:2]; d_wd2 <= d_wd_q; d_wbe2 <= d_wbe_q;
        end
        if (d_wpend3) begin
            if (d_hit2 || dt_mr) begin
                dc_we <= d_wbe2; dc_wa <= d_wa2[13:2]; dc_wd <= d_wd2;
            end
            // the instruction cache drops a line that is written
            if (is_mr) begin it_we <= 1'b1; it_wa <= d_wa2[13:4]; it_wd <= 12'd0; end
        end
        if (dst == D_IDLE) begin d_wa_q <= d_addr; dq_we <= d_we; dq_x4 <= d_x4; dq_xl <= d_xl; dq_sd <= d_sd; end
        case (dst)
        D_IDLE: if (d_new && !d_fwr && !d_cq && !d_wpend) begin
            d_part <= 1'b0; d_seen <= 1'b1; dst <= D_CHK;
        end
        // every input of this choice is a register; the tag RAM's output is registered in this clock
        D_CHK: begin
            if (z_sel || z_io)                                    dst <= D_INT;
            else if (dq_sd && !dq_we && |dm_hit && !dq_x4) begin d_ack <= 1'b1; d_pick_sel <= 1'b1; dst <= D_IDLE; end
            else if (dq_sd && !dq_we && |dm_hit && !dq_xl) begin d_second <= 1'b1; dst <= D_X1; end
            else if (dq_sd && !dq_we)                             dst <= D_T1;
            else if (dq_sd)                                       dst <= D_SPLIT;
            else                                                  dst <= D_WAITQ;
        end
        D_T1:  dst <= D_TAG2;                                 // the registered tag is compared in this clock
        D_TAG2: begin
            // (a read that crosses a line looks up both lines in the real design)
            if (dt_mr && d_hi_ok && d_x4) begin d_second <= 1'b1; dst <= D_X1; end
            else if (dt_mr && d_hi_ok) begin d_pk <= 1'b1; dm_la[dm_next] <= d_wa_q[31:4]; dm_v[dm_next] <= 1'b1; dm_next <= dm_next + 2'd1; dst <= D_IDLE; end
            else if (!sd_rd_req && sd_ready) begin sd_rd_req <= 1'b1; sd_rd_for_i <= 1'b0; sd_rd_addr <= sd_la(d_wa_q); dst <= D_FILL; end
        end
        D_FILL: begin
            if (sd_rd_beat && !sd_rd_for_i) begin
                dc_we <= 4'b1111; dc_wa <= {d_wa_q[13:4], sd_rd_idx}; dc_wd <= sd_rd_data;
            end
            if (sd_rd_done && !sd_rd_for_i) begin
                sd_rd_req <= 1'b0; dt_we <= 1'b1; dt_wa <= d_wa_q[13:4]; dt_wd <= {1'b1, d_wa_q[27], d_wa_q[23:14]};
                dm_la[dm_next] <= d_wa_q[31:4]; dm_v[dm_next] <= 1'b1; dm_next <= dm_next + 2'd1;
                d_seen <= 1'b0; dst <= D_IDLE;
            end
        end
        D_SPLIT: if (!wb_full && (!wb_push || d_part)) begin
            // a write over two long words: two entries
            wb_push <= 1'b1;
            if (!d_part) begin wb_din <= {1'b0, sd_la(d_addr), d_be0, d_wal}; d_part <= 1'b1; end
            else begin
                wb_din <= {1'b0, sd_la(d_addr + 32'd4), ~d_be0 & {d_size != 2'd0, d_size != 2'd0, d_size[1], 1'b0} , d_wdata << {~d_addr[1:0] + 2'd1, 3'b000}};
                d_ack <= 1'b1; dst <= D_IDLE; dm_v <= 0;      // (the real design updates both lines)
            end
        end
        D_WAITQ: if (cq_empty && !ab_req) begin
            ab_req <= 1'b1; ab_for <= 1'b1; ab_addr <= d_addr[23:0]; ab_size <= d_size; ab_we <= d_we; ab_wdata <= d_wdata; ab_fc <= d_fc;
            dst <= D_BUS;
        end
        D_BUS: if (ab_done && ab_for && !ab_q) begin
            ab_req <= 1'b0; db_data <= ab_rdata; db_sel <= 1'b1;
            d_ack <= !ab_berr; d_berr <= ab_berr; d_avec <= ab_avec; dst <= D_IDLE;
        end
        D_INT: begin
            db_data <= z_sel ? (z_cfg1 ? {4{z_nib ^ {4{d_wa_q[6:1] != 6'h00 && d_wa_q[6:1] != 6'h01 && d_wa_q[6:1] < 6'h20}}, 4'hF}} : {2{zo_rd_w}}) :
                       d_wa_q[15:12] == 4'hF ? {4{14'd0, maprom_on, maprom_load}} : {diag_q, diag_q};
            db_sel <= 1'b1; d_ack <= 1'b1; dst <= D_IDLE;
            if (dq_we && z_sel && !z_cfg1) zo_wr <= 1'b1;         // board 1: b64_zorro.v
            if (dq_we && z_sel && d_wa_q[6:1] == 6'h24) begin
                if (!z_cfg1) z_flush <= 1'b1;
                else begin z_cfg2 <= 1'b1; z_base2 <= d_wdata[7:0]; end
            end
            if (dq_we && z_sel && d_wa_q[6:1] == 6'h26 && z_cfg1) z_cfg2 <= 1'b1;
            if (dq_we && z_io && d_wa_q[15:12] == 4'hF && d_wdata[15:8] == 8'h5A) begin {cache_force, maprom_on, maprom_load} <= d_wdata[2:0]; z_flush <= 1'b1; end
        end
        // a read over two long words: two reads of the RAM (the real design checks the second line's tag too)
        D_X1: begin d_xa <= dc_q; dst <= D_X2; end
        D_X2: begin d_xb <= dc_q; dst <= D_X3; end
        D_X3: begin
            db_data <= d_size == 2'd1 ? {16'd0, d_xw[15:0]} : d_size == 2'd3 ? {8'd0, d_xw[23:0]} : d_xw[31:0];
            d_ack <= 1'b1; d_second <= 1'b0; dst <= D_IDLE;
        end
        default: dst <= D_IDLE;
        endcase
        // fetches from the Amiga bus and the write queue share the bus master with the data port
        if (!ab_req && dst != D_WAITQ && dst != D_BUS) begin
            if (!cq_empty) begin
                ab_req <= 1'b1; ab_for <= 1'b1; ab_q <= 1'b1; ab_addr <= cq_head[55:32]; ab_size <= cq_head[57:56]; ab_we <= 1'b1; ab_wdata <= cq_head[31:0]; ab_fc <= 3'b101;
            end else if (ist == I_BUS && !ab_done) begin
                ab_req <= 1'b1; ab_for <= 1'b0; ab_q <= 1'b0; ab_addr <= {i_aq[23:2], 2'b00}; ab_size <= 2'd2; ab_we <= 1'b0; ab_fc <= {i_super, 2'b10};
            end
        end
        if (ab_done && ab_q) begin ab_req <= 1'b0; ab_q <= 1'b0; cq_rp <= cq_rp + 4'd1; end
        if (ab_done && !ab_for) ab_req <= 1'b0;
        if (dt_we) begin : ddrop
            integer k;
            for (k = 0; k < 4; k = k + 1) if (dm_la[k][9:0] == dt_wa && dst != D_FILL) dm_v[k] <= 1'b0;
        end
        if (slave_rst) z_cfg2 <= 1'b0;
        if (core_rst) begin
            dst <= D_IDLE; d_wpend <= 1'b0; d_seen <= 1'b0; ab_req <= 1'b0; ab_q <= 1'b0; cq_wp <= 0; cq_rp <= 0; dm_v <= 0;
            maprom_load <= 1'b0;
        end
    end endtask
    assign led_g = cache_en | cache_frz | cache_clre | cache_force | (^cache_caar) | (^dbg_pc) | dbg_insn | uart_rx | tick_r | ab_idle | wb_idle;
endmodule
`default_nettype wire
