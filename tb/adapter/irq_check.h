// irq_check.h -- when the core may take an interrupt around an access that takes the request away
// (docs/ADAPTER_SPEC.md section 6.1; session Q1, 27 December 2026).  Written for this project.
//
// The benches of the whole design (tb_adapter.cpp, tb/boot/tb_boot.cpp) call clock() once per system clock with
// what the core and the adapter's data port show, and the Amiga model asks late_ok() when an interrupt
// acknowledge finds the IPL lines asking for another level than the one it acknowledges.
//
// The rule.  T is the first clock in which the core asks for an access that can take an interrupt request away:
// a write to $DFx098-$DFx09F (INTENA, INTREQ) or any access to the CIAs ($A00000-$BFFFFF).  With the 68030's
// translation on it is the clock of the core's own request; the address is then known when the MMU block shows
// the access to the adapter, and T is dated back.  From T to that access's acknowledge the core is shown level 0.
// A request that the core was shown before T can still be taken in two places:
//  (a) at the end of the instruction that makes the access.  This core ends a writing instruction before it asks
//      for the write (the write is committed and follows), so the decision can stand before T; the access then
//      comes between the decision and the interrupt's acknowledge;
//  (b) in the clocks T to T + W (W = 2), at the end of an instruction that ends there: the level is on its way
//      through the core's two samples and the register behind them.
// Such an interrupt's acknowledge comes after the access's bus cycle and may find the lines changed by it: allowed.
//  - A decision in any later clock of the access, up to its acknowledge, is an error (level 7 excepted, which is
//    never hidden): the hiding did not work.
//  - An acknowledge for a level the lines do not ask for is an error in every other case, as before: the access
//    that took the request away must have begun no earlier than W clocks before the decision.
#ifndef IRQ_CHECK_H
#define IRQ_CHECK_H
#include <cstdint>
#include <functional>

struct IrqCheck {
    static constexpr int W = 2;
    long T = -1, k_ack = -1;             // the last such access: its first clock, its acknowledge
    bool open = false;                   // ... is in progress
    long kc = -1;                        // the first clock of the core's last request
    bool c_was = false, a_was = false;
    long k_take = -1; int take_lvl = 0;  // the core's last decision to take an interrupt
    long insn_T = 0, take_insn = 0;      // instructions begun since T; ... at the decision
    long n_take = 0, n_win[W + 1] = {0, 0, 0}, n_bad = 0, n_acc = 0, n_pre = 0;
    bool take_open = false;              // no acknowledge has been seen for the last decision
    std::function<void(long, int)> on_bad;          // a decision later than T + W inside the access: the clock, the level
    std::function<void(long, int, long)> on_take;   // every decision: the clock, the level, the clocks since T (-1: no such access in progress)

    static bool such(uint32_t a, bool we) {
        return (a >> 24) == 0 && (((a >> 21) & 7) == 5 || (we && ((a >> 16) & 0xFF) == 0xDF && ((a >> 3) & 0x3F) == 0x13));
    }
    void judge(long kt, int lvl) {       // a decision at clock kt with the access of T in progress
        long d = kt - T;
        if (d <= W) n_win[d]++;
        else if (lvl != 7) { n_bad++; if (on_bad) on_bad(kt, lvl); }
    }
    // c_req: the core's data request.  tr_on: the 68030's translation is on.  a_req, a_we, a_addr: the request the
    // adapter's data port sees (a_req without a table search's own accesses).  a_end: it is acknowledged, or
    // ends with a bus error, in this clock.  take: the core decides to take an interrupt (its level: lvl).
    // insn: an instruction begins.
    void clock(long k, bool c_req, bool tr_on, bool a_req, bool a_we, uint32_t a_addr, bool a_end, bool take, int lvl, bool insn) {
        if (c_req && !c_was) kc = k;
        c_was = c_req;
        if (a_req && !a_was && such(a_addr, a_we)) {
            T = (tr_on && kc >= 0) ? kc : k; open = true; insn_T = 0; n_acc++;
            if (k_take >= T && k_take < k) judge(k_take, take_lvl);          // (translation on: decided before the address was known)
            else if (take_open) n_pre++;                                     // case (a): decided, and the access follows
        }
        a_was = a_req && !a_end;
        if (insn) insn_T++;
        if (take) {
            n_take++; k_take = k; take_lvl = lvl; take_insn = insn_T; take_open = true;
            if (open) judge(k, lvl);
            if (on_take) on_take(k, lvl, open ? k - T : -1);
        }
        if (open && a_req && a_end) { open = false; k_ack = k; }
    }
    // an interrupt acknowledge cycle begins (the benches call it for every one)
    void iack() { take_open = false; }
    // the acknowledge for `lvl` finds the lines changed: did the access that changed them begin no earlier than
    // W clocks before the core's decision?
    bool late_ok(int lvl) const { return T >= 0 && lvl == take_lvl && k_take - T <= W; }
};
#endif
