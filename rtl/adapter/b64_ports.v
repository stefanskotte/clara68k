// b64_ports: serves the core's two memory ports (docs/INTERFACE.md).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/INTERFACE.md and docs/ADAPTER_ARCH.md section 3.
//
// An address is on the Amiga bus (one access of the bus master), in the SDRAM
// (fast RAM; session A4, below), in the autoconfig registers of a board of the
// adapter's own, or nowhere (zero, in 3 clocks).  The data port goes before the
// instruction port at the bus master and at the SDRAM.  The interrupt
// acknowledge is an access of the bus master too.  Sessions A5 and A6 add the
// caches and the control board here.
//
// The SDRAM without caches (session A4; docs/ADAPTER_SPEC.md sections 10, 12):
// every access goes to the controller (b64_sdram.v).
//  - A fetch is a read of one long word.
//  - A data read inside one long word is a read of one long word.  One that
//    crosses into the next long word of the same 16-byte line is one read of
//    two long words; one that crosses a line is two reads.  The bytes wanted
//    are then moved to the right end of d_rdata.
//  - A data write goes into the controller's write buffer and is acknowledged
//    in the next clock, when the buffer has room; a write over two long words
//    is two entries and one clock more.  The controller reads only when the
//    buffer is empty, so a read sees every write before it.
//  - Reads share one channel to the controller: the data port first.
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
// a write passes the bus cycle's D15-D12 on.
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
//  - every acknowledge, error and data input of the core comes from a
//    register of this module;
//  - an instruction fetch is acknowledged only if the core still shows the
//    address that was fetched; a fetch the core has given up is finished on
//    the bus and dropped.  A request is taken as new whenever i_req is high
//    and i_ack is not (the core ignores an acknowledge in the first clock of
//    a new address, and then simply asks again);
//  - a data access is taken when d_req is high and neither d_ack nor d_berr.
`default_nettype none

module b64_ports (
    input  wire        clk,
    input  wire        rst,              // with the core's reset
    // instruction port
    input  wire        i_req,
    input  wire [31:2] i_addr,
    input  wire        i_super,
    output reg         i_ack,
    output reg  [31:0] i_rdata,
    output reg         i_berr,
    // data port
    input  wire        d_req,
    input  wire        d_we,
    input  wire [31:0] d_addr,
    input  wire [1:0]  d_size,
    input  wire [31:0] d_wdata,
    input  wire [2:0]  d_fc,
    input  wire        d_rmw,
    output reg         d_ack,
    output reg  [31:0] d_rdata,
    output reg         d_berr,
    output reg         d_avec,
    // where the addresses belong (b64_decode, combinational)
    input  wire        i_bus,
    input  wire        d_bus,
    input  wire        d_iack,
    input  wire        d_chipq,          // a Chip RAM write
    input  wire        i_sd,             // the fetch is from the SDRAM
    input  wire [22:0] i_sda,            // its long word address there
    input  wire        d_sd,
    input  wire [22:0] d_sda,
    input  wire        d_acfg,           // the autoconfig registers of an adapter board
    input  wire        hold_new,         // take nothing new (the RESET instruction is waiting or running)
    output wire        quiet,            // the queue is empty and no access is with the bus master
    input  wire [15:0] fault,            // test bench only (tb/adapter/README.md); zero otherwise
    input  wire        own,              // the adapter owns the Amiga bus (used by a fault bit only)
    // the SDRAM controller
    output reg         sd_rd_req,
    output reg  [22:0] sd_rd_addr,
    output reg  [1:0]  sd_rd_n,
    input  wire        sd_rd_beat,
    input  wire        sd_rd_done,
    input  wire [31:0] sd_rd_data,
    output reg         wb_push,
    output reg  [58:0] wb_din,
    input  wire        wb_room,
    // the autoconfig registers
    input  wire [15:0] ac_rd_w,          // the word at d_addr[7:1]
    output reg         ac_wr,            // one clock: a write (address and data are the data port's)
    output wire [3:0]  ac_wr_nib,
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
    input  wire        ab_berr,
    input  wire        ab_avec,
    input  wire [31:0] ab_rdata
);
    localparam [2:0] P_IDLE = 3'd0, P_BUS = 3'd1, P_ZERO = 3'd2, P_SDR = 3'd3, P_SDW = 3'd4, P_ACF = 3'd5;
    reg [2:0]  ist = P_IDLE, dst = P_IDLE;
    reg [31:2] i_aq;                     // the address being fetched
    reg        i_sq;
    reg        d_iq;                     // the access is an interrupt acknowledge
    localparam [1:0] F_I = 2'd0, F_D = 2'd1, F_Q = 2'd2;
    reg [1:0]  ab_for;                   // whose access the bus master has

    // the queue: 8 entries of address (21 bits), size, function code and data, in distributed RAM
    reg [57:0] q_mem [0:7];
    reg [3:0]  q_wp = 4'd0, q_rp = 4'd0;
    wire       q_empty = q_wp == q_rp;
    wire       q_full  = q_wp[2:0] == q_rp[2:0] && q_wp[3] != q_rp[3];
    wire [57:0] q_out  = q_mem[q_rp[2:0]];
    wire       d_queue = d_chipq && !d_rmw && !fault[11];
    wire       q_take  = d_req && !d_ack && !d_berr && d_queue && !q_full && !hold_new;
    assign quiet = q_empty && !ab_req;
    initial begin
        i_ack = 1'b0; i_berr = 1'b0; d_ack = 1'b0; d_berr = 1'b0; d_avec = 1'b0; ab_req = 1'b0;
        sd_rd_req = 1'b0; wb_push = 1'b0; ac_wr = 1'b0;
    end

    // ---- the SDRAM
    // the bytes of a data access in its long word(s): the offset of the first, of the last (0 to 6)
    wire [1:0]  d_nb1   = (d_size == 2'd0) ? 2'd0 : (d_size == 2'd1) ? 2'd1 : (d_size == 2'd3) ? 2'd2 : 2'd3;
    wire [2:0]  d_end   = {1'b0, d_addr[1:0]} + {1'b0, d_nb1};
    wire        d_cross = d_end[2];
    // write data: left-justified, then moved to its place in two long words
    wire [31:0] d_wl    = (d_size == 2'd0) ? {d_wdata[7:0], 24'd0} : (d_size == 2'd1) ? {d_wdata[15:0], 16'd0} :
                          (d_size == 2'd3) ? {d_wdata[23:0], 8'd0} : d_wdata;
    wire [63:0] d_w64   = {d_wl, 32'd0} >> {d_addr[1:0], 3'b000};
    wire [3:0]  d_bm    = (d_size == 2'd0) ? 4'b1000 : (d_size == 2'd1) ? 4'b1100 : (d_size == 2'd3) ? 4'b1110 : 4'b1111;
    wire [7:0]  d_be8   = {d_bm, 4'b0000} >> d_addr[1:0];
    reg  [22:0] d_sda_q, i_sda_q;         // the long word addresses of the accesses in progress
    reg  [3:0]  d_be1_q;                  // the second entry of a write over two long words
    reg  [31:0] d_w1_q;
    reg  [2:0]  dq_end;                   // a read's properties
    reg         dq_cross, dq_xl;
    reg         d_want = 1'b0, i_want = 1'b0;   // the access waits for the read channel
    reg         d_ph = 1'b0;              // the second long word of a crossing read is next
    reg         sd_for_i;                 // whose read the controller has
    reg  [31:0] d_xa;                     // the first long word of a crossing read
    wire [63:0] d_r64   = dq_cross ? {d_xa, sd_rd_data} : {sd_rd_data, 32'd0};
    wire [31:0] d_res   = d_r64 >> {~dq_end, 3'b000};
    wire        d_new   = dst == P_IDLE && d_req && !d_ack && !d_berr;
    wire        i_new   = ist == P_IDLE && i_req && !i_ack;
    // who gets the read channel in this clock: the data port first
    wire        ch_free = !sd_rd_req && !(fault[12] && !own);
    wire        d_take  = ch_free && ((d_new && d_sd && !d_we) || (dst == P_SDR && d_want));
    wire        i_take  = ch_free && !d_take && ((i_new && i_sd) || (ist == P_SDR && i_want));

    // ---- the autoconfig registers: D15-D12 of the bus cycle a 68000 would run
    assign ac_wr_nib = (d_size == 2'd0) ? d_wdata[7:4] : (d_size == 2'd1) ? d_wdata[15:12] :
                       (d_size == 2'd3) ? d_wdata[23:20] : d_wdata[31:28];

    wire i_same = i_req && i_addr == i_aq;

    // Accesses that can take an interrupt request away: a write to the custom chips' interrupt
    // enable and request registers ($DFF09A, $DFF09C; taken as $DFx098-$DFx09F, so that a long
    // word write that reaches them counts), and every access to the CIAs ($A00000-$BFFFFF).
    // The core runs on while a write is pending, so an instruction that lowers the interrupt
    // mask can execute before the write has reached the chip.  From the request's first clock to
    // its acknowledge the core is therefore shown no interrupt (level 7 excepted, in b64_top.v);
    // the bus master ends the access only when the IPL lines have settled.
    wire d_irqacc = d_bus && (d_addr[23:21] == 3'b101 ||
                              (d_we && d_addr[23:16] == 8'hDF && d_addr[8:3] == 6'b010011));
    assign ipl_gate = d_req && d_irqacc;

    always @(posedge clk) begin
        i_ack <= 1'b0; i_berr <= 1'b0; d_ack <= 1'b0; d_berr <= 1'b0; d_avec <= 1'b0;
        wb_push <= 1'b0; ac_wr <= 1'b0;

        // ---------------------------------------------------- the read channel
        if (sd_rd_done) sd_rd_req <= 1'b0;
        if (d_take) begin
            sd_rd_req <= 1'b1; sd_for_i <= 1'b0; d_want <= 1'b0;
            if (dst == P_SDR) begin sd_rd_addr <= d_ph ? d_sda_q + 23'd1 : d_sda_q; sd_rd_n <= {1'b0, dq_cross && !dq_xl}; end
            else              begin sd_rd_addr <= d_sda; sd_rd_n <= {1'b0, d_cross && d_addr[3:2] != 2'b11}; end
        end
        if (i_take) begin
            sd_rd_req <= 1'b1; sd_for_i <= 1'b1; i_want <= 1'b0; sd_rd_n <= 2'd0;
            sd_rd_addr <= (ist == P_SDR) ? i_sda_q : i_sda;
        end

        // ------------------------------------------------------------ data port
        case (dst)
        P_IDLE: if (d_req && !d_ack && !d_berr) begin
            d_sda_q <= d_sda;
            if (d_queue) begin                                   // into the queue, or wait for room
                if (q_take) begin
                    q_mem[q_wp[2:0]] <= {d_fc, d_size, d_addr[20:0], d_wdata};
                    q_wp <= q_wp + 4'd1; d_ack <= 1'b1;
                end
            end else if (d_sd && d_we) begin                     // into the write buffer, or wait for room
                if (wb_room && !(fault[12] && !own)) begin
                    wb_push <= 1'b1; wb_din <= {d_sda, d_be8[7:4], d_w64[63:32]};
                    d_be1_q <= d_be8[3:0]; d_w1_q <= d_w64[31:0];
                    if (d_cross) dst <= P_SDW; else d_ack <= 1'b1;
                end
            end else if (d_sd) begin                             // a read from the SDRAM
                dq_end <= d_end; dq_cross <= d_cross; dq_xl <= d_cross && d_addr[3:2] == 2'b11;
                d_ph <= 1'b0; d_want <= !d_take; dst <= P_SDR;
            end else if (d_acfg) begin
                ac_wr <= d_we && !d_addr[0]; dst <= P_ACF;
            end else begin
                d_iq <= d_iack;
                dst  <= (d_bus || d_iack) ? P_BUS : P_ZERO;
            end
        end
        P_ZERO: begin
            d_rdata <= 32'd0; d_ack <= 1'b1; dst <= P_IDLE;      // nothing there
        end
        P_SDW: begin                                             // the second long word of a write
            wb_push <= 1'b1; wb_din <= {d_sda_q + 23'd1, d_be1_q, d_w1_q};
            d_ack <= 1'b1; dst <= P_IDLE;
        end
        P_SDR: if (sd_rd_beat && !sd_for_i && sd_rd_req) begin
            if (dq_cross && !d_ph) begin                         // the first long word of two
                d_xa <= sd_rd_data; d_ph <= 1'b1;
                if (dq_xl) d_want <= 1'b1;                       // the second is a read of its own
            end else begin
                d_rdata <= d_res; d_ack <= 1'b1; dst <= P_IDLE;
            end
        end
        P_ACF: begin
            d_rdata <= (d_size == 2'd0) ? {24'd0, d_addr[0] ? 8'hFF : ac_rd_w[15:8]} :
                       (d_size == 2'd1) ? {16'd0, ac_rd_w} : {ac_rd_w, 16'hFFFF};
            d_ack <= 1'b1; dst <= P_IDLE;
        end
        // an interrupt acknowledge is a cycle on the Amiga bus: VPA gives the autovector, DTACK a
        // vector number on D7-D0, BERR the spurious interrupt
        P_BUS: if (ab_done && ab_for == F_D) begin
            d_rdata <= ab_rdata; d_ack <= !ab_berr; d_berr <= ab_berr; d_avec <= d_iq && ab_avec && !ab_berr;
            dst <= P_IDLE;
        end
        default: dst <= P_IDLE;
        endcase

        // ----------------------------------------------------- instruction port
        case (ist)
        P_IDLE: if (i_req && !i_ack) begin
            i_aq <= i_addr; i_sq <= i_super; i_sda_q <= i_sda;
            if (i_sd) begin i_want <= !i_take; ist <= P_SDR; end
            else ist <= i_bus ? P_BUS : P_ZERO;
        end
        P_SDR: if (sd_rd_beat && sd_for_i && sd_rd_req) begin
            i_rdata <= sd_rd_data; i_ack <= i_same; ist <= P_IDLE;
        end
        P_ZERO: begin
            i_rdata <= 32'd0; i_ack <= i_same; ist <= P_IDLE;
        end
        P_BUS: if (ab_done && ab_for == F_I) begin
            i_rdata <= ab_rdata; i_ack <= i_same; i_berr <= i_same && ab_berr; ist <= P_IDLE;
        end
        default: ist <= P_IDLE;
        endcase

        // ----------------- one access at a time: the queue, then the data port, then fetches
        if (ab_done) begin
            ab_req <= 1'b0;
            if (ab_for == F_Q) q_rp <= q_rp + 4'd1;
        end else if (!ab_req) begin
            if (!q_empty && !(fault[4] && (dst == P_BUS || ist == P_BUS))) begin
                ab_req <= 1'b1; ab_for <= F_Q;
                ab_addr <= {3'b000, q_out[52:32]}; ab_size <= q_out[54:53]; ab_we <= 1'b1; ab_wdata <= q_out[31:0];
                ab_fc <= q_out[57:55]; ab_iack <= 1'b0; ab_stl <= 1'b0;
            end else if (dst == P_BUS && !hold_new) begin
                ab_req <= 1'b1; ab_for <= F_D;
                ab_addr <= d_addr[23:0]; ab_size <= d_size; ab_we <= d_we; ab_wdata <= d_wdata; ab_fc <= d_fc;
                ab_iack <= d_iq; ab_stl <= d_irqacc;
            end else if (ist == P_BUS && !hold_new) begin
                ab_req <= 1'b1; ab_for <= F_I;
                ab_addr <= {i_aq[23:2], 2'b00}; ab_size <= 2'd2; ab_we <= 1'b0; ab_fc <= {i_sq, 2'b10};
                ab_iack <= 1'b0; ab_stl <= 1'b0;
            end
        end

        // (a read the controller has started at a reset runs to its end there; the reset lasts longer)
        if (rst) begin
            ist <= P_IDLE; dst <= P_IDLE; ab_req <= 1'b0; q_wp <= 4'd0; q_rp <= 4'd0;
            sd_rd_req <= 1'b0; d_want <= 1'b0; i_want <= 1'b0; wb_push <= 1'b0; ac_wr <= 1'b0;
        end
    end
endmodule
`default_nettype wire
