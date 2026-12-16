// b64_decode: where an address of the core belongs.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// the memory map of docs/ADAPTER_SPEC.md (sections 8, 10 and 11).  The SDRAM
// layout of the regions is jbilander's (docs/THIRD_PARTY.md).
//
// Combinational.  Exactly one of sel_bus, sel_sdram, sel_own, sel_acfg,
// sel_iack and sel_none is high.
//
//   sel_bus    a cycle on the Amiga bus (chipq: a Chip RAM write, which may be queued)
//   sel_sdram  fast RAM or the MapROM image; sd_addr is the long word's address in the SDRAM
//   sel_own    the adapter's control board (its configured 64 KB)
//   sel_acfg   the autoconfig registers of an adapter board that waits to be configured
//   sel_iack   the interrupt acknowledge
//   sel_none   nothing: reads give zero, writes are dropped
`default_nettype none

module b64_decode #(
    parameter PLAIN = 0                  // 1: no 16 MB at $08000000 (b64_top.v)
) (
    input  wire [31:0] addr,
    input  wire        we,
    input  wire [2:0]  fc,
    // configuration state (sessions A4 and A6 drive these; zero until then)
    input  wire        z2_on,            // the fast RAM board is configured
    input  wire [3:0]  z2_base,          // its base, address bits 23-20
    input  wire [3:0]  z2_mbs,           // its size in MB: 8, 4, 2 or 1
    input  wire        acfg_on,          // an adapter board is waiting at $E80000
    input  wire        io_on,            // the control board is configured
    input  wire [7:0]  io_base,          // its base, address bits 23-16
    input  wire        maprom_load,      // writes to $F80000-$FFFFFF go to the image
    input  wire        maprom_on,        // reads of $F80000-$FFFFFF come from the image
    input  wire        vec,              // reads of $000000-$000007 come from the image (the reset vectors)
    output wire        sel_bus, sel_sdram, sel_own, sel_acfg, sel_iack, sel_none,
    output wire        chipq,
    output wire [22:0] sd_addr           // SDRAM byte address bits 24-2
);
    wire        a24   = addr[31:24] == 8'h00;                 // the Amiga's 24-bit space
    wire        hi16  = addr[31:24] == 8'h08 && !PLAIN;                 // the 16 MB at $08000000
    wire [3:0]  z2_o  = addr[23:20] - z2_base;                // MB inside the board
    wire        z2    = a24 && z2_on && addr[23:20] >= z2_base && z2_o < z2_mbs &&
                        addr[23:20] >= 4'h2 && addr[23:20] <= 4'h9;
    wire        romv  = a24 && vec && !we && addr[23:3] == 21'd0;   // the reset vectors, from the image
    wire        rom   = (a24 && addr[23:19] == 5'b11111) || romv;   // $F80000-$FFFFFF
    wire        romsd = rom && (we ? maprom_load : maprom_on || romv);
    wire        romdr = rom && we && maprom_on && !maprom_load;   // a write to the image when it is not being loaded
    assign sel_iack  = fc == 3'b111 && !we && addr[31:4] == 28'hFFFFFFF;
    wire        norm  = !sel_iack;
    assign sel_acfg  = norm && a24 && acfg_on && addr[23:16] == 8'hE8;
    assign sel_own   = norm && a24 && io_on && addr[23:16] == io_base && !sel_acfg;
    assign sel_sdram = norm && (hi16 || z2 || romsd) && !sel_own && !sel_acfg;
    assign sel_none  = norm && ((!a24 && !hi16) || (romdr && !sel_own));
    assign sel_bus   = norm && a24 && !sel_acfg && !sel_own && !z2 && !romsd && !romdr;
    assign chipq     = sel_bus && we && addr[23:21] == 3'b000;
    // SDRAM layout: Zorro II board at 0, the image of $F80000 at 8 MB, the 32-bit region at 16 MB
    assign sd_addr   = hi16 ? {1'b1, addr[23:2]} :
                       rom  ? {6'b010000, addr[18:2]} :
                              {2'b00, z2_o[2:0], addr[19:2]};
endmodule
`default_nettype wire
