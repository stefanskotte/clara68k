/*
 * musashi_prog: runs a directed test program on the Musashi oracle, with
 * the small set of test devices that tb/tb_core.cpp also has, and prints
 * the program's log.  Original work for the clean-room 68020 project;
 * Musashi (MIT licence) is built from ~/Devel/m68k-ref/Musashi and used
 * through its public API plus, from its internal header, the "stopped"
 * flag.
 *
 * Memory: 256 KiB at $08000000, the image at $08010000, the reset
 * vectors at address 0.  run() is called once with a return address of
 * $08000100.
 *
 * Test devices (bytes, written by the program):
 *   $08000300  interrupt level driven on IPL from now on (0-7)
 *   $08000301  answer to an interrupt acknowledge: 0 autovector,
 *              1 the vector number in $08000302, 2 bus error (spurious)
 *   $08000302  vector number for mode 1
 *   $08000303  a level to drive on IPL once the processor has stopped
 *              (STOP); used once, then cleared
 * The program only raises a level while the mask in SR blocks it, or
 * through $08000303, so that the instruction boundary at which the
 * interrupt is taken is the same on every implementation.
 *
 * Output: d0, the number of RESET instructions, and the log: the long
 * words from $08020000 up to (not including) $08020000 + d0.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "m68k.h"
#include "m68kcpu.h"

#define BASE   0x08000000u
#define MSIZE  0x00040000u
#define LOAD   0x08010000u
#define STACK  0x08030000u
#define STOP   0x08000100u
#define DEV    0x08000300u
#define LOGA   0x08020000u

static uint8_t mem[MSIZE];
static uint8_t low[8];
static int done, resets;

static void dump_log(unsigned bytes)
{
    /* when the length is not known (after a failure), the log ends at its last non-zero byte */
    if (bytes == 0x8000) {
        bytes = 0x4000;                 /* the stacks of the test programs lie above this */
        while (bytes > 0 && mem[LOGA - BASE + bytes - 1] == 0) bytes--;
        bytes = (bytes + 3) & ~3u;
    }
    for (unsigned a = 0; a + 4 <= bytes && a < 0x8000; a += 4) {
        unsigned o = LOGA - BASE + a;
        unsigned v = (mem[o] << 24) | (mem[o + 1] << 16) | (mem[o + 2] << 8) | mem[o + 3];
        printf("%03x: %08x\n", a, v);
    }
}

/* Bus error devices (S4e), as in tb/tb_core.cpp: accesses to $08038000-$0803FFFF end with a
 * bus error while $08000304 is not zero (255: always; $81: the next write only; other numbers
 * count down).  Musashi is told with m68k_pulse_bus_error().  It has no separate instruction
 * fetch fault and no halted state that this runner resets, so $08000305-7 do nothing here. */
static int fault_hit(unsigned a, int write)
{
    if (a < 0x08038000u || a >= 0x08040000u) return 0;
    uint8_t *c = &mem[DEV + 4 - BASE];
    if (!*c) return 0;
    if (*c == 0x81) { if (!write) return 0; *c = 0; return 1; }
    if (*c != 255) (*c)--;
    return 1;
}
/* A window whose contents depend on a register and on the mode (A14b), as in tb/tb_core.cpp: $08034000-$080340FF
 * shows the 256 bytes above it instead of its own while bit 0 of $08000314 is set, or while bit 1 is set and the
 * processor is in supervisor mode (both: its own again).  The RESET instruction clears the register. */
#define BANK   (DEV + 0x14)
#define WIN    0x08034000u
static uint8_t *at(unsigned a)
{
    if (a < 8) return &low[a];
    if (a - WIN < 0x100) {
        unsigned b = mem[BANK - BASE], sup = (m68k_get_reg(NULL, M68K_REG_SR) >> 13) & 1;
        if ((b ^ ((b >> 1) & sup)) & 1) a += 0x100;
    }
    if (a - BASE >= MSIZE) {
        fprintf(stderr, "access outside memory: %08x (pc %08x, instruction at %08x)\n", a,
                m68k_get_reg(NULL, M68K_REG_PC), m68k_get_reg(NULL, M68K_REG_PPC));
        dump_log(0x8000);
        exit(2);
    }
    return &mem[a - BASE];
}
static unsigned r8(unsigned a)  { return *at(a); }
static unsigned r16(unsigned a) { return (r8(a) << 8) | r8(a + 1); }
static unsigned r32(unsigned a) { return (r16(a) << 16) | r16(a + 2); }
static void w8(unsigned a, unsigned v)
{
    *at(a) = (uint8_t)v;
    if (a == DEV) m68k_set_irq(v & 7);
}
static void w16(unsigned a, unsigned v) { w8(a, v >> 8); w8(a + 1, v); }
static void w32(unsigned a, unsigned v) { w16(a, v >> 16); w16(a + 2, v); }

