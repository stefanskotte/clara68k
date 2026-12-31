// b64_ports: serves the core's two memory ports (docs/INTERFACE.md).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/INTERFACE.md and docs/ADAPTER_ARCH.md section 3.
//
// An address is on the Amiga bus (one access of the bus master), in the SDRAM
// (fast RAM, through the caches), in the autoconfig registers of a board of
// the adapter's own, or nowhere (zero, in 3 clocks).  The data port goes
// before the instruction port at the bus master and at the SDRAM.  The
// interrupt acknowledge is an access of the bus master too.  The control
// board (b64_ctl.v) answers the data port in 5 clocks.
//
// The SDRAM (session A5; docs/ADAPTER_SPEC.md sections 10, 12, 13):
//  - The instruction port is b64_icache.v: the instruction cache, and fetches
//    from the Amiga bus, which it asks for here.
//  - The data port's accesses to the SDRAM are b64_dcache.v: the data cache,
//    and writes into the controller's write buffer.  This module only says
//    that such an access waits (`dc_start`), and passes the acknowledge on.
//  - The two caches share one read channel to the controller: the data port
//    first.
//  - A read-modify-write in the SDRAM cannot be interrupted: only the core
//    reaches the SDRAM.
//  - An access that starts in the last three bytes of an SDRAM region and
//    runs past its end goes on in the next long word of the SDRAM, not on the
//    Amiga bus (docs/ADAPTER_SPEC.md section 10).
// SDRAM accesses do not wait for the Chip RAM write queue or for the Amiga
// bus: the core works in fast RAM while queued writes drain and while the bus
// is granted to another master.
//
// Autoconfig registers (b64_zorro.v): answered in 3 clocks.  Bytes and words;
// a write passes the bus cycle's D15-D8 on.
//
// The Chip RAM write queue (docs/ADAPTER_SPEC.md section 14): a write to
// $000000-$1FFFFF is put into a queue of 8 entries and acknowledged in the
// next clock; the bus master runs the queued writes in order.  Every other
// access to the Amiga bus (reads, register writes, the interrupt acknowledge,
// instruction fetches) is given to the bus master only when the queue is
// empty, so the Amiga sees everything in the program's order.  The write of a
// read-modify-write is not queued (the bus stays locked from its read on).
// A queued write's bus error is not reported.  A reset from outside empties
// the queue.  While `hold_new` is high (the RESET instruction waits for the
// bus) nothing new is taken: the queue drains and `quiet` rises.
//
// Rules kept for the core:
//  - every acknowledge and error input of the core comes from a register;
//    d_rdata is the data cache's register (its bytes turned, one 4-way
//    choice) or this module's data register, through one 2-way choice;
//  - a data access is taken when d_req is high and neither d_ack nor d_berr.
`default_nettype none

`ifndef CR_ISIDE
`define CR_ISIDE 1     // (T2; docs/MMU_SPEC.md 12.8) 0: the instruction side as it was in revision 10
`endif
module b64_ports (
    input  wire        clk,
    input  wire        rst,              // with the core's reset
    // instruction port
    input  wire        i_req,
    input  wire [31:2] i_addr,
    input  wire        i_super,
    output wire        i_ack,
    output wire [31:0] i_rdata,
    output wire        i_berr,
    // data port
    input  wire        d_req,
    input  wire        d_we,
    input  wire [31:0] d_addr,
    input  wire [1:0]  d_size,
    input  wire [31:0] d_wdata,
    input  wire [2:0]  d_fc,
    input  wire        d_rmw,
    output reg         d_ack,
    output wire [31:0] d_rdata,
    output reg         d_berr,
    output reg         d_avec,
    // where the addresses belong (b64_decode, combinational)
    input  wire        i_bus,
    input  wire        d_bus,
    input  wire        d_iack,
    input  wire        d_none,           // (A10) nothing is there
    input  wire        d_chipq,          // a Chip RAM write
    input  wire        d_ami,            // in the Amiga's 24-bit space, not the control board
    input  wire        i_sd,             // the fetch is from the SDRAM
    input  wire [22:0] i_sda,            // its long word address there
    input  wire        d_sd,
    input  wire        d_sdw,            // (A10) the same, if the access is a write
    input  wire [22:0] d_sda,
    input  wire        d_acfg,           // the autoconfig registers of an adapter board
    input  wire        hold_new,         // take nothing new (the RESET instruction is waiting or running)
    output wire        quiet,            // the queue is empty and no access is with the bus master
    // cache control: the core's cache port, the mode, a change of the map of addresses to the SDRAM
    input  wire        strict,
    input  wire        cache_en, cache_frz, cache_clr, cache_clre,
    // (C1) the cache switch (docs/ADAPTER_SPEC.md 13.5): MOVEC has written CACR (one clock); the core executes the
    // RESET instruction; and in the 68030 build CACR's ED and FD
    input  wire        cache_wr,
    input  wire        sw_rst,
`ifdef CR68030
    input  wire        cache_den, cache_dfrz,
`endif
    input  wire [11:0] fault_c,          // test bench only (tb/adapter/README.md, "The cache switch"); zero otherwise
    input  wire [31:0] cache_caar,
    input  wire        map_chg,
`ifdef CR68030
    // the 68030's faster form of translation (docs/MMU_SPEC.md 12.5): from the MMU block to the two caches
    input  wire        d_pk, d_pkf, d_pkg, i_pk, i_pkf, i_pke, pk_clr,
    input  wire [31:2] i_ca, i_xa,      // (T2) b64_icache.v: the two registers i_addr is chosen from, and the choice
    input  wire        i_xs,
    // (S9b, O-242; docs/MMU_SPEC.md 12.7) The answers of the data port as the core may see them, in registers of this
    // module's own.  The MMU block lets d_ack and d_berr through to the core or not (a table search's accesses and the
    // first part of an access over a page's end are not the core's) and adds its own bus error; that gate stood behind
    // d_ack and d_berr, on the way into the core.  It now stands in front of these two registers: g_nak and g_walk are
    // the block's registers that close the gate, g_fnx its own bus error of the next clock.  c_ack and c_berr are in
    // every clock what the gate behind d_ack and d_berr gave (b64_top.v checks it in simulation).
    input  wire        g_nak, g_walk, g_fnx,
    output reg         c_ack,
    output reg         c_berr,
`endif
    input  wire [28:0] fault,            // test bench only (tb/adapter/README.md); zero otherwise
    output wire        dbg_qf,           // debug channel: the Chip RAM queue is full,
    output wire [31:2] dbg_fa,           // ... and the address of the fetch taken last
    output wire [10:0] ev,               // test bench only: cache events, one clock each (see the end of this file)
    input  wire        own,              // the adapter owns the Amiga bus (used by a fault bit only)
    // the SDRAM controller
    output reg         sd_rd_req,
    output reg  [22:0] sd_rd_addr,
    output reg  [1:0]  sd_rd_n,
    input  wire        sd_rd_beat,
    input  wire        sd_rd_done,
    input  wire [31:0] sd_rd_data,
    input  wire [1:0]  sd_rd_idx,
`ifdef B64_SD32
    output wire        sd_rd_d,          // (SI1) with sd_rd_req: the read is the data cache's (b64_sdram32.v's rd_seq)
`endif
    output wire        wb_push,
    output wire [58:0] wb_din,
    input  wire        wb_room,
    // the autoconfig registers
    input  wire [15:0] ac_rd_w,          // the word at d_addr[7:1]
    output reg         ac_wr,            // one clock: a write (address and data are the data port's)
    output wire [7:0]  ac_wr_byte,       // D15-D8 of the bus cycle a 68000 would run
    // the control board (b64_ctl.v)
    input  wire        d_own,            // the data port's address is in it
    output wire        ctl_start,        // one clock: such an access is taken
    input  wire        ctl_ld,           // one clock: its read data
    input  wire [31:0] ctl_ld_data,
`ifdef B64_IDE
    // the IDE board's ROM (b64_ide.v): one long word of the SDRAM, past the caches
    input  wire        x_rd_want,        // stands until x_rd_beat
    input  wire [13:0] x_rd_addr,        // the long word inside the ROM's 64 KB at $0900000 of the SDRAM
    output wire        x_rd_beat,        // one clock: the long word is on sd_rd_data
`endif
    // the bus master
    output reg         ab_req,
    output reg  [23:0] ab_addr,
    output reg  [1:0]  ab_size,
    output reg         ab_we,
    output reg  [31:0] ab_wdata,
    output reg  [2:0]  ab_fc,
    output reg         ab_iack,
    output reg         ab_stl,           // the access can take an interrupt request away (b64_bus.v: settling)
    output wire        ipl_gate,         // such an access is in progress: hide the interrupt level from the core
    input  wire        ab_done,
    input  wire        ab_ok_nx,         // (A10) ab_done comes in the next clock, without ab_berr
    input  wire        ab_berr,
    input  wire        ab_avec,
    input  wire [31:0] ab_rdata
);
    // (A10) The state of the data port, one flip-flop per state (none: idle).  Each is set straight from its own
    // line of the address decoder, so that the decoder's answer passes one more gate and not a priority chain.
    reg         x_bus = 1'b0, x_zero = 1'b0, x_own = 1'b0, x_acf = 1'b0, x_flt = 1'b0;
