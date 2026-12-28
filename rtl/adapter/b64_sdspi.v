// b64_sdspi: the SD card in the module's socket, in SPI mode, as a store of
// 512-byte sectors for the emulated ATA disk (b64_ide.v).
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/IDE_SPEC.md section 7.  The card's commands, answers and tokens were
// written from general knowledge of the SD card's SPI mode and then checked
// against the SD Association's Physical Layer Simplified Specification 9.10
// (docs/LOG.md, 21 December 2026).  Revision 9 (session D2, 28 December 2026;
// specification 7, "The card's clock, the sampling point and the check sums"):
// the fast clock, the search for the sampling point, the check sums, the
// fall-back.
//
// Pins: `sd_clk`; `sd_mosi` (the socket's CMD line); `sd_miso` (DAT0);
// `sd_cs_n` (DAT3).  The three outputs have a register at the pad; the input is
// taken at the pad on both edges of the system clock (IDDRX1F: `q0` the level
// at a rising edge, `q1` the level at the falling edge after it, both one
// clock later).
//
// A bit is N ticks: the card's clock low in the first N/2, high in the rest;
// `sd_mosi` changes when the clock falls.  Three rates:
//   start-up  N = NS, a tick every 64 clocks      332 kHz at 12x (NS 4)
//   slow      N = NS, a tick every clock           21.28 MHz
//   fast      N = NS / 2                           42.56 MHz
// (NS is 8 above 14x: 14 to 20 MHz and 28 to 39 MHz.)  The clock stops, low,
// whenever there is nothing to move.
//
// The sampling point `e`, in half clocks from the edge that begins a bit: the
// bit is taken from `q1` (e odd) or `q0` (e even), e/2 + 1 clocks after the
// bit's first clock.  A byte is over when its last bit has been sent and taken
// (`bend`), which is when the state machine acts and the next byte begins.  At the
// start-up rate the point is fixed (a tick after the rising edge).  For the
// other two it is searched once, after the start-up, on the card's own CSD and
// CID registers: 16 reads at each point, the longest row of right points, its
// middle; a row shorter than three is not used.  No row at the slow clock: no
// card.  None at the fast clock: the slow clock only.
//
// Check sums.  CMD59 switches them on.  Every command is sent with its CRC-7;
// every block that is read (a sector, a register, the switch status) is checked
// against its CRC-16, and every sector that is written is sent with it.
//
// Start-up, once after the FPGA is loaded (the Amiga's RESET does not repeat
// it): PWR clocks of nothing, 80 clocks with the card not selected, CMD0 (up to
// three times), CMD8, CMD59, CMD55 and ACMD41 until the card is ready or T_INIT
// has passed, CMD58 (does the card count in blocks?), CMD16 for a card that
// counts in bytes, CMD9 (the size), CMD6 (the switch to high speed, if the card
// has it), the two searches.  Then `starting` falls, with `present` and
// `sectors`, or without.
//
// Afterwards the disk asks for one thing at a time with `req` and `kind`, and
// gets `ack` for one clock, with `err`:
//   kind 0  read the sector `lba` into the ring's sector `slot`.  The first one
//           opens a stream (CMD18); the next ones must follow in order.  `ack`
//           without `err` says that the sector's check sum was right.
//   kind 1  write the ring's sector `slot` to the sector `lba`.  The first one
//           opens a stream (CMD25); `ack` comes when the card has taken the
//           block and is no longer busy.
//   kind 2  close the stream: CMD12 for a read (and for a write the card has
//           refused), the stop token for a write, then the wait while the card
//           is busy, and the card is let go.  After a write stream the card's
//           status is read (CMD13, two answer bytes); `err` comes with the
//           `ack` when either byte is not zero, when the card does not answer,
//           or when the card was still busy after T_WR.
// `sess` says which stream is open (0 none, 1 read, 2 write).
//
// The fall-back.  A stream is opened at the fast clock when the search found a
// point (a write only with WFAST and a card that took CMD59).  When anything
// goes wrong at the fast clock, the card is brought to rest at the start-up
// rate (`recover`: the stop token for a write stream, bytes until 15 in a row
// are $FF, CMD12 for a stream, the bytes again), the fast clock is given up for
// good, and the request, which still stands, is taken again from the start at
// the slow clock.  What goes wrong at the slow clock is the card's error.
//
// How it is built (since the second form of revision 9): a bit engine, the registers, and a program of 36-bit
// words in one block RAM that says which byte goes next and what is done with the one that came.  The program
// is tools/ide/sdrom.py, which also writes the table below; a word's fields are described there.  A word takes
// three clocks besides its byte (the block RAM's two registers), which is nothing beside a byte of 16 clocks
// or more, and a block's bytes follow each other without a pause.
`default_nettype none

module b64_sdspi #(
    parameter integer MS     = 85130,            // system clocks in a millisecond
    parameter integer NS     = 4,                // system clocks in a bit at the slow clock: 4, or 8 above 14x
    parameter integer WFAST  = 0,                // 1: writes use the fast clock too
    parameter integer PWR    = 2 * MS,           // before the first clock
    parameter integer T_INIT = 1500 * MS,        // ACMD41 is given up: a card may take a second, and the limit
                                                 // has to be more than that (the SD specification, 4.2.3, 6.4.1.1)
    parameter integer T_RD   = 200 * MS,         // a block's start token does not come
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
    (* syn_useioff *) output reg sd_mosi,
    (* syn_useioff *) output reg sd_cs_n,
    input  wire        sd_miso,
    // debug channel: {the fast clock is in use, the card has switched to high speed, a transfer went wrong at the
    // fast clock, the card checks check sums; the fast clock's sampling point, or where the start-up stopped (5);
    // a read failed, a write failed, a time-out}
    output wire [11:0] dbg,
    // test bench only: [0] no shift for a byte-addressed card, [1] the two checksum bytes not skipped, [2] busy not
    // waited for, [3] no stop, [4] the status is not read after a write, [5] what it says is not looked at, [6] an
    // error is reported after every write, [7] (NS 8) every bit half as long, [8] the start-up at full speed,
    // [9] a block's check sum is not looked at, [10] the first right point of a row is taken, not its middle,
    // [11] no second try at the slow clock, [12] a sector is sent with $FFFF for its check sum, [13] a row of
    // two right points is enough
    input  wire [13:0] fault
);
    localparam integer NB = NS / 2;
    localparam integer PW = (NS > 4) ? 3 : 2;                  // bits of the phase in a bit
    localparam integer EW = (NS > 4) ? 4 : 3;                  // bits of a sampling point
    localparam [EW-1:0] ES = (NS > 4) ? 6 : 3;                 // the slow clock's point: about 18 ns after the falling edge
    localparam [EW-1:0] EF_MAX = NS + 2;                       // the last point tried for the fast clock
    localparam [2:0]    RN = (NS > 4) ? 5 : 3;                 // right points in a row that are wanted (about 12 ns)

    // ---- the program: a word, two clocks after its address
    (* ram_style = "block" *) reg [35:0] urom [0:511];
    reg  [35:0] uw1, uw;
    reg  [8:0]  upc = 9'd0;
    reg  [1:0]  uvs = 2'd0;              // uw is the word at upc when both are set
    reg         ug = 1'b0;               // the word's byte is on its way
    wire        uv     = uvs[1];
    wire [8:0]  u_tgt  = uw[8:0];
    wire [7:0]  u_imm  = uw[7:0];
    wire [5:0]  u_cond = uw[14:9];
    wire        u_inv  = uw[15];
    wire [2:0]  u_src  = uw[18:16];
    wire        u_rep  = uw[19];
    wire [5:0]  u_op   = uw[25:20];
    wire        u_cshi = uw[26], u_cslo = uw[27], u_tld = uw[28];
    wire [1:0]  u_tsel = uw[30:29];
    wire        u_cinc = uw[31], u_c7 = uw[32];
    // ---- the program (made by tools/ide/sdrom.py: do not edit) begin
    localparam integer UN = 379;                 // words in use
    integer ui;
    initial begin
        for (ui = 0; ui < 512; ui = ui + 1) urom[ui] = 36'h001108000;      // (not used: the start-up stops)
        urom[0] = 36'h000009E00; urom[1] = 36'h000208006; urom[2] = 36'h080019C02; urom[3] = 36'h004018000;
        urom[4] = 36'h008018000; urom[5] = 36'h100028040; urom[6] = 36'h000028000; urom[7] = 36'h000028000;
        urom[8] = 36'h000028000; urom[9] = 36'h000028000; urom[10] = 36'h000048000; urom[11] = 36'h002508000;
        urom[12] = 36'h08001180C; urom[13] = 36'h000000A10; urom[14] = 36'h00030A003; urom[15] = 36'h000108002;
        urom[16] = 36'h004018000; urom[17] = 36'h008018000; urom[18] = 36'h100028048; urom[19] = 36'h000028000;
        urom[20] = 36'h000028000; urom[21] = 36'h000028001; urom[22] = 36'h0000280AA; urom[23] = 36'h000048000;
        urom[24] = 36'h002508000; urom[25] = 36'h080011819; urom[26] = 36'h010000372; urom[27] = 36'h000400E20;
        urom[28] = 36'h000018000; urom[29] = 36'h000018000; urom[30] = 36'h000019373; urom[31] = 36'h000018D73;
        urom[32] = 36'h004018000; urom[33] = 36'h008018000; urom[34] = 36'h10002807B; urom[35] = 36'h000028000;
        urom[36] = 36'h000028000; urom[37] = 36'h000028000; urom[38] = 36'h000028001; urom[39] = 36'h000048000;
        urom[40] = 36'h002508000; urom[41] = 36'h080011829; urom[42] = 36'h000508000; urom[43] = 36'h004018000;
        urom[44] = 36'h008018000; urom[45] = 36'h100028077; urom[46] = 36'h000028000; urom[47] = 36'h000028000;
        urom[48] = 36'h000028000; urom[49] = 36'h000028000; urom[50] = 36'h000048000; urom[51] = 36'h002508000;
        urom[52] = 36'h080011834; urom[53] = 36'h000009174; urom[54] = 36'h004018000; urom[55] = 36'h008018000;
        urom[56] = 36'h100028069; urom[57] = 36'h000078000; urom[58] = 36'h000028000; urom[59] = 36'h000028000;
        urom[60] = 36'h000028000; urom[61] = 36'h000048000; urom[62] = 36'h002508000; urom[63] = 36'h08001183F;
        urom[64] = 36'h000000844; urom[65] = 36'h000008B75; urom[66] = 36'h000001F75; urom[67] = 36'h00000002B;
        urom[68] = 36'h004018000; urom[69] = 36'h008018000; urom[70] = 36'h10002807A; urom[71] = 36'h000028000;
        urom[72] = 36'h000028000; urom[73] = 36'h000028000; urom[74] = 36'h000028000; urom[75] = 36'h000048000;
        urom[76] = 36'h002508000; urom[77] = 36'h08001184D; urom[78] = 36'h000608854; urom[79] = 36'h000718000;
        urom[80] = 36'h000018000; urom[81] = 36'h000018000; urom[82] = 36'h000018000; urom[83] = 36'h00000225F;
        urom[84] = 36'h004018000; urom[85] = 36'h008018000; urom[86] = 36'h100028050; urom[87] = 36'h000028000;
        urom[88] = 36'h000028000; urom[89] = 36'h000028002; urom[90] = 36'h000028000; urom[91] = 36'h000048000;
        urom[92] = 36'h002508000; urom[93] = 36'h08001185D; urom[94] = 36'h000008976; urom[95] = 36'h004018000;
        urom[96] = 36'h008018000; urom[97] = 36'h100028049; urom[98] = 36'h000028000; urom[99] = 36'h000028000;
        urom[100] = 36'h000028000; urom[101] = 36'h000028000; urom[102] = 36'h000048000; urom[103] = 36'h002508000;
        urom[104] = 36'h080011868; urom[105] = 36'h030808008; urom[106] = 36'h000008977; urom[107] = 36'h002508000;
        urom[108] = 36'h080011A6C; urom[109] = 36'h00000066F; urom[110] = 36'h002000075; urom[111] = 36'h001C08000;
        urom[112] = 36'h000098000; urom[113] = 36'h000004674; urom[114] = 36'h000018000; urom[115] = 36'h001F10075;
        urom[116] = 36'h002108000; urom[117] = 36'h00090A578; urom[118] = 36'h000A0A779; urom[119] = 36'h00000287A;
        urom[120] = 36'h000002B7A; urom[121] = 36'h000B00077; urom[122] = 36'h000002D7A; urom[123] = 36'h004018000;
        urom[124] = 36'h008018000; urom[125] = 36'h100028046; urom[126] = 36'h000028080; urom[127] = 36'h0000280FF;
        urom[128] = 36'h0000280FF; urom[129] = 36'h0000280F1; urom[130] = 36'h000048000; urom[131] = 36'h002508000;
        urom[132] = 36'h080011884; urom[133] = 36'h030808001; urom[134] = 36'h00000889C; urom[135] = 36'h002508000;
        urom[136] = 36'h080011A88; urom[137] = 36'h00000068B; urom[138] = 36'h002000091; urom[139] = 36'h001C08000;
        urom[140] = 36'h000098000; urom[141] = 36'h000004690; urom[142] = 36'h000018000; urom[143] = 36'h001F10091;
        urom[144] = 36'h002108000; urom[145] = 36'h00000249C; urom[146] = 36'h000C08000; urom[147] = 36'h052308000;
        urom[148] = 36'h002508000; urom[149] = 36'h000018499; urom[150] = 36'h000001E9A; urom[151] = 36'h080009C95;
        urom[152] = 36'h00000009A; urom[153] = 36'h002509E95; urom[154] = 36'h004018000; urom[155] = 36'h002408000;
        urom[156] = 36'h000D08000; urom[157] = 36'h000E02EA9; urom[158] = 36'h004018000; urom[159] = 36'h008018000;
        urom[160] = 36'h100028049; urom[161] = 36'h000028000; urom[162] = 36'h000028000; urom[163] = 36'h000028000;
        urom[164] = 36'h000028000; urom[165] = 36'h000048000; urom[166] = 36'h002508000; urom[167] = 36'h0800118A7;
        urom[168] = 36'h0000000B3; urom[169] = 36'h004018000; urom[170] = 36'h008018000; urom[171] = 36'h10002804A;
        urom[172] = 36'h000028000; urom[173] = 36'h000028000; urom[174] = 36'h000028000; urom[175] = 36'h000028000;
        urom[176] = 36'h000048000; urom[177] = 36'h002508000; urom[178] = 36'h0800118B2; urom[179] = 36'h030808000;
        urom[180] = 36'h0000088C3; urom[181] = 36'h002508000; urom[182] = 36'h080011AB6; urom[183] = 36'h0000006B9;
        urom[184] = 36'h0020000BF; urom[185] = 36'h001C08000; urom[186] = 36'h000098000; urom[187] = 36'h0000046BE;
        urom[188] = 36'h000018000; urom[189] = 36'h001F100BF; urom[190] = 36'h002108000; urom[191] = 36'h00000A4C3;
        urom[192] = 36'h000F0B09D; urom[193] = 36'h00100B2CD; urom[194] = 36'h0012000CE; urom[195] = 36'h052308000;
        urom[196] = 36'h002508000; urom[197] = 36'h0000184C9; urom[198] = 36'h000001ECA; urom[199] = 36'h080009CC5;
        urom[200] = 36'h0000000CA; urom[201] = 36'h002509EC5; urom[202] = 36'h004018000; urom[203] = 36'h002408000;
        urom[204] = 36'h001108000; urom[205] = 36'h00130B49D; urom[206] = 36'h001408000; urom[207] = 36'h00000B6CF;
        urom[208] = 36'h001508000; urom[209] = 36'h000003904; urom[210] = 36'h000003B26; urom[211] = 36'h050003D03;
        urom[212] = 36'h000004B01; urom[213] = 36'h000003EDA; urom[214] = 36'h0000042DA; urom[215] = 36'h0000280FD;
        urom[216] = 36'h000018000; urom[217] = 36'h0000000E4; urom[218] = 36'h10002804C; urom[219] = 36'h000028000;
        urom[220] = 36'h000028000; urom[221] = 36'h000028000; urom[222] = 36'h000028000; urom[223] = 36'h000048000;
        urom[224] = 36'h000018000; urom[225] = 36'h002508000; urom[226] = 36'h0800118E2; urom[227] = 36'h000018000;
        urom[228] = 36'h0000108E6; urom[229] = 36'h0000000EA; urom[230] = 36'h000009EE4; urom[231] = 36'h00000C0FF;
        urom[232] = 36'h001708004; urom[233] = 36'h0000000FF; urom[234] = 36'h00000C0FF; urom[235] = 36'h000004CFF;
        urom[236] = 36'h004018000; urom[237] = 36'h008018000; urom[238] = 36'h10002804D; urom[239] = 36'h000028000;
        urom[240] = 36'h000028000; urom[241] = 36'h000028000; urom[242] = 36'h000028000; urom[243] = 36'h000048000;
        urom[244] = 36'h002508000; urom[245] = 36'h0800118F5; urom[246] = 36'h0000050FC; urom[247] = 36'h000004EFA;
        urom[248] = 36'h0000002FE; urom[249] = 36'h0000088FC; urom[250] = 36'h000014EFF; urom[251] = 36'h0000008FF;
        urom[252] = 36'h001708042; urom[253] = 36'h0000000FF; urom[254] = 36'h001708044; urom[255] = 36'h004018000;
        urom[256] = 36'h0019000CF; urom[257] = 36'h004008000; urom[258] = 36'h0019000CF; urom[259] = 36'h0016000CF;
        urom[260] = 36'h030808006; urom[261] = 36'h00000BD17; urom[262] = 36'h001A08000; urom[263] = 36'h004018000;
        urom[264] = 36'h008018000; urom[265] = 36'h100028052; urom[266] = 36'h000038000; urom[267] = 36'h000038001;
        urom[268] = 36'h000038002; urom[269] = 36'h000038003; urom[270] = 36'h000048000; urom[271] = 36'h002508000;
        urom[272] = 36'h080011910; urom[273] = 36'h000000916; urom[274] = 36'h000004550; urom[275] = 36'h004008000;
        urom[276] = 36'h001708011; urom[277] = 36'h0000000CF; urom[278] = 36'h001808001; urom[279] = 36'h002508000;
        urom[280] = 36'h080011B18; urom[281] = 36'h00000071B; urom[282] = 36'h002000121; urom[283] = 36'h001C08000;
        urom[284] = 36'h000098000; urom[285] = 36'h000004720; urom[286] = 36'h000018000; urom[287] = 36'h001F10121;
        urom[288] = 36'h002108000; urom[289] = 36'h00000A523; urom[290] = 36'h0016000CF; urom[291] = 36'h000004550;
        urom[292] = 36'h001708018; urom[293] = 36'h0000000CF; urom[294] = 36'h05000BD39; urom[295] = 36'h001B08000;
        urom[296] = 36'h004018000; urom[297] = 36'h008018000; urom[298] = 36'h100028059; urom[299] = 36'h000038000;
        urom[300] = 36'h000038001; urom[301] = 36'h000038002; urom[302] = 36'h000038003; urom[303] = 36'h000048000;
        urom[304] = 36'h002508000; urom[305] = 36'h080011931; urom[306] = 36'h000000937; urom[307] = 36'h000004550;
        urom[308] = 36'h004008000; urom[309] = 36'h001708012; urom[310] = 36'h0000000CF; urom[311] = 36'h001808002;
        urom[312] = 36'h000018000; urom[313] = 36'h0000280FC; urom[314] = 36'h001C08001; urom[315] = 36'h0000D8000;
        urom[316] = 36'h001D08000; urom[317] = 36'h000068000; urom[318] = 36'h001E08000; urom[319] = 36'h000068000;
        urom[320] = 36'h000208007; urom[321] = 36'h000011546; urom[322] = 36'h080009D41; urom[323] = 36'h000004550;
        urom[324] = 36'h001708024; urom[325] = 36'h000000149; urom[326] = 36'h000001749; urom[327] = 36'h000004550;
        urom[328] = 36'h001708022; urom[329] = 36'h00001494F; urom[330] = 36'h00000894F; urom[331] = 36'h000009F49;
        urom[332] = 36'h000004550; urom[333] = 36'h001708034; urom[334] = 36'h0000000CF; urom[335] = 36'h0016000CF;
        urom[336] = 36'h002208000; urom[337] = 36'h052308000; urom[338] = 36'h000003F61; urom[339] = 36'h000003D6A;
        urom[340] = 36'h002508000; urom[341] = 36'h000018559; urom[342] = 36'h000001F5A; urom[343] = 36'h080009D55;
        urom[344] = 36'h00000015A; urom[345] = 36'h002509F55; urom[346] = 36'h0000280FD; urom[347] = 36'h002508000;
        urom[348] = 36'h000018560; urom[349] = 36'h000001F61; urom[350] = 36'h080009D5C; urom[351] = 36'h000000161;
        urom[352] = 36'h002509F5C; urom[353] = 36'h10002804C; urom[354] = 36'h000028000; urom[355] = 36'h000028000;
        urom[356] = 36'h000028000; urom[357] = 36'h000028000; urom[358] = 36'h000048000; urom[359] = 36'h000018000;
        urom[360] = 36'h002508000; urom[361] = 36'h080011969; urom[362] = 36'h002508000; urom[363] = 36'h00001856F;
        urom[364] = 36'h000001F70; urom[365] = 36'h080009D6B; urom[366] = 36'h000000170; urom[367] = 36'h002509F6B;
        urom[368] = 36'h004018000; urom[369] = 36'h0024000CF; urom[370] = 36'h000108003; urom[371] = 36'h000108004;
        urom[372] = 36'h000108005; urom[373] = 36'h000108006; urom[374] = 36'h000108009; urom[375] = 36'h00010800A;
        urom[376] = 36'h00010800B; urom[377] = 36'h00010800C; urom[378] = 36'h00010800D;
    end
    // ---- the program end
    always @(posedge clk) begin uw1 <= urom[upc]; uw <= uw1; end
    localparam [2:0] SRC_FF = 3'd1, SRC_IMM = 3'd2, SRC_LBA = 3'd3, SRC_CRC7 = 3'd4, SRC_DATA = 3'd5, SRC_CRC16 = 3'd6, SRC_HCS = 3'd7;
    localparam [5:0] O_DEAD = 6'd1, O_CNTLD = 6'd2, O_TRIESINC = 6'd3, O_V2SET = 6'd4, O_CRCONSET = 6'd5, O_CCS0 = 6'd6, O_CCSRX = 6'd7,
                     O_BLK = 6'd8, O_CAP0 = 6'd9, O_SIZE1 = 6'd10, O_SHL = 6'd11, O_HS0 = 6'd12, O_SRCHINIT = 6'd13, O_FAST1 = 6'd14,
                     O_KQINC = 6'd15, O_RLINC = 6'd16, O_RL0 = 6'd17, O_FOUND = 6'd18, O_ENEXT = 6'd19, O_STARTED = 6'd20,
                     O_ACCEPT = 6'd21, O_ACK = 6'd22, O_ERR = 6'd23, O_SESS = 6'd24, O_CLOSED = 6'd25, O_FASTR = 6'd26, O_FASTW = 6'd27,
                     O_CRCSTART = 6'd28, O_CEN0 = 6'd29, O_CRCSH = 6'd30, O_BOKSET = 6'd31, O_BOK0 = 6'd32, O_BOK1 = 6'd33,
                     O_AGAIN = 6'd34, O_RECOV = 6'd35, O_REND = 6'd36, O_CNT0 = 6'd37;

    reg  [4:0]  stop_at = 5'd0;
    reg         slowc = 1'b1;            // the start-up rate: a tick every 64 clocks
    reg         fast = 1'b0;             // a bit of NS / 2 ticks
    reg  [11:0] pre = 12'd0;             // a tick of the start-up rate every 64 clocks; a unit of the time-outs every 4,096
    reg  [PW-1:0] ph = {PW{1'b0}};       // the tick in the bit
    reg  [2:0]  bn = 3'd0, rn = 3'd0;    // the bit that is sent; the bit that is taken
    reg         ta = 1'b0;               // a byte is being sent
    reg         ba = 1'b0;               // a byte is moving: sent, and not all of it taken yet
    reg         r8 = 1'b0;               // all of it has been taken (and its last bit is still being sent)
    reg  [6:0]  txs = 7'h7F;             // the bits that are still to be sent, after the one at the pin
    // the three pins' flip-flops are at the pads and may drive nothing else: what the logic needs to know of them
    // is kept in copies, inverted so that the two are not made one
    reg         tx7n = 1'b0;             // the bit at the pin
    reg         ckn = 1'b1;              // the card's clock
    reg         csx = 1'b0;              // the card is selected
    reg  [7:0]  rxs = 8'hFF;
    reg  [NS-1:0] dl = {NS{1'b0}};       // the bits that wait to be taken: dl[k], k + 1 ticks after the bit's first
    reg  [7:0]  brd_q;                   // the ring's byte, registered: the block RAM's output is slow
    localparam integer U_PWR = (PWR + 4095) / 4096 + 1, U_INIT = (T_INIT + 4095) / 4096 + 1, U_RD = (T_RD + 4095) / 4096 + 1, U_WR = (T_WR + 4095) / 4096 + 1;
    reg  [15:0] tmo = U_PWR[15:0];       // counts down to zero, in units of 4,096 clocks
    reg  [1:0]  tries = 2'd0;
    reg  [3:0]  cnt = 4'd0;
    reg  [9:0]  bi = 10'd0;              // byte in the block
    reg         bt = 1'b0;               // a byte of a block was taken (one clock)
    reg         bsec = 1'b0;             // the block is a sector for the ring
    reg  [1:0]  blen = 2'd0;             // its length: 0 16 bytes, 1 64, 2 512
    reg         bok = 1'b0, bto = 1'b0;  // the block came and its check sum was right; it did not come
    reg         cap = 1'b0;              // the CSD register's bytes are kept
    reg         v2 = 1'b0, ccs = 1'b0, wfail = 1'b0;
    reg  [1:0]  csdv;
    reg  [47:0] csd;                     // bytes 5 to 10 of the CSD register
    reg  [3:0]  sh;
    reg  [2:0]  slot_q;
    reg         f_rd = 1'b0, f_wr = 1'b0, f_to = 1'b0;
    reg  [15:0] crc = 16'd0;             // CRC-16 of a block's bits
    reg         cen = 1'b0, cwr = 1'b0;  // it runs; over the bits that are sent
    reg  [6:0]  c7 = 7'd0;               // CRC-7 of a command's bits
    reg         crcon = 1'b0;            // the card took CMD59
    reg         hs = 1'b0;               // the card says it has switched to high speed
    reg         fast_ok = 1'b0;          // the search found a point for the fast clock
    reg         fb = 1'b0;               // a transfer went wrong at the fast clock
    // the search
    reg         srch = 1'b0;
    reg  [EW-1:0] ef = {EW{1'b0}}, e_try = {EW{1'b0}};
    reg  [2:0]  rl = 3'd0;               // right points in a row so far
    reg  [3:0]  kq = 4'd0;
    initial begin starting = 1'b1; present = 1'b0; sectors = 32'd0; ack = 1'b0; err = 1'b0; sess = 2'd0;
                  sd_clk = 1'b0; sd_mosi = 1'b1; sd_cs_n = 1'b1; end

    // the pin, taken at both edges
    wire        q0, q1;
    IDDRX1F u_in (.D(sd_miso), .SCLK(clk), .RST(1'b0), .Q0(q0), .Q1(q1));

    wire        tick = !slowc || pre[5:0] == 6'd0 || fault[8];
    wire [PW-1:0] n1, nh;                // a bit's last tick; the tick before the clock rises
    generate if (NS > 4) begin : g_n8
        assign n1 = fault[7] ? (fast ? NB / 2 - 1 : NB - 1) : (fast ? NB - 1 : NS - 1);
        assign nh = fault[7] ? (fast ? NB / 4 - 1 : NB / 2 - 1) : (fast ? NB / 2 - 1 : NS / 2 - 1);
    end else begin : g_n4
        assign n1 = fast ? NB - 1 : NS - 1;
        assign nh = fast ? NB / 2 - 1 : NS / 2 - 1;
    end endgenerate
    wire        b0   = ta && tick && ph == {PW{1'b0}};                // a bit's first tick
    wire [EW-1:0] e_cur = !fast ? ES : srch ? e_try : ef;
    wire [EW-2:0] tap = slowc ? NS - 2 : e_cur[EW-1:1];
    wire        smp  = (!slowc && e_cur[0]) ? q1 : q0;
    wire        take = tick && dl[tap];
    wire [NS-1:0] tmask = {{(NS-1){1'b0}}, 1'b1} << tap;
    wire        t8   = take && rn == 3'd7;                           // the byte's last bit is taken
    wire        tend = ta && tick && ph == n1 && bn == 3'd7;         // the byte's last bit has been sent
    wire [7:0]  rx   = r8 ? rxs : {rxs[6:0], smp};
    wire        bend = ba && (t8 || r8) && (!ta || tend);            // the byte is over: rx is what came
    wire [15:0] crc_nx = {crc[14:0], 1'b0} ^ ({16{crc[15] ^ (cwr ? !tx7n : smp)}} & 16'h1021);
    wire [15:0] crc_f  = r8 ? crc : crc_nx;                          // with the block's last bit
    wire [6:0]  c7_nx  = {c7[5:0], 1'b0} ^ ({7{c7[6] ^ !tx7n}} & 7'h09);
    wire [31:0] arg  = (ccs || fault[0]) ? lba : {lba[22:0], 9'd0};
    wire [3:0]  bl_  = csd[43:40];                                   // CSD version 1: the block length,
    wire [12:0] cs1  = {1'b0, csd[33:32], csd[31:24], csd[23:22]} + 13'd1;       // ... the size,
    wire [2:0]  mu   = {csd[9:8], csd[7]};                           // ... and its multiplier
    wire [22:0] cs2  = {1'b0, csd[29:24], csd[23:16], csd[15:8]} + 23'd1;        // version 2: the size in 512 KB
    wire        last = bi[3:0] == 4'd15 && (blen == 2'd0 || (bi[5:4] == 2'd3 && (blen == 2'd1 || bi[8:6] == 3'd7)));
    wire        wfst = WFAST != 0;
    wire        sz1  = csdv == 2'd0 && bl_ >= 4'd9;
    wire [7:0]  crc_o = fault[12] ? 8'hFF : crc[15:8];

    // ---- a word of the program
    wire        u_send = u_src != 3'd0;
    wire        u_go   = uv && !ug;                                   // its first clock
    wire        u_bend = uv && ug && bend;                            // its byte is over
    wire        u_more = u_bend && u_rep && !(u_src == SRC_DATA ? bi == 10'd512 : last);    // the block's next byte
    wire        u_fin  = uv && (u_send ? (u_bend && !u_more) : 1'b1); // the word is over
    wire        u_snd  = (u_go && u_send) || u_more;                  // a byte begins
    reg  [7:0]  tb;                                                   // the byte
    always @(*) begin
        case (u_src)
        SRC_IMM:   tb = u_imm;
        SRC_LBA:   tb = u_imm[1:0] == 2'd0 ? arg[31:24] : u_imm[1:0] == 2'd1 ? arg[23:16] : u_imm[1:0] == 2'd2 ? arg[15:8] : arg[7:0];
        SRC_CRC7:  tb = {c7, 1'b1};
        SRC_DATA:  tb = brd_q;
        SRC_CRC16: tb = crc_o;
        SRC_HCS:   tb = {1'b0, v2, 6'd0};
        default:   tb = 8'hFF;
        endcase
    end
    reg         ucv;                                                  // the word's condition
    always @(*) begin
        case (u_cond)
        6'd0:  ucv = 1'b1;
        6'd1:  ucv = rx[7];
        6'd2:  ucv = rx == 8'hFF;
        6'd3:  ucv = rx == 8'hFE;
        6'd4:  ucv = rx == 8'h00;
        6'd5:  ucv = rx == 8'h01;
        6'd6:  ucv = rx == 8'hAA;
        6'd7:  ucv = rx[2];
        6'd8:  ucv = rx[7:1] == 7'd0;
        6'd9:  ucv = rx[3:0] == 4'h1;
        6'd10: ucv = !rx[4] && rx[0];
        6'd11: ucv = rx[3:1] == 3'b010;
        6'd12: ucv = rx[7] && cnt != 4'd15;                           // no answer yet, and fewer than 16 bytes
        6'd13: ucv = rx == 8'hFF && tmo != 16'd0 && !(srch && cnt == 4'd15);      // no block yet
        6'd14: ucv = cnt == 4'd15;
        6'd15: ucv = tmo == 16'd0;
        6'd16: ucv = tries == 2'd2;
        6'd17: ucv = ccs;
        6'd18: ucv = bok;
        6'd19: ucv = sz1 || csdv == 2'd1;
        6'd20: ucv = sh == 4'd0;
        6'd21: ucv = sectors[31];
        6'd22: ucv = sectors == 32'd0;
        6'd23: ucv = kq[0];
        6'd24: ucv = kq == 4'd15;
        6'd25: ucv = rl == RN - 3'd1 || (fault[13] && rl == RN - 3'd2);
        6'd26: ucv = e_try == EF_MAX;
        6'd27: ucv = req && !ack;
        6'd28: ucv = kind == 2'd0;
        6'd29: ucv = kind == 2'd1;
        6'd30: ucv = sess == 2'd0;
        6'd31: ucv = sess == 2'd1;
        6'd32: ucv = sess == 2'd2;
        6'd33: ucv = wfail;
        6'd34: ucv = fast && !fault[11];
        6'd35: ucv = fault[1];
        6'd36: ucv = fault[2];
        6'd37: ucv = fault[3];
        6'd38: ucv = fault[4];
        6'd39: ucv = fault[5];
        6'd40: ucv = fault[6];
        default: ucv = 1'b0;
        endcase
    end
    wire        stopped = !present && !starting;
    wire        ck   = !ckn;
    wire        ck_nx = (ta && tick) ? (ph == n1 ? 1'b0 : ph == nh ? 1'b1 : ck) : ck;
    wire        cs_nx = (u_fin && u_op == O_DEAD) || (u_go && u_cshi) ? 1'b1 : (u_go && u_cslo) ? 1'b0 : !csx;
    assign bw    = bt && bsec;
    assign baddr = {slot_q, bi[8:0]};
    assign dbg   = {fast_ok, hs, fb, crcon, (present || starting) ? {{(5-EW){1'b0}}, ef} : stop_at, f_rd, f_wr, f_to};

    always @(posedge clk) begin
        brd_q <= brd;
        pre <= pre + 12'd1;
        ack <= 1'b0; bt <= 1'b0;
        if (pre == 12'd0 && tmo != 16'd0) tmo <= tmo - 16'd1;
        // ---- a bit: N ticks, the clock high in the second half; the data out changes as the clock falls
        sd_clk <= ck_nx; ckn <= !ck_nx;
        sd_cs_n <= cs_nx; csx <= !cs_nx;
        sd_mosi <= !tx7n;
        if (tick) dl <= {dl[NS-2:0] & ~tmask[NS-2:0], ta && ph == {PW{1'b0}}};         // (a marker ends where it is taken)
        if (ta && tick) begin
            ph <= ph + {{(PW-1){1'b0}}, 1'b1};
            if (ph == n1) begin
                ph <= {PW{1'b0}}; bn <= bn + 3'd1;
                txs <= {txs[5:0], 1'b1}; tx7n <= !txs[6]; sd_mosi <= txs[6];
                if (bn == 3'd7) ta <= 1'b0;
            end
        end
        if (take) begin rxs <= {rxs[6:0], smp}; rn <= rn + 3'd1; end
        if (t8) r8 <= 1'b1;
        if (cen && (cwr ? b0 : take)) crc <= crc_nx;
        if (b0) c7 <= c7_nx;
        if (bt) bi <= bi + 10'd1;                                    // (after the byte is in the ring)
        if (bend) ba <= 1'b0;

        // ---- the word
        if (u_go) begin
            ug <= u_send;
            if (u_tld) tmo <= u_tsel == 2'd0 ? U_INIT[15:0] : u_tsel == 2'd1 ? U_RD[15:0] : U_WR[15:0];
            if (u_c7) c7 <= 7'd0;
        end
        if (u_snd) begin                 // a byte: its first bit at the pin in the next clock, the card's clock low
            txs <= tb[6:0]; tx7n <= !tb[7]; sd_mosi <= tb[7]; ta <= 1'b1; ba <= 1'b1; r8 <= 1'b0; ph <= {PW{1'b0}};
            if (u_src == SRC_DATA) bi <= bi + 10'd1;
        end
        if (u_bend && u_rep && u_src == SRC_FF) begin                 // a byte of a block from the card
            bt <= 1'b1; bwd <= rx;
            if (cap && bi[3:0] == 4'd0) csdv <= rx[7:6];
            if (cap && bi[3:0] >= 4'd5 && bi[3:0] <= 4'd10) csd <= {csd[39:0], rx};
            if (blen == 2'd1 && bi[6:0] == 7'd16) hs <= rx[3:0] == 4'h1;
        end
        if (u_fin) begin
            ug <= 1'b0; uvs <= 2'd0;
            upc <= (ucv ^ u_inv) ? u_tgt : upc + 9'd1;
            if (u_cinc) cnt <= cnt + 4'd1;
            case (u_op)
            O_DEAD:     begin present <= 1'b0; starting <= 1'b0; srch <= 1'b0; stop_at <= u_imm[4:0]; end
            O_CNTLD:    cnt <= u_imm[3:0];
            O_CNT0:     cnt <= 4'd0;
            O_TRIESINC: tries <= tries + 2'd1;
            O_V2SET:    v2 <= !rx[2];
            O_CRCONSET: crcon <= rx[7:1] == 7'd0;
            O_CCS0:     ccs <= 1'b0;
            O_CCSRX:    ccs <= rx[6] && v2;
            O_BLK:      begin bi <= 10'd0; blen <= u_imm[1:0]; bsec <= u_imm[2]; cap <= u_imm[3]; end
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
            O_ACCEPT:   begin err <= 1'b0; bi <= 10'd0; slot_q <= slot; end
            O_ACK:      ack <= 1'b1;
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
            O_CLOSED:   begin sess <= 2'd0; wfail <= 1'b0; ack <= 1'b1; end
            O_FASTR:    fast <= fast_ok;
            O_FASTW:    fast <= fast_ok && wfst && crcon;
            O_CRCSTART: begin crc <= 16'd0; cen <= 1'b1; cwr <= u_imm[0]; end
            O_CEN0:     cen <= 1'b0;
            O_CRCSH:    crc <= {crc[7:0], 8'd0};
            O_BOKSET:   begin cen <= 1'b0; bok <= crc_f == 16'd0 || fault[9]; bto <= 1'b0; end
            O_BOK0:     begin bok <= 1'b0; bto <= rx == 8'hFF; end
            O_BOK1:     begin cen <= 1'b0; bok <= 1'b1; end
            O_AGAIN:    begin fast_ok <= 1'b0; fb <= 1'b1; end
            O_RECOV:    begin slowc <= 1'b1; fast <= 1'b0; cen <= 1'b0; end
            O_REND:     begin sess <= 2'd0; wfail <= 1'b0; slowc <= 1'b0; end
            default: ;
            endcase
        end else if (!stopped) uvs <= {uvs[0], 1'b1};
    end

    wire _unused = &{1'b0, csd[47:44], csd[39:34], csd[6:0], rxs[7], bn, uw[35:33], 1'b0};
endmodule
`default_nettype wire
