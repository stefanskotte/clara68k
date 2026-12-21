// b64_zorro: the adapter's own expansion boards and their autoconfig.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md section 9, which is written from the autoconfig chapter
// of the Amiga Hardware Reference Manual.  The manufacturer and product
// numbers, the type byte and the idea of offering a smaller size after a
// shut-up are jbilander's (docs/THIRD_PARTY.md).
//
// Two boards, one after the other: board 1, the fast RAM in the Zorro II
// space (session A4), then board 2, the control board with the boot ROM
// (session A6; its registers are b64_ctl.v).
//
// While `acfg_on` is high a board answers at $E80000-$E8FFFF, inside the
// FPGA: the access does not appear on the Amiga bus.  A register is a byte,
// read as two nibbles at two even addresses, each on D15-D12; every register
// but the first reads inverted.  A write to offset $48 configures the board;
// a write to $4C shuts it up.
//
// Board 1, logical register values:
//   $00 type      $E0 | size: Zorro II, linked into the free memory, no ROM;
//                 size 8 MB (code 0), then 4 MB (7), 2 MB (6), 1 MB (5)
//   $04 product   13            $08 flags  $80: wants the 8 MB space, can be shut up
//   $10 manufacturer 5194 ($144A)          everything else 0
//   $48 takes A23-A20 from D15-D12.
//
// Shut up as 8 MB, board 1 offers itself again as 4 MB, then 2 MB, then
// 1 MB, then it gives up.
//
// Board 2, logical register values:
//   $00 type      $D1: Zorro II, not memory, boot vector valid, 64 KB
//   $04 product   14            $08 flags  $00: anywhere in the I/O space, can be shut up
//   $10 manufacturer 5194       $28 boot vector $2000: the offset of the DiagArea from the
//                 board's base (the boot ROM repeats every 2 KB, so $2000 is its first byte;
//                 see b64_ctl.v and docs/ADAPTER_SPEC.md section 9.2 for why not zero)
//   $48 takes A23-A16 from D15-D8 of the write (the Hardware Reference Manual's byte at
//   $48; a write to $4A, the low nibble alone, is accepted and ignored).
//
// Shut up, board 2 stays away until the next reset.
//
// Board 3, in a build with B64_IDE and only when the loader found the ROM in the
// flash (`rom_ok`, b64_flash.v): the IDE board (b64_ide.v; docs/IDE_SPEC.md
// section 1).  The numbers are RIPPLE-IDE's, which LIV2's driver reads:
//   $00 type      $D1: Zorro II, not memory, boot vector valid, 64 KB
//   $04 product   7             $08 flags  $00
//   $10 manufacturer 5194       $18 serial number 1 (the ROM at odd addresses)
//   $28 boot vector $0008
//   $48 as board 2, with the same bases refused.  Shut up, it stays away
//   until the next reset.
//
// The chain's output goes low when all boards are configured or have given
// up.  A low RESET line (whoever drives it) puts everything back.  The
// boards are there only while `cfgin_n` is low.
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
    input  wire [7:0]  wr_byte,          // D15-D8 of the write
    // for the decoders
    output wire        acfg_on,          // a board is waiting at $E80000
    output reg         z2_on,            // the fast RAM board is configured
    output reg  [3:0]  z2_base,          // its base: address bits 23-20
    output wire [3:0]  z2_mbs,           // its size in MB
    output reg  [15:0] z2_map,           // the same three as one bit for each megabyte of the 24-bit space: the
                                         // decoders look an address up in it instead of comparing (A9)
    output reg         io_on,            // the control board is configured
`ifdef B64_IDE
    input  wire        rom_ok,           // the IDE board's ROM is in the SDRAM
    output reg         ide_on,           // the IDE board is configured
    output reg  [7:0]  ide_base,         // its base: address bits 23-16
`endif
    output reg  [7:0]  io_base           // its base: address bits 23-16
);
    reg [1:0] cfg_s = 2'b11;
    reg [2:0] step = 3'd0;               // 0 to 3: offered as 8, 4, 2, 1 MB; 4: given up
    reg       io_gone = 1'b0;            // board 2 was shut up
    initial begin z2_on = 1'b0; z2_map = 16'd0; z2_base = 4'd0; cfgout_n = 1'b1; io_on = 1'b0; io_base = 8'd0; end
    wire      gone = step[2];
    wire      b1_done = z2_on | gone;
    wire      b2_done = io_on | io_gone;
`ifdef B64_IDE
    reg       ide_gone = 1'b0;           // board 3 was shut up
    initial begin ide_on = 1'b0; ide_base = 8'd0; end
    wire      b3_done = ide_on | ide_gone | ~rom_ok;
    assign acfg_on = !cfg_s[1] && !(b1_done && b2_done && b3_done) && !amiga_rst;
`else
    assign acfg_on = !cfg_s[1] && !(b1_done && b2_done) && !amiga_rst;
