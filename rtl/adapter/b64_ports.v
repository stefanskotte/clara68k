// b64_ports: serves the core's two memory ports (docs/INTERFACE.md).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/INTERFACE.md and docs/ADAPTER_ARCH.md section 3.
//
// Sessions A2 and A3: there is no SDRAM and there are no boards of the
// adapter's own yet.  An address is either on the Amiga bus (one access of the
// bus master) or nowhere (zero, in 3 clocks).  The data port goes before the
// instruction port at the bus master.  The interrupt acknowledge is an access
// of the bus master too.  Sessions A4 to A6 add the SDRAM with its caches and
// the own boards here.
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
    input  wire        hold_new,         // take nothing new (the RESET instruction is waiting or running)
    output wire        quiet,            // the queue is empty and no access is with the bus master
    input  wire [7:0]  fault,            // test bench only (tb/adapter/README.md); zero otherwise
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
    localparam [1:0] P_IDLE = 2'd0, P_BUS = 2'd1, P_ZERO = 2'd2;
    reg [1:0]  ist = P_IDLE, dst = P_IDLE;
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
    wire       q_take  = d_req && !d_ack && !d_berr && d_chipq && !d_rmw && !q_full && !hold_new;
    assign quiet = q_empty && !ab_req;
    initial begin i_ack = 1'b0; i_berr = 1'b0; d_ack = 1'b0; d_berr = 1'b0; d_avec = 1'b0; ab_req = 1'b0; end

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

        // ------------------------------------------------------------ data port
        case (dst)
        P_IDLE: if (d_req && !d_ack && !d_berr) begin
            if (d_chipq && !d_rmw) begin                         // into the queue, or wait for room
                if (q_take) begin
                    q_mem[q_wp[2:0]] <= {d_fc, d_size, d_addr[20:0], d_wdata};
                    q_wp <= q_wp + 4'd1; d_ack <= 1'b1;
                end
            end else begin
                d_iq <= d_iack;
                dst  <= (d_bus || d_iack) ? P_BUS : P_ZERO;
            end
        end
        P_ZERO: begin
            d_rdata <= 32'd0; d_ack <= 1'b1; dst <= P_IDLE;      // nothing there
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
            i_aq <= i_addr; i_sq <= i_super;
            ist  <= i_bus ? P_BUS : P_ZERO;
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

        if (rst) begin ist <= P_IDLE; dst <= P_IDLE; ab_req <= 1'b0; q_wp <= 4'd0; q_rp <= 4'd0; end
    end
endmodule
`default_nettype wire
