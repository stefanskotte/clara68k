// b64_ports: serves the core's two memory ports (docs/INTERFACE.md).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/INTERFACE.md and docs/ADAPTER_ARCH.md section 3.
//
// Session A2: there is no SDRAM and there are no boards of the adapter's own
// yet.  An address is either on the Amiga bus (one access of the bus master)
// or nowhere (zero, in 3 clocks).  The data port goes before the instruction
// port at the bus master.  Sessions A3 to A6 add the Chip RAM queue, the
// interrupt acknowledge, the SDRAM with its caches and the own boards here.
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
    output reg         d_ack,
    output reg  [31:0] d_rdata,
    output reg         d_berr,
    output reg         d_avec,
    // where the addresses belong (b64_decode, combinational)
    input  wire        i_bus,
    input  wire        d_bus,
    input  wire        d_iack,
    // the bus master
    output reg         ab_req,
    output reg  [23:0] ab_addr,
    output reg  [1:0]  ab_size,
    output reg         ab_we,
    output reg  [31:0] ab_wdata,
    output reg  [2:0]  ab_fc,
    input  wire        ab_done,
    input  wire        ab_berr,
    input  wire [31:0] ab_rdata
);
    localparam [1:0] P_IDLE = 2'd0, P_BUS = 2'd1, P_ZERO = 2'd2;
    reg [1:0]  ist = P_IDLE, dst = P_IDLE;
    reg [31:2] i_aq;                     // the address being fetched
    reg        i_sq;
    reg        d_iq;                     // the access is an interrupt acknowledge (answered in session A3)
    reg        ab_for_d;
    initial begin i_ack = 1'b0; i_berr = 1'b0; d_ack = 1'b0; d_berr = 1'b0; d_avec = 1'b0; ab_req = 1'b0; end

    wire i_same = i_req && i_addr == i_aq;

    always @(posedge clk) begin
        i_ack <= 1'b0; i_berr <= 1'b0; d_ack <= 1'b0; d_berr <= 1'b0; d_avec <= 1'b0;

        // ------------------------------------------------------------ data port
        case (dst)
        P_IDLE: if (d_req && !d_ack && !d_berr) begin
            d_iq <= d_iack;
            dst  <= d_bus ? P_BUS : P_ZERO;
        end
        P_ZERO: begin
            // nothing there.  (An interrupt acknowledge cannot come before session A3 gives the core
            // an interrupt level; it is answered as an autovector.)
            d_rdata <= 32'd0; d_ack <= 1'b1; d_avec <= d_iq; dst <= P_IDLE;
        end
        P_BUS: if (ab_done && ab_for_d) begin
            d_rdata <= ab_rdata; d_ack <= !ab_berr; d_berr <= ab_berr; dst <= P_IDLE;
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
        P_BUS: if (ab_done && !ab_for_d) begin
            i_rdata <= ab_rdata; i_ack <= i_same; i_berr <= i_same && ab_berr; ist <= P_IDLE;
        end
        default: ist <= P_IDLE;
        endcase

        // ------------------------------------------- one access at a time, data first
        if (ab_done) ab_req <= 1'b0;
        else if (!ab_req) begin
            if (dst == P_BUS) begin
                ab_req <= 1'b1; ab_for_d <= 1'b1;
                ab_addr <= d_addr[23:0]; ab_size <= d_size; ab_we <= d_we; ab_wdata <= d_wdata; ab_fc <= d_fc;
            end else if (ist == P_BUS) begin
                ab_req <= 1'b1; ab_for_d <= 1'b0;
                ab_addr <= {i_aq[23:2], 2'b00}; ab_size <= 2'd2; ab_we <= 1'b0; ab_fc <= {i_sq, 2'b10};
            end
        end

        if (rst) begin ist <= P_IDLE; dst <= P_IDLE; ab_req <= 1'b0; end
    end
endmodule
`default_nettype wire
