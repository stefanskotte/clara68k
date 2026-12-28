// tb_sdfast: bench test 0g (rtl/a7/a7_0g_sdfast.v: writes at the fast clock) on the card model of the disk's
// tests (tb/ide/sdcard_model.h), session D2.  Run by tb/a7/run_g.sh.
//   tb_sdfast [rounds=N] [hs=1|0|-1] [maxmhz=F] [nocrc=1] [flipwr=N] [fliprd=N] [flipall=1] [nocard=1] [small=1]
//             [badstore=N] [rdfail=N [rdto=M]] [wrfail=N] [backfail=1] [want=RES] [wantfast=all|some|none] [wantfb=0|1]
//             [norestore=1] [max=CLOCKS]
// badstore=N: the card keeps one wrong byte in every Nth sector it is given and says nothing (a card that is
// broken in a way no check sum on the lines can show); rdfail=N [rdto=M]: the card's Nth read of a sector and all
// after it (up to the Mth) are answered with an error; wrfail=N: the Nth sector written is; backfail=1: every
// write after the rounds is.
// What is judged, besides want= and the others: the card's rules; every write went to the eight sectors in the
// card's middle; the card's contents at the end are those at the start (but with norestore=1, where they must
// NOT be); the serial line says what the design's outputs say; the lights follow the result.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include "Va7_sdfast.h"
#include "../ide/sdcard_model.h"

static Va7_sdfast *top;
static SdCard *sd;
static unsigned long long now;
static const double TCK = 11.765;        // 85.0 MHz
static const uint64_t NSEC = 4096;
static std::vector<uint8_t> disk, disk0;
static long n_rd, n_wr, n_out, n_stored_bad;
static int badstore, rdfail, rdto = 1 << 30, wrfail, backfail;
static long rounds = 6;
double sc_time_stamp() { return (double)now; }

// the serial line: BAUD clocks a bit
static const int BAUD = 8;
static std::string line, last;
static int u_state, u_cnt, u_bit, u_sh;
static void uart(int tx)
{
    if (u_state == 0) { if (!tx) { u_state = 1; u_cnt = BAUD + BAUD / 2 - 1; u_bit = 0; u_sh = 0; } return; }
    if (--u_cnt > 0) return;
    u_cnt = BAUD;
    if (u_bit < 8) { u_sh |= tx << u_bit; u_bit++; return; }
    u_state = 0;
    if (u_sh == '\n') { last = line; line.clear(); } else if (u_sh != '\r') line.push_back((char)u_sh);
}
static void tick()
{
    top->sd_miso = sd->miso(now * TCK + TCK / 2); top->clk = 0; top->eval();
    now++;
    top->sd_miso = sd->miso(now * TCK); top->clk = 1; top->eval();
    sd->pins(top->sd_cs_n, top->sd_clk, top->sd_mosi, now * TCK);
    uart(top->uart_tx);
}
static long fails;
static void chk(bool ok, const char *what) { if (!ok) { fails++; printf("BENCH: WRONG: %s\n", what); } }

