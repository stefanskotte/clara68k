/*
 * musashi_run: single-instruction reference runner around the Musashi
 * 680x0 emulator (MIT licence, built from ~/Devel/m68k-ref/Musashi, not
 * copied here).  Reads test records (see tests/FORMAT.md), runs exactly
 * one instruction (or one interrupt acceptance) per record as a 68020,
 * and writes the records back with the results appended.
 *
 * This file is original work for the clean-room 68020 project.  It uses
 * Musashi only through its public API plus, from its internal header,
 * the "stopped" flag, the reset cycle counter and the function that
 * checks for a pending interrupt.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <ctype.h>
#include "m68k.h"
#include "m68kcpu.h"

/* ---------------------------------------------------------------- memory */

#define PAGE_BITS 8
#define PAGE_SIZE (1u << PAGE_BITS)
#define NBUCKET 4096

typedef struct page {
    uint32_t tag;                 /* addr >> PAGE_BITS */
    struct page *next;
    uint8_t data[PAGE_SIZE];
    uint8_t written[PAGE_SIZE];   /* 1 = written by the CPU in this test */
} page_t;

static page_t *bucket[NBUCKET];
static uint32_t mem_seed;
static int logging;               /* 1 while the CPU is running */

/* Default content of a byte nobody has set: a fixed hash of seed and
 * address.  Documented in tests/FORMAT.md; a test bench must use the
 * same function. */
static uint8_t mem_default(uint32_t seed, uint32_t addr)
{
    uint32_t x = addr + seed * 0x9E3779B9u;
    x ^= x >> 16; x *= 0x7FEB352Du;
    x ^= x >> 15; x *= 0x846CA68Bu;
    x ^= x >> 16;
    return (uint8_t)x;
}

static page_t *get_page(uint32_t addr)
{
    uint32_t tag = addr >> PAGE_BITS;
    uint32_t b = (tag * 2654435761u) >> 20;
    page_t *p;
    for (p = bucket[b]; p; p = p->next)
        if (p->tag == tag) return p;
    p = malloc(sizeof *p);
    p->tag = tag;
    for (uint32_t i = 0; i < PAGE_SIZE; i++)
        p->data[i] = mem_default(mem_seed, (tag << PAGE_BITS) | i);
    memset(p->written, 0, sizeof p->written);
    p->next = bucket[b];
    bucket[b] = p;
    return p;
}

static void mem_clear(void)
{
    for (int b = 0; b < NBUCKET; b++) {
        page_t *p = bucket[b];
        while (p) { page_t *n = p->next; free(p); p = n; }
        bucket[b] = NULL;
    }
}

static uint8_t rd8(uint32_t a) { return get_page(a)->data[a & (PAGE_SIZE - 1)]; }
static void wr8(uint32_t a, uint8_t v)
{
    page_t *p = get_page(a);
    p->data[a & (PAGE_SIZE - 1)] = v;
    if (logging) p->written[a & (PAGE_SIZE - 1)] = 1;
}

unsigned int m68k_read_memory_8(unsigned int a)  { return rd8(a); }
unsigned int m68k_read_memory_16(unsigned int a) { return (rd8(a) << 8) | rd8(a + 1); }
unsigned int m68k_read_memory_32(unsigned int a)
{ return ((uint32_t)rd8(a) << 24) | (rd8(a + 1) << 16) | (rd8(a + 2) << 8) | rd8(a + 3); }
unsigned int m68k_read_disassembler_8(unsigned int a)  { return rd8(a); }
unsigned int m68k_read_disassembler_16(unsigned int a) { return m68k_read_memory_16(a); }
unsigned int m68k_read_disassembler_32(unsigned int a) { return m68k_read_memory_32(a); }
void m68k_write_memory_8(unsigned int a, unsigned int v)  { wr8(a, v); }
void m68k_write_memory_16(unsigned int a, unsigned int v) { wr8(a, v >> 8); wr8(a + 1, v); }
void m68k_write_memory_32(unsigned int a, unsigned int v)
{ wr8(a, v >> 24); wr8(a + 1, v >> 16); wr8(a + 2, v >> 8); wr8(a + 3, v); }

/* -------------------------------------------------------------- callbacks */

static int n_instr, n_reset;

void run_instr_hook(unsigned int pc)
{
    (void)pc;
    if (++n_instr > 1) m68k_end_timeslice();
}
void run_reset_hook(void) { n_reset++; }
int run_int_ack(int level) { (void)level; return M68K_INT_ACK_AUTOVECTOR; }

/* ---------------------------------------------------------------- records */

