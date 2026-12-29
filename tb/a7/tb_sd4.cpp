// tb_sd4: bench test 0h (rtl/a7/a7_0h_sd4.v: an SD card read in its own mode with one data line and with four)
// on a model of such a card (tb/a7/sdmode_model.h), session D2.  Run by tb/a7/run_h.sh.
//   tb_sd4 [hs=1|0] [c6=1|0] [ccs=1|0] [dly=NS] [dlyhs=NS] [first=US] [each=US] [maxmhz=F] [flip=N] [flipline=L]
//          [unc=NS] [stall=N] [nocard=1] [never=1] [want=RES] [wantnp=N] [max=CLOCKS]
// The streams and their length are the build's (-DNSTREAMS, -DNSLEN, the same numbers as the design's parameters).
// What is judged: the result; the card's rules (and above all that no command is sent that writes, and none that
// is not in the test); the serial text against what the card really did: every part read the first sectors in
// order, its times (waiting for a stream's first block, for the later blocks, moving data, the longest wait, the
// whole) are the model's within the counting's grain, its wrong blocks are the wrong bits the model put on the
// lines, its KB/s is its own time's; the sampling point is the middle of the first longest row of right points;
// the first line says what the card is; the lights follow the result.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <string>
#include <vector>
#include "Va7_sd4.h"
#include "sdmode_model.h"
#ifndef NSTREAMS
#define NSTREAMS 3
#endif
#ifndef NSLEN
#define NSLEN 8
#endif

static Va7_sd4 *top;
static SdModeCard *sd;
static unsigned long long now;
static const double TCK = 11.765;        // 85.0 MHz
double sc_time_stamp() { return (double)now; }

static const int BAUD = 8;
static std::vector<std::string> lines;
static std::string line;
static int u_state, u_cnt, u_bit, u_sh;
static void uart(int tx)
{
    if (u_state == 0) { if (!tx) { u_state = 1; u_cnt = BAUD + BAUD / 2 - 1; u_bit = 0; u_sh = 0; } return; }
    if (--u_cnt > 0) return;
    u_cnt = BAUD;
    if (u_bit < 8) { u_sh |= tx << u_bit; u_bit++; return; }
    u_state = 0;
    if (u_sh == '\n') { lines.push_back(line); line.clear(); } else if (u_sh != '\r') line.push_back((char)u_sh);
}
static void inputs(double t)
{
    top->cmd_i = top->cmd_t ? sd->cmd(t) : top->cmd_o;
    top->dat_i = sd->dat(t);
}
static void tick()
{
    inputs(now * TCK + TCK / 2); top->clk = 0; top->eval();
    now++;
    inputs(now * TCK); top->clk = 1; top->eval();
    sd->pins(top->sd_clk, top->cmd_t ? -1 : top->cmd_o, now * TCK);
    uart(top->uart_tx);
}
static long fails;
static void chk(bool ok, const char *what) { if (!ok) { fails++; printf("BENCH: WRONG: %s\n", what); } }
static bool near(double got, double want, double rel, double abs_) { return std::fabs(got - want) <= std::fmax(rel * want, abs_); }

