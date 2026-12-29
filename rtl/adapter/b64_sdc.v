// b64_sdc: the SD card in the module's socket as a store of 512-byte sectors
// for the emulated ATA disk (b64_ide.v): in the card's own mode, with four data
// lines or with one, and in SPI mode as the last way back.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/IDE_SPEC.md sections 7 and 7A (revision 12, session S4, 29 December
// 2026).  It takes the place of b64_sdspi.v (revisions 9 to 11), whose bit
// engine, registers and SPI program it keeps; b64_sdspi.v stays for the bench
// tests of the module alone.  The card's commands and answers were written from
// general knowledge of the SD card and checked against the SD Association's
// Physical Layer Simplified Specification 9.10 (docs/LOG.md, 29 December 2026).
//
// Pins: `sd_clk` (a register at the pad); the command line and the four data
// lines, each with a register for what is driven, one for letting the line go
// (`_t`: 1 lets it go) and the pad's input, taken on both edges of the system
// clock (IDDRX1F: `q0` the level at a rising edge, `q1` the level at the falling
// edge after it, both one clock later).  In the card's own mode a line is
// driven only while this side sends on it.  In SPI mode the command line is the
// data to the card and is always driven, data line 0 is the card's data, data
// line 3 is the chip select and is always driven; lines 1 and 2 are let go.
//
// A bit is N ticks: the card's clock low in the first N/2, high in the rest;
// what is driven changes when the clock falls.  Three rates, as before:
//   start-up  N = NS, a tick every 64 clocks      332 kHz at 12x (NS 4)
//   slow      N = NS, a tick every clock           21.28 MHz
//   fast      N = NS / 2                           42.56 MHz
// The clock stops, low, whenever there is nothing to move.
//
// A unit is what a word of the program moves: a byte on the command line or on
// data line 0 (eight bits), a byte on four data lines (two clocks, the upper
// half first), one bit, seven bits, or eight clocks in which every data line is
// taken (the lines' check sums, and waiting for a card that is busy).  The bits
// of a unit that come back are taken at the sampling point (the fixed one at the
// start-up rate and the slow clock, the searched one at the fast clock) and a
// unit is over when its last bit has been sent and taken.  The bytes of a block
// follow each other without waiting for that: the sending side counts the bytes
// it has clocked, the taking side the bytes it has, and the word is over when
// both are done.
//
// Check sums.  CRC-7 over every command that is sent and over every answer that
// is read (an answer of 48 bits ends with the value $09 in the register when it
// is right, its end bit included).  CRC-16 over every block, on each data line
// by itself: four registers.  A block that is read is right when every line in
// use ends with zero.  A block that is written is followed by each line's 16
// bits.
//
// The program (tools/ide/sdprog.py, which writes the table below; a word's
// fields are described there) holds the start-up from any state, the requests,
// and the ways back: specification 7A.3 to 7A.5.
//
// The disk asks for one thing at a time with `req` and `kind`, and gets `ack`
// for one clock, with `err`, exactly as from b64_sdspi.v:
//   kind 0  read the sector `lba` into the ring's sector `slot` (the first one
//           opens a stream; the next ones must follow in order)
//   kind 1  write the ring's sector `slot` to the sector `lba`; `ack` comes when
//           the card has taken the block and is no longer busy
//   kind 2  close the stream; after a write stream the card's status is read
// `sess` says which stream is open (0 none, 1 read, 2 write).
`default_nettype none

module b64_sdc #(
    parameter integer MS     = 85130,            // system clocks in a millisecond
    parameter integer NS     = 4,                // system clocks in a bit at the slow clock: 4, or 8 above 14x
    parameter integer WFAST  = 0,                // (SPI mode) 1: writes use the fast clock too
    parameter integer OWN    = 1,                // 0: SPI mode only, as revision 11
    parameter integer PWR    = 2 * MS,           // before the first clock
    parameter integer T_INIT = 1500 * MS,        // the card does not become ready
    parameter integer T_RD   = 200 * MS,         // a block's start does not come
    parameter integer T_WR   = 1000 * MS         // the card stays busy
) (
    input  wire        clk,
    output reg         starting,
    output reg         present,
    output reg  [31:0] sectors,
    input  wire        req,
    input  wire [1:0]  kind,
    input  wire [31:0] lba,
    input  wire [2:0]  slot,
    output reg         ack,
    output reg         err,
    output reg  [1:0]  sess,
    // the sector ring, by bytes (b64_ide.v holds it)
    output wire        bw,
    output wire [11:0] baddr,
    output reg  [7:0]  bwd,
    input  wire [7:0]  brd,              // the byte at baddr, two clocks after baddr at the latest
    // pins
    (* syn_useioff *) output reg sd_clk,
    output reg         cmd_o,
    output reg         cmd_t,
    input  wire        cmd_i,
    output reg  [3:0]  dat_o,
    output reg  [3:0]  dat_t,
    input  wire [3:0]  dat_i,
    // debug channel: [15] the card is in its own mode (0: SPI mode), [14] four data lines, [13] four lines were
    // given up after the start-up, [12] a transfer is being tried a second time at the fast clock; [11:0] as
    // b64_sdspi.v: {the fast clock is in use, the card has switched to high speed, a transfer went wrong at the
    // fast clock for good, check sums are on; the fast clock's sampling point, or where the start-up stopped (5);
    // a read failed, a write failed, a time-out}
    output wire [15:0] dbg,
    // test bench only: [13:0] as b64_sdspi.v ([0] no shift for a byte-addressed card, [1] (SPI) the two checksum
    // bytes not skipped, [2] busy not waited for, [3] no stop, [4] the status is not read after a write, [5] what
    // it says is not looked at, [6] an error is reported after every write, [7] (NS 8) every bit half as long,
    // [8] the start-up at full speed, [9] a block's check sum is not looked at, [10] the first right point of a
    // row is taken, not its middle, [11] no second try after the fast clock, [12] a sector is sent with ones
    // for its check sum, [13] a row of two right points is enough); [14] the card's own mode is not tried;
    // [15] four lines are kept though their check failed; [16] the card's answer to a block that was written
    // is not looked at; [17] the check sums of data lines 1 to 3 are not looked at
    input  wire [17:0] fault
);
    localparam integer NB = NS / 2;
    localparam integer PW = (NS > 4) ? 3 : 2;                  // bits of the phase in a bit
    localparam integer EW = (NS > 4) ? 4 : 3;                  // bits of a sampling point
    localparam [EW-1:0] ES = (NS > 4) ? 6 : 3;                 // the slow clock's point: about 18 ns after the falling edge
    localparam [EW-1:0] EF_MAX = NS + 2;                       // the last point tried for the fast clock
    localparam [2:0]    RN = (NS > 4) ? 5 : 3;                 // right points in a row that are wanted (about 12 ns)

    // ---- the program: a word, two clocks after its address
    (* ram_style = "block" *) reg [35:0] urom [0:1023];
    reg  [35:0] uw1, uw;
    reg  [9:0]  upc = 10'd0;
    reg  [1:0]  uvs = 2'd0;              // uw is the word at upc when both are set
    reg         ug = 1'b0;               // the word's unit is on its way
    wire        uv     = uvs[1];
    wire [9:0]  u_tgt  = uw[9:0];
    wire [7:0]  u_imm  = uw[7:0];
    wire [5:0]  u_cond = uw[15:10];
    wire        u_inv  = uw[16];
    wire [2:0]  u_src  = uw[19:17];
    wire        u_rep  = uw[20];
    wire [5:0]  u_op   = uw[26:21];
    wire        u_cshi = uw[27], u_cslo = uw[28];
    wire [1:0]  u_tsel = uw[30:29];
    wire        u_cinc = uw[31], u_c7 = uw[32], u_ln = uw[33];
    wire [1:0]  u_ul   = uw[35:34];
    // ---- the program (made by tools/ide/sdprog.py: do not edit) begin
    localparam integer UN = 990;                 // words in use
    localparam [5:0] C_TRUE = 6'd0, C_RX7 = 6'd1, C_RXFF = 6'd2, C_RXFE = 6'd3, C_RX00 = 6'd4, C_RX01 = 6'd5;
    localparam [5:0] C_RXAA = 6'd6, C_RX2 = 6'd7, C_RX71Z = 6'd8, C_RXLO1 = 6'd9, C_WRESP = 6'd10, C_RXTOK = 6'd11;
    localparam [5:0] C_R1WAIT = 6'd12, C_TOKWAIT = 6'd13, C_CNT15 = 6'd14, C_TMO0 = 6'd15, C_TRIES2 = 6'd16, C_CCS = 6'd17;
    localparam [5:0] C_BOK = 6'd18, C_SZOK = 6'd19, C_SH0 = 6'd20, C_SEC31 = 6'd21, C_SEC0 = 6'd22, C_KQ0 = 6'd23;
    localparam [5:0] C_KQ15 = 6'd24, C_ROWDONE = 6'd25, C_ELAST = 6'd26, C_REQ = 6'd27, C_KIND0 = 6'd28, C_KIND1 = 6'd29;
    localparam [5:0] C_SESS0 = 6'd30, C_SESS1 = 6'd31, C_SESS2 = 6'd32, C_WFAIL = 6'd33, C_CANFB = 6'd34, C_F1 = 6'd35;
    localparam [5:0] C_F2 = 6'd36, C_F3 = 6'd37, C_F4 = 6'd38, C_F5 = 6'd39, C_F6 = 6'd40, C_C7OK = 6'd41;
    localparam [5:0] C_RXB0 = 6'd42, C_ANSW = 6'd43, C_DWAIT = 6'd44, C_TOK = 6'd45, C_TOKCRC = 6'd46, C_W4 = 6'd47;
    localparam [5:0] C_RETRY = 6'd48, C_SSR4 = 6'd49, C_STE = 6'd50, C_STT = 6'd51, C_RDY = 6'd52, C_WERR = 6'd53;
    localparam [5:0] C_WASF = 6'd54, C_FK4 = 6'd55, C_FTOK = 6'd56, C_OWN = 6'd57;
    localparam [5:0] O_NONE = 6'd0, O_DEAD = 6'd1, O_CNTLD = 6'd2, O_TRIESINC = 6'd3, O_V2SET = 6'd4, O_CRCONSET = 6'd5;
    localparam [5:0] O_CCS0 = 6'd6, O_CCSRX = 6'd7, O_BLK = 6'd8, O_CAP0 = 6'd9, O_SIZE1 = 6'd10, O_SHL = 6'd11;
    localparam [5:0] O_HS0 = 6'd12, O_SRCHINIT = 6'd13, O_FAST1 = 6'd14, O_KQINC = 6'd15, O_RLINC = 6'd16, O_RL0 = 6'd17;
    localparam [5:0] O_FOUND = 6'd18, O_ENEXT = 6'd19, O_STARTED = 6'd20, O_ACCEPT = 6'd21, O_ACK = 6'd22, O_ERR = 6'd23;
    localparam [5:0] O_SESS = 6'd24, O_CLOSED = 6'd25, O_FASTR = 6'd26, O_FASTW = 6'd27, O_CRCSTART = 6'd28, O_CEN0 = 6'd29;
    localparam [5:0] O_BOKSET = 6'd30, O_BOK0 = 6'd31, O_BOK1 = 6'd32, O_AGAIN = 6'd33, O_RECOV = 6'd34, O_REND = 6'd35;
    localparam [5:0] O_CNT0 = 6'd36, O_SPI1 = 6'd37, O_W4 = 6'd38, O_RCAH = 6'd39, O_RCAL = 6'd40, O_SLOW = 6'd41;
    localparam [5:0] O_RETRY = 6'd42, O_KQLD = 6'd43, O_V2 = 6'd44, O_R1A = 6'd45, O_R1B = 6'd46, O_R1C = 6'd47;
    localparam [5:0] O_R7A = 6'd48, O_R7B = 6'd49, O_OCR = 6'd50, O_STE = 6'd51, O_WERR1 = 6'd52;
    integer ui;
    initial begin
        for (ui = 0; ui < 1024; ui = ui + 1) urom[ui] = 36'h000210006;     // (not used: the start-up stops)
        urom[0] = 36'h000013C00; urom[1] = 36'h000410000; urom[2] = 36'h080033802; urom[3] = 36'h000410000;
        urom[4] = 36'h080033804; urom[5] = 36'h00000E407; urom[6] = 36'h000000263; urom[7] = 36'h10005004C;
        urom[8] = 36'h000050000; urom[9] = 36'h000050000; urom[10] = 36'h000050000; urom[11] = 36'h000050000;
        urom[12] = 36'h000090000; urom[13] = 36'h004810000; urom[14] = 36'h48002AC0E; urom[15] = 36'h800030000;
        urom[16] = 36'h000030000; urom[17] = 36'h000030000; urom[18] = 36'h000030000; urom[19] = 36'h000030000;
        urom[20] = 36'h000030000; urom[21] = 36'h000030000; urom[22] = 36'h060010000; urom[23] = 36'h004810000;
        urom[24] = 36'hE0003081C; urom[25] = 36'h000003C1D; urom[26] = 36'h080013818; urom[27] = 36'h00000001D;
        urom[28] = 36'h004813C18; urom[29] = 36'h100050040; urom[30] = 36'h000050000; urom[31] = 36'h000050000;
        urom[32] = 36'h000050000; urom[33] = 36'h000050000; urom[34] = 36'h000090000; urom[35] = 36'h000030000;
        urom[36] = 36'h005810001; urom[37] = 36'h100050048; urom[38] = 36'h000050000; urom[39] = 36'h000050000;
        urom[40] = 36'h000050001; urom[41] = 36'h0000500AA; urom[42] = 36'h000090000; urom[43] = 36'h004810000;
        urom[44] = 36'h48002AC2C; urom[45] = 36'h00000A838; urom[46] = 36'h900030000; urom[47] = 36'h000030000;
        urom[48] = 36'h000030000; urom[49] = 36'h006030000; urom[50] = 36'h006230000; urom[51] = 36'h000030000;
        urom[52] = 36'h00001A663; urom[53] = 36'h000030000; urom[54] = 36'h02001C839; urom[55] = 36'h000000263;
        urom[56] = 36'h025810000; urom[57] = 36'h100050077; urom[58] = 36'h000050000; urom[59] = 36'h000050000;
        urom[60] = 36'h000050000; urom[61] = 36'h000050000; urom[62] = 36'h000090000; urom[63] = 36'h004810000;
        urom[64] = 36'h48002AC40; urom[65] = 36'h00000AA63; urom[66] = 36'h900030000; urom[67] = 36'h000030000;
        urom[68] = 36'h000030000; urom[69] = 36'h000030000; urom[70] = 36'h000030000; urom[71] = 36'h000030000;
        urom[72] = 36'h00001A663; urom[73] = 36'h000030000; urom[74] = 36'h100050069; urom[75] = 36'h0000F0000;
        urom[76] = 36'h0000500FF; urom[77] = 36'h000050080; urom[78] = 36'h000050000; urom[79] = 36'h000090000;
        urom[80] = 36'h004810000; urom[81] = 36'h48002AC51; urom[82] = 36'h00000AA63; urom[83] = 36'h900030000;
        urom[84] = 36'h006430000; urom[85] = 36'h000030000; urom[86] = 36'h000030000; urom[87] = 36'h000030000;
        urom[88] = 36'h000030000; urom[89] = 36'h000030000; urom[90] = 36'h00000D05D; urom[91] = 36'h000013C39;
        urom[92] = 36'h000210006; urom[93] = 36'h100050042; urom[94] = 36'h000050000; urom[95] = 36'h000050000;
        urom[96] = 36'h000050000; urom[97] = 36'h000050000; urom[98] = 36'h000090000; urom[99] = 36'h004810000;
        urom[100] = 36'h48002AC64; urom[101] = 36'h00000AA63; urom[102] = 36'h800030000; urom[103] = 36'h001010000;
        urom[104] = 36'h100130000; urom[105] = 36'h00001A663; urom[106] = 36'h000030000; urom[107] = 36'h100050043;
        urom[108] = 36'h000050000; urom[109] = 36'h000050000; urom[110] = 36'h000050000; urom[111] = 36'h000050000;
        urom[112] = 36'h000090000; urom[113] = 36'h004810000; urom[114] = 36'h48002AC72; urom[115] = 36'h00000AA63;
        urom[116] = 36'h900030000; urom[117] = 36'h004E30000; urom[118] = 36'h005030000; urom[119] = 36'h000030000;
        urom[120] = 36'h000030000; urom[121] = 36'h000030000; urom[122] = 36'h00001A663; urom[123] = 36'h000030000;
        urom[124] = 36'h100050049; urom[125] = 36'h000070004; urom[126] = 36'h000070005; urom[127] = 36'h000050000;
        urom[128] = 36'h000050000; urom[129] = 36'h000090000; urom[130] = 36'h004810000; urom[131] = 36'h48002AC83;
        urom[132] = 36'h00000AA63; urom[133] = 36'h800030000; urom[134] = 36'h001010008; urom[135] = 36'h100130000;
        urom[136] = 36'h00001A663; urom[137] = 36'h000030000; urom[138] = 36'h001210000; urom[139] = 36'h001414FDB;
        urom[140] = 36'h00000508F; urom[141] = 36'h0000057DC; urom[142] = 36'h00160008C; urom[143] = 36'h000005BDC;
        urom[144] = 36'h100050047; urom[145] = 36'h000070004; urom[146] = 36'h000070005; urom[147] = 36'h000050000;
        urom[148] = 36'h000050000; urom[149] = 36'h000090000; urom[150] = 36'h004810000; urom[151] = 36'h48002AC97;
        urom[152] = 36'h00000AA63; urom[153] = 36'h900030000; urom[154] = 36'h000030000; urom[155] = 36'h000030000;
        urom[156] = 36'h000030000; urom[157] = 36'h000030000; urom[158] = 36'h000030000; urom[159] = 36'h00001A663;
        urom[160] = 36'h000030000; urom[161] = 36'h060010000; urom[162] = 36'hE000208A4; urom[163] = 36'h000013CA2;
        urom[164] = 36'h0000044B6; urom[165] = 36'h100050050; urom[166] = 36'h000050000; urom[167] = 36'h000050000;
        urom[168] = 36'h000050002; urom[169] = 36'h000050000; urom[170] = 36'h000090000; urom[171] = 36'h004810000;
        urom[172] = 36'h48002ACAC; urom[173] = 36'h00000AA63; urom[174] = 36'h900030000; urom[175] = 36'h000030000;
        urom[176] = 36'h000030000; urom[177] = 36'h000030000; urom[178] = 36'h000030000; urom[179] = 36'h000030000;
        urom[180] = 36'h00001A663; urom[181] = 36'h000030000; urom[182] = 36'h005210000; urom[183] = 36'h100050077;
        urom[184] = 36'h000070004; urom[185] = 36'h000070005; urom[186] = 36'h000050000; urom[187] = 36'h000050000;
        urom[188] = 36'h000090000; urom[189] = 36'h004810000; urom[190] = 36'h48002ACBE; urom[191] = 36'h00000A90E;
        urom[192] = 36'h900030000; urom[193] = 36'h000030000; urom[194] = 36'h000030000; urom[195] = 36'h000030000;
        urom[196] = 36'h000030000; urom[197] = 36'h000030000; urom[198] = 36'h00001A50E; urom[199] = 36'h000030000;
        urom[200] = 36'h100050046; urom[201] = 36'h000050000; urom[202] = 36'h000050000; urom[203] = 36'h000050000;
        urom[204] = 36'h000050002; urom[205] = 36'h000090000; urom[206] = 36'h004810000; urom[207] = 36'h48002ACCF;
        urom[208] = 36'h00000A90E; urom[209] = 36'h900030000; urom[210] = 36'h005A30000; urom[211] = 36'h005C30000;
        urom[212] = 36'h000030000; urom[213] = 36'h000030000; urom[214] = 36'h000030000; urom[215] = 36'h00001A50E;
        urom[216] = 36'h000030000; urom[217] = 36'h00000C90E; urom[218] = 36'h004C10001; urom[219] = 36'h00561000C;
        urom[220] = 36'h005210000; urom[221] = 36'h100050077; urom[222] = 36'h000070004; urom[223] = 36'h000070005;
        urom[224] = 36'h000050000; urom[225] = 36'h000050000; urom[226] = 36'h000090000; urom[227] = 36'h004810000;
        urom[228] = 36'h48002ACE4; urom[229] = 36'h00000A903; urom[230] = 36'h900030000; urom[231] = 36'h000030000;
        urom[232] = 36'h000030000; urom[233] = 36'h000030000; urom[234] = 36'h000030000; urom[235] = 36'h000030000;
        urom[236] = 36'h00001A503; urom[237] = 36'h000030000; urom[238] = 36'h041010021; urom[239] = 36'h10005004D;
        urom[240] = 36'h000070004; urom[241] = 36'h000070005; urom[242] = 36'h000050000; urom[243] = 36'h000050000;
        urom[244] = 36'h000090000; urom[245] = 36'h60002B0F5; urom[246] = 36'h00001A8F8; urom[247] = 36'h003E000FD;
        urom[248] = 36'h003810000; urom[249] = 36'h200130000; urom[250] = 36'hE00030000; urom[251] = 36'hE03C30000;
        urom[252] = 36'h600030000; urom[253] = 36'hE00030000; urom[254] = 36'h000014903; urom[255] = 36'h00001BD01;
        urom[256] = 36'h00001C503; urom[257] = 36'h001E160DC; urom[258] = 36'h000000133; urom[259] = 36'h00000DD33;
        urom[260] = 36'h064410000; urom[261] = 36'h004810000; urom[262] = 36'hE0003090A; urom[263] = 36'h000003D0B;
        urom[264] = 36'h080013906; urom[265] = 36'h00000010B; urom[266] = 36'h004813D06; urom[267] = 36'h000030000;
        urom[268] = 36'h004610000; urom[269] = 36'h00001BE63; urom[270] = 36'h100050077; urom[271] = 36'h000070004;
        urom[272] = 36'h000070005; urom[273] = 36'h000050000; urom[274] = 36'h000050000; urom[275] = 36'h000090000;
        urom[276] = 36'h004810000; urom[277] = 36'h48002AD15; urom[278] = 36'h00000A930; urom[279] = 36'h900030000;
        urom[280] = 36'h000030000; urom[281] = 36'h000030000; urom[282] = 36'h000030000; urom[283] = 36'h000030000;
        urom[284] = 36'h000030000; urom[285] = 36'h00001A530; urom[286] = 36'h000030000; urom[287] = 36'h100050046;
        urom[288] = 36'h000050000; urom[289] = 36'h000050000; urom[290] = 36'h000050000; urom[291] = 36'h000050000;
        urom[292] = 36'h000090000; urom[293] = 36'h004810000; urom[294] = 36'h48002AD26; urom[295] = 36'h00000A930;
        urom[296] = 36'h900030000; urom[297] = 36'h000030000; urom[298] = 36'h000030000; urom[299] = 36'h000030000;
        urom[300] = 36'h000030000; urom[301] = 36'h000030000; urom[302] = 36'h00001A530; urom[303] = 36'h000030000;
        urom[304] = 36'h004C10000; urom[305] = 36'h00561000C; urom[306] = 36'h0000000DC; urom[307] = 36'h041010011;
        urom[308] = 36'h100050046; urom[309] = 36'h000050080; urom[310] = 36'h0000500FF; urom[311] = 36'h0000500FF;
        urom[312] = 36'h0000500F1; urom[313] = 36'h000090000; urom[314] = 36'h60002B13A; urom[315] = 36'h00001A93D;
        urom[316] = 36'h003E00142; urom[317] = 36'h003810000; urom[318] = 36'h200130000; urom[319] = 36'hE00030000;
        urom[320] = 36'hE03C30000; urom[321] = 36'h600030000; urom[322] = 36'hE00030000; urom[323] = 36'h00000494E;
        urom[324] = 36'h001810000; urom[325] = 36'h064410000; urom[326] = 36'h004810000; urom[327] = 36'hE0003094B;
        urom[328] = 36'h000003D4C; urom[329] = 36'h080013947; urom[330] = 36'h00000014C; urom[331] = 36'h004813D47;
        urom[332] = 36'h000030000; urom[333] = 36'h004610000; urom[334] = 36'h001A10000; urom[335] = 36'h005210000;
        urom[336] = 36'h100050077; urom[337] = 36'h000070004; urom[338] = 36'h000070005; urom[339] = 36'h000050000;
        urom[340] = 36'h000050000; urom[341] = 36'h000090000; urom[342] = 36'h004810000; urom[343] = 36'h48002AD57;
        urom[344] = 36'h00000A976; urom[345] = 36'h900030000; urom[346] = 36'h000030000; urom[347] = 36'h000030000;
        urom[348] = 36'h000030000; urom[349] = 36'h000030000; urom[350] = 36'h000030000; urom[351] = 36'h00001A576;
        urom[352] = 36'h000030000; urom[353] = 36'h041010021; urom[354] = 36'h10005004D; urom[355] = 36'h000070004;
        urom[356] = 36'h000070005; urom[357] = 36'h000050000; urom[358] = 36'h000050000; urom[359] = 36'h000090000;
        urom[360] = 36'h001C10000; urom[361] = 36'h60002B169; urom[362] = 36'h00001A96C; urom[363] = 36'h003E00171;
        urom[364] = 36'h003810000; urom[365] = 36'h200130000; urom[366] = 36'hE00030000; urom[367] = 36'hE03C30000;
        urom[368] = 36'h600030000; urom[369] = 36'hE00030000; urom[370] = 36'h000014976; urom[371] = 36'h001E1614F;
        urom[372] = 36'h002016580; urom[373] = 36'h002400181; urom[374] = 36'h064410000; urom[375] = 36'h004810000;
        urom[376] = 36'hE0003097C; urom[377] = 36'h000003D7D; urom[378] = 36'h080013978; urom[379] = 36'h00000017D;
        urom[380] = 36'h004813D78; urom[381] = 36'h000030000; urom[382] = 36'h004610000; urom[383] = 36'h002210000;
        urom[384] = 36'h00261694F; urom[385] = 36'h002810000; urom[386] = 36'h000016D82; urom[387] = 36'h002A10000;
        urom[388] = 36'h0000071C4; urom[389] = 36'h0000075D8; urom[390] = 36'h0600079C3; urom[391] = 36'h0000095C2;
        urom[392] = 36'h005210000; urom[393] = 36'h10005004C; urom[394] = 36'h000050000; urom[395] = 36'h000050000;
        urom[396] = 36'h000050000; urom[397] = 36'h000050000; urom[398] = 36'h000090000; urom[399] = 36'h004810000;
        urom[400] = 36'h48002AD90; urom[401] = 36'h00000A99B; urom[402] = 36'h900030000; urom[403] = 36'h005A30000;
        urom[404] = 36'h005C30000; urom[405] = 36'h000030000; urom[406] = 36'h000030000; urom[407] = 36'h000030000;
        urom[408] = 36'h00001A59B; urom[409] = 36'h000030000; urom[410] = 36'h00000019C; urom[411] = 36'h006610001;
        urom[412] = 36'h00001819F; urom[413] = 36'h00001C99F; urom[414] = 36'h006810000; urom[415] = 36'hE000209A1;
        urom[416] = 36'h000013D9F; urom[417] = 36'h0000009A5; urom[418] = 36'h0000181C2; urom[419] = 36'h002E10004;
        urom[420] = 36'h0000001C2; urom[421] = 36'h0000181C2; urom[422] = 36'h0000099C2; urom[423] = 36'h10005004D;
        urom[424] = 36'h000070004; urom[425] = 36'h000070005; urom[426] = 36'h000050000; urom[427] = 36'h000050000;
        urom[428] = 36'h000090000; urom[429] = 36'h004810000; urom[430] = 36'h48002ADAE; urom[431] = 36'h00000A9C0;
        urom[432] = 36'h900030000; urom[433] = 36'h005A30000; urom[434] = 36'h005C30000; urom[435] = 36'h005E30000;
        urom[436] = 36'h000030000; urom[437] = 36'h000030000; urom[438] = 36'h00001A5C0; urom[439] = 36'h000030000;
        urom[440] = 36'h00000A1BE; urom[441] = 36'h000009DC2; urom[442] = 36'h00000D5BE; urom[443] = 36'h00000C9BE;
        urom[444] = 36'h00000CDC2; urom[445] = 36'h000013D9F; urom[446] = 36'h002E10042; urom[447] = 36'h0000001C2;
        urom[448] = 36'h000009DC2; urom[449] = 36'h002E10044; urom[450] = 36'h003200182; urom[451] = 36'h002C00182;
        urom[452] = 36'h041010006; urom[453] = 36'h0000179CE; urom[454] = 36'h100050052; urom[455] = 36'h000070000;
        urom[456] = 36'h000070001; urom[457] = 36'h000070002; urom[458] = 36'h000070003; urom[459] = 36'h000090000;
        urom[460] = 36'h003010001; urom[461] = 36'h003410000; urom[462] = 36'h60002B1CE; urom[463] = 36'h00001A9D1;
        urom[464] = 36'h003E001D6; urom[465] = 36'h003810000; urom[466] = 36'h200130000; urom[467] = 36'hE00030000;
        urom[468] = 36'hE03C30000; urom[469] = 36'h600030000; urom[470] = 36'h000014A05; urom[471] = 36'h002C00182;
        urom[472] = 36'h0600179ED; urom[473] = 36'h100050059; urom[474] = 36'h000070000; urom[475] = 36'h000070001;
        urom[476] = 36'h000070002; urom[477] = 36'h000070003; urom[478] = 36'h000090000; urom[479] = 36'h004810000;
        urom[480] = 36'h48002ADE0; urom[481] = 36'h00000AA03; urom[482] = 36'h900030000; urom[483] = 36'h005A30000;
        urom[484] = 36'h005C30000; urom[485] = 36'h000030000; urom[486] = 36'h000030000; urom[487] = 36'h000030000;
        urom[488] = 36'h00001A603; urom[489] = 36'h000030000; urom[490] = 36'h00000CA03; urom[491] = 36'h003010002;
        urom[492] = 36'h003610000; urom[493] = 36'h600050000; urom[494] = 36'h003810001; urom[495] = 36'h2001B0000;
        urom[496] = 36'h003A10000; urom[497] = 36'hE000D0000; urom[498] = 36'hE000D0000; urom[499] = 36'h6000500FF;
        urom[500] = 36'h004810000; urom[501] = 36'h68002ADF5; urom[502] = 36'h00000AA05; urom[503] = 36'h600030000;
        urom[504] = 36'h600030000; urom[505] = 36'h600030000; urom[506] = 36'h00000E1FE; urom[507] = 36'h00000B5FE;
        urom[508] = 36'h00000BA05; urom[509] = 36'h000000203; urom[510] = 36'h600029202; urom[511] = 36'hE00020A01;
        urom[512] = 36'h000013DFF; urom[513] = 36'h000010A05; urom[514] = 36'h002C00182; urom[515] = 36'h002E10032;
        urom[516] = 36'h000000182; urom[517] = 36'h064410000; urom[518] = 36'h000007A1C; urom[519] = 36'h10005004C;
        urom[520] = 36'h000050000; urom[521] = 36'h000050000; urom[522] = 36'h000050000; urom[523] = 36'h000050000;
        urom[524] = 36'h000090000; urom[525] = 36'h004810000; urom[526] = 36'h48002AE0E; urom[527] = 36'h00000AA1A;
        urom[528] = 36'h900030000; urom[529] = 36'h005A30000; urom[530] = 36'h005C30000; urom[531] = 36'h000030000;
        urom[532] = 36'h000030000; urom[533] = 36'h000030000; urom[534] = 36'h00001A61A; urom[535] = 36'h000030000;
        urom[536] = 36'h00001CA1C; urom[537] = 36'h00680021C; urom[538] = 36'h00001821C; urom[539] = 36'h006810000;
        urom[540] = 36'h004810000; urom[541] = 36'hE00030A21; urom[542] = 36'h000003E22; urom[543] = 36'h080013A1D;
        urom[544] = 36'h000000222; urom[545] = 36'h004813E1D; urom[546] = 36'h000030000; urom[547] = 36'h004610000;
        urom[548] = 36'h00000D64F; urom[549] = 36'h00001DA2A; urom[550] = 36'h00000C229; urom[551] = 36'h005410001;
        urom[552] = 36'h000000182; urom[553] = 36'h004200182; urom[554] = 36'h00001BE4F; urom[555] = 36'h100050077;
        urom[556] = 36'h000070004; urom[557] = 36'h000070005; urom[558] = 36'h000050000; urom[559] = 36'h000050000;
        urom[560] = 36'h000090000; urom[561] = 36'h004810000; urom[562] = 36'h48002AE32; urom[563] = 36'h00000AA4F;
        urom[564] = 36'h900030000; urom[565] = 36'h000030000; urom[566] = 36'h000030000; urom[567] = 36'h000030000;
        urom[568] = 36'h000030000; urom[569] = 36'h000030000; urom[570] = 36'h00001A64F; urom[571] = 36'h000030000;
        urom[572] = 36'h100050046; urom[573] = 36'h000050000; urom[574] = 36'h000050000; urom[575] = 36'h000050000;
        urom[576] = 36'h000050000; urom[577] = 36'h000090000; urom[578] = 36'h004810000; urom[579] = 36'h48002AE43;
        urom[580] = 36'h00000AA4F; urom[581] = 36'h900030000; urom[582] = 36'h000030000; urom[583] = 36'h000030000;
        urom[584] = 36'h000030000; urom[585] = 36'h000030000; urom[586] = 36'h000030000; urom[587] = 36'h00001A64F;
        urom[588] = 36'h000030000; urom[589] = 36'h004C10002; urom[590] = 36'h000000182; urom[591] = 36'h000007652;
        urom[592] = 36'h002E10018; urom[593] = 36'h000000182; urom[594] = 36'h10005004D; urom[595] = 36'h000070004;
        urom[596] = 36'h000070005; urom[597] = 36'h000050000; urom[598] = 36'h000050000; urom[599] = 36'h000090000;
        urom[600] = 36'h004810000; urom[601] = 36'h48002AE59; urom[602] = 36'h800030000; urom[603] = 36'h000030000;
        urom[604] = 36'h000030000; urom[605] = 36'h000030000; urom[606] = 36'h000030000; urom[607] = 36'h000030000;
        urom[608] = 36'h000030000; urom[609] = 36'h002E10032; urom[610] = 36'h000000182; urom[611] = 36'h004410000;
        urom[612] = 36'h004A00265; urom[613] = 36'h000410006; urom[614] = 36'h080033A66; urom[615] = 36'h008030000;
        urom[616] = 36'h010030000; urom[617] = 36'h100050040; urom[618] = 36'h000050000; urom[619] = 36'h000050000;
        urom[620] = 36'h000050000; urom[621] = 36'h000050000; urom[622] = 36'h000090000; urom[623] = 36'h004810000;
        urom[624] = 36'h080023270; urom[625] = 36'h000001674; urom[626] = 36'h000614267; urom[627] = 36'h000210002;
        urom[628] = 36'h008030000; urom[629] = 36'h010030000; urom[630] = 36'h100050048; urom[631] = 36'h000050000;
        urom[632] = 36'h000050000; urom[633] = 36'h000050001; urom[634] = 36'h0000500AA; urom[635] = 36'h000090000;
        urom[636] = 36'h004810000; urom[637] = 36'h08002327D; urom[638] = 36'h0200007D5; urom[639] = 36'h000801E84;
        urom[640] = 36'h000030000; urom[641] = 36'h000030000; urom[642] = 36'h0000327D6; urom[643] = 36'h000031BD6;
        urom[644] = 36'h008030000; urom[645] = 36'h010030000; urom[646] = 36'h10005007B; urom[647] = 36'h000050000;
        urom[648] = 36'h000050000; urom[649] = 36'h000050000; urom[650] = 36'h000050001; urom[651] = 36'h000090000;
        urom[652] = 36'h004810000; urom[653] = 36'h08002328D; urom[654] = 36'h000A10000; urom[655] = 36'h008030000;
        urom[656] = 36'h010030000; urom[657] = 36'h100050077; urom[658] = 36'h000050000; urom[659] = 36'h000050000;
        urom[660] = 36'h000050000; urom[661] = 36'h000050000; urom[662] = 36'h000090000; urom[663] = 36'h004810000;
        urom[664] = 36'h080023298; urom[665] = 36'h0000123D7; urom[666] = 36'h008030000; urom[667] = 36'h010030000;
        urom[668] = 36'h100050069; urom[669] = 36'h0000F0000; urom[670] = 36'h000050000; urom[671] = 36'h000050000;
        urom[672] = 36'h000050000; urom[673] = 36'h000090000; urom[674] = 36'h004810000; urom[675] = 36'h0800232A3;
        urom[676] = 36'h0000012A8; urom[677] = 36'h0000117DD; urom[678] = 36'h000003FDD; urom[679] = 36'h00000028F;
        urom[680] = 36'h008030000; urom[681] = 36'h010030000; urom[682] = 36'h10005007A; urom[683] = 36'h000050000;
        urom[684] = 36'h000050000; urom[685] = 36'h000050000; urom[686] = 36'h000050000; urom[687] = 36'h000090000;
        urom[688] = 36'h004810000; urom[689] = 36'h0800232B1; urom[690] = 36'h000C112B8; urom[691] = 36'h000E30000;
        urom[692] = 36'h000030000; urom[693] = 36'h000030000; urom[694] = 36'h000030000; urom[695] = 36'h0000046C3;
        urom[696] = 36'h008030000; urom[697] = 36'h010030000; urom[698] = 36'h100050050; urom[699] = 36'h000050000;
        urom[700] = 36'h000050000; urom[701] = 36'h000050002; urom[702] = 36'h000050000; urom[703] = 36'h000090000;
        urom[704] = 36'h004810000; urom[705] = 36'h0800232C1; urom[706] = 36'h0000113D8; urom[707] = 36'h008030000;
        urom[708] = 36'h010030000; urom[709] = 36'h100050049; urom[710] = 36'h000050000; urom[711] = 36'h000050000;
        urom[712] = 36'h000050000; urom[713] = 36'h000050000; urom[714] = 36'h000090000; urom[715] = 36'h004810000;
        urom[716] = 36'h0800232CC; urom[717] = 36'h041010008; urom[718] = 36'h0000113D9; urom[719] = 36'h004810000;
        urom[720] = 36'h0800236D0; urom[721] = 36'h000000ED3; urom[722] = 36'h003E002D9; urom[723] = 36'h003810000;
        urom[724] = 36'h000130000; urom[725] = 36'h000008ED8; urom[726] = 36'h000030000; urom[727] = 36'h003C202D9;
        urom[728] = 36'h004010000; urom[729] = 36'h001214BDA; urom[730] = 36'h001414FDB; urom[731] = 36'h0000052DE;
        urom[732] = 36'h0000057DC; urom[733] = 36'h0016002DB; urom[734] = 36'h000005BDC; urom[735] = 36'h008030000;
        urom[736] = 36'h010030000; urom[737] = 36'h100050046; urom[738] = 36'h000050080; urom[739] = 36'h0000500FF;
        urom[740] = 36'h0000500FF; urom[741] = 36'h0000500F1; urom[742] = 36'h000090000; urom[743] = 36'h004810000;
        urom[744] = 36'h0800232E8; urom[745] = 36'h041010011; urom[746] = 36'h000011300; urom[747] = 36'h004810000;
        urom[748] = 36'h0800236EC; urom[749] = 36'h000000EEF; urom[750] = 36'h003E002F5; urom[751] = 36'h003810000;
        urom[752] = 36'h000130000; urom[753] = 36'h000008EF4; urom[754] = 36'h000030000; urom[755] = 36'h003C202F5;
        urom[756] = 36'h004010000; urom[757] = 36'h000004B00; urom[758] = 36'h001810000; urom[759] = 36'h064410000;
        urom[760] = 36'h004810000; urom[761] = 36'h000030AFD; urom[762] = 36'h000003EFE; urom[763] = 36'h080013AF9;
        urom[764] = 36'h0000002FE; urom[765] = 36'h004813EF9; urom[766] = 36'h008030000; urom[767] = 36'h004610000;
        urom[768] = 36'h001A10000; urom[769] = 36'h001C05F0D; urom[770] = 36'h008030000; urom[771] = 36'h010030000;
        urom[772] = 36'h100050049; urom[773] = 36'h000050000; urom[774] = 36'h000050000; urom[775] = 36'h000050000;
        urom[776] = 36'h000050000; urom[777] = 36'h000090000; urom[778] = 36'h004810000; urom[779] = 36'h08002330B;
        urom[780] = 36'h000000317; urom[781] = 36'h008030000; urom[782] = 36'h010030000; urom[783] = 36'h10005004A;
        urom[784] = 36'h000050000; urom[785] = 36'h000050000; urom[786] = 36'h000050000; urom[787] = 36'h000050000;
        urom[788] = 36'h000090000; urom[789] = 36'h004810000; urom[790] = 36'h080023316; urom[791] = 36'h041010000;
        urom[792] = 36'h000011327; urom[793] = 36'h004810000; urom[794] = 36'h08002371A; urom[795] = 36'h000000F1D;
        urom[796] = 36'h003E00323; urom[797] = 36'h003810000; urom[798] = 36'h000130000; urom[799] = 36'h000008F22;
        urom[800] = 36'h000030000; urom[801] = 36'h003C20323; urom[802] = 36'h004010000; urom[803] = 36'h000014B27;
        urom[804] = 36'h001E16301; urom[805] = 36'h002016731; urom[806] = 36'h002400332; urom[807] = 36'h064410000;
        urom[808] = 36'h004810000; urom[809] = 36'h000030B2D; urom[810] = 36'h000003F2E; urom[811] = 36'h080013B29;
        urom[812] = 36'h00000032E; urom[813] = 36'h004813F29; urom[814] = 36'h008030000; urom[815] = 36'h004610000;
        urom[816] = 36'h002210000; urom[817] = 36'h002616B01; urom[818] = 36'h002810000; urom[819] = 36'h000016F33;
        urom[820] = 36'h002A10000; urom[821] = 36'h000007368; urom[822] = 36'h00000778A; urom[823] = 36'h060007B67;
        urom[824] = 36'h000009765; urom[825] = 36'h000007F3E; urom[826] = 36'h00000873E; urom[827] = 36'h0000500FD;
        urom[828] = 36'h000030000; urom[829] = 36'h000000348; urom[830] = 36'h10005004C; urom[831] = 36'h000050000;
        urom[832] = 36'h000050000; urom[833] = 36'h000050000; urom[834] = 36'h000050000; urom[835] = 36'h000090000;
        urom[836] = 36'h000030000; urom[837] = 36'h004810000; urom[838] = 36'h080023346; urom[839] = 36'h000030000;
        urom[840] = 36'h00002134A; urom[841] = 36'h00000034E; urom[842] = 36'h000013F48; urom[843] = 36'h000018363;
        urom[844] = 36'h002E10004; urom[845] = 36'h000000363; urom[846] = 36'h000018363; urom[847] = 36'h000009B63;
        urom[848] = 36'h008030000; urom[849] = 36'h010030000; urom[850] = 36'h10005004D; urom[851] = 36'h000050000;
        urom[852] = 36'h000050000; urom[853] = 36'h000050000; urom[854] = 36'h000050000; urom[855] = 36'h000090000;
        urom[856] = 36'h004810000; urom[857] = 36'h080023359; urom[858] = 36'h00000A360; urom[859] = 36'h000009F5E;
        urom[860] = 36'h000000762; urom[861] = 36'h000011360; urom[862] = 36'h000029F63; urom[863] = 36'h000001363;
        urom[864] = 36'h002E10042; urom[865] = 36'h000000363; urom[866] = 36'h002E10044; urom[867] = 36'h008030000;
        urom[868] = 36'h003200333; urom[869] = 36'h008010000; urom[870] = 36'h003200333; urom[871] = 36'h002C00333;
        urom[872] = 36'h041010006; urom[873] = 36'h000017B7B; urom[874] = 36'h003410000; urom[875] = 36'h008030000;
        urom[876] = 36'h010030000; urom[877] = 36'h100050052; urom[878] = 36'h000070000; urom[879] = 36'h000070001;
        urom[880] = 36'h000070002; urom[881] = 36'h000070003; urom[882] = 36'h000090000; urom[883] = 36'h004810000;
        urom[884] = 36'h080023374; urom[885] = 36'h00000137A; urom[886] = 36'h000008BB3; urom[887] = 36'h008010000;
        urom[888] = 36'h002E10011; urom[889] = 36'h000000333; urom[890] = 36'h003010001; urom[891] = 36'h004810000;
        urom[892] = 36'h08002377C; urom[893] = 36'h000000F7F; urom[894] = 36'h003E00385; urom[895] = 36'h003810000;
        urom[896] = 36'h000130000; urom[897] = 36'h000008F84; urom[898] = 36'h000030000; urom[899] = 36'h003C20385;
        urom[900] = 36'h004010000; urom[901] = 36'h000014B87; urom[902] = 36'h002C00333; urom[903] = 36'h000008BB3;
        urom[904] = 36'h002E10018; urom[905] = 36'h000000333; urom[906] = 36'h060017B9D; urom[907] = 36'h003610000;
        urom[908] = 36'h008030000; urom[909] = 36'h010030000; urom[910] = 36'h100050059; urom[911] = 36'h000070000;
        urom[912] = 36'h000070001; urom[913] = 36'h000070002; urom[914] = 36'h000070003; urom[915] = 36'h000090000;
        urom[916] = 36'h004810000; urom[917] = 36'h080023395; urom[918] = 36'h00000139B; urom[919] = 36'h000008BB3;
        urom[920] = 36'h008010000; urom[921] = 36'h002E10012; urom[922] = 36'h000000333; urom[923] = 36'h003010002;
        urom[924] = 36'h000030000; urom[925] = 36'h0000500FC; urom[926] = 36'h003810001; urom[927] = 36'h0001B0000;
        urom[928] = 36'h003A10000; urom[929] = 36'h0000D0000; urom[930] = 36'h0000D0000; urom[931] = 36'h000410007;
        urom[932] = 36'h000022BA9; urom[933] = 36'h080013BA4; urom[934] = 36'h000008BB3; urom[935] = 36'h002E10024;
        urom[936] = 36'h0000003AC; urom[937] = 36'h000002FAC; urom[938] = 36'h000008BB3; urom[939] = 36'h002E10022;
        urom[940] = 36'h0000293B2; urom[941] = 36'h0000113B2; urom[942] = 36'h000013FAC; urom[943] = 36'h000008BB3;
        urom[944] = 36'h002E10034; urom[945] = 36'h000000333; urom[946] = 36'h002C00333; urom[947] = 36'h004210000;
        urom[948] = 36'h064410000; urom[949] = 36'h000007FC4; urom[950] = 36'h000007BCD; urom[951] = 36'h004810000;
        urom[952] = 36'h000030BBC; urom[953] = 36'h000003FBD; urom[954] = 36'h080013BB8; urom[955] = 36'h0000003BD;
        urom[956] = 36'h004813FB8; urom[957] = 36'h0000500FD; urom[958] = 36'h004810000; urom[959] = 36'h000030BC3;
        urom[960] = 36'h000003FC4; urom[961] = 36'h080013BBF; urom[962] = 36'h0000003C4; urom[963] = 36'h004813FBF;
        urom[964] = 36'h10005004C; urom[965] = 36'h000050000; urom[966] = 36'h000050000; urom[967] = 36'h000050000;
        urom[968] = 36'h000050000; urom[969] = 36'h000090000; urom[970] = 36'h000030000; urom[971] = 36'h004810000;
        urom[972] = 36'h0800233CC; urom[973] = 36'h004810000; urom[974] = 36'h000030BD2; urom[975] = 36'h000003FD3;
        urom[976] = 36'h080013BCE; urom[977] = 36'h0000003D3; urom[978] = 36'h004813FCE; urom[979] = 36'h008030000;
        urom[980] = 36'h004600333; urom[981] = 36'h000210003; urom[982] = 36'h000210004; urom[983] = 36'h000210005;
        urom[984] = 36'h000210009; urom[985] = 36'h00021000A; urom[986] = 36'h00021000B; urom[987] = 36'h00021000C;
        urom[988] = 36'h00021000D; urom[989] = 36'h000210006;
    end
    // ---- the program end
    always @(posedge clk) begin uw1 <= urom[upc]; uw <= uw1; end
    localparam [2:0] SRC_FF = 3'd1, SRC_IMM = 3'd2, SRC_LBA = 3'd3, SRC_CRC7 = 3'd4, SRC_DATA = 3'd5, SRC_CRC16 = 3'd6, SRC_HCS = 3'd7;

    reg  [4:0]  stop_at = 5'd0;
    reg         slowc = 1'b1;            // the start-up rate: a tick every 64 clocks
    reg         fast = 1'b0;             // a bit of NS / 2 ticks
    reg  [11:0] pre = 12'd0;             // a tick of the start-up rate every 64 clocks; a unit of the time-outs every 4,096
    reg  [PW-1:0] ph = {PW{1'b0}};       // the tick in the bit
    reg  [2:0]  bn = 3'd0, rn = 3'd0;    // the unit's bit that is sent; that is taken (they end at 7)
    reg         ta = 1'b0;               // a unit is being sent
    reg  [1:0]  ob = 2'd0;               // units that were begun and are not all taken yet
    reg  [6:0]  txs = 7'h7F;             // the bits that are still to be sent, after the one at the pin
    reg         tcrc = 1'b0;             // the unit's bits are the check sums'
    reg         ckn = 1'b1;              // the card's clock (a copy: the register at the pad drives nothing else)
    reg  [7:0]  rxs = 8'hFF;
    reg  [NS-1:0] dl = {NS{1'b0}};       // the bits that wait to be taken: dl[k], k + 1 ticks after the bit's first
    reg  [7:0]  brd_q;                   // the ring's byte, registered: the block RAM's output is slow
    localparam integer U_PWR = (PWR + 4095) / 4096 + 1, U_INIT = (T_INIT + 4095) / 4096 + 1, U_RD = (T_RD + 4095) / 4096 + 1, U_WR = (T_WR + 4095) / 4096 + 1;
    reg  [15:0] tmo = U_PWR[15:0];       // counts down to zero, in units of 4,096 clocks
    reg  [1:0]  tries = 2'd0;
    reg  [7:0]  cnt = 8'd0;
    reg  [9:0]  bi = 10'd0;              // bytes of the block that were begun (sent, or clocked)
    reg  [8:0]  ri = 9'd0;               // bytes of the block that were taken
    reg         bt = 1'b0;               // a byte of a block was taken (one clock)
    reg         bsec = 1'b0;             // the block is a sector for the ring
    reg  [1:0]  blen = 2'd0;             // its length: 0 16 bytes, 1 64, 2 512
    reg         bok = 1'b0, bto = 1'b0;  // the block came and its check sums were right; it did not come
    reg         cap = 1'b0, caph = 1'b0, caps = 1'b0;      // kept: the CSD register's bytes; the switch's answer; the status's first byte
    reg         v2 = 1'b0, ccs = 1'b0, wfail = 1'b0;
    reg  [1:0]  csdv;
    reg  [47:0] csd;                     // bytes 5 to 10 of the CSD register
    reg  [3:0]  sh;
    reg  [2:0]  slot_q;
    reg         f_rd = 1'b0, f_wr = 1'b0, f_to = 1'b0;
    reg  [15:0] cr0 = 16'd0, cr1 = 16'd0, cr2 = 16'd0, cr3 = 16'd0;    // CRC-16 of each data line's bits
    reg         cen = 1'b0, cwr = 1'b0;  // they run; over the bits that are sent
    reg  [6:0]  c7 = 7'd0;               // CRC-7 of the command line's bits
    reg         crcon = 1'b0;            // (SPI mode) the card took CMD59
    reg         hs = 1'b0;               // the card says it has switched to high speed
    reg         fast_ok = 1'b0;          // the search found a point for the fast clock
    reg         fb = 1'b0;               // the fast clock was given up
    reg         spi = 1'b0;              // SPI mode
    reg         w4 = 1'b0;               // four data lines
    reg         dn = 1'b0;               // four lines were given up after the start-up
    reg         retry = 1'b0;            // the last transfer went wrong at the fast clock
    reg         wasf = 1'b0;             // what went wrong was at the fast clock
    reg         cerr = 1'b0;             // the card showed an error of its own
    reg         ste = 1'b0, stt = 1'b0;  // the answer that was read: an error bit; the state between transfers
    reg         rdy = 1'b0, ssr4 = 1'b0;
    reg  [15:0] rca = 16'd0;
    // the search
    reg         srch = 1'b0;
    reg  [EW-1:0] ef = {EW{1'b0}}, e_try = {EW{1'b0}};
    reg  [2:0]  rl = 3'd0;               // right points in a row so far
    reg  [3:0]  kq = 4'd0;
    initial begin starting = 1'b1; present = 1'b0; sectors = 32'd0; ack = 1'b0; err = 1'b0; sess = 2'd0;
                  sd_clk = 1'b0; cmd_o = 1'b1; cmd_t = 1'b1; dat_o = 4'hF; dat_t = 4'hF; end

    // the pins, taken at both edges
    wire        q0c, q1c;
    wire [3:0]  q0d, q1d;
    IDDRX1F u_inc (.D(cmd_i), .SCLK(clk), .RST(1'b0), .Q0(q0c), .Q1(q1c));
    genvar gi;
    generate for (gi = 0; gi < 4; gi = gi + 1) begin : g_ind
        IDDRX1F u_in (.D(dat_i[gi]), .SCLK(clk), .RST(1'b0), .Q0(q0d[gi]), .Q1(q1d[gi]));
    end endgenerate

    wire        tick = !slowc || pre[5:0] == 6'd0 || fault[8];
    wire [PW-1:0] n1, nh;                // a bit's last tick; the tick before the clock rises
    generate if (NS > 4) begin : g_n8
        assign n1 = fault[7] ? (fast ? NB / 2 - 1 : NB - 1) : (fast ? NB - 1 : NS - 1);
        assign nh = fault[7] ? (fast ? NB / 4 - 1 : NB / 2 - 1) : (fast ? NB / 2 - 1 : NS / 2 - 1);
    end else begin : g_n4
        assign n1 = fast ? NB - 1 : NS - 1;
        assign nh = fast ? NB / 2 - 1 : NS / 2 - 1;
    end endgenerate
    wire        u_tx  = u_src != SRC_FF;                              // the unit is sent (the line is driven)
    wire        nib   = u_ul == 2'd0 && u_ln && w4;                   // a byte as two half bytes on four lines
    wire [2:0]  bst   = u_ul == 2'd1 ? 3'd7 : u_ul == 2'd2 ? 3'd1 : nib ? 3'd6 : 3'd0;     // where the bit counters begin
    wire        b0    = ta && tick && ph == {PW{1'b0}};               // a bit's first tick
    wire [EW-1:0] e_cur = !fast ? ES : srch ? e_try : ef;
    wire [EW-2:0] tap = slowc ? NS - 2 : e_cur[EW-1:1];
    wire        qsel  = !slowc && e_cur[0];
    wire        smpc  = qsel ? q1c : q0c;
    wire [3:0]  smpd  = qsel ? q1d : q0d;
    wire        smp1  = (spi || u_ln) ? smpd[0] : smpc;               // the line a single bit is taken from
    wire        take  = tick && dl[tap];
    wire [NS-1:0] tmask = {{(NS-1){1'b0}}, 1'b1} << tap;
    wire        t8    = take && rn == 3'd7;                           // the unit's last bit is taken
    wire        tend  = ta && tick && ph == n1 && bn == 3'd7;         // the unit's last bit has been sent
    wire [7:0]  rxn   = nib ? {rxs[3:0], smpd} : {rxs[6:0], smp1};
    wire [7:0]  rx    = rxs;
    wire [31:0] arg   = (ccs || fault[0]) ? lba : {lba[22:0], 9'd0};
    wire [3:0]  bl_   = csd[43:40];                                   // CSD version 1: the block length,
    wire [12:0] cs1   = {1'b0, csd[33:32], csd[31:24], csd[23:22]} + 13'd1;       // ... the size,
    wire [2:0]  mu    = {csd[9:8], csd[7]};                           // ... and its multiplier
    wire [22:0] cs2   = {1'b0, csd[29:24], csd[23:16], csd[15:8]} + 23'd1;        // version 2: the size in 512 KB
    wire        tlast = (u_src == SRC_DATA || blen == 2'd2) ? bi[9] : blen == 2'd1 ? bi[6] : bi[4];   // every byte was begun
    wire        wfst  = WFAST != 0;
    wire        sz1   = csdv == 2'd0 && bl_ >= 4'd9;
    wire [3:0]  ctop  = fault[12] ? 4'hF : {cr3[15], cr2[15], cr1[15], cr0[15]};
    wire        c0in  = spi ? cmd_o : dat_o[0];                       // the bit of line 0 that is being sent

    function [15:0] c16;
        input [15:0] c; input d;
        c16 = {c[14:0], 1'b0} ^ ({16{c[15] ^ d}} & 16'h1021);
    endfunction
    wire        c7rx  = !spi && !u_ln && !u_tx;                       // the command line's bits come from the card
    wire [6:0]  c7_nx = {c7[5:0], 1'b0} ^ ({7{c7[6] ^ (c7rx ? smpc : cmd_o)}} & 7'h09);

    // ---- a word of the program
    wire        u_send = u_src != 3'd0;
    wire        u_go   = uv && !ug;                                   // its first clock
    wire        chain  = uv && ug && tend && u_rep && !tlast;         // the block's next byte, at once
    wire        u_end  = uv && ug && !ta && ob == 2'd0;               // its unit is over: rx is what came
    wire        u_fin  = uv && (u_send ? u_end : 1'b1);               // the word is over
    wire        u_snd  = (u_go && u_send) || chain;                   // a unit begins
    reg  [7:0]  tb;                                                   // the byte
    always @(*) begin
        case (u_src)
        SRC_IMM:   tb = u_imm;
        SRC_LBA:   tb = u_imm[2:0] == 3'd0 ? arg[31:24] : u_imm[2:0] == 3'd1 ? arg[23:16] : u_imm[2:0] == 3'd2 ? arg[15:8] :
                        u_imm[2:0] == 3'd3 ? arg[7:0] : u_imm[2:0] == 3'd4 ? rca[15:8] : rca[7:0];
        SRC_CRC7:  tb = {c7, 1'b1};
        SRC_DATA:  tb = brd_q;
        SRC_HCS:   tb = {1'b0, v2, 6'd0};
        default:   tb = 8'hFF;
        endcase
    end
    wire        scrc  = u_src == SRC_CRC16;
    wire        c_sh  = (ta && tick && ph == n1 && bn != 3'd7 && tcrc) || (u_snd && scrc);
    wire        c_en  = c_sh || (cen && (cwr ? b0 : take));
    wire [3:0]  c_d   = c_sh ? {cr3[15], cr2[15], cr1[15], cr0[15]} : cwr ? {dat_o[3:1], c0in} : smpd;
    wire        bitf  = scrc ? ctop[0] : tb[7];                       // a unit's first bit; its first half byte
    wire [3:0]  nibf  = scrc ? ctop : tb[7:4];
    wire        bitn  = tcrc ? ctop[0] : txs[6];                      // the next ones
    wire [3:0]  nibn  = tcrc ? ctop : txs[3:0];
    reg         ucv;                                                  // the word's condition
    always @(*) begin
        case (u_cond)
        C_TRUE:    ucv = 1'b1;
        C_RX7:     ucv = rx[7];
        C_RXFF:    ucv = rx == 8'hFF;
        C_RXFE:    ucv = rx == 8'hFE;
        C_RX00:    ucv = rx == 8'h00;
        C_RX01:    ucv = rx == 8'h01;
        C_RXAA:    ucv = rx == 8'hAA;
        C_RX2:     ucv = rx[2];
        C_RX71Z:   ucv = rx[7:1] == 7'd0;
        C_RXLO1:   ucv = rx[3:0] == 4'h1;
        C_WRESP:   ucv = !rx[4] && rx[0];
        C_RXTOK:   ucv = rx[3:1] == 3'b010;
        C_R1WAIT:  ucv = rx[7] && cnt[3:0] != 4'd15;                  // no answer yet, and fewer than 16 bytes
        C_TOKWAIT: ucv = rx == 8'hFF && tmo != 16'd0 && !(srch && cnt[3:0] == 4'd15);    // no block yet
        C_CNT15:   ucv = cnt[3:0] == 4'd15;
        C_TMO0:    ucv = tmo == 16'd0;
        C_TRIES2:  ucv = tries == 2'd2;
        C_CCS:     ucv = ccs;
        C_BOK:     ucv = bok;
        C_SZOK:    ucv = sz1 || csdv == 2'd1;
        C_SH0:     ucv = sh == 4'd0;
        C_SEC31:   ucv = sectors[31];
        C_SEC0:    ucv = sectors == 32'd0;
        C_KQ0:     ucv = kq[0];
        C_KQ15:    ucv = kq == 4'd15;
        C_ROWDONE: ucv = rl == RN - 3'd1 || (fault[13] && rl == RN - 3'd2);
        C_ELAST:   ucv = e_try == EF_MAX;
        C_REQ:     ucv = req && !ack;
        C_KIND0:   ucv = kind == 2'd0;
        C_KIND1:   ucv = kind == 2'd1;
        C_SESS0:   ucv = sess == 2'd0;
        C_SESS1:   ucv = sess == 2'd1;
        C_SESS2:   ucv = sess == 2'd2;
        C_WFAIL:   ucv = wfail;
        C_CANFB:   ucv = fast && !fault[11];
        C_F1:      ucv = fault[1];
        C_F2:      ucv = fault[2];
        C_F3:      ucv = fault[3];
        C_F4:      ucv = fault[4];
        C_F5:      ucv = fault[5];
        C_F6:      ucv = fault[6];
        C_C7OK:    ucv = c7 == 7'h09;
        C_RXB0:    ucv = rx[0];
        C_ANSW:    ucv = rx[0] && !(&cnt);                            // no start bit yet, and fewer than 256 clocks
        C_DWAIT:   ucv = rx[0] && tmo != 16'd0;                       // no block yet
        C_TOK:     ucv = rx[2:0] == 3'b010;
        C_TOKCRC:  ucv = rx[2:0] == 3'b101;
        C_W4:      ucv = w4;
        C_RETRY:   ucv = retry;
        C_SSR4:    ucv = ssr4;
        C_STE:     ucv = ste;
        C_STT:     ucv = stt;
        C_RDY:     ucv = rdy;
        C_WERR:    ucv = cerr;
        C_WASF:    ucv = wasf && !fault[11];
        C_FK4:     ucv = fault[15];
        C_FTOK:    ucv = fault[16];
        C_OWN:     ucv = OWN != 0 && !fault[14];
        default:   ucv = 1'b0;
        endcase
    end
    wire        stopped = !present && !starting;
    wire        ck   = !ckn;
    wire        ck_nx = (ta && tick) ? (ph == n1 ? 1'b0 : ph == nh ? 1'b1 : ck) : ck;
    assign bw    = bt && bsec;
    assign baddr = {slot_q, cwr ? bi[8:0] : ri};
    assign dbg   = {!spi, w4, dn, retry, fast_ok, hs, fb, crcon || !spi, (present || starting) ? {{(5-EW){1'b0}}, ef} : stop_at, f_rd, f_wr, f_to};

    always @(posedge clk) begin
        brd_q <= brd;
        pre <= pre + 12'd1;
        ack <= 1'b0; bt <= 1'b0;
        if (pre == 12'd0 && tmo != 16'd0) tmo <= tmo - 16'd1;
        // ---- a bit: N ticks, the clock high in the second half; what is driven changes as the clock falls
        sd_clk <= ck_nx; ckn <= !ck_nx;
        if (tick) dl <= {dl[NS-2:0] & ~tmask[NS-2:0], ta && ph == {PW{1'b0}}};         // (a marker ends where it is taken)
        if (ta && tick) begin
            ph <= ph + {{(PW-1){1'b0}}, 1'b1};
            if (ph == n1) begin
                ph <= {PW{1'b0}}; bn <= bn + 3'd1;
                if (bn == 3'd7) ta <= 1'b0;
                else begin
                    txs <= {txs[5:0], 1'b1};
                    if (u_ln) begin dat_o[0] <= w4 ? nibn[0] : bitn; if (w4) dat_o[3:1] <= nibn[3:1]; end
                    else cmd_o <= bitn;
                end
            end
        end
        if (take) begin rxs <= rxn; rn <= rn == 3'd7 ? bst : rn + 3'd1; end
        ob <= ob + {1'b0, u_snd} - {1'b0, t8};
        // the four check sums: one step for all three uses (a bit that is sent, a bit that is taken, and, with
        // the register's own top bit, the shift that sends it)
        if (c_en) begin cr0 <= c16(cr0, c_d[0]); cr1 <= c16(cr1, c_d[1]); cr2 <= c16(cr2, c_d[2]); cr3 <= c16(cr3, c_d[3]); end
        if (c7rx ? take : b0) c7 <= c7_nx;
        if (bt) ri <= ri + 9'd1;                                     // (after the byte is in the ring)
        if (t8 && u_rep && !u_tx) begin                              // a byte of a block from the card
            bt <= 1'b1; bwd <= rxn;
            if (cap && ri[3:0] == 4'd0) csdv <= rxn[7:6];
            if (cap && ri[3:0] >= 4'd5 && ri[3:0] <= 4'd10) csd <= {csd[39:0], rxn};
            if (caph && ri[6:0] == 7'd16) hs <= rxn[3:0] == 4'h1;
            if (caps && ri[6:0] == 7'd0) ssr4 <= rxn[7:6] == 2'b10;
        end

        // ---- the word
        if (u_go) begin
            ug <= u_send;
            if (u_tsel != 2'd0) tmo <= u_tsel == 2'd1 ? U_INIT[15:0] : u_tsel == 2'd2 ? U_RD[15:0] : U_WR[15:0];
            if (u_c7) c7 <= 7'd0;
            if (u_cshi) dat_o[3] <= 1'b1;
            if (u_cslo) dat_o[3] <= 1'b0;
            if (u_send) rn <= bst;
        end
        if (u_snd) begin                 // a unit: its first bit at the pin in the next clock, the card's clock low
            txs <= tb[6:0]; ta <= 1'b1; ph <= {PW{1'b0}}; bn <= bst; tcrc <= scrc;
            if (u_rep) bi <= bi + 10'd1;
            if (u_ln) begin
                dat_o[0] <= w4 ? nibf[0] : bitf;
                if (w4) dat_o[3:1] <= nibf[3:1];
                if (!spi) begin cmd_t <= 1'b1; dat_t[0] <= !u_tx; dat_t[3:1] <= {3{!(u_tx && w4)}}; end
            end else begin
                cmd_o <= bitf;
                if (!spi) begin cmd_t <= !u_tx; dat_t <= 4'hF; end
            end
        end
        if (u_fin) begin
            ug <= 1'b0; uvs <= 2'd0;
            upc <= (ucv ^ u_inv) ? u_tgt : upc + 10'd1;
            if (u_cinc) cnt <= cnt + 8'd1;
            case (u_op)
            O_DEAD:     begin present <= 1'b0; starting <= 1'b0; srch <= 1'b0; stop_at <= u_imm[4:0]; dat_o[3] <= 1'b1; end
            O_CNTLD:    cnt <= {4'd0, u_imm[3:0]};
            O_CNT0:     cnt <= 8'd0;
            O_TRIESINC: tries <= tries + 2'd1;
            O_V2SET:    v2 <= !rx[2];
            O_CRCONSET: crcon <= rx[7:1] == 7'd0;
            O_CCS0:     ccs <= 1'b0;
            O_CCSRX:    ccs <= rx[6] && v2;
            O_BLK:      begin bi <= 10'd0; ri <= 9'd0; blen <= u_imm[1:0]; bsec <= u_imm[2]; cap <= u_imm[3]; caph <= u_imm[4]; caps <= u_imm[5]; end
            O_CAP0:     cap <= 1'b0;
            // the card's size: (C_SIZE + 1) shifted, in place
            O_SIZE1:    if (sz1) begin sectors <= {19'd0, cs1}; sh <= {1'b0, mu} + bl_ - 4'd7; end
                        else begin sectors <= {9'd0, cs2}; sh <= 4'd10; end
            O_SHL:      begin sectors <= {sectors[30:0], 1'b0}; sh <= sh - 4'd1; end
            O_HS0:      hs <= 1'b0;
            O_SRCHINIT: begin slowc <= 1'b0; srch <= 1'b1; e_try <= {EW{1'b0}}; kq <= 4'd0; rl <= 3'd0; end
            O_FAST1:    fast <= 1'b1;
            O_KQINC:    kq <= kq + 4'd1;
            O_RLINC:    rl <= rl + 3'd1;
            O_RL0:      rl <= 3'd0;
            O_FOUND:    begin ef <= e_try - (fault[10] ? {{(EW-3){1'b0}}, RN - 3'd1} : {{(EW-2){1'b0}}, RN[2:1]}); fast_ok <= 1'b1; end
            O_ENEXT:    begin kq <= 4'd0; e_try <= e_try + {{(EW-1){1'b0}}, 1'b1}; end
            O_STARTED:  begin srch <= 1'b0; fast <= 1'b0; present <= 1'b1; starting <= 1'b0; end
            O_ACCEPT:   begin err <= 1'b0; bi <= 10'd0; ri <= 9'd0; slot_q <= slot; cerr <= 1'b0; end
            O_ACK:      begin ack <= 1'b1; retry <= 1'b0; end
            O_ERR:      begin
                            err <= 1'b1;
                            if (u_imm[4]) ack <= 1'b1;
                            if (u_imm[5]) wfail <= 1'b1;
                            if (!(u_imm[6] && wfail)) begin
                                if (u_imm[0] || (u_imm[3] && !bto)) f_rd <= 1'b1;
                                if (u_imm[1]) f_wr <= 1'b1;
                                if (u_imm[2] || (u_imm[3] && bto)) f_to <= 1'b1;
                            end
                        end
            O_SESS:     sess <= u_imm[1:0];
            O_CLOSED:   begin sess <= 2'd0; wfail <= 1'b0; ack <= 1'b1; fast <= 1'b0; end
            O_FASTR:    fast <= fast_ok;
            O_FASTW:    fast <= fast_ok && (!spi || (wfst && crcon));
            O_CRCSTART: begin cr0 <= 16'd0; cr1 <= 16'd0; cr2 <= 16'd0; cr3 <= 16'd0; cen <= 1'b1; cwr <= u_imm[0]; end
            O_CEN0:     cen <= 1'b0;
            O_BOKSET:   begin cen <= 1'b0; bto <= 1'b0;
                              bok <= (cr0 == 16'd0 && (!w4 || fault[17] || (cr1 == 16'd0 && cr2 == 16'd0 && cr3 == 16'd0))) || fault[9]; end
            O_BOK0:     begin bok <= 1'b0; bto <= rx == 8'hFF; end
            O_BOK1:     begin cen <= 1'b0; bok <= 1'b1; end
            O_AGAIN:    begin fast_ok <= 1'b0; fb <= 1'b1; retry <= 1'b0; end
            O_RECOV:    begin wasf <= fast; slowc <= 1'b1; fast <= 1'b0; cen <= 1'b0; end
            O_REND:     begin sess <= 2'd0; wfail <= 1'b0; slowc <= 1'b0; end
            // the card's own mode
            O_SPI1:     begin spi <= 1'b1; w4 <= 1'b0; cmd_t <= 1'b0; cmd_o <= 1'b1; dat_t <= 4'b0111; dat_o[3] <= 1'b1; end
            O_W4:       begin w4 <= u_imm[0]; if (u_imm[1]) dn <= 1'b1; end
            O_RCAH:     rca[15:8] <= rx;
            O_RCAL:     rca[7:0] <= rx;
            O_SLOW:     begin slowc <= 1'b0; fast <= 1'b0; end
            O_RETRY:    retry <= u_imm[0];
            O_KQLD:     kq <= u_imm[3:0];
            O_V2:       v2 <= u_imm[0];
            // an answer's card status: [31:24] (out of range is not an error in the answer that ends a read: a
            // card may show it after its last sector), [23:16] (the errors of the card itself), [15:8]
            O_R1A:      ste <= |(rx & {sess != 2'd1, 7'h7D});
            O_R1B:      ste <= ste || |(rx & 8'h38);
            O_R1C:      begin ste <= ste || rx[7]; stt <= rx[4:1] == 4'd4; end
            O_R7A:      ste <= rx[3:0] != 4'h1;
            O_R7B:      ste <= ste || rx != 8'hAA;
            O_OCR:      begin rdy <= rx[7]; ccs <= rx[6] && v2; end
            O_STE:      ste <= u_imm[0];
            O_WERR1:    cerr <= 1'b1;
            default: ;
            endcase
        end else if (!stopped) uvs <= {uvs[0], 1'b1};
    end

    wire _unused = &{1'b0, csd[47:44], csd[39:34], csd[6:0], 1'b0};
endmodule
`default_nettype wire