unsigned int m68k_read_memory_8(unsigned int a)  { if (fault_hit(a, 0)) { m68k_pulse_bus_error(); return 0; } return r8(a); }
unsigned int m68k_read_memory_16(unsigned int a) { if (fault_hit(a, 0)) { m68k_pulse_bus_error(); return 0; } return r16(a); }
unsigned int m68k_read_memory_32(unsigned int a) { if (fault_hit(a, 0)) { m68k_pulse_bus_error(); return 0; } return r32(a); }
void m68k_write_memory_8(unsigned int a, unsigned int v)  { if (fault_hit(a, 1)) { m68k_pulse_bus_error(); return; } w8(a, v); }
void m68k_write_memory_16(unsigned int a, unsigned int v) { if (fault_hit(a, 1)) { m68k_pulse_bus_error(); return; } w16(a, v); }
void m68k_write_memory_32(unsigned int a, unsigned int v) { if (fault_hit(a, 1)) { m68k_pulse_bus_error(); return; } w32(a, v); }
unsigned int m68k_read_disassembler_8(unsigned int a)  { return r8(a); }
unsigned int m68k_read_disassembler_16(unsigned int a) { return r16(a); }
unsigned int m68k_read_disassembler_32(unsigned int a) { return r32(a); }

static int int_ack(int level)
{
    (void)level;
    unsigned mode = mem[DEV + 1 - BASE];
    return mode == 0 ? M68K_INT_ACK_AUTOVECTOR : mode == 1 ? mem[DEV + 2 - BASE] : M68K_INT_ACK_SPURIOUS;
}
static void reset_hook(void) { resets++; mem[BANK - BASE] = 0; }
static void instr_hook(unsigned int pc)
{
    if (pc == STOP) { done = 1; m68k_end_timeslice(); }
}

int main(int argc, char **argv)
{
    if (argc != 2) { fprintf(stderr, "usage: musashi_prog image.bin\n"); return 1; }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 1; }
    size_t n = fread(&mem[LOAD - BASE], 1, MSIZE - (LOAD - BASE), f);
    (void)n;
    fclose(f);
    low[0] = STACK >> 24; low[1] = (uint8_t)(STACK >> 16); low[2] = (uint8_t)(STACK >> 8); low[3] = (uint8_t)STACK;
    low[4] = STOP >> 24;  low[5] = (uint8_t)(STOP >> 16);  low[6] = (uint8_t)(STOP >> 8);  low[7] = (uint8_t)STOP;
    mem[STOP - BASE] = 0x60; mem[STOP - BASE + 1] = 0xFE;
    m68k_init();
    m68k_set_cpu_type(M68K_CPU_TYPE_68020);
    m68k_set_instr_hook_callback(instr_hook);
    m68k_set_int_ack_callback(int_ack);
    m68k_set_reset_instr_callback(reset_hook);
    m68k_pulse_reset();
    m68k_set_reg(M68K_REG_SP, STACK - 4);
    w32(STACK - 4, STOP);
    m68k_set_reg(M68K_REG_PC, LOAD);
    long guard = 0;
    while (!done) {
        m68k_execute(1);
        if (CPU_STOPPED) {
            unsigned lvl = mem[DEV + 3 - BASE];
            if (!lvl) { printf("FAIL: stopped and nothing will wake it\n"); return 1; }
            mem[DEV + 3 - BASE] = 0;
            w8(DEV, lvl);
        }
        if (++guard > 10000000) { printf("FAIL: did not finish\n"); return 1; }
    }
    unsigned d0 = m68k_get_reg(NULL, M68K_REG_D0);
    printf("d0=%08x\nresets=%d\n", d0, resets);
    dump_log(d0);
    return 0;
}
