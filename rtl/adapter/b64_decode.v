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
//   sel_own    the adapter's control board (its configured 64 KB); in a build with B64_IDE also
//              the IDE board's 64 KB (b64_top.v tells the two apart)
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
    input  wire [15:0] z2_map,           // the megabytes of the fast RAM board, once it is configured: bit n is
                                         // $n00000 (b64_zorro.v; only 2 to 9 can be set)
    input  wire [3:0]  z2_base,          // its base, address bits 23-20
    input  wire        acfg_on,          // an adapter board is waiting at $E80000
    input  wire        io_on,            // the control board is configured
    input  wire [7:0]  io_base,          // its base, address bits 23-16
`ifdef B64_IDE
    input  wire        ide_on,           // the IDE board is configured
    input  wire [7:0]  ide_base,         // its base, address bits 23-16
`endif
    input  wire        maprom_load,      // writes to $F80000-$FFFFFF go to the image
    input  wire        maprom_on,        // reads of $F80000-$FFFFFF come from the image
    input  wire        vec,              // reads of $000000-$000007 come from the image (the reset vectors)
    output wire        sel_bus, sel_sdram, sel_own, sel_acfg, sel_iack, sel_none,
    output wire        chipq,
    output wire        sdw,              // (A10) if it is a write, it goes to the SDRAM: sel_sdram without its reads
    output wire        ami,              // the Amiga's 24-bit space without the control board (b64_ports.v, A9)
    output wire [22:0] sd_addr           // SDRAM byte address bits 24-2
);
    wire        a24   = addr[31:24] == 8'h00;                 // the Amiga's 24-bit space
    wire        hi16  = addr[31:24] == 8'h08 && !PLAIN;                 // the 16 MB at $08000000
    wire [3:0]  z2_o  = addr[23:20] - z2_base;                // MB inside the board
    wire        z2    = a24 && z2_map[addr[23:20]];
    // The reset vectors, from the image.  (A9) Its compare of 29 address bits joins the rest of the map at
    // the end (sel_sdram, sel_bus), beside the other regions and not in front of them.
    wire        romv  = vec && !we && addr[31:3] == 29'd0;
    wire        rom   = a24 && addr[23:19] == 5'b11111;       // $F80000-$FFFFFF
    wire        romsd = rom && (we ? maprom_load : maprom_on);
    wire        romdr = rom && we && maprom_on && !maprom_load;   // a write to the image when it is not being loaded
    assign sel_iack  = fc == 3'b111 && !we && addr[31:4] == 28'hFFFFFFF;
    // (A9) The acknowledge's address is outside both the 24-bit space and the 16 MB, so only sel_none
    // has to ask whether it is one: the others do not wait for the compare of 28 address bits.
    assign sel_acfg  = a24 && acfg_on && addr[23:16] == 8'hE8;
`ifdef B64_IDE
    wire        own_m = (io_on && addr[23:16] == io_base) || (ide_on && addr[23:16] == ide_base);
`else
    wire        own_m = io_on && addr[23:16] == io_base;
`endif
    assign ami       = a24 && !own_m;
    assign sel_own   = a24 && own_m && !sel_acfg;
    // (A9: none of the three is ever at $E80000, so sel_acfg is not asked; nor the board for the 16 MB.)
    // (A10) Nor is the control board in the ROM (b64_zorro.v refuses that base) or on top of the RAM board
    // (the system gives every board a place of its own).
    assign sel_sdram = hi16 || z2 || romsd || romv;
    assign sdw       = hi16 || z2 || (rom && maprom_load);
    assign sel_none  = (!a24 && !hi16 && !sel_iack) || (romdr && !sel_own);
    assign sel_bus   = a24 && !sel_acfg && !sel_own && !z2 && !romsd && !romdr && !romv;
    // (A9) sel_bus && we && addr[23:21] == 0, without the terms that cannot hold there: the RAM board is never
    // below $200000, $E80000 and the ROM are elsewhere, and the reset vectors' image answers reads only.
    // (A10) The control board is never there either: b64_zorro.v takes no base below $200000.
`ifdef CR68020_FPU
    // (A10, F-2) A write to CPU space (function code 7) is no write to Chip RAM: b64_ports.v answers it with a bus error.
    assign chipq     = a24 && we && addr[23:21] == 3'b000 && fc != 3'b111;
`else
    assign chipq     = a24 && we && addr[23:21] == 3'b000;
`endif
    // SDRAM layout: Zorro II board at 0, the image of $F80000 at 8 MB, the 32-bit region at 16 MB
    assign sd_addr   = hi16 ? {1'b1, addr[23:2]} :
                       (rom || romv) ? {6'b010000, addr[18:2]} :
                              {2'b00, z2_o[2:0], addr[19:2]};
endmodule
`default_nettype wire