`ifdef CR68020_FPU
    // (A10, docs/FPU_SPEC.md F-2) An access to CPU space that is not an interrupt acknowledge (MOVES with function code 7)
    // and would go to the Amiga ends with a bus error without a cycle, as on a machine with no coprocessor interface there.
    reg         x_cpu = 1'b0;
    wire        d_cpu = d_bus && (&d_fc);
    wire        x_idle = !(x_bus | x_zero | x_own | x_acf | x_flt | x_cpu);
`else
    wire        x_idle = !(x_bus | x_zero | x_own | x_acf | x_flt);
`endif
    reg        d_iq;                     // the access is an interrupt acknowledge
    reg [31:0] d_od;                     // read data that does not come from the data cache's memory
    localparam [1:0] F_I = 2'd0, F_D = 2'd1, F_Q = 2'd2;
    reg [1:0]  ab_for;                   // whose access the bus master has

    // the queue: 8 entries of address (21 bits), size, function code and data, in distributed RAM
    reg [57:0] q_mem [0:7];
    reg [3:0]  q_wp = 4'd0, q_rp = 4'd0;
    reg        q_ne = 1'b0;              // the queue is not empty: a register (kept below from the next pointers)
    wire       q_empty = !q_ne;
    (* keep *) reg q_full_a = 1'b0;      // (A10) once more, for the acknowledge, which stands at the core
    reg        q_full = 1'b0;            // ... and it is full: kept the same way
    wire [57:0] q_out  = q_mem[q_rp[2:0]];
    wire       d_queue = d_chipq && !d_rmw && !fault[11];
    wire       q_take  = d_req && !d_ack && !d_berr && d_queue && !q_full && !hold_new;
    wire       q_put   = x_idle && q_take;               // an entry comes
    wire       q_get   = ab_done && ab_for == F_Q;              // the head's cycle is done
    wire [3:0] q_n     = q_wp - q_rp;                           // entries now, 0 to 8
`ifdef CR68020_FPU
    // (the decoder's answer meets one gate on its way to `q_ne`: the same equation as below)
    wire       q_pq    = !rst && x_idle && d_req && !d_ack && !d_berr && !q_full && !hold_new && !fault[11];
    wire       q_st    = !rst && (q_get ? q_n > 4'd1 : q_n != 4'd0);
    wire       q_ne_nx;
