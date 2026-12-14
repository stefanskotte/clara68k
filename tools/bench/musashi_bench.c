/*
 * musashi_bench: runs bench c on the Musashi oracle and writes a trace of
 * the timed pass, one line per instruction.  Original work for the
 * clean-room 68020 project; Musashi (MIT licence) is used through its
 * public API only and is built from ~/Devel/m68k-ref/Musashi.
 *
 * The program image is loaded at $08010000.  run() is called twice, as
 * CLAUDE.md says; only the second call is traced.  The stack pointer
 * starts long-aligned at $08030000.
 *
 * Trace line:  pc len w0 w1 ... | R addr size | W addr size ...
 *   pc, addr: hex.  len: instruction length in bytes.  w*: its words.
 *   R/W: one data access (not an instruction-stream read), size 1/2/4.
 * Last line:   # result d0=<hex> instructions=<n>
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "m68k.h"

#define BASE   0x08000000u
#define MSIZE  0x00040000u
#define LOAD   0x08010000u
#define STACK  0x08030000u
#define STOP   0x08000100u      /* run() returns here */

static uint8_t mem[MSIZE];
static FILE *trace;
static int tracing, done, pass;
static unsigned long n_instr;
static char accbuf[4096];
static int acclen;
static uint32_t cur_pc;
static int have_cur;

static uint8_t low[8];           /* the reset vectors at address 0 */
static uint8_t *at(unsigned a)
{
    if (a < 8) return &low[a];
    if (a - BASE >= MSIZE) { fprintf(stderr, "access outside memory: %08x\n", a); exit(2); }
    return &mem[a - BASE];
}
static unsigned r8(unsigned a)  { return *at(a); }
static unsigned r16(unsigned a) { return (r8(a) << 8) | r8(a + 1); }
static unsigned r32(unsigned a) { return (r16(a) << 16) | r16(a + 2); }
static void w8(unsigned a, unsigned v)  { *at(a) = (uint8_t)v; }
static void w16(unsigned a, unsigned v) { w8(a, v >> 8); w8(a + 1, v); }
static void w32(unsigned a, unsigned v) { w16(a, v >> 16); w16(a + 2, v); }

static void acc(char k, unsigned a, int s)
{
    if (tracing && have_cur)
        acclen += snprintf(accbuf + acclen, sizeof accbuf - acclen, " | %c %08x %d", k, a, s);
}

unsigned int m68k_read_memory_8(unsigned int a)  { acc('R', a, 1); return r8(a); }
unsigned int m68k_read_memory_16(unsigned int a) { acc('R', a, 2); return r16(a); }
unsigned int m68k_read_memory_32(unsigned int a) { acc('R', a, 4); return r32(a); }
void m68k_write_memory_8(unsigned int a, unsigned int v)  { acc('W', a, 1); w8(a, v); }
void m68k_write_memory_16(unsigned int a, unsigned int v) { acc('W', a, 2); w16(a, v); }
void m68k_write_memory_32(unsigned int a, unsigned int v) { acc('W', a, 4); w32(a, v); }
/* instruction stream reads: not data accesses */
unsigned int m68k_read_immediate_16(unsigned int a) { return r16(a); }
unsigned int m68k_read_immediate_32(unsigned int a) { return r32(a); }
/* PC-relative data reads are data accesses (program space) */
unsigned int m68k_read_pcrelative_8(unsigned int a)  { acc('R', a, 1); return r8(a); }
unsigned int m68k_read_pcrelative_16(unsigned int a) { acc('R', a, 2); return r16(a); }
unsigned int m68k_read_pcrelative_32(unsigned int a) { acc('R', a, 4); return r32(a); }
unsigned int m68k_read_disassembler_8(unsigned int a)  { return r8(a); }
unsigned int m68k_read_disassembler_16(unsigned int a) { return r16(a); }
unsigned int m68k_read_disassembler_32(unsigned int a) { return r32(a); }

static void flush_line(void)
{
    char dis[256];
    if (!have_cur) return;
    unsigned len = m68k_disassemble(dis, cur_pc, M68K_CPU_TYPE_68020);
    fprintf(trace, "%08x %u", cur_pc, len);
    for (unsigned i = 0; i < len; i += 2) fprintf(trace, " %04x", r16(cur_pc + i));
    fprintf(trace, "%s\n", accbuf);
    have_cur = 0;
}

void bench_instr_hook(unsigned int pc)
{
    if (tracing) flush_line();
    if (pc == STOP) { done = 1; m68k_end_timeslice(); return; }
    if (tracing) { cur_pc = pc; have_cur = 1; acclen = 0; accbuf[0] = 0; n_instr++; }
}

static uint32_t call_run(void)
{
    m68k_set_reg(M68K_REG_SP, STACK - 4);
    w32(STACK - 4, STOP);
    m68k_set_reg(M68K_REG_PC, LOAD);
    done = 0;
    while (!done) m68k_execute(1000);
    return m68k_get_reg(NULL, M68K_REG_D0);
}

int main(int argc, char **argv)
{
    /* a third argument "1" traces the first pass instead (to compare with a core that cannot finish yet) */
    if (argc != 3 && argc != 4) { fprintf(stderr, "usage: musashi_bench bench_c.bin trace.txt [1]\n"); return 1; }
    int first = argc == 4 && argv[3][0] == '1';
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 1; }
    size_t n = fread(&mem[LOAD - BASE], 1, MSIZE - (LOAD - BASE), f);
    fclose(f);
    trace = fopen(argv[2], "w");
    if (!trace) { perror(argv[2]); return 1; }
    w32(0, STACK); w32(4, STOP);                      /* reset vectors */
    w16(STOP, 0x60FE);                               /* bra.s to itself */
    m68k_init();
    m68k_set_cpu_type(M68K_CPU_TYPE_68020);
    m68k_set_instr_hook_callback(bench_instr_hook);
    m68k_pulse_reset();
    tracing = first;
    uint32_t r1 = call_run();
    tracing = !first; pass = 2;
    uint32_t r2 = call_run();
    fprintf(trace, "# result d0=%08x instructions=%lu first_pass_d0=%08x image_bytes=%zu\n",
            r2, n_instr, r1, n);
    fclose(trace);
    printf("pass 1 d0=%08x, pass 2 d0=%08x, %lu instructions traced\n", r1, r2, n_instr);
    return 0;
}
