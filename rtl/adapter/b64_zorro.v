// b64_zorro: the adapter's own expansion boards and their autoconfig.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md section 9, which is written from the autoconfig chapter
// of the Amiga Hardware Reference Manual.  The manufacturer and product
// numbers, the type byte and the idea of offering a smaller size after a
// shut-up are jbilander's (docs/THIRD_PARTY.md).
//
// Session A4: board 1 only, the fast RAM in the Zorro II space.  (Board 2, the
// control board with the boot ROM, is session A6's; until then the chain goes
// on after board 1.)
//
// While `acfg_on` is high the board answers at $E80000-$E8FFFF, inside the
// FPGA: the access does not appear on the Amiga bus.  A register is a byte,
// read as two nibbles at two even addresses, each on D15-D12; every register
// but the first reads inverted.  A write of the base address (offset $48:
// A23-A20 on D15-D12) configures the board; a write to $4C shuts it up.
//
// Board 1, logical register values:
//   $00 type      $E0 | size: Zorro II, linked into the free memory, no ROM;
//                 size 8 MB (code 0), then 4 MB (7), 2 MB (6), 1 MB (5)
//   $04 product   13            $08 flags  $80: wants the 8 MB space, can be shut up
//   $10 manufacturer 5194 ($144A)          everything else 0
//
// Shut up as 8 MB, the board offers itself again as 4 MB, then 2 MB, then
// 1 MB, then it gives up.  The chain's output goes low when the board is
// configured or has given up.  A low RESET line (whoever drives it) puts
// everything back.  The board is there only while `cfgin_n` is low.
`default_nettype none

module b64_zorro (
    input  wire        clk,
    input  wire        amiga_rst,        // the RESET line is low
    input  wire        cfgin_n,          // pin
    output reg         cfgout_n,         // pin
    // the autoconfig registers, from the data port
    input  wire [7:1]  rd_a,             // address bits 7-1 of the word wanted
    output wire [15:0] rd_w,             // that word: the nibble on bits 15-12, the rest high
    input  wire        wr,               // one clock: a write to an even address of the registers
    input  wire [7:1]  wr_a,
    input  wire [3:0]  wr_nib,           // D15-D12 of the write
    // for the decoders
    output wire        acfg_on,          // a board is waiting at $E80000
    output reg         z2_on,            // the fast RAM board is configured
    output reg  [3:0]  z2_base,          // its base: address bits 23-20
    output wire [3:0]  z2_mbs            // its size in MB
);
    reg [1:0] cfg_s = 2'b11;
    reg [2:0] step = 3'd0;               // 0 to 3: offered as 8, 4, 2, 1 MB; 4: given up
    initial begin z2_on = 1'b0; z2_base = 4'd0; cfgout_n = 1'b1; end
    wire      gone = step[2];
    assign acfg_on = !cfg_s[1] && !z2_on && !gone && !amiga_rst;
    assign z2_mbs  = 4'd8 >> step[1:0];
    wire [2:0] size = (step[1:0] == 2'd0) ? 3'b000 : (step[1:0] == 2'd1) ? 3'b111 :
                      (step[1:0] == 2'd2) ? 3'b110 : 3'b101;

    reg [3:0] nib;
    always @(*) begin
        case (rd_a)
        7'h00: nib = 4'hE;                               // $00: type, as it is
        7'h01: nib = {1'b0, size};
        7'h02: nib = 4'hF;  7'h03: nib = 4'h2;           // $04: product 13, inverted
        7'h04: nib = 4'h7;                               // $08: flags $80, inverted
        7'h08: nib = 4'hE;  7'h09: nib = 4'hB;           // $10: manufacturer high byte $14, inverted
        7'h0A: nib = 4'hB;  7'h0B: nib = 4'h5;           // $14: manufacturer low byte $4A, inverted
        default: nib = 4'hF;                             // zero, inverted
        endcase
    end
    assign rd_w = {nib, 12'hFFF};

    always @(posedge clk) begin
        cfg_s <= {cfg_s[0], cfgin_n};
        cfgout_n <= ~((z2_on | gone) & ~cfg_s[1]);
        if (wr && acfg_on) begin
            if (wr_a == 7'h24) begin z2_on <= 1'b1; z2_base <= wr_nib; end
            else if (wr_a[7:2] == 6'h13) step <= step + 3'd1;          // $4C (and $4E): shut up
        end
        if (amiga_rst) begin z2_on <= 1'b0; step <= 3'd0; end
    end
endmodule
`default_nettype wire