`ifdef YOSYS
    LUT4 #(.INIT(16'hDCCC)) u_qne (.A(d_rmw), .B(q_st), .C(q_pq), .D(d_chipq), .Z(q_ne_nx));
`else
    assign     q_ne_nx = q_st || (q_pq && d_chipq && !d_rmw);
`endif
`endif
    assign quiet = q_empty && !ab_req;
    assign dbg_qf = q_full;
    // (test bench, fault[24]: the last data read of the ROM is kept and answers the next one of the same
    // address and size, as a data cache over the ROM would.  Nothing of it is in a real build.)
    reg        fr_v = 1'b0;
    reg [25:0] fr_a;
    reg [31:0] fr_d;
    wire       fr_rom = d_bus && !d_iack && !d_we && d_addr[23:19] == 5'h1F;
    wire       fr_hit = fault[24] && fr_v && fr_rom && fr_a == {d_size, d_addr[23:0]};
    initial begin
        d_ack = 1'b0; d_berr = 1'b0; d_avec = 1'b0; ab_req = 1'b0; sd_rd_req = 1'b0; ac_wr = 1'b0;
    end

    // ---- the SDRAM: the caches, and the read channel they share (the data port first)
    wire        away    = fault[12] && !own;                   // (a fault: fast RAM stops while the bus is away)
    wire        d_new   = x_idle && d_req && !d_ack && !d_berr;
    wire        dc_start = d_new && d_sd && !away;
    wire        dc_ack_nx, dc_wr_ok, dc_rsel, dc_ld, dc_rd_want, ic_rd_want;
    wire [31:0] dc_rot, dc_ld_data;
    wire [22:0] dc_rd_addr, ic_rd_addr;
    wire [1:0]  ic_rd_n;
    wire [9:0]  sn_ra;
    wire        s1_v, s2_v, s3_v, dc_busy;
    wire [20:0] s1_la, s2_la, s3_la;
    reg         sd_for_i;                 // whose read the controller has
    wire        ch_free = !sd_rd_req && !away;
    wire        d_go    = ch_free && dc_rd_want;