enum { R_D0, R_A0 = 8, R_USP = 15, R_ISP, R_MSP, R_SR, R_PC, R_VBR, R_SFC,
       R_DFC, R_CACR, R_CAAR, NREG };

static void set_state(const uint32_t *r)
{
    for (int i = 0; i < 8; i++) m68k_set_reg(M68K_REG_D0 + i, r[R_D0 + i]);
    m68k_set_reg(M68K_REG_SR, r[R_SR]);
    for (int i = 0; i < 7; i++) m68k_set_reg(M68K_REG_A0 + i, r[R_A0 + i]);
    m68k_set_reg(M68K_REG_USP, r[R_USP]);
    m68k_set_reg(M68K_REG_ISP, r[R_ISP]);
    m68k_set_reg(M68K_REG_MSP, r[R_MSP]);
    m68k_set_reg(M68K_REG_VBR, r[R_VBR]);
    m68k_set_reg(M68K_REG_SFC, r[R_SFC]);
    m68k_set_reg(M68K_REG_DFC, r[R_DFC]);
    m68k_set_reg(M68K_REG_CACR, r[R_CACR]);
    m68k_set_reg(M68K_REG_CAAR, r[R_CAAR]);
    m68k_set_reg(M68K_REG_PC, r[R_PC]);
}

static void get_state(uint32_t *r)
{
    for (int i = 0; i < 8; i++) r[R_D0 + i] = m68k_get_reg(NULL, M68K_REG_D0 + i);
    for (int i = 0; i < 7; i++) r[R_A0 + i] = m68k_get_reg(NULL, M68K_REG_A0 + i);
    r[R_USP] = m68k_get_reg(NULL, M68K_REG_USP);
    r[R_ISP] = m68k_get_reg(NULL, M68K_REG_ISP);
    r[R_MSP] = m68k_get_reg(NULL, M68K_REG_MSP);
    r[R_SR] = m68k_get_reg(NULL, M68K_REG_SR);
    r[R_PC] = m68k_get_reg(NULL, M68K_REG_PC);
    r[R_VBR] = m68k_get_reg(NULL, M68K_REG_VBR);
    r[R_SFC] = m68k_get_reg(NULL, M68K_REG_SFC);
    r[R_DFC] = m68k_get_reg(NULL, M68K_REG_DFC);
    r[R_CACR] = m68k_get_reg(NULL, M68K_REG_CACR);
    r[R_CAAR] = m68k_get_reg(NULL, M68K_REG_CAAR);
}

static int hexbytes(const char *s, uint32_t addr, int is_code,
                    uint32_t *code_lo, uint32_t *code_hi)
{
    int n = 0;
    while (isxdigit((unsigned char)s[0]) && isxdigit((unsigned char)s[1])) {
        unsigned v;
        sscanf(s, "%2x", &v);
        wr8(addr + n, (uint8_t)v);
        s += 2; n++;
    }
    if (is_code) { *code_lo = addr; *code_hi = addr + n; }
    return n;
}

static int cmp_u32(const void *a, const void *b)
{
    uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
    return x < y ? -1 : x > y;
}

static void emit_writes(FILE *out, uint32_t code_lo, uint32_t code_hi, int *smc)
{
    static uint32_t *addrs; static size_t cap;
    size_t n = 0;
    for (int b = 0; b < NBUCKET; b++)
        for (page_t *p = bucket[b]; p; p = p->next)
            for (uint32_t i = 0; i < PAGE_SIZE; i++)
                if (p->written[i]) {
                    if (n == cap) { cap = cap ? cap * 2 : 256; addrs = realloc(addrs, cap * sizeof *addrs); }
                    addrs[n++] = (p->tag << PAGE_BITS) | i;
                }
    qsort(addrs, n, sizeof *addrs, cmp_u32);
    for (size_t i = 0; i < n; ) {
        size_t j = i;
        fprintf(out, "W %08X ", addrs[i]);
        while (j < n && addrs[j] == addrs[i] + (uint32_t)(j - i)) {
            /* the 16 bytes after the instruction count as code too: a
             * core with prefetch may already have read them */
            if ((uint32_t)(addrs[j] - code_lo) < (code_hi - code_lo) + 16u) *smc = 1;
            fprintf(out, "%02X", rd8(addrs[j]));
            j++;
        }
        fputc('\n', out);
        i = j;
    }
}

