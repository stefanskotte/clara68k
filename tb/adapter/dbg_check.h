// The bench's side of the debug channel (rtl/adapter/b64_dbg.v): it takes the
// characters from the serial pin, sends commands, and compares what is printed
// with the Amiga model's own record of the bus cycles.  Written for this project
// from docs/ADAPTER_SPEC.md section 15.1.
#pragma once
#include "amiga_model.h"
#include <cctype>
#include <deque>
#include <map>

struct DbgCheck {
    AmigaModel &m;
    int baud = 8;
    int errors = 0;
    long n_lines = 0, n_status = 0, n_dump = 0, n_cmp = 0, n_junk = 0, n_chars = 0;
    long log_at_stop = 0;                                    // cycles in the model's record when the trace stopped
    long k_stop = 0;
    // the model's record as it was a few clocks after the trace stopped (the text comes much later)
    std::vector<AmigaModel::Cyc> rec; long rec_base = 0; int rec_in = 0;
    void stopped(long k) { log_at_stop = m.log_n; k_stop = k; rec_in = 60; }
    void clock() { if (rec_in && --rec_in == 0) { rec = m.log; rec_base = m.log_base; } }
    char reason = '-'; long triggers = 0; bool in_dump = false;
    std::vector<std::string> dump;
    std::map<std::string, std::string> s, c;                 // the last S and C lines
    std::string text;                                        // everything printed (for print=1)
    std::map<char, long> kinds;                              // trace lines by their last letter
    DbgCheck(AmigaModel &mm) : m(mm) { }

    void err(const std::string &x) { if (++errors <= 10) fprintf(stderr, "DEBUG CHANNEL: %s\n", x.c_str()); }