int main(int argc, char **argv)
{
    int hs = 1, nocrc = 0, flipwr = 0, fliprd = 0, flipall = 0, nocard = 0, small = 0, want = 1, wantfb = -1, norestore = 0;
    double maxmhz = 0; const char *wantfast = "all"; unsigned long long max = 200000000ULL;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i], *v = strchr(a, '='); if (!v) { fprintf(stderr, "what is %s\n", a); return 2; } v++;
        if (!strncmp(a, "rounds=", 7)) rounds = atol(v); else if (!strncmp(a, "hs=", 3)) hs = atoi(v);
        else if (!strncmp(a, "maxmhz=", 7)) maxmhz = atof(v); else if (!strncmp(a, "nocrc=", 6)) nocrc = atoi(v);
        else if (!strncmp(a, "flipwr=", 7)) flipwr = atoi(v); else if (!strncmp(a, "fliprd=", 7)) fliprd = atoi(v);
        else if (!strncmp(a, "flipall=", 8)) flipall = atoi(v); else if (!strncmp(a, "nocard=", 7)) nocard = atoi(v);
        else if (!strncmp(a, "small=", 6)) small = atoi(v); else if (!strncmp(a, "badstore=", 9)) badstore = atoi(v);
        else if (!strncmp(a, "rdfail=", 7)) rdfail = atoi(v); else if (!strncmp(a, "rdto=", 5)) rdto = atoi(v); else if (!strncmp(a, "wrfail=", 7)) wrfail = atoi(v);
        else if (!strncmp(a, "backfail=", 9)) backfail = atoi(v); else if (!strncmp(a, "want=", 5)) want = atoi(v);
        else if (!strncmp(a, "wantfast=", 9)) wantfast = v; else if (!strncmp(a, "wantfb=", 7)) wantfb = atoi(v);
        else if (!strncmp(a, "norestore=", 10)) norestore = atoi(v); else if (!strncmp(a, "max=", 4)) max = (unsigned long long)atof(v);
        else { fprintf(stderr, "what is %s\n", a); return 2; }
    }
    Verilated::commandArgs(argc, argv);
    const uint64_t nsec = small ? 16 : NSEC, base = (nsec / 2) & ~7ULL;
    disk.resize(NSEC * 512); uint32_t r = 2026122801u;
    for (auto &b : disk) { r = r * 1664525u + 1013904223u; b = (uint8_t)(r >> 13); }
    disk0 = disk;
    sd = new SdCard; sd->present = !nocard; sd->sectors = nsec; sd->ready_after = 1; sd->slow = 2; sd->fast_ns = 30; sd->rs = 77777;
    sd->hs_ok = hs > 0; sd->has_c6 = hs >= 0; sd->max_mhz = maxmhz; sd->crc_ok = !nocrc; sd->flip_rd = fliprd; sd->flip_wr = flipwr; sd->flip_fast = !flipall;
    sd->io = [&](uint64_t lba, uint8_t *s, int wr) {
        if (lba >= nsec) return 1;
        if (wr) {
            n_wr++;
            if (lba < base || lba >= base + 8) n_out++;
            if ((wrfail && n_wr == wrfail) || (backfail && n_wr > rounds * 8)) return 1;
            memcpy(&disk[lba * 512], s, 512);
            if (badstore && n_wr % badstore == 0) { disk[lba * 512 + 77] ^= 0x10; n_stored_bad++; }
        } else {
            n_rd++;
            if (rdfail && n_rd >= rdfail && n_rd <= rdto) return 1;
            memcpy(s, &disk[lba * 512], 512);
        }
        return 0;
    };
    top = new Va7_sdfast;
    top->clk = 0; top->sd_miso = 1; top->eval();
    while (top->res == 0 && now < max) tick();
    int res = top->res;
    // two more lines of the serial text, complete ones
    last.clear(); for (int k = 0; k < 2; k++) { last.clear(); for (long i = 0; last.empty() && i < 400000; i++) tick(); }
    char exp[100];
    snprintf(exp, sizeof exp, "0g res=%X n=%04X wf=%04X bad=%04X fb=%04X d=%03X s=%08X", res, top->rnd, top->wfs, top->bad, top->fbr, top->dbg,
             nocard ? 0u : (unsigned)nsec);
    printf("BENCH: the serial line: %s\n", last.c_str());
    printf("BENCH: res %d after %llu clocks (%.1f ms); rounds %d; sectors written at the fast clock %d (the card: %ld fast of %ld); bytes different %d; "
           "the fast clock given up in round %d; the card: %ld read, %ld blocks refused for their check sum, %ld wrong bits put on the lines, %ld bytes kept wrong\n",
           res, now, now * TCK / 1e6, top->rnd, top->wfs, sd->n_wr_fast, n_wr, top->bad, top->fbr, n_rd, sd->n_crcbad, sd->n_flip, n_stored_bad);
    chk(res != 0, "the test did not end");
    chk(res == want, "the result is not the one this run must have");
    chk(last == exp, "the serial line does not say what the design's outputs say");
    chk(sd->errors == 0, "the card's rules");
    chk(n_out == 0, "a write went outside the eight sectors");
    bool same = disk == disk0;
    if (norestore) chk(!same, "the card's contents are as at the start, in a run where they must not be");
    else if (res != 8) chk(same, "THE CARD'S CONTENTS ARE NOT THOSE OF THE START");
    if (!strcmp(wantfast, "all")) chk(top->wfs == rounds * 8 && sd->n_wr_fast >= rounds * 8, "not every sector was written at the fast clock");
    else if (!strcmp(wantfast, "none")) chk(top->wfs == 0 && sd->n_wr_fast == 0, "sectors were written at the fast clock");
    else chk(top->wfs > 0 && top->wfs < rounds * 8, "the fast clock was to be used for a part of the writes");
    if (wantfb >= 0) chk((top->fbr != 0) == (wantfb != 0), "the round in which the fast clock was given up");
    if (res == 1 || res == 2) {
        chk(top->rnd == rounds, "the number of rounds");
        chk(top->bad == 0, "bytes different in a run that says the data is right");
        chk(n_rd >= 8 + rounds * 8 + 8, "the card was not read back in every round");
    }
    chk(top->led_g == (res == 1 || (res == 2 && top->led_g)), "the green light");
    chk(top->led_r == (res >= 3), "the red light");
    top->final();
    printf(fails ? "BENCH: FAIL (%ld)\n" : "BENCH: nothing wrong\n", fails);
    return fails ? 1 : 0;
}
