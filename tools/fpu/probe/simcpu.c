/* tools/fpu/probe/simcpu.c: Musashi as the integer CPU of a pretend Amiga, for sim.py (session A10, part 2).
 * Every instruction of coprocessor 1 and every library call goes to a Python callback before Musashi sees it.
 * Musashi's own FPU code is never reached. */
#include "m68k.h"
#include <string.h>
#define SIZE (4u << 20)
unsigned char mem[SIZE];
static void (*cb)(unsigned);
static unsigned trap_lo, trap_hi;
int stop_now, badaddr;

static unsigned char *at(unsigned a) { if (a < SIZE - 4) return mem + a; badaddr = a ? a : 1; stop_now = 1; return mem + SIZE - 4; }
unsigned m68k_read_memory_8(unsigned a) { return *at(a); }
unsigned m68k_read_memory_16(unsigned a) { unsigned char *p = at(a); return p[0] << 8 | p[1]; }
unsigned m68k_read_memory_32(unsigned a) { unsigned char *p = at(a); return (unsigned)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
void m68k_write_memory_8(unsigned a, unsigned v) { *at(a) = v; }
void m68k_write_memory_16(unsigned a, unsigned v) { unsigned char *p = at(a); p[0] = v >> 8; p[1] = v; }
void m68k_write_memory_32(unsigned a, unsigned v) { m68k_write_memory_16(a, v >> 16); m68k_write_memory_16(a + 2, v); }
unsigned m68k_read_disassembler_8(unsigned a) { return m68k_read_memory_8(a); }
unsigned m68k_read_disassembler_16(unsigned a) { return m68k_read_memory_16(a); }
unsigned m68k_read_disassembler_32(unsigned a) { return m68k_read_memory_32(a); }

static void hook(unsigned pc)
{
    int n;
    for (n = 0; n < 100 && !stop_now; n++) {            /* the callback moves the PC past what it has done */
        pc = m68k_get_reg(0, M68K_REG_PC);
        /* Musashi's RTE does not know frame $9 (read in m68k_in.c): Python does it. */
        if (m68k_read_memory_16(pc) == 0x4e73 && m68k_read_memory_16(m68k_get_reg(0, M68K_REG_SP) + 6) >> 12 == 9) { cb(pc); continue; }
        if (!((m68k_read_memory_16(pc) & 0xfe00) == 0xf200 || (pc >= trap_lo && pc < trap_hi))) return;
        cb(pc);
    }
    if (stop_now) m68k_end_timeslice();
}
unsigned char *sim_init(void (*f)(unsigned), unsigned lo, unsigned hi)
{
    cb = f; trap_lo = lo; trap_hi = hi;
    m68k_init();
    m68k_set_cpu_type(M68K_CPU_TYPE_68020);
    m68k_set_instr_hook_callback(hook);
    m68k_pulse_reset();
    return mem;
}
int sim_run(int slices) { while (slices-- && !stop_now) m68k_execute(100000); return stop_now; }
unsigned get(int r) { return m68k_get_reg(0, r); }
void set(int r, unsigned v) { m68k_set_reg(r, v); }
/* Whether the instruction Musashi runs next is traced.  It decides that before the hook; after an instruction that Python has
 * carried out (it may have taken an exception, or been an RTE) the answer is Python's.  m68ki_tracing is Musashi's own flag
 * (m68kcpu.h, the integer core). */
extern unsigned int m68ki_tracing;
void settrace(unsigned v) { m68ki_tracing = v; }
