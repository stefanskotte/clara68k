// b64_ctl: the adapter's control board (board 2): the boot ROM, the MapROM
// control bits and the mode bit.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md sections 9.1, 9.2, 11 and 13.5.  The register offsets,
// the identification word and the key are jbilander's (docs/THIRD_PARTY.md),
// so that tools written for his board find the same registers.
//
// The board is 64 KB at the base that autoconfig gave it (b64_zorro.v); the
// decoder (b64_decode.v) says when the data port's address is inside it.
//
//   $0000-$EFFF  read   the boot ROM: 2 KB (fw/bootrom.s), repeated
//   $F000        read   word $544D                $F002  read  word: version ($0100)
//   $F004-$F007  read   zero
//   $F008        word   MapROM control: bit 0 load, bit 1 active
//   $F00A        word   mode: bit 0 the instruction cache follows CACR strictly
//   everything else in $F000-$FFFF reads zero
//
// A write changes a register only when it is a word write to $F008 or $F00A
// with $5A in the upper byte of the word.  Every other write is acknowledged
// and does nothing.
//
// Reads of any size and alignment: two long words are read one after the
// other (the ROM is a block RAM of 512 long words with a registered output)
// and the bytes wanted are taken out of the pair.  `start` is high in the
// clock in which the data port's access is taken (clock k); `ld` is high in
// k+3 with the data, and the port acknowledges in k+4.
//
// A write is applied in k+1: the registers have their new values from k+2
// on, and `chg` is high in k+1, so that the top level's `map_chg` register is
// high in k+2: the first clock of the new map (docs/ADAPTER_ARCH.md R-17).
//
// Resets.  `load` is cleared while the Amiga's RESET line is low (whoever
// drives it).  `active` and `strict` are changed by writes only: they keep
// their values through every reset, and are zero after the FPGA is loaded.
//
// The reset vectors (specification section 11, decision D-5).  The core reads
// two long words on its data port after its reset (docs/INTERFACE.md).  `vec`
// is high from the core's reset until two data accesses have ended, if
// `active` is set: the decoder then takes reads of $000000-$000007 from the
// image.
`default_nettype none

module b64_ctl (
    input  wire        clk,
    input  wire        amiga_rst,        // the RESET line is low
    input  wire        core_rst,
    // the data port
    input  wire        start,            // one clock: an access to the board is taken
    input  wire [15:0] d_addr,
    input  wire [1:0]  d_size,           // 0 byte, 1 word, 2 long word, 3 three bytes
    input  wire        d_we,
    input  wire [15:0] d_wdata,
    input  wire        d_done,           // one clock: a data access ended (acknowledge or error)
    output wire        ld,               // one clock: ld_data is the access's read data
    output wire [31:0] ld_data,
    // state
    output reg         maprom_load,
    output reg         maprom_on,
    output reg         strict,
    output wire        vec,              // the reset vectors come from the image
    output wire        chg,              // one clock: a register is being written
    input  wire [5:0]  fault             // test bench only (tb/adapter/README.md); zero in a real build
);
    initial begin maprom_load = 1'b0; maprom_on = 1'b0; strict = 1'b0; end

    // ---- the boot ROM
    reg [31:0] rom [0:511];
    initial $readmemh("fw/bootrom.hex", rom);
    reg [31:0] rom_q;
    reg [2:0]  ph = 3'd0;                // one-hot: clocks k+1, k+2, k+3 of an access
    wire [13:0] la = d_addr[15:2] + {13'd0, ph[0]};           // the long word wanted: the first, then the next
    always @(posedge clk) rom_q <= rom[la[8:0]];

    // ---- the registers, as long words
    reg        la_hi;                    // the long word read is outside the ROM ($F000-$FFFF)
    reg        la_reg;                   // ... and in $F000-$F00F
    reg [1:0]  la_n;
    always @(posedge clk) begin la_hi <= &la[13:10]; la_reg <= &la[13:10] && la[9:2] == 8'd0; la_n <= la[1:0]; end
    wire [31:0] regs = !la_reg         ? 32'd0 :
                       la_n == 2'd0    ? 32'h544D_0100 :
                       la_n == 2'd2    ? {14'd0, maprom_on, maprom_load, 15'd0, strict} : 32'd0;
    wire [31:0] lw = la_hi ? regs : rom_q;                    // in k+1 the first long word, in k+2 the second
    reg [31:0] w0, w1;
    wire [63:0] pair = {w0, w1} << {d_addr[1:0], 3'b000};
    assign ld      = ph[2];
    assign ld_data = d_size == 2'd0 ? {24'd0, pair[63:56]} :
                     d_size == 2'd1 ? {16'd0, pair[63:48]} :
                     d_size == 2'd3 ? { 8'd0, pair[63:40]} : pair[63:32];

    // ---- writes
    reg        wr_p = 1'b0;
    reg        wr_mode;
    reg [1:0]  wr_d;
    wire       wr_ok = start && d_we && d_size == 2'd1 && d_addr[15:4] == 12'hF00 && d_addr[3:2] == 2'b10 &&
                       !d_addr[0] && (d_wdata[15:8] == 8'h5A || fault[4]);
    assign chg = wr_p && !fault[0];

    // ---- the reset vectors
    reg [1:0]  rv = 2'd0;
    assign vec = maprom_on && rv != 2'd0 && !fault[2];

    always @(posedge clk) begin
        ph <= {ph[1:0], start};
        if (ph[0]) w0 <= lw;
        if (ph[1]) w1 <= lw;
        wr_p <= wr_ok; wr_mode <= d_addr[1]; wr_d <= d_wdata[1:0];
        if (wr_p) begin
            if (wr_mode) strict <= wr_d[0];
            else begin maprom_on <= wr_d[1]; maprom_load <= wr_d[0]; end
        end
        if (amiga_rst && !fault[1]) maprom_load <= 1'b0;
        if (amiga_rst && fault[3]) maprom_on <= 1'b0;
        if (core_rst) begin rv <= 2'd2; ph <= 3'd0; wr_p <= 1'b0; end
        else if (d_done && rv != 2'd0) rv <= rv - 2'd1;
    end
    wire _unused = &{1'b0, fault[5], 1'b0};
endmodule
`default_nettype wire