int main(int argc, char **argv)
{
    int want = 1, wantnp = 4, nocard = 0, never = 0;
    unsigned long long max = 400000000ULL;
    sd = new SdModeCard;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i], *v = strchr(a, '='); if (!v) { fprintf(stderr, "what is %s\n", a); return 2; } v++;
        if (!strncmp(a, "hs=", 3)) sd->hs_ok = atoi(v) != 0; else if (!strncmp(a, "c6=", 3)) sd->has_c6 = atoi(v) != 0;
        else if (!strncmp(a, "ccs=", 4)) sd->ccs = atoi(v) != 0; else if (!strncmp(a, "dly=", 4)) sd->dly_ds = atof(v);
        else if (!strncmp(a, "dlyhs=", 6)) sd->dly_hs = atof(v); else if (!strncmp(a, "first=", 6)) sd->first_ns = atof(v) * 1000;
        else if (!strncmp(a, "each=", 5)) sd->each_ns = atof(v) * 1000; else if (!strncmp(a, "maxmhz=", 7)) sd->max_mhz = atof(v);
        else if (!strncmp(a, "flip=", 5)) sd->flip = atoi(v); else if (!strncmp(a, "flipline=", 9)) sd->flip_line = atoi(v);
        else if (!strncmp(a, "stall=", 6)) sd->stall = atol(v); else if (!strncmp(a, "nocard=", 7)) nocard = atoi(v);
        else if (!strncmp(a, "never=", 6)) never = atoi(v); else if (!strncmp(a, "want=", 5)) want = atoi(v);
        else if (!strncmp(a, "wantnp=", 7)) wantnp = atoi(v); else if (!strncmp(a, "unc=", 4)) sd->unc_ns = atof(v); else if (!strncmp(a, "max=", 4)) max = (unsigned long long)atof(v);
        else { fprintf(stderr, "what is %s\n", a); return 2; }
    }
    Verilated::commandArgs(argc, argv);
    sd->present = !nocard; if (never) sd->ready_after = 1 << 30;
    top = new Va7_sd4;
    top->clk = 0; top->cmd_i = 1; top->dat_i = 15; top->eval();
    while (top->res == 0 && now < max) tick();
    int res = top->res;
    // the text: from one first line to the next
    lines.clear(); line.clear();
    std::vector<std::string> text;
    for (long i = 0; i < 4000000 && text.empty(); i++) {
        tick();
        int h = 0, h1 = -1, h2 = -1;
        for (size_t k = 0; k < lines.size(); k++) if (!lines[k].compare(0, 7, "0h res=")) { if (h == 0) h1 = (int)k; else if (h == 1) h2 = (int)k; h++; }
        if (h2 >= 0) text.assign(lines.begin() + h1, lines.begin() + h2);
    }
    for (auto &l : text) printf("BENCH: serial: %s\n", l.c_str());
    chk(res != 0, "the test did not end");
    chk(res == want, "the result is not the one this run must have");
    chk(!text.empty(), "no text on the serial line");
    chk(sd->n_write == 0, "A COMMAND THAT WRITES WAS SENT TO THE CARD");
    chk(sd->errors == 0, "the card's rules");
    if (sd->hs_ok && sd->has_c6) chk(sd->over == 0, "the clock was above 25 MHz at a card that had not switched");
    int r_res = -1, r_at = -1, r_hs = -1, r_ccs = -1, r_n = -1, r_np = -1;
    if (!text.empty()) {
        chk(sscanf(text[0].c_str(), "0h res=%d at=%d hs=%d ccs=%d n=%d np=%d", &r_res, &r_at, &r_hs, &r_ccs, &r_n, &r_np) == 6, "the first line's form");
        chk(r_res == res, "the first line's res is not the design's");
        chk(r_np == wantnp && (int)text.size() == 1 + wantnp, "the number of parts that ran");
        chk(r_n == NSTREAMS * NSLEN, "the first line's number of sectors");
        if (res == 1 || res == 2) { chk(r_hs == (sd->hs ? 1 : 0), "the first line's hs is not the card's"); chk(r_ccs == (sd->ccs ? 1 : 0), "the first line's ccs"); chk(r_at == 0, "at= at the end"); }
        else chk(r_at != 0, "at= of a test that stopped");
    }
    static const int PW[4] = { 1, 4, 4, 1 }, PF[4] = { 21, 21, 42, 42 };
    for (int p = 0; p + 1 < (int)text.size() && p < 4; p++) {
        int w, f, pt, kb, er, ce, us, fw, nw, dt, mx; char m[16];
        char what[200];
        if (sscanf(text[p + 1].c_str(), "0h w=%d f=%d pt=%8[01]/%d kb=%d er=%d ce=%d us=%d fw=%d nw=%d dt=%d mx=%d", &w, &f, m, &pt, &kb, &er, &ce, &us, &fw, &nw, &dt, &mx) != 12) {
            chk(false, "a part's line has not the form"); continue;
        }
        chk(w == PW[p] && f == PF[p], "the parts are not in their order (lines and MHz)");
        // what the card did in this part
        double t_fw = 0, t_nw = 0, t_dt = 0, t_mx = 0, t0 = 0, t1 = 0; long nb = 0, nflip = 0; bool order = true;
        for (auto &b : sd->log) {
            if (b.kind != 18 || (b.w4 ? 4 : 1) != w || (b.per < 30 ? 42 : 21) != f) continue;
            if (nb == 0) t0 = b.t_arm;
            if (b.lba != (uint64_t)nb) order = false;
            double wt = b.t_start - b.t_arm;
            (b.first ? t_fw : t_nw) += wt; t_dt += b.t_end - b.t_start; if (wt > t_mx) t_mx = wt;
            t1 = b.t_end; nb++; if (b.flipped) nflip++;
        }
        long N = (long)NSTREAMS * NSLEN;
        snprintf(what, sizeof what, "part %d: the card sent %ld blocks of streams, not %ld", p + 1, nb, N); chk(nb == N, what);
        snprintf(what, sizeof what, "part %d: the sectors were not the first ones in their order", p + 1); chk(order, what);
        double grain = (double)N + 6;        // a microsecond a block
        snprintf(what, sizeof what, "part %d: fw=%d, the card waited %.0f us before first blocks", p + 1, fw, t_fw / 1000); chk(near(fw, t_fw / 1000, 0.03, NSTREAMS + 6.0), what);
        snprintf(what, sizeof what, "part %d: nw=%d, the card waited %.0f us before later blocks", p + 1, nw, t_nw / 1000); chk(near(nw, t_nw / 1000, 0.03, grain), what);
        snprintf(what, sizeof what, "part %d: dt=%d, the card's data moved for %.0f us", p + 1, dt, t_dt / 1000); chk(near(dt, t_dt / 1000, 0.03, grain), what);
        snprintf(what, sizeof what, "part %d: mx=%d, the card's longest wait was %.0f us", p + 1, mx, t_mx / 1000); chk(near(mx, t_mx / 1000, 0.0, 3.0), what);
        snprintf(what, sizeof what, "part %d: us=%d, from the first command to the last block %.0f us", p + 1, us, (t1 - t0) / 1000); chk(us >= (t1 - t0) / 1000 * 0.999 - 3 && us <= (t1 - t0) / 1000 * 1.05 + 300, what);    // (the bench's clock is 11.765 ns, not 1/85 us)
        snprintf(what, sizeof what, "part %d: us=%d is less than its parts fw + nw + dt", p + 1, us); chk(us + 3 >= fw + nw + dt, what);
        long long kbw = 500000LL * N / (us > 0 ? us : 1); if (kbw > 99999) kbw = 99999;
        snprintf(what, sizeof what, "part %d: kb=%d is not %lld, its own time's", p + 1, kb, kbw); chk(kb == kbw, what);
        snprintf(what, sizeof what, "part %d: er=%d, the model put a wrong bit into %ld blocks", p + 1, er, nflip); chk(er == nflip, what);
        snprintf(what, sizeof what, "part %d: ce=%d", p + 1, ce); chk(ce == 0, what);
        // the sampling point: the middle of the first longest row (the mask's leftmost digit is point 7)
        int n = f == 42 ? 4 : 8, mask = 0; for (int i = 0; i < 8; i++) if (m[i] == '1') mask |= 1 << (7 - i);
        int bl = 0, bs = 0;
        for (int s = 0; s < n; s++) { int l = 0; while (l < n && (mask >> ((s + l) % n)) & 1) l++; if (l > bl && (!((mask >> ((s + n - 1) % n)) & 1) || l == n)) { bl = l; bs = s; } }
        snprintf(what, sizeof what, "part %d: point %d is not the middle of the row in %s", p + 1, pt, m); chk(bl >= 2 && pt == (bs + (bl - 1) / 2) % n, what);
    }
    if (res >= 1) {
        chk(top->led_b == 0, "the blue light after the end");
        chk(top->led_r == (res >= 3), "the red light");
        if (res == 1) chk(top->led_g == 1, "the green light");
    }
    printf("BENCH: res %d after %llu clocks (%.1f ms); the card: %ld blocks, high speed %d, four lines at the end %d, clocks above 25 MHz without the switch %ld, commands 17: %ld 18: %ld 12: %ld 6: %ld\n",
           res, now, now * TCK / 1e6, (long)sd->log.size(), sd->hs, sd->w4, sd->over, sd->n_cmd[17], sd->n_cmd[18], sd->n_cmd[12], sd->n_cmd[6]);
    top->final();
    printf(fails ? "BENCH: FAIL (%ld)\n" : "BENCH: nothing wrong\n", fails);
    return fails ? 1 : 0;
}
