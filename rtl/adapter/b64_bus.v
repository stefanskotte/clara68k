// b64_bus: the master of the Amiga's 68000 bus.
//
// Written from scratch for this project (clean-room rule in CLAUDE.md), from
// docs/ADAPTER_SPEC.md section 4 (which is written from the MC68000 User's
// Manual).  jbilander's measured facts used here (docs/THIRD_PARTY.md): VMA is
// asserted at E clock 1 and held half a clock of 7M past E's fall; where
// DTACK is looked at is a parameter.
//
// One request is one access of the core: 1 to 4 bytes at any address.  It
// becomes one to three 68000 cycles (section 4.6):
//   - an even address with two or more bytes left: a word cycle;
//   - otherwise a byte cycle (UDS for an even address, LDS for an odd one).
// The cycles of one access follow each other without a gap.
//
// The machine moves only at the two edges of 7M: tick_r (grid step 0, 7M
// rises) and tick_f (grid step 6, 7M falls).  Its states are the 68000's:
//
//   step 0  S0  function code; R/W high; the data pins stop driving
//   step 6  S1  address
//   step 0  S2  AS low; read: UDS/LDS low; write: R/W low
//   step 6  S3  write: data
//   step 0  S4  write: UDS/LDS low
//   step 6  S5  if DTACK or BERR was captured: go on.  If VPA: the E-clock
//               cycle.  If none: stay in S4 for one more clock of 7M.
//   step 0  S6
//   step 6  S7  AS, UDS, LDS high.  The pins' flip-flops take the read data at this edge.
//   step 0      R/W high, the data pins stop driving; the next cycle's S0
//
// E-clock cycle (VPA): VMA goes low at the falling edge of 7M that starts E
// clock 1.  At the falling edge where E falls the cycle ends as in S7; VMA
// goes high half a clock later, with R/W.
//
// DTACK, VPA and BERR pass two flip-flops and are captured DTACK_LAT - 2
// clocks before step 6: the pin is looked at DTACK_LAT system clocks before
// the edge that ends S4.
//
// Interrupts (session A3, specification section 6):
//  - The three IPL lines pass two flip-flops and are looked at once per clock
//    of 7M.  A level goes to the core only when two looks in a row agree,
//    because the lines do not change at the same instant.
//  - `iack`: the access is the interrupt acknowledge.  It is a read cycle
//    with function code 7 and the address the core gives ($FFFFF1 + 2 x
//    level: the level on A3-A1, all other lines high).  Both data strobes are
//    asserted, as a 68000 does it; the vector number is the byte on D7-D0.
//    `avec` with `done` says the cycle was answered with VPA (autovector);
//    it then ran in step with E, with VMA, like every VPA cycle.
//  - Settling: after an access marked `stl` (b64_ports.v: a write to the
//    custom chips' interrupt registers, any CIA access), `done` waits
//    IPL_SETTLE more clocks of 7M.  Such an access can take an interrupt
//    request away; a 68000 is slow enough that the IPL lines have followed
//    before it looks at them again, and this core is not.  With the wait, the
//    level this module shows when the access ends is the level after the
//    access.  (b64_top.v hides the level from the core during the access.)
//
// Bus arbitration (session A3, specification section 5).  BR and BGACK pass
// two flip-flops and are looked at once per clock of 7M, at grid step 0:
//  - BR low while this module owns the bus and no cycle runs: BG goes low,
//    and in the same clock `own` falls: the top level stops driving every
//    bus pin and turns the switches off.  The bus is given away between
//    accesses and between the cycles of one access, but not while `lock` is
//    high (the core's d_rmw: between the read and the write of TAS and CAS).
//  - BG goes high when BGACK is seen low, or when BR has gone high without it.
//  - When BGACK is high again: BR low gives BG again; otherwise, after one
//    more clock in which both are high, `own` rises and cycles can start.
//  - Arbitration goes on during a reset of the core and while HALT is low.
//
// HALT from outside (`halt`): no access starts and, between the cycles of one
// access, no cycle starts, until it is high again.  (A 68000 also takes its
// address and data lines away while halted; this module keeps driving them.)
//
// No pause between two accesses (session R1, specification section 4.11):
//  - The answer of an access (`done`) is given in the clock after its last cycle's strobes went high, when
//    a read's data is in `rdata`: half a clock of 7M before S7 ends.  The machine finishes S7 by itself
//    (`fin`), and if the next request stands at S7's end, that edge is the next access's S0.  Not for an
//    access that ends with BERR or VPA, the interrupt acknowledge, or one that lets the IPL lines settle:
//    those are answered at the end of S7 or later, as before.
//  - From the idle state an access may begin up to LATE system clocks after step 0: S0 only puts the
//    function code out, which then still stands 100 ns before AS.  The bus is given away at step 0 only.
//
// All pin outputs are registers written from registers, for the pins' own
// flip-flops.  `abort` (reset) ends a cycle in progress with the strobes
// going high at step 6 and reports nothing.
`default_nettype none

module b64_bus #(
    parameter [1:0] IPL_SETTLE = 2'd3,   // clocks of 7M (0 to 3; see above)
    parameter       CAP_NOW = 0,         // 1 for DTACK_LAT 2: the capture is at step 6 itself (see `c_dtack`)
    parameter [3:0] LATE = 4'd3          // (R1) an access may begin this many system clocks after step 0 (0: only at step 0)
) (
    input  wire        clk,
    input  wire        tick_r, tick_f, tick_s,
    input  wire        e_vma, e_end,
    // one access
    input  wire        req,              // held until done
    input  wire [23:0] addr,
    input  wire [1:0]  size,             // 0 byte, 1 word, 2 long word, 3 three bytes
    input  wire        we,
    input  wire [31:0] wdata,            // right-justified
    input  wire [2:0]  fc,
    input  wire        iack,             // the access is the interrupt acknowledge (a byte read)
    input  wire        stl,              // let the IPL lines settle before `done`
    output reg         done,             // one clock
    output wire        ok_nx,            // (A10) `done` comes in the next clock, without `berr`
    output reg         berr,             // with done
    output reg         avec,             // with done: the cycle was answered with VPA
    output reg  [31:0] rdata,            // with done, right-justified
    input  wire        hold,             // start no access
    input  wire        halt,             // HALT is low: start no cycle
    input  wire        lock,             // do not give the bus away
    input  wire        en,               // the power-up hold is over
    input  wire        abort,            // reset: end the cycle, drop the access
    output wire        idle,
    // pins
    (* syn_useioff *) output reg  [23:1] a_o,       // (the attribute: these registers go into the pins' own flip-flops)
    output reg  [15:0] d_o,                         // (not d_o: a data pin's flip-flop is its input's, d_in)
    output reg         d_oe,
    input  wire [15:0] d_i,
    (* syn_useioff *) output reg         as_n_o, uds_n_o, lds_n_o, rw_o, vma_n_o,
    (* syn_useioff *) output reg  [2:0]  fc_o,
    input  wire        dtack_n_i, vpa_n_i, berr_n_i,
    output reg         dsw_on,           // the data bus switches are on
    // arbitration
    input  wire        br_n_i, bgack_n_i,
    (* syn_useioff *) output reg         bg_n_o,
    output reg         own,              // this module owns the bus: drive the pins, address and strobe switches on
    // interrupts
    input  wire [2:0]  ipl_n_i,          // pins
    output reg  [2:0]  ipl,              // to the core: the level, active high
    output reg         ipl7,             // it is 7
    // for the debug channel (b64_dbg.v), which only looks: this module's own state, never a pin's flip-flop
    output wire        dbg_beg,          // a cycle puts its address out
    output wire        dbg_cap,          // dbg_d is the cycle's data
    output wire        dbg_fin,          // the cycle ends
    output wire [1:0]  dbg_how,          // ... 0 DTACK, 1 VPA, 2 BERR, 3 cut short by a reset
    output wire [23:1] dbg_a,
    output wire        dbg_uds_n, dbg_lds_n,
    output wire [15:0] dbg_d,
    input  wire [8:0]  fault,            // test bench only (b64_top.v): each bit breaks one rule; zero in a real build
    input  wire [4:0]  fault_r           // (R1) the same, for section 4.11: [0] no early answer, [1] no late start, [2] the answer
                                         // a clock too soon, [3] a late start up to 15 clocks after step 0, [4] a start at S7's end although BR asks
);
    localparam [3:0] B_IDLE = 4'd0, B_S0 = 4'd1, B_S1 = 4'd2, B_S2 = 4'd3, B_S3 = 4'd4, B_S4 = 4'd5,
                     B_S5 = 4'd6, B_S6 = 4'd7, B_S7 = 4'd8, B_VW = 4'd9, B_VE = 4'd10, B_ST = 4'd11;
    reg [3:0] st = B_IDLE;
    reg [1:0] pos = 2'd0;                // bytes of the access already done
    reg       kill = 1'b0;               // the access was aborted
    reg       bfault = 1'b0;             // this cycle ended with BERR
    reg       cap = 1'b0;                // the data pins' flip-flops hold this cycle's read data
    reg       viae = 1'b0;               // this cycle was answered with VPA
    reg [1:0] stc = 2'd0;                // clocks of 7M left to let the IPL lines settle
    reg       rep = 1'b0;                // (test bench, fault[8]: the one repeated cycle has been run)
    reg       pre = 1'b0;                // (R1) the access's answer is given in this clock's end
    reg       fin = 1'b0;                // (R1) ... has been given: S7 is finished without the access
    reg [3:0] lc = 4'd0;                 // (R1) system clocks left in which an access may still begin
    initial begin
        as_n_o = 1'b1; uds_n_o = 1'b1; lds_n_o = 1'b1; rw_o = 1'b1; vma_n_o = 1'b1; d_oe = 1'b0; dsw_on = 1'b0;
        fc_o = 3'b000; done = 1'b0; berr = 1'b0; avec = 1'b0; ipl = 3'd0; ipl7 = 1'b0; bg_n_o = 1'b1; own = 1'b0;
    end

    // synchronisers and the capture
    reg [1:0] s_dtack = 2'b11, s_vpa = 2'b11, s_berr = 2'b11;
    reg       c_dtack = 1'b0, c_vpa = 1'b0, c_berr = 1'b0;
    // With DTACK_LAT 2 the capture and the decision are at the same edge: the decision must take the
    // synchronisers' outputs directly, or it would use the look of one clock of 7M before.
    wire      n_dtack = CAP_NOW ? ~s_dtack[1] : c_dtack;
    wire      n_vpa   = CAP_NOW ? ~s_vpa[1]   : c_vpa;
    wire      n_berr  = CAP_NOW ? ~s_berr[1]  : c_berr;
    (* syn_useioff *) reg [15:0] d_in;
    always @(posedge clk) begin
        s_dtack <= {s_dtack[0], dtack_n_i}; s_vpa <= {s_vpa[0], vpa_n_i}; s_berr <= {s_berr[0], berr_n_i};
        if (tick_s) begin c_dtack <= ~s_dtack[1]; c_vpa <= ~s_vpa[1]; c_berr <= ~s_berr[1]; end
        d_in <= d_i;
    end

    // the cycle at hand
    wire [2:0]  nbytes = (size == 2'd0) ? 3'd1 : (size == 2'd1) ? 3'd2 : (size == 2'd3) ? 3'd3 : 3'd4;
    wire [23:0] cur    = addr + {22'd0, pos};
    reg  [23:1] cur_q;                           // (A10) for the address pins: `addr` and `pos` stand half an Amiga clock before B_S0 ends
    always @(posedge clk) cur_q <= cur[23:1];
    // (A10) ... and so is everything the state machine wants to know about the cycle: from registers, one clock
    // behind `pos`, which moves at one edge of 7M and is asked about at a later one.
    wire [2:0]  left_n = nbytes - {1'b0, pos};
    wire        two_n  = !cur[0] && left_n >= 3'd2;
    reg  [2:0]  left;
    reg         odd, two, last;
    wire [1:0]  step   = two ? 2'd2 : 2'd1;
    always @(posedge clk) begin
        left <= left_n; odd <= cur[0]; two <= two_n; last <= left_n == (two_n ? 3'd2 : 3'd1);
    end
    // byte i of the access (0 at the lowest address) is wdata[8*(nbytes-1-i) +: 8]
    wire [1:0]  sh     = left[1:0] - 2'd1;
    wire [7:0]  wb0    = wdata[{sh, 3'b000} +: 8];
    wire [7:0]  wb1    = wdata[{sh - 2'd1, 3'b000} +: 8];
    wire        uds_n  = odd && !iack;
    wire        lds_n  = !(odd || two);
    // BG as the state machine sets it; the pin's own flip-flop (bg_n_o) is a plain copy, one clock
    // later.  (`own` falls with bg_n, so the pins stop driving one clock before BG is low.)
    reg         bg_n = 1'b1;
    always @(posedge clk) bg_n_o <= bg_n;
    wire        halt_e = halt && !fault[5];
    wire        go     = req && !done && !abort && !halt_e && (pos != 2'd0 || !hold);   // (a started access is not held)
    wire        e_now;
    // (R1) the last cycle of an access that may be answered early: it ended with DTACK, and nothing waits for its end
    wire        early  = last && !bfault && !viae && !iack && !kill && !abort && !fault_r[0] &&
                         !(fault[8] && !rep && !we && fc[1:0] == 2'b01 && cur[23:16] == 8'hFA);

    // arbitration
    localparam [1:0] A_OWN = 2'd0, A_GRANT = 2'd1, A_AWAY = 2'd2, A_BACK = 2'd3;
    reg [1:0] arb = A_OWN;
    reg [1:0] s_br = 2'b11, s_bgack = 2'b11;
    always @(posedge clk) begin s_br <= {s_br[0], br_n_i}; s_bgack <= {s_bgack[0], bgack_n_i}; end
    wire      br_low = ~s_br[1], bgack_low = ~s_bgack[1];
    // `lock` comes straight from a register of the core, far from the pins: it is taken into a
    // register here.  One clock late is harmless at both ends (a grant in the clock in which the
    // level rises is a grant before the read).
    reg       lock_q = 1'b0;
    always @(posedge clk) lock_q <= lock;
    // (A9: `en` is not asked here: it rises once, after power-up, and `own` is low until then.)
    wire      give = br_low && own && !(lock_q && !fault[3]);
    assign idle = (st == B_IDLE) && (pos == 2'd0);
    wire        settle = stl && IPL_SETTLE != 2'd0 && !fault[1];

    assign dbg_beg = st == B_S0 && tick_f;
    assign dbg_cap = cap;
    assign dbg_fin = st == B_S7 && tick_r;
    assign dbg_how = (kill || abort) ? 2'd3 : bfault ? 2'd2 : {1'b0, viae};
    assign dbg_a = cur[23:1];
    assign dbg_uds_n = uds_n;
    assign dbg_lds_n = lds_n;
    assign dbg_d = we ? d_o : d_in;

    // the interrupt level
    reg [2:0] s_ipl_a = 3'b111, s_ipl_b = 3'b111, ipl_g = 3'b111;
    always @(posedge clk) begin
        s_ipl_a <= ipl_n_i; s_ipl_b <= s_ipl_a;
        if (tick_r) begin
            ipl_g <= s_ipl_b;
            if (ipl_g == s_ipl_b) begin ipl <= ~s_ipl_b; ipl7 <= s_ipl_b == 3'b000; end
        end
        if (fault[0]) begin ipl <= ~s_ipl_b; ipl7 <= s_ipl_b == 3'b000; end
    end

    // (A10) The end of an access without a bus error, one clock before `done`: the data port makes its
    // acknowledge from it, in a register of its own.
    assign ok_nx = (tick_r && !abort && ((st == B_S7 && !fin && !kill && last && !bfault && !settle &&
                       !(fault[8] && !rep && !we && fc[1:0] == 2'b01 && cur[23:16] == 8'hFA)) ||
                                        (st == B_ST && stc == 2'd0))) || (pre && !abort) || (fault_r[2] && e_now);
    assign      e_now  = st == B_S6 && tick_f && early && !settle;       // its strobes go high at this clock's end
    // (R1) an access may begin: the bus is this module's, no other master asks, and a request stands
    wire        start  = arb == A_OWN && own && go;

    always @(posedge clk) begin
        done <= 1'b0;
        cap  <= 1'b0;
        if (cap && !we) rdata <= two ? {rdata[15:0], d_in} : {rdata[23:0], odd ? d_in[7:0] : d_in[15:8]};
        // rdata is zero when an access starts: cleared between accesses, from this state machine's
        // own registers only (the decision to start comes from far away and must not reach 32
        // flip-flops).  With `done` the data stays one clock, for the ports.
        if (((st == B_IDLE && pos == 2'd0) || fin) && !done) rdata <= 32'd0;
        // (R1) the early answer: one clock after the strobes went high (`cap` is high in the clock between)
        pre <= 1'b0;
        if (pre && !abort) begin done <= 1'b1; berr <= 1'b0; avec <= 1'b0; pos <= 2'd0; fin <= 1'b1; end
        if (tick_r) lc <= fault_r[1] ? 4'd0 : fault_r[3] ? 4'd15 : LATE; else if (lc != 4'd0) lc <= lc - 4'd1;
        if (abort && st != B_IDLE) kill <= 1'b1;
        if (!en) own <= 1'b0;
        else if (arb == A_OWN) own <= 1'b1;
        if (tick_r) case (arb)
        A_GRANT: if (bgack_low || !br_low) begin bg_n <= 1'b1; arb <= A_AWAY; end
        A_AWAY:  if (!bgack_low) begin
            if (br_low) begin bg_n <= 1'b0; arb <= A_GRANT; end
            else arb <= A_BACK;
        end
        A_BACK:  if (br_low) begin bg_n <= 1'b0; arb <= A_GRANT; end
                 else if (bgack_low) arb <= A_AWAY;
                 else arb <= A_OWN;
        default: ;                                   // A_OWN: given away below, when no cycle runs
        endcase
        case (st)
        B_IDLE: if (tick_r) begin
            if (abort) pos <= 2'd0;
            if (arb != A_OWN || !own) ;              // the bus is away
            else if (give) begin arb <= A_GRANT; bg_n <= 1'b0; own <= 1'b0; end
            else if (go) begin
                fc_o <= fc; dsw_on <= 1'b1; bfault <= 1'b0; viae <= 1'b0;
                st <= B_S0;
            end
        end else if (lc != 4'd0 && start && !give) begin
            // (R1) a late start: S0 is shorter by up to LATE clocks; everything from S1 on is where it always is
            fc_o <= fc; dsw_on <= 1'b1; bfault <= 1'b0; viae <= 1'b0;
            st <= B_S0;
        end
        B_S0: if (tick_f) begin a_o <= cur_q; st <= B_S1; end
        B_S1: if (tick_r) begin
            as_n_o <= 1'b0;
            if (we) rw_o <= 1'b0; else begin uds_n_o <= uds_n; lds_n_o <= lds_n; end
            st <= B_S2;
        end
        B_S2: if (tick_f) begin
            if (we) begin d_o <= two ? {wb0, wb1} : {wb0, wb0}; d_oe <= 1'b1; end
            st <= B_S3;
        end
        B_S3: if (tick_r) begin
            if (we) begin uds_n_o <= uds_n; lds_n_o <= lds_n; end
            st <= B_S4;
        end
        B_S4: if (tick_f) begin
            if (kill || abort)  st <= B_S5;
            else if (n_berr)    begin bfault <= 1'b1; st <= B_S5; end
            else if (n_dtack)   st <= B_S5;
            else if (n_vpa)     begin viae <= 1'b1; st <= B_VW; end
        end
        B_S5: if (tick_r) st <= B_S6;
        B_S6: if (tick_f) begin
            as_n_o <= 1'b1; uds_n_o <= 1'b1; lds_n_o <= 1'b1; cap <= 1'b1;
            st <= B_S7;
            if (e_now) begin
                if (fault_r[2]) begin done <= 1'b1; berr <= 1'b0; avec <= 1'b0; pos <= 2'd0; fin <= 1'b1; end
                else pre <= 1'b1;
            end
        end
        B_VW: if (tick_f && e_vma) begin vma_n_o <= 1'b0; st <= B_VE; end
        B_VE: if (tick_f && e_end) begin
            as_n_o <= 1'b1; uds_n_o <= 1'b1; lds_n_o <= 1'b1; cap <= 1'b1;
            st <= B_S7;
        end
        B_S7: if (tick_r) begin
            rw_o <= 1'b1; d_oe <= 1'b0; vma_n_o <= 1'b1;
            if (kill || abort) begin kill <= 1'b0; pos <= 2'd0; dsw_on <= 1'b0; fin <= 1'b0; st <= B_IDLE; end
            else if (fin) begin
                // (R1) the access was answered half a clock ago.  If the next one's request stands, this edge is its S0
                fin <= 1'b0;
                if (start && (!give || fault_r[4])) begin fc_o <= fc; bfault <= 1'b0; viae <= 1'b0; st <= B_S0; end
                else begin dsw_on <= 1'b0; st <= B_IDLE; end
            end
            else if (fault[8] && !rep && !we && last && fc[1:0] == 2'b01 && cur[23:16] == 8'hFA) begin
                rep <= 1'b1; st <= B_S0;                   // (test bench: one data read of the ROM is run twice)
            end else if (bfault || last) begin
                dsw_on <= 1'b0;
                if (settle && !bfault) begin stc <= IPL_SETTLE - 2'd1; st <= B_ST; end
                else begin done <= 1'b1; berr <= bfault; avec <= viae; pos <= 2'd0; st <= B_IDLE; end
            end else if (give || halt_e) begin
                pos <= pos + step; dsw_on <= 1'b0; st <= B_IDLE;   // between two cycles: the bus can be given away, HALT holds
            end else begin
                pos <= pos + step; st <= B_S0;             // the next cycle of this access: this edge is its S0
            end
        end
        // the IPL lines settle (the bus is idle and could be given away here: session A3, arbitration)
        B_ST: if (tick_r) begin
            if (abort) begin pos <= 2'd0; st <= B_IDLE; end
            else if (stc == 2'd0) begin done <= 1'b1; berr <= 1'b0; avec <= viae; pos <= 2'd0; st <= B_IDLE; end
            else stc <= stc - 2'd1;
        end
        default: st <= B_IDLE;
        endcase
    end
endmodule
`default_nettype wire