`ifdef B64_IDE
    // (the ROM's read is asked for only inside an access to the IDE board: nothing else moves)
    reg         sd_for_x = 1'b0;
    wire        x_go    = ch_free && !d_go && x_rd_want;
    wire        i_go    = ch_free && !d_go && !x_go && ic_rd_want;
    wire        d_beat  = sd_rd_beat && sd_rd_req && !sd_for_i && !sd_for_x;
    wire        i_beat  = sd_rd_beat && sd_rd_req && sd_for_i;
    assign      x_rd_beat = sd_rd_beat && sd_rd_req && sd_for_x;
`else
    wire        i_go    = ch_free && !d_go && ic_rd_want;
    wire        d_beat  = sd_rd_beat && sd_rd_req && !sd_for_i;
    wire        i_beat  = sd_rd_beat && sd_rd_req && sd_for_i;
`endif
`ifdef B64_SD32
    assign      sd_rd_d = !sd_for_i;      // (the disk ROM's own read is one long word: either way)
`endif
    wire        dc_ev_fast, dc_ev_hit, dc_ev_fill, dc_ev_upd, dc_ev_one;
    wire [1:0]  dc_rd_n;

    // ---- (C1) the cache switch (docs/ADAPTER_SPEC.md 13.5).  Both caches are on after a reset and after a RESET
    // instruction.  CACR rules from the first MOVEC that writes it (`cw`); in strict mode from the reset on.  The
    // instruction cache is on with EI and frozen with FI.  The data cache takes the same two bits (the 68020 has
    // one switch for both), and in the 68030 build its own, ED and FD, from the first write that sets ED (`edk`).
    // Four registers go to the caches, which use them as they are: nothing of this is behind a compare.
    reg         cw = 1'b0;
    reg         ic_on = 1'b1, ic_frz = 1'b0, dc_on = 1'b1, dc_frz = 1'b0;
    wire        sw_str  = strict && !fault_c[10];
    wire        sw_rule = cw || cache_wr || sw_str || fault_c[6];
    wire        sw_rr   = (rst && !fault_c[11]) || (sw_rst && !fault_c[7]);
`ifdef CR68030
    reg         edk = 1'b0;
    wire        sw_own  = (edk || (cache_wr && cache_den) || sw_str) && !fault_c[8];
    wire        sw_den  = sw_own ? cache_den : cache_en;
    wire        sw_dfz  = sw_own ? cache_dfrz : cache_frz;
`else
    wire        sw_den  = cache_en;
    wire        sw_dfz  = cache_frz;
`endif
    always @(posedge clk) begin
        if (cache_wr) cw <= 1'b1;
        if (sw_rr) cw <= 1'b0;