`endif
    assign z2_mbs  = 4'd8 >> step[1:0];
    wire [2:0] size = (step[1:0] == 2'd0) ? 3'b000 : (step[1:0] == 2'd1) ? 3'b111 :
                      (step[1:0] == 2'd2) ? 3'b110 : 3'b101;

    // the board's megabytes at the base that the write on the port gives
    wire [7:0]  map_1 = (step[1:0] == 2'd0) ? 8'hFF : (step[1:0] == 2'd1) ? 8'h0F : (step[1:0] == 2'd2) ? 8'h03 : 8'h01;
    wire [15:0] map_n = ({8'd0, map_1} << wr_byte[7:4]) & 16'h03FC;

    reg [3:0] nib1, nib2;
    always @(*) begin
        case (rd_a)
        7'h00: nib1 = 4'hE;                              // $00: type, as it is
        7'h01: nib1 = {1'b0, size};
        7'h02: nib1 = 4'hF;  7'h03: nib1 = 4'h2;         // $04: product 13, inverted
        7'h04: nib1 = 4'h7;                              // $08: flags $80, inverted
        7'h08: nib1 = 4'hE;  7'h09: nib1 = 4'hB;         // $10: manufacturer high byte $14, inverted
        7'h0A: nib1 = 4'hB;  7'h0B: nib1 = 4'h5;         // $14: manufacturer low byte $4A, inverted
        default: nib1 = 4'hF;                            // zero, inverted
        endcase
        case (rd_a)
        7'h00: nib2 = 4'hD;  7'h01: nib2 = 4'h1;         // $00: type $D1, as it is
        7'h02: nib2 = 4'hF;  7'h03: nib2 = 4'h1;         // $04: product 14, inverted
        7'h08: nib2 = 4'hE;  7'h09: nib2 = 4'hB;         // $10, $14: manufacturer, as board 1
        7'h0A: nib2 = 4'hB;  7'h0B: nib2 = 4'h5;
        7'h14: nib2 = 4'hD;                              // $28: boot vector $2000, inverted
        default: nib2 = 4'hF;
        endcase
    end
`ifdef B64_IDE
    reg [3:0] nib3;
    always @(*) begin
        case (rd_a)
        7'h00: nib3 = 4'hD;  7'h01: nib3 = 4'h1;         // $00: type $D1, as it is
        7'h02: nib3 = 4'hF;  7'h03: nib3 = 4'h8;         // $04: product 7, inverted
        7'h08: nib3 = 4'hE;  7'h09: nib3 = 4'hB;         // $10, $14: manufacturer, as board 1
        7'h0A: nib3 = 4'hB;  7'h0B: nib3 = 4'h5;
        7'h13: nib3 = 4'hE;                              // $24: the serial number's last byte, 1, inverted
        7'h17: nib3 = 4'h7;                              // $2C: boot vector $0008, inverted
        default: nib3 = 4'hF;
        endcase
    end
    assign rd_w = {!b1_done ? nib1 : !b2_done ? nib2 : nib3, 12'hFFF};
`else
    assign rd_w = {b1_done ? nib2 : nib1, 12'hFFF};
`endif

    always @(posedge clk) begin
        cfg_s <= {cfg_s[0], cfgin_n};
`ifdef B64_IDE
        cfgout_n <= ~(b1_done & b2_done & b3_done & ~cfg_s[1]);
`else
        cfgout_n <= ~(b1_done & b2_done & ~cfg_s[1]);
`endif
        if (wr && acfg_on) begin
            if (!b1_done) begin
                if (wr_a == 7'h24) begin z2_on <= 1'b1; z2_base <= wr_byte[7:4]; z2_map <= map_n; end
                else if (wr_a[7:2] == 6'h13) step <= step + 3'd1;      // $4C (and $4E): shut up
`ifdef B64_IDE
            end else if (b2_done) begin
                if (wr_a == 7'h24) begin
                    if (wr_byte[7:5] == 3'd0 || wr_byte[7:3] == 5'h1F) ide_gone <= 1'b1;
                    else begin ide_on <= 1'b1; ide_base <= wr_byte; end
                end
                else if (wr_a[7:2] == 6'h13) ide_gone <= 1'b1;
`endif
            end else begin
                // (A10) A base below $200000 (Chip RAM) or in $F80000-$FFFFFF (the ROM) is none the system gives:
                // the board then stays away, so the decoders need not ask for it there.
                if (wr_a == 7'h24) begin
                    if (wr_byte[7:5] == 3'd0 || wr_byte[7:3] == 5'h1F) io_gone <= 1'b1;
                    else begin io_on <= 1'b1; io_base <= wr_byte; end
                end
                else if (wr_a[7:2] == 6'h13) io_gone <= 1'b1;
            end
        end
        if (amiga_rst) begin z2_on <= 1'b0; z2_map <= 16'd0; step <= 3'd0; io_on <= 1'b0; io_gone <= 1'b0; end
`ifdef B64_IDE
        if (amiga_rst) begin ide_on <= 1'b0; ide_gone <= 1'b0; end
`endif
    end
endmodule
`default_nettype wire