    // ---- the serial line from the adapter, once per system clock
    int rn = 0, rc = 0, rb = 0; bool last = true; std::string line;
    void rx(bool v) {
        if (rn == 0) { if (last && !v) { rn = 1; rc = baud / 2; rb = 0; } }
        else if (--rc == 0) {
            rc = baud;
            if (rn == 1) { if (v) { err("a start bit that is none"); rn = 0; } else rn = 2; }
            else if (rn <= 9) { rb |= v << (rn - 2); rn++; }
            else { if (!v) err("a stop bit is low"); rn = 0; put((char)rb); }
        }
        last = v;
    }
    void put(char ch) {
        n_chars++; text.push_back(ch);
        if (ch == '\r') return;
        if (ch != '\n') { if ((unsigned char)ch < 32 || (unsigned char)ch > 126) err("a character that is no text"); line.push_back(ch); return; }
        n_lines++; take(line); line.clear();
    }
    static bool hex(const std::string &x) { if (x.empty()) return false; for (char q : x) if (!isxdigit((unsigned char)q)) return false; return true; }
    static std::map<std::string, std::string> fields(const std::string &l) {
        std::map<std::string, std::string> r; size_t i = 2;
        while (i < l.size()) {
            size_t e = l.find(' ', i); if (e == std::string::npos) e = l.size();
            std::string w = l.substr(i, e - i); size_t q = w.find('=');
            if (q != std::string::npos) r[w.substr(0, q)] = w.substr(q + 1); else r["?" + w] = "";
            i = e + 1;
        }
        return r;
    }
    void take(const std::string &l) {
        if (l.empty()) return;
        if (l.compare(0, 2, "S ") == 0) {
            s = fields(l); n_status++;
#ifdef TB_IDE
            if (s.size() != 31) err("an S line with " + std::to_string(s.size()) + " items: " + l);     // (the IDE board's four at its end)
#else
            if (s.size() != 27) err("an S line with " + std::to_string(s.size()) + " items: " + l);
#endif
        } else if (l.compare(0, 2, "C ") == 0) {
            c = fields(l);
            if (c.size() != 16) err("a C line with " + std::to_string(c.size()) + " items: " + l);
            for (auto &q : c) if (q.second.size() != 6 || !hex(q.second)) err("a count that is none: " + l);
        } else if (l.compare(0, 9, "T reason=") == 0) { reason = l[9]; triggers++; in_dump = true; dump.clear(); }
        else if (l == "T end") { if (!in_dump) err("T end without a trace"); in_dump = false; n_dump++; compare(); }
        else if (l.compare(0, 15, "cr68020 adapter") == 0) ;
        else if (in_dump && l.size() == 40) dump.push_back(l);
        else err("a line that is not in the specification: [" + l + "]");
    }
    // the trace against the model's record
    void compare() {
        long at = -1, best = -1, want = 0; std::string why;
        // the model sees a cycle's end a few clocks after the bus master does: try the ends around the stop
        for (long e = log_at_stop + 1; e >= log_at_stop - 2 && at < 0; e--) {
            long i = e - 1, ok = 0; bool bad = false; bool first = true;
            for (long j = (long)dump.size() - 1; j >= 0 && !bad; j--) {
                unsigned age, g, n, a, d, f, il; char rw, ds, how;
                if (sscanf(dump[j].c_str(), "%x g=%x n=%x %c %c %x %x f=%x i=%x %c", &age, &g, &n, &rw, &ds, &a, &d, &f, &il, &how) != 10) { why = "unreadable: " + dump[j]; bad = true; break; }
                if (age != dump.size() - 1 - j) { why = "the age is wrong: " + dump[j]; bad = true; break; }
                if (how == 'n') break;                        // older lines are from before the trace stopped
                if (how == 'r' || how == 'c' || how == '.' || how == '?') continue;
                if (i < rec_base) break;                    // older than the model's record
                if (i >= (long)(rec_base + rec.size())) { bad = true; break; }
                const AmigaModel::Cyc &q = rec[i - rec_base];
                if (how == 'X' && q.how != 'X') continue;     // cut before its strobes fell: the model never saw it
                bool u = ds == 'w' || ds == 'u', l = ds == 'w' || ds == 'l';
                bool eq = a == q.a && (rw == 'W') == q.we && u == q.uds && l == q.lds && f == q.fc && (how == q.how || q.how == 'X');
                if (eq && how != 'X' && q.how != 'X') {
                    if (n != (unsigned)q.n) eq = false;
                    if (!first && q.g >= 0 && i > rec_base && g != (unsigned)std::min(q.g, 0xFFF)) eq = false;
                    unsigned mask = (u ? 0xFF00u : 0) | (l ? 0xFFu : 0);
                    if (how == 'D' && (d & mask) != (q.d & mask)) eq = false;
                    if (how == 'V' && q.we && (d & mask) != (q.d & mask)) eq = false;
                }
                first = false;
                if (!eq) {
                    if (ok > best) { best = ok; char b[160]; snprintf(b, sizeof b, " / model: %c %d%d %06X %04X f=%d n=%d g=%d %c", q.we ? 'W' : 'R', q.uds, q.lds, q.a, q.d, q.fc, q.n, q.g, q.how); why = dump[j] + b; }
                    bad = true; break;
                }
                ok++; i--;
            }
            if (!bad) { at = e; want = ok; }
        }
        for (auto &l : dump) kinds[l.back()]++;
        if (at >= 0 && want < 20 && n_dump == 1) err("hardly a cycle of the trace could be compared");
        if (at < 0) err("the trace is not what the model saw: " + why);
        n_cmp += want;
    }
    long cnt(const char *k) const { auto i = c.find(k); return i == c.end() ? -1 : strtol(i->second.c_str(), nullptr, 16); }

    // ---- commands to the adapter
    std::string out; size_t oi = 0; int ob = 0, oc = 0;
    bool tx() {                                              // the level of uart_rx in this clock
        if (oi >= out.size()) return true;
        bool v = ob == 0 ? false : ob <= 8 ? (out[oi] >> (ob - 1)) & 1 : true;
        if (++oc == baud) { oc = 0; if (++ob == 12) { ob = 0; oi++; } }
        return v;
    }
    bool sent() const { return oi >= out.size(); }
};