`ifdef CR68030
        if (cache_wr && cache_den) edk <= 1'b1;
        if (sw_rr) edk <= 1'b0;
`endif
        ic_on  <= !sw_rule || cache_en || sw_rr;
        ic_frz <= sw_rule && cache_frz && !sw_rr;
        dc_on  <= !sw_rule || sw_den || sw_rr;
        dc_frz <= sw_rule && sw_dfz && !sw_rr;
    end
    wire        ic_ev_fast, ic_ev_hit, ic_ev_fill, ic_ev_one, ic_ev_inv, ic_ev_poi;
    b64_dcache u_dc (
        .clk(clk), .rst(rst),
        .d_addr(d_addr), .d_size(d_size), .d_we(d_we), .d_wdata(d_wdata), .d_sda(d_sda),
`ifdef CR68030
        .start(dc_start || (d_pk && d_sd && !away)), .any((d_new || d_pk) && !away),
        .pk(d_pk), .pk_sp({d_fc[2], d_fc[0]}), .pk_fl(d_pkf), .pk_go(d_pkg), .pk_clr(pk_clr), .ack_nx(dc_ack_nx),
`else
        .start(dc_start), .any(d_new && !away), .ack_nx(dc_ack_nx),
`endif .wr_ok(dc_wr_ok), .rsel(dc_rsel), .rot(dc_rot), .ld(dc_ld), .ld_data(dc_ld_data),
        .wb_push(wb_push), .wb_din(wb_din), .wb_room(wb_room),
        .rd_want(dc_rd_want), .rd_addr(dc_rd_addr), .rd_n(dc_rd_n), .rd_go(d_go), .rd_beat(d_beat), .rd_done(d_beat && sd_rd_done),
        .rd_idx(sd_rd_idx), .rd_data(sd_rd_data), .on(dc_on), .frz(dc_frz),
        .sn_ra(sn_ra), .s1_v(s1_v), .s1_la(s1_la), .s2_v(s2_v), .s2_la(s2_la), .s3_v(s3_v), .s3_la(s3_la),
        .busy(dc_busy),
        .ev_fast(dc_ev_fast), .ev_hit(dc_ev_hit), .ev_fill(dc_ev_fill), .ev_upd(dc_ev_upd), .ev_one(dc_ev_one),
        .fault({fault[27:25], fault[19], fault[7]}), .fault_c(fault_c[5:0]));
    assign d_rdata = dc_rsel ? dc_rot : d_od;

    wire        ib_want, ib_super;
    wire [31:2] ib_addr;
    assign dbg_fa = ib_addr;              // (a register of the instruction cache, not the core's address)
    // does a write reach into the next line?  (Its last byte is in the next long word, and its
    // first in the last long word of a line.)
    wire        d_wxl = d_addr[3:2] == 2'b11 && ((d_size == 2'd2 && d_addr[1:0] != 2'd0) ||
                                                 (d_size == 2'd1 && d_addr[1:0] == 2'd3) || (d_size == 2'd3 && d_addr[1]));
    // a write to the SDRAM at the data port, as the instruction cache sees it: through registers
    reg         wl_q = 1'b0, wl_xl;
    reg  [3:0]  wl_idx;
    always @(posedge clk) begin
        wl_q <= d_req && d_we && d_sd && !rst; wl_xl <= d_wxl; wl_idx <= d_addr[7:4];
    end
`ifdef CR68030
    b64_icache #(.SPLIT(`CR_ISIDE)) u_ic (
        .i_ca(i_ca), .i_xa(i_xa), .i_xs(i_xs),
`else
    b64_icache u_ic (
`endif
        .clk(clk), .rst(rst),
        .i_req(i_req && !away), .i_addr(i_addr), .i_super(i_super), .i_ack(i_ack), .i_rdata(i_rdata), .i_berr(i_berr),
        .i_bus(i_bus), .i_sd(i_sd), .i_sda(i_sda),
        .on(ic_on), .frz(ic_frz), .cache_clr(cache_clr), .cache_clre(cache_clre),
        .cache_caar(cache_caar), .map_chg(map_chg),
`ifdef CR68030
        .i_pk(i_pk && !away), .i_pkf(i_pkf), .i_pke(i_pke), .pk_clr(pk_clr),
`endif
        .bus_want(ib_want), .bus_addr(ib_addr), .bus_super(ib_super),
        .bus_done(ab_done && ab_for == F_I), .bus_berr(ab_berr), .bus_rdata(ab_rdata),
        .rd_want(ic_rd_want), .rd_addr(ic_rd_addr), .rd_n(ic_rd_n), .rd_go(i_go), .rd_beat(i_beat),
        .rd_done(i_beat && sd_rd_done), .rd_idx(sd_rd_idx), .rd_data(sd_rd_data),
        .d_wlive(wl_q), .d_wxl(wl_xl), .d_widx(wl_idx),
        .sn_ra(sn_ra), .s1_v(s1_v), .s1_la(s1_la), .s2_v(s2_v), .s2_la(s2_la), .s3_v(s3_v), .s3_la(s3_la),
        .ev_fast(ic_ev_fast), .ev_hit(ic_ev_hit), .ev_fill(ic_ev_fill), .ev_one(ic_ev_one), .ev_inv(ic_ev_inv),
        .ev_poi(ic_ev_poi),
        .fault({fault_c[9], fault[28], fault[18], fault[17], fault[16], fault[14], fault[13], fault[6]}));

    // (A9) The autoconfig word through a register: the address stands from the clock before `x_acf`, and the
    // boards' state changes only at the end of a write's own `x_acf`, so that clock finds the right word in it.
    reg  [15:0] ac_rd_q;
    always @(posedge clk) ac_rd_q <= ac_rd_w;
    // ---- the autoconfig registers: D15-D8 of the bus cycle a 68000 would run
    assign ac_wr_byte = (d_size == 2'd0) ? d_wdata[7:0] : (d_size == 2'd1) ? d_wdata[15:8] :
                        (d_size == 2'd3) ? d_wdata[23:16] : d_wdata[31:24];
    // ---- the control board: b64_ctl.v reads and writes; this module waits for its data
    assign ctl_start = d_new && d_own && !d_queue && !d_sd && !d_acfg;

    // Accesses that can take an interrupt request away: a write to the custom chips' interrupt
    // enable and request registers ($DFF09A, $DFF09C; taken as $DFx098-$DFx09F, so that a long
    // word write that reaches them counts), and every access to the CIAs ($A00000-$BFFFFF).
    // The core runs on while a write is pending, so an instruction that lowers the interrupt
    // mask can execute before the write has reached the chip.  From the request's first clock to
    // its acknowledge the core is therefore shown no interrupt (level 7 excepted, in b64_top.v);
    // the bus master ends the access only when the IPL lines have settled.
    //
    // How the level is hidden (session A6; until then the decode below went straight to the
    // core, and that path, from the core's address register through the decoder into the core's
    // interrupt logic, was the design's worst on 5 seeds of 16).  The decode goes through a
    // register (`gate_r`), which covers the access from its second clock to the clock after its
    // acknowledge.  The first clock is covered without looking at the address: the level is
    // hidden in the first clock of every data access.  For an access that is not one of these
    // that is one clock without a level, which the core does not see: it acts on a level only
    // when two successive samples are equal (docs/INTERFACE.md), and two accesses are at least
    // three clocks apart, so a level that stays gets through between them.
    // (A9: d_ami and not d_bus.  At these addresses there is no SDRAM and no autoconfig register, so the
    // two agree, and d_ami does not wait for the rest of the memory map.)
    wire d_irqacc = d_ami && (d_addr[23:21] == 3'b101 ||
                              (d_we && d_addr[23:16] == 8'hDF && d_addr[8:3] == 6'b010011));
    reg  gate_r = 1'b0, d_req_q = 1'b0;
    always @(posedge clk) begin gate_r <= d_req && d_irqacc && !rst; d_req_q <= d_req && !rst; end
    assign ipl_gate = (d_req && !d_req_q && !fault[15]) || gate_r;

    // The acknowledge of the data port (A9: one equation, as the instruction cache's).  Accesses in
    // progress end from registers; only a write is acknowledged in the clock after its request, and for
    // it everything but the address decoder's answer (the queue, or the SDRAM) is ready early.
    // (A10) The end of the data port's own bus access is known one clock early and kept in a register here: the
    // bus master stands at the pins, the acknowledge at the core.  (ab_for stays while the access runs.)
    reg  d_fin = 1'b0;
    always @(posedge clk) d_fin <= ab_ok_nx && ab_for == F_D;
    wire ak_prog = dc_ack_nx || x_zero || x_acf || (x_own && ctl_ld) || (x_bus && d_fin) || x_flt;
    // (A10) `d_go1` is d_new without `x_idle` and `d_berr`.  Both belong to an access that went past the queue and
    // the SDRAM, and its address, which stands until the acknowledge, is neither a queued write's nor the SDRAM's.
    wire d_go1   = d_req && !d_ack;
    wire ak_q    = d_go1 && !d_rmw && !fault[11] && !q_full_a && !hold_new;     // (d_chipq says that it is a write)
    wire ak_w    = d_go1 && d_we && dc_wr_ok && !away;
    wire d_ack_nx = !rst && (ak_prog || (ak_q && d_chipq) || (ak_w && d_sdw));
`ifdef CR68030
    // (S9b) d_berr of the next clock, as the assignments below make it
`ifdef CR68020_FPU
    wire d_berr_nx = (x_bus && ab_done && ab_for == F_D) ? ab_berr : x_cpu;
`else
    wire d_berr_nx = x_bus && ab_done && ab_for == F_D && ab_berr;
`endif
    initial begin c_ack = 1'b0; c_berr = 1'b0; end
    always @(posedge clk) begin
        c_ack  <= d_ack_nx && !g_nak;
        c_berr <= (d_berr_nx && !g_walk) || g_fnx;
    end
`endif

    always @(posedge clk) begin
        d_ack <= d_ack_nx; d_berr <= 1'b0; d_avec <= 1'b0; ac_wr <= 1'b0;

        // ---------------------------------------------------- the read channel
        if (sd_rd_done) sd_rd_req <= 1'b0;
        if (d_go) begin sd_rd_req <= 1'b1; sd_for_i <= 1'b0; sd_rd_addr <= dc_rd_addr; sd_rd_n <= dc_rd_n; end
        if (i_go) begin sd_rd_req <= 1'b1; sd_for_i <= 1'b1; sd_rd_addr <= ic_rd_addr; sd_rd_n <= ic_rd_n; end
`ifdef B64_IDE
        if (d_go || i_go) sd_for_x <= 1'b0;
        if (x_go) begin sd_rd_req <= 1'b1; sd_for_i <= 1'b0; sd_for_x <= 1'b1; sd_rd_addr <= {9'b010010000, x_rd_addr}; sd_rd_n <= 2'd0; end
