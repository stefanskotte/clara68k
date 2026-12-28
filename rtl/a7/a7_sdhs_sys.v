// a7_sdhs_sys: the small system of bench test 0f (docs/SDHS_TEST.md; docs/PLAN.md, "A7, step by step").  It
// is a7_bench.v, the system of the bench tests 0c to 0e, with the SPI master of this test in the place of
// theirs (a7_sdhs_spi.v: six sampling phases, a guard that lets no writing command through) and the two
// phase clocks that master needs.  The core, unchanged, a block RAM of 32 KB (16 KB before revision 3) with a test program in C
// (fw/a7b/a7_0f_sdhs.c), a serial transmitter, a clock counter, three LEDs.
// A throw-away test part: nothing of it is the adapter's.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md).
//
// Map for the core:
//   $00000000-$00007FFF  the block RAM; writes only to $6000-$7FFF, so the
//                        program cannot overwrite itself
//   $00F00000-$00F0003F  registers (below); written as long words, read in any size
//   everything else: bus error.
//
//   $F00000 w  a character for the serial port     r  bit 0: the port is busy
//   $F00004 w  bit 0 green, bit 1 red, bit 2 blue
//   $F00008 r  clocks since the start, 32 bits
//   $F0000C r  the parameter CFG (the bench makes the test shorter with it)
//   $F00010 r  the parameter CLK_HZ
//   $F00020-$F0003F  the SPI master's registers 0 to 7
//
// LEDs: as the program sets them; red also when the core has halted or the
// SPI master's guard has refused something.
`default_nettype none
module a7_sdhs_sys #(
    parameter         FW        = "fw/a7_0f_sdhs.hex",
    parameter integer SPI_FAULT = 0,
    parameter integer BAUD      = 738,           // 85.00 MHz / 115,200
    parameter [31:0]  CFG       = 32'd0,
    parameter [31:0]  CLK_HZ    = 32'd85000000,
    parameter integer RST_BIT   = 17             // the core's reset: 2^17 clocks, 1.5 ms
) (
    input  wire clk, ckb, ckc,           // the system clock, and the same 63 and 117 degrees later
    output wire spi_sck, spi_mosi, spi_cs_n,
    input  wire spi_miso, spi_sck_pin,
    output wire led_r, led_g, led_b,
    output wire uart_tx
);
    reg [RST_BIT:0] rcnt = 0;
    reg             rst  = 1'b1;
    always @(posedge clk) begin
        if (!rcnt[RST_BIT]) rcnt <= rcnt + 1'b1;
        rst <= !rcnt[RST_BIT];
    end

    // ----------------------------------------------------------------- core
    wire        i_req, i_super, d_req, d_we, d_rmw, dbg_insn, reset_out, halted;
    wire        cache_en, cache_frz, cache_clr, cache_clre;
    wire [31:0] cache_caar, d_addr, d_wdata, dbg_pc;
    wire [31:2] i_addr;
    wire [1:0]  d_size;
    wire [2:0]  d_fc;
    reg         f_ack = 1'b0, f_err = 1'b0, d_done = 1'b0, d_err = 1'b0;
    reg  [31:0] fq, d_rdata;
    (* keep_hierarchy *) cr68020 core (
        .clk(clk), .rst(rst),
        .i_req(i_req), .i_addr(i_addr), .i_super(i_super), .i_ack(f_ack), .i_rdata(fq), .i_berr(f_err),
        .d_req(d_req), .d_we(d_we), .d_addr(d_addr), .d_size(d_size), .d_wdata(d_wdata), .d_fc(d_fc),
        .d_rmw(d_rmw), .d_ack(d_done && !d_err), .d_rdata(d_rdata), .d_berr(d_done && d_err), .d_avec(1'b0),
        .ipl(3'd0), .reset_out(reset_out), .halted(halted), .dbg_insn(dbg_insn), .dbg_pc(dbg_pc),
        .cache_en(cache_en), .cache_frz(cache_frz), .cache_clr(cache_clr), .cache_clre(cache_clre),
        .cache_caar(cache_caar));

    // ------------------------------------- the block RAM and the registers
    (* ram_style = "block" *) reg [31:0] mem [0:8191];      // 32 KB since revision 3 of the test (session H3): the program had outgrown 16 KB
    initial $readmemh(FW, mem);
    // An access of 1 to 4 bytes at any address is done as two long words of the RAM, at d_addr and
    // behind it.  Clock (ac) 0, 1: the two reads; 3, 4: the two writes; 5: the answer.
    reg  [2:0]  ac = 3'd0;
    reg  [31:0] mq, r0, r1;              // the RAM's output, and the two long words
    reg  [63:0] rs, ws;                  // read data, its first byte on top; write data in its place
    reg  [7:0]  wbe;                     // the bytes to write
    reg  [12:0] ma;
    wire        is_cpu = d_fc == 3'b111 && !d_we && d_addr[31:4] == 28'hFFFFFFF;
    wire        is_mem = !is_cpu && d_addr[31:15] == 17'd0;
    // (a register is written as a long word; it may be read in parts, because the compiler tests a bit of a
    // register with a byte read)
    reg  [31:0] io_r;
    wire        is_reg = !is_cpu && d_addr[31:6] == 26'h003C000;
    wire        is_io  = is_reg && (d_we ? d_size == 2'd2 && d_addr[1:0] == 2'd0 :
                                    {1'b0, d_addr[1:0]} + (d_size == 2'd2 ? 3'd4 : d_size == 2'd3 ? 3'd3 : {1'b0, d_size} + 3'd1) <= 3'd4);
    wire [31:0] io_s   = io_r << {d_addr[1:0], 3'b000};
    wire [63:0] wl   = {d_size == 2'd2 ? d_wdata : d_size == 2'd3 ? {d_wdata[23:0], 8'd0} :
                        d_size == 2'd1 ? {d_wdata[15:0], 16'd0} : {d_wdata[7:0], 24'd0}, 32'd0};
    wire [7:0]  bl   = d_size == 2'd2 ? 8'hF0 : d_size == 2'd3 ? 8'hE0 : d_size == 2'd1 ? 8'hC0 : 8'h80;
    wire [31:0] mw   = ac == 3'd3 ? ws[63:32] : ws[31:0];
    reg  [3:0]  mwe  = 4'd0;             // set in the clock before the write
    reg         msel = 1'b0;             // the second long word
    integer     b;
    always @(posedge clk) begin
        msel <= (d_req && !d_done && ac == 3'd0) || ac == 3'd3;
        ws   <= wl >> {d_addr[1:0], 3'b000};
        wbe  <= bl >> d_addr[1:0];
        mwe  <= !(d_req && d_we && is_mem) ? 4'd0 : ac == 3'd2 ? wbe[7:4] : ac == 3'd3 ? wbe[3:0] : 4'd0;
        if (ac == 3'd1) r0 <= mq;
        if (ac == 3'd2) r1 <= mq;
        rs   <= {r0, r1} << {d_addr[1:0], 3'b000};
    end
    always @* ma = d_addr[14:2] + {12'd0, msel};
    always @(posedge clk) begin
        for (b = 0; b < 4; b = b + 1) if (mwe[b] && ma[12:11] == 2'b11) mem[ma][8*b +: 8] <= mw[8*b +: 8];
        mq <= mem[ma];
    end
    // fetches: the RAM's second port, 2 clocks
    always @(posedge clk) begin
        fq    <= mem[i_addr[14:2]];
        f_ack <= i_req && !f_ack && !rst;
        f_err <= i_addr[31:15] != 17'd0;
    end

    reg  [2:0]  led = 3'b000;
    reg  [31:0] clocks = 32'd0;
    wire        tx_busy, spi_blocked;
    wire [31:0] spi_q;
    wire        io_go = d_req && !d_done && ac == 3'd5 && is_io;
    wire        io_wr = io_go && d_we;
    a7_uart_tx #(.DIV(BAUD)) u_tx (.clk(clk), .start(io_wr && d_addr[5:2] == 4'd0), .data(d_wdata[7:0]), .busy(tx_busy), .tx(uart_tx));
    a7_sdhs_spi #(.FAULT(SPI_FAULT)) u_spi (
        .clk(clk), .ckb(ckb), .ckc(ckc), .rst(rst), .wr(io_wr && d_addr[5]), .ra(d_addr[4:2]), .wd(d_wdata), .rd(spi_q),
        .sck(spi_sck), .mosi(spi_mosi), .cs_n(spi_cs_n), .miso(spi_miso), .sck_pin(spi_sck_pin), .blocked(spi_blocked));
    wire [31:0] io_q = d_addr[5] ? spi_q : d_addr[4:2] == 3'd0 ? {31'd0, tx_busy} : d_addr[4:2] == 3'd2 ? clocks :
                       d_addr[4:2] == 3'd3 ? CFG : d_addr[4:2] == 3'd4 ? CLK_HZ : 32'd0;
    always @(posedge clk) begin
        d_done <= 1'b0; d_err <= 1'b0;
        clocks <= clocks + 32'd1;
        io_r   <= io_q;
        if (!d_req || d_done) ac <= 3'd0;
        else begin
            ac <= ac + 3'd1;
            if (ac == 3'd5) begin
                d_done  <= 1'b1;
                d_err   <= !(is_mem || is_io);
                d_rdata <= is_io ? (d_size == 2'd2 ? io_s : d_size == 2'd3 ? {8'd0, io_s[31:8]} :
                                    d_size == 2'd1 ? {16'd0, io_s[31:16]} : {24'd0, io_s[31:24]}) :
                           d_size == 2'd2 ? rs[63:32] : d_size == 2'd3 ? {8'd0, rs[63:40]} :
                           d_size == 2'd1 ? {16'd0, rs[63:48]} : {24'd0, rs[63:56]};
            end
        end
        if (io_wr && d_addr[5:2] == 4'd1) led <= d_wdata[2:0];
    end
    assign led_g = led[0];
    assign led_r = led[1] | halted | spi_blocked;
    assign led_b = led[2];

    wire _unused = &{1'b0, cache_en, cache_frz, cache_clr, cache_clre, cache_caar, dbg_insn, dbg_pc, reset_out,
                     i_super, d_rmw, 1'b0};
endmodule
`default_nettype wire
