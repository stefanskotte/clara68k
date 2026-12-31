// b64_flash: fetches the IDE board's ROM from the module's configuration flash
// into the SDRAM, once, after the FPGA is loaded.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/IDE_SPEC.md sections 8 and 9.  The flash's commands and timing are from
// Winbond's W25Q256JV datasheet; the pins and the USRMCLK cell from Lattice's
// sysCONFIG guide (FPGA-TN-02039).
//
// The flash holds the bitstream from address 0 and the ROM (32,768 bytes,
// lide.rom as LIV2 released it) at ADDR.  The ROM's byte k goes into both
// halves of the SDRAM word at ROM_LA * 4 + 2k, so a read of the board's
// offset o finds file byte o >> 1 there, at even and at odd o.
//
// What happens, at the system clock divided by 4 (21.28 MHz at 12x; above 14x by 8, Q = 2: a quarter of a bit
// is two clocks and its work is done in the second, so that the flash's answer has 7 clocks):
//   1. 64 clocks of nothing, then 8 clocks with the chip select high.
//   2. Command $13 (read, with an address of four bytes: it does not depend on
//      the address mode a programmer may have left the flash in), the address,
//      four bytes.  If they are not "LIV2": done, no ROM.  This takes about
//      400 clocks, so a design without the ROM in its flash starts as before.
//   3. When the SDRAM is ready: the same command again and all 32,768 bytes,
//      two bytes a long word into the controller's write buffer (one push in
//      64 clocks).  `ok` if the first four bytes were "LIV2" and the last four
//      "LIDE".  About 1.05 million clocks (12.3 ms).
// `done` rises at the end of 2 or 3 and stays.  The power-up hold waits for it
// (b64_reset.v), so the core never runs while the write buffer is used here.
//
// Pins: the chip select, the data to the flash and the data from it are user
// pins after configuration; the clock leaves through the USRMCLK cell
// (b64_top.v).  `sck` idles low (the flash's mode 0): the flash takes a bit at
// the rising edge and changes its output after the falling edge.  The output
// is looked at three system clocks after the falling edge.
//
// (SI1) With the define B64_SOFTICE (the build for the SoftIce module, docs/SOFTICE.md section 5; no such board
// exists yet) three things differ, and nothing else:
//   - the command is $03 with an address of three bytes (the module's flash, a GD25Q256E, starts with
//     addresses of three bytes, which reach the first 16 MB);
//   - ADDR is given by b64_top.v ($180000: behind the configuration, which is larger than 1 MB on that FPGA);
//   - behind the ROM's 32,768 bytes the flash holds eight more: the four letters "CSI1" and a check word (the
//     remainder of all bytes before it by the polynomial $04C11DB7, started with $FFFFFFFF, the first bit of a
//     byte first; tools/softice/mkimage.py writes it).  `ok` needs the ROM's two marks, the four letters and the
//     right check word.  So a flash with nothing, with another kind of file or with a damaged ROM behind this
//     design gives no ROM and no disk board, never a wrong ROM.
`default_nettype none

module b64_flash #(
    parameter integer Q     = 1,               // a quarter of a bit: 1 or 2 clocks
    parameter [31:0] ADDR   = 32'h0010_0000,
    parameter [22:0] ROM_LA = 23'h24_0000      // $0900000 as a long word's address in the SDRAM
) (
    input  wire        clk,
    input  wire        sd_ready,         // the SDRAM takes writes
    output reg         done,
    output reg         ok,               // the ROM is in the SDRAM
    output reg         wb_push,          // into the SDRAM controller's write buffer (b64_sdram.v)
    output reg  [58:0] wb_din,
    (* syn_useioff *) output reg cs_n,
    (* syn_useioff *) output reg mosi,
    output reg         sck,              // to USRMCLK
    output reg         sck_ts,           // ... its tristate input: a register, as Lattice asks
    input  wire        miso,
    input  wire [2:0]  fault             // test bench only: [0] offered without the two marks, [1] one half of the word only,
                                         // (F1) [2] with Q 2: a quarter of one clock
);
    localparam [2:0] F_WAIT = 3'd0, F_IDLE8 = 3'd1, F_CMD = 3'd2, F_HDR = 3'd3, F_RDY = 3'd4, F_BODY = 3'd5, F_END = 3'd6;
    reg  [2:0]  st = F_WAIT;
    reg  [1:0]  p = 2'd0;                // quarter of a bit: the clock is high in 2 and 3
    reg  [5:0]  n = 6'd15;               // bits left in this part, less one
    reg  [39:0] so;                      // command and address, the first bit on top
    reg  [31:0] si;                      // the last four bytes read
    reg  [15:0] bn;                      // bytes read
    reg  [7:0]  b0;                      // the first byte of a pair
    reg         body = 1'b0, head_ok = 1'b0;
    (* syn_useioff *) reg miso_q;
`ifdef B64_SOFTICE
    localparam [2:0] F_CHK = 3'd7;
    reg  [31:0] crc = 32'hFFFF_FFFF;     // the remainder of the bits read so far
    reg         crc_z = 1'b0, e_tag = 1'b0, tag_ok = 1'b0;
    wire [31:0] crc_nx = {crc[30:0], 1'b0} ^ ((crc[31] ^ miso_q) ? 32'h04C1_1DB7 : 32'd0);
    always @(posedge clk) begin crc_z <= crc == 32'd0; e_tag <= si[30:0] == 31'h21A9A498; end
    wire        is_tag = e_tag && miso_q;        // "CSI1" ends in a 1 bit
`endif
    initial begin done = 1'b0; ok = 1'b0; wb_push = 1'b0; cs_n = 1'b1; mosi = 1'b1; sck = 1'b0; sck_ts = 1'b1; end

    wire [31:0] si_nx = {si[30:0], miso_q};
`ifdef CR68030
    // (S9b) In the 68030 build the two compares of the last four bytes with a word are made a clock ahead, from the
    // 31 bits already in `si` (it changes in one clock of four, and is looked at three clocks later); the bit that
    // comes in is compared in the clock itself.  The same answers in every clock: the check in simulation is below.
    reg         e_liv2 = 1'b0, e_lide = 1'b0;
    always @(posedge clk) begin e_liv2 <= si[30:0] == 31'h2624AB19; e_lide <= si[30:0] == 31'h2624A222; end
    wire        is_liv2 = e_liv2 && !miso_q;     // "LIV2" ends in a 0 bit
    wire        is_lide = e_lide && miso_q;      // "LIDE" ends in a 1 bit
`ifndef SYNTHESIS
    always @(posedge clk) if (p == 2'd3 && (is_liv2 !== (si_nx == "LIV2") || is_lide !== (si_nx == "LIDE"))) begin
        $display("b64_flash: the compares made ahead (%b, %b) are not the ones of this clock", is_liv2, is_lide);
        $stop;
    end
`endif
`else
    wire        is_liv2 = si_nx == "LIV2";
    wire        is_lide = si_nx == "LIDE";
`endif
    wire        ce;                      // (Q 2) the second clock of a quarter: things move
    generate if (Q != 1) begin : g_q2
        reg q2 = 1'b0;
        always @(posedge clk) q2 <= ~q2;
        assign ce = q2 || fault[2];
    end else begin : g_q1
        assign ce = 1'b1;
    end endgenerate
    always @(posedge clk) begin
        miso_q <= miso;
        wb_push <= 1'b0;
        sck_ts <= 1'b0;
        p <= p + 2'd1;
        sck <= (st == F_IDLE8 || st == F_CMD || st == F_HDR || st == F_BODY) && (p == 2'd1 || p == 2'd2);
        if (p == 2'd3) begin
            n <= n - 6'd1;
            case (st)
            F_WAIT: if (n == 6'd0) begin st <= F_IDLE8; n <= 6'd7; end
            F_IDLE8: if (n == 6'd0) st <= F_RDY;
            // (the first command needs no SDRAM; the second waits for it)
            F_RDY: if (!body || sd_ready) begin
`ifdef B64_SOFTICE
                cs_n <= 1'b0; so <= {8'h03, ADDR[23:0], 8'hFF}; mosi <= 1'b0; n <= 6'd31; st <= F_CMD;
                crc <= 32'hFFFF_FFFF;
`else
                cs_n <= 1'b0; so <= {8'h13, ADDR}; mosi <= 1'b0; n <= 6'd39; st <= F_CMD;
`endif
            end
            F_CMD: begin
                so <= {so[38:0], 1'b1}; mosi <= so[38];
                if (n == 6'd0) begin st <= body ? F_BODY : F_HDR; n <= 6'd31; bn <= 16'd0; mosi <= 1'b1; end
            end
            F_HDR: begin
                si <= si_nx;
                if (n == 6'd0) begin
                    cs_n <= 1'b1;
                    if (is_liv2) begin body <= 1'b1; st <= F_RDY; end
                    else begin done <= 1'b1; ok <= fault[0]; st <= F_END; end
                end
            end
            F_BODY: begin
                si <= si_nx;
`ifdef B64_SOFTICE
                crc <= crc_nx;
`endif
                if (n[2:0] == 3'd0) begin                        // a byte is complete
                    bn <= bn + 16'd1;
                    if (bn == 16'd3) head_ok <= is_liv2;
                    if (!bn[0]) b0 <= si_nx[7:0];
`ifdef B64_SOFTICE
                    else if (!bn[15]) begin                      // (the eight bytes behind the ROM are not written)
`else
                    else begin
`endif
                        wb_push <= 1'b1;
                        wb_din <= {ROM_LA + {9'd0, bn[14:1]}, 4'b1111, b0, fault[1] ? 8'h00 : b0, si_nx[7:0], fault[1] ? 8'h00 : si_nx[7:0]};
                    end
`ifdef B64_SOFTICE
                    if (bn == 16'd32767) head_ok <= head_ok && is_lide;
                    if (bn == 16'd32771) tag_ok <= is_tag;
                    if (bn == 16'd32775) begin cs_n <= 1'b1; st <= F_CHK; end
`else
                    if (bn == 16'd32767) begin
                        cs_n <= 1'b1; done <= 1'b1; ok <= (head_ok && is_lide) || fault[0]; st <= F_END;
                    end
`endif
                end
            end
`ifdef B64_SOFTICE
            // the remainder of everything read, compared with zero in a register of its own, is looked at here
            F_CHK: begin done <= 1'b1; ok <= (head_ok && tag_ok && crc_z) || fault[0]; st <= F_END; end
`endif
            default: ;
            endcase
        end
        // (F1) Q 2: every second clock nothing moves.  Written behind the rest, and absent with Q 1, so that the
        // 12x build is the text above and nothing else (tb/fast/same12.sh, syn/fast/isonet.py).
        if (Q != 1) if (!ce) begin
            p <= p; sck <= sck; n <= n; st <= st; cs_n <= cs_n; so <= so; mosi <= mosi; bn <= bn; si <= si;
            body <= body; done <= done; ok <= ok; head_ok <= head_ok; b0 <= b0; wb_push <= 1'b0; wb_din <= wb_din;
        end
`ifdef B64_SOFTICE
        if (Q != 1) if (!ce) begin crc <= crc; tag_ok <= tag_ok; end
`endif
    end
endmodule
`default_nettype wire