`endif

        // ------------------------------------------------------------ data port
        // the SDRAM: b64_dcache.v says when
        if (dc_ld) d_od <= dc_ld_data;
        if (q_put) begin                                         // into the queue (or wait for room)
            q_mem[q_wp[2:0]] <= {d_fc, d_size, d_addr[20:0], d_wdata};
            q_wp <= q_wp + 4'd1;
        end
        // what is not for the queue or the SDRAM; the decoder's lines exclude each other
`ifdef CR68020_FPU
        // (both are set for such an access, x_bus for one clock: the function code is not in the decoder's longest path)
        x_bus  <= x_bus ? !((ab_done && ab_for == F_D) || x_cpu) : (d_new && !d_queue && (d_bus || d_iack) && !fr_hit);
        x_cpu  <= d_new && d_cpu;
        if (x_cpu) d_berr <= 1'b1;
`else
        x_bus  <= x_bus ? !(ab_done && ab_for == F_D) : (d_new && !d_queue && (d_bus || d_iack) && !fr_hit);
`endif
        x_zero <= d_new && d_none;
        x_own  <= x_own ? !ctl_ld : ctl_start;
        x_acf  <= d_new && d_acfg;
        x_flt  <= d_new && fr_hit && !d_queue;
        ac_wr  <= d_new && d_acfg && d_we && !d_addr[0];
        if (x_idle) d_iq <= d_iack;
        if (x_zero) d_od <= 32'd0;                               // nothing there
        if (x_acf)
            d_od <= (d_size == 2'd0) ? {24'd0, d_addr[0] ? 8'hFF : ac_rd_q[15:8]} :
                    (d_size == 2'd1) ? {16'd0, ac_rd_q} : {ac_rd_q, 16'hFFFF};
        if (x_own && ctl_ld) d_od <= ctl_ld_data;
        // an interrupt acknowledge is a cycle on the Amiga bus: VPA gives the autovector, DTACK a
        // vector number on D7-D0, BERR the spurious interrupt
        if (x_bus) begin
            d_od <= ab_rdata;                                    // (A10) not asked whether it is there yet: nobody looks before the acknowledge
            if (ab_done && ab_for == F_D) begin
                d_berr <= ab_berr; d_avec <= d_iq && ab_avec && !ab_berr;
                if (fr_rom) begin fr_v <= !ab_berr; fr_a <= {d_size, d_addr[23:0]}; fr_d <= ab_rdata; end
            end
        end
        if (x_flt && fault[24]) d_od <= fr_d;

        // ----------------- one access at a time: the queue, then the data port, then fetches
        if (ab_done) begin
            ab_req <= 1'b0;
            if (ab_for == F_Q) q_rp <= q_rp + 4'd1;
        end else if (!ab_req) begin
            // (A10) `gate_r` is d_irqacc, registered; it stands from the clock in which `x_bus` is set
            ab_stl <= (q_empty || fault[4]) && x_bus && gate_r;
            if (!q_empty && !(fault[4] && (x_bus || ib_want))) begin
                ab_req <= 1'b1; ab_for <= F_Q;
                ab_addr <= {3'b000, q_out[52:32]}; ab_size <= q_out[54:53]; ab_we <= 1'b1; ab_wdata <= q_out[31:0];
                ab_fc <= q_out[57:55]; ab_iack <= 1'b0;
`ifdef CR68020_FPU
            end else if (x_bus && !x_cpu && !hold_new) begin
`else
            end else if (x_bus && !hold_new) begin
`endif
                ab_req <= 1'b1; ab_for <= F_D;
                ab_addr <= d_addr[23:0]; ab_size <= d_size; ab_we <= d_we; ab_wdata <= d_wdata; ab_fc <= d_fc;
                ab_iack <= d_iq;
            end else if (ib_want && !hold_new) begin
                ab_req <= 1'b1; ab_for <= F_I;
                ab_addr <= {ib_addr[23:2], 2'b00}; ab_size <= 2'd2; ab_we <= 1'b0; ab_fc <= {ib_super, 2'b10};
                ab_iack <= 1'b0;
            end
        end

        // (A9) The two flags of the queue, for the number of entries after this clock: the compares are
        // of the registered pointers, and the write that is being taken, which comes through the
        // address decoder and waits for `q_full` itself, only chooses between them.
`ifdef CR68020_FPU
        q_ne   <= q_ne_nx;
`else
        q_ne   <= !rst && (q_put || (q_get ? q_n > 4'd1 : q_n != 4'd0));
`endif
        // (A10) `q_full` looks at the pointers alone and so rises one clock after the eighth entry's
        // pointer: in that clock d_ack is there, and nothing is taken (see q_take and d_new).
        q_full <= !rst && !q_get && q_n[3]; q_full_a <= !rst && !q_get && q_n[3];

        // (a read the controller has started at a reset runs to its end there; the reset lasts longer)
        if (rst) begin
            x_bus <= 1'b0; x_zero <= 1'b0; x_own <= 1'b0; x_acf <= 1'b0; x_flt <= 1'b0;
            ab_req <= 1'b0; q_wp <= 4'd0; q_rp <= 4'd0;
            sd_rd_req <= 1'b0; ac_wr <= 1'b0;
        end
    end
    // cache events for the benches.  Instruction cache: [0] a 2-clock hit, [1] an ordinary hit,
    // [2] a line fill starts, [3] one long word is read past the cache, [4] a write marks a line
    // invalid, [5] a fill is thrown away because its line was written.  Data cache: [6] a 3-clock
    // read hit, [7] an ordinary read hit (first line), [8] a line fill starts, [9] a write updates a line,
    // [10] (C1) one long word is read past the data cache (the cache off or frozen).
    assign ev = {dc_ev_one, dc_ev_upd, dc_ev_fill, dc_ev_hit, dc_ev_fast, ic_ev_poi, ic_ev_inv, ic_ev_one, ic_ev_fill,
                 ic_ev_hit, ic_ev_fast};
    wire _unused = &{1'b0, dc_busy, fault, 1'b0};
endmodule
`default_nettype wire
