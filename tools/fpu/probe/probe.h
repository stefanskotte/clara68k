/* tools/fpu/probe/probe.h: shared by main.c and the generated table (session A10, part 2). */
#ifndef PROBE_H
#define PROBE_H
typedef unsigned long u32;
typedef unsigned short u16;
typedef unsigned char u8;

/* What an instruction starts from and what it leaves. harness.s knows these offsets. */
struct ctx {
    u32 fpcr, fpsr, fpiar;
    u32 fp[3][3];               /* FP0, FP1, FP2 */
    u32 mem[6];                 /* memory operand, (A0) */
    u32 d0;
};
struct pend {                   /* offsets 0, 4, 80, 84 */
    void (*stub)(void);
    struct ctx c;
    u32 fnop, spare;
    u32 guard[32];              /* should an odd FMOVEM write more than the 24 bytes of mem, it lands here */
};

/* Which results a probe shows and compares. */
#define S_FP0   1
#define S_FP1   2
#define S_MEM   4               /* the first 12 bytes */
#define S_FPSR  8
#define S_D0    16
#define S_IAR   32              /* FPIAR: 0 or the stub's address, printed as 0 or 1 */
#define S_VEC   64              /* vector offset of the exception taken, 0 for none (supervisor probes) */
#define S_EXCOP 128             /* exceptional operand of the state frame */
#define S_LINEF 256             /* the case has to end in the line-F trap at its first instruction */

#define K_EXACT 0               /* expected value from the specification: OK or DIFF */
#define K_NEAR  1               /* as K_EXACT, but FP0 may be 2048 units of extended off: NEAR n */
#define K_INFO  2               /* the specification promises nothing: value shown beside our choice */

struct probe {
    const char *name;
    void (*stub)(void);
    u16 show, kind;
    u16 super, at;              /* super 1: run in supervisor state with its exception taken; at 1: the stacked PC is the case's own instruction (BSUN), 0: the next FP instruction */
    struct ctx in;
    struct ctx ex;              /* expected; only what `show` names */
    u32 vec, excop[3];          /* format and vector offset of the exception's stack frame, 0 for none */
};
extern const struct probe probes[];
extern const u32 nprobes;
extern const u32 predexp[16][2];    /* predicates true, predicates that set BSUN, for each set of condition codes */
#endif
