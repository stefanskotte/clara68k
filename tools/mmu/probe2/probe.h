/* tools/mmu/probe2/probe.h: shared by main.c and harness.s (which knows these offsets). Row A20, the second probe. */
#ifndef PROBE_H
#define PROBE_H
typedef unsigned long u32;
typedef unsigned short u16;
typedef unsigned char u8;

struct ev {                     /* one exception taken by an operation: 20 bytes */
    u16 sr, fv;                 /* stacked SR; format and vector offset */
    u32 pc;
    u16 ssw, stc;               /* formats $A and $B: special status word, stage C */
    u32 fa, dob;                /* fault address (formats $2, $9: the instruction's address), data output buffer */
};
struct op {                     /* 176 bytes */
    u16 nw, flags;              /* 0, 2 */
    u16 w[12];                  /* 4: the instruction's words */
    u32 d0, d1, a0, a1;         /* 28: registers on entry */
    u32 fc;                     /* 44: SFC << 8 | DFC */
    u32 *gptr, gval;            /* 48: F_GUARD: run only if *gptr == gval, else end the list */
    u32 *poke, pokev;           /* 56: P_REPAIR: *poke = pokev.  P_COMPLETE: pokev = physical minus logical address of the code */
    u32 dib;                    /* 64: P_COMPLETE: the value a faulted read gets */
    u16 frn, ccr;               /* 68: F_FRAME keeps the frame of exception number frn (0: the first); 70: the CCR on entry */
    u32 od0, od1, oa0, oa1;     /* 72: registers afterwards */
    u16 osr, nexc;              /* 88: SR at the end; exceptions taken */
    struct ev e[4];             /* 92: the first four */
    u16 done, img;              /* 172: 1 it ran, 2 its guard said no, 0 not reached; 174: F_IMGC, F_IMGB: the word */
};
#define F_USER     0x0001       /* in user state */
#define F_TRACE    0x0002       /* with T1 set */
#define P_RTE      0x0010       /* a bus error: RTE as the frame is */
#define P_REPAIR   0x0020       /* a bus error: repair, flush, RTE */
#define P_COMPLETE 0x0030       /* a bus error: complete the cycle in the frame, RTE */
#define F_GUARD    0x0100
#define F_FRAME    0x0200       /* keep the first exception's frame whole in cap_frame */
#define F_CLRF     0x0400       /* P_COMPLETE: clear FB and FC as well as RB and RC */
#define F_NOFLUSH  0x0800       /* P_REPAIR: without the flush */
#define F_IMGC     0x1000       /* P_COMPLETE, a faulted read in a long frame: img into stage C's image, RC left alone */
#define F_IMGB     0x2000       /* the same for stage B */
#endif