int main(int argc, char **argv)
{
    FILE *in = stdin, *out = stdout;
    if (argc > 1 && !(in = fopen(argv[1], "r"))) { perror(argv[1]); return 1; }
    if (argc > 2 && !(out = fopen(argv[2], "w"))) { perror(argv[2]); return 1; }

    m68k_init();
    m68k_set_cpu_type(M68K_CPU_TYPE_68020);
    m68k_set_int_ack_callback(run_int_ack);
    m68k_set_instr_hook_callback(run_instr_hook);
    m68k_set_reset_instr_callback(run_reset_hook);

    static char line[1 << 16];
    uint32_t reg[NREG], fin[NREG], hbase = 0, code_lo = 0, code_hi = 0;
    int have_v = 0, irq = 0, in_rec = 0;
    long nrec = 0;

    while (fgets(line, sizeof line, in)) {
        char *p = line;
        if (*p == '\n' || *p == '#') { fputs(line, out); continue; }
        if (*p == 'T') {
            mem_clear();
            mem_seed = 0; have_v = 0; irq = 0; in_rec = 1;
            code_lo = code_hi = 0;
            fputs(line, out);
        } else if (*p == 'S') {
            mem_seed = (uint32_t)strtoul(p + 1, NULL, 16);
            mem_clear();
            fputs(line, out);
        } else if (*p == 'R') {
            char *q = p + 1;
            for (int i = 0; i < NREG; i++) reg[i] = (uint32_t)strtoul(q, &q, 16);
            fputs(line, out);
        } else if (*p == 'V') {
            /* needs the R line first: the table sits at VBR */
            hbase = (uint32_t)strtoul(p + 1, NULL, 16);
            have_v = 1;
            for (uint32_t n = 0; n < 256; n++)
                m68k_write_memory_32(reg[R_VBR] + 4 * n, hbase + 8 * n);
            fputs(line, out);
        } else if (*p == 'M' || *p == 'C') {
            char *q;
            uint32_t a = (uint32_t)strtoul(p + 1, &q, 16);
            while (*q == ' ') q++;
            hexbytes(q, a, *p == 'C', &code_lo, &code_hi);
            fputs(line, out);
        } else if (*p == 'Q') {
            irq = atoi(p + 1);
            fputs(line, out);
        } else if (*p == '.') {
            if (!in_rec) continue;
            in_rec = 0;
            logging = 0;
            /* reset reads vectors 0 and 1 from memory; harmless */
            m68k_pulse_reset();
            m68ki_cpu.reset_cycles = 0;
            set_state(reg);
            n_instr = 0; n_reset = 0;
            logging = 1;
            int taken = 0;
            if (irq) {
                /* Interrupt recognised at the instruction boundary before
                 * the instruction: if it is accepted the record ends
                 * after exception processing, with no instruction run. */
                uint32_t isp0 = m68k_get_reg(NULL, M68K_REG_ISP);
                uint32_t msp0 = m68k_get_reg(NULL, M68K_REG_MSP);
                m68k_set_irq(irq);
                m68ki_check_interrupts();
                taken = m68k_get_reg(NULL, M68K_REG_ISP) != isp0 ||
                        m68k_get_reg(NULL, M68K_REG_MSP) != msp0;
            }
            if (!taken) m68k_execute(1);
            logging = 0;
            get_state(fin);
            /* F lists only the registers whose value changed */
            static const char *rname[NREG] = {
                "d0","d1","d2","d3","d4","d5","d6","d7",
                "a0","a1","a2","a3","a4","a5","a6","usp","isp","msp",
                "sr","pc","vbr","sfc","dfc","cacr","caar" };
            fprintf(out, "F");
            for (int i = 0; i < NREG; i++)
                if (fin[i] != reg[i])
                    fprintf(out, i == R_SR ? " %s=%04X" : " %s=%08X", rname[i], fin[i]);
            fputc('\n', out);
            int smc = 0;
            emit_writes(out, code_lo, code_hi, &smc);
            /* which exception?  The handler addresses are unique. */
            uint32_t d = fin[R_PC] - hbase;
            if (have_v && d < 256 * 8 && (d & 7) == 0) fprintf(out, "E %u\n", d / 8);
            else fprintf(out, "E -\n");
            fprintf(out, "X");
            if (m68ki_cpu.stopped) fprintf(out, " stopped");
            if (n_reset) fprintf(out, " reset=%d", n_reset);
            if (smc) fprintf(out, " smc");
            if (fin[R_PC] & 1) fprintf(out, " oddpc");
            if (n_instr > 1) fprintf(out, " multi");
            fputc('\n', out);
            fputs(".\n", out);
            m68k_set_irq(0);
            nrec++;
        } else {
            fputs(line, out);   /* unknown lines pass through (e.g. N notes) */
        }
    }
    fprintf(stderr, "musashi_run: %ld records\n", nrec);
    return 0;
}
