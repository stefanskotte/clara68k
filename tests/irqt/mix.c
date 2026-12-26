/* mix.c -- a compiled-C workload for the transparent-interrupt test (session A7-guru, tests/irqt/README.md).
 * Written from scratch for this project.  It is run with interrupts arriving at random clocks whose handler
 * only counts and returns: the checksum that run() returns must be the one it returns without them.
 * It is meant to make the compiler use what an operating system's code uses and bench c does not: bit fields,
 * 32x32 multiplies and 64/32 divides, MOVEM with many registers, jump tables, byte and word loops (DBcc),
 * recursion, calls through pointers, long shifts, sign extensions, list handling.
 * Everything is initialised data (no .bss), no library calls.  Linked with bench/bench_c.ld. */
#define D  __attribute__((section(".data")))
#define NI __attribute__((noinline))
typedef unsigned int u32; typedef unsigned short u16; typedef unsigned char u8; typedef unsigned long long u64;

struct bits { u32 a : 3; u32 b : 11; int c : 7; u32 d : 5; int e : 6; };
struct node { struct node *succ, *pred; u8 type; signed char pri; u16 len; u32 key; };
struct list { struct node *head, *tail, *tailpred; };

static struct bits D bf[8] = { { 1, 2, 3, 4, 5 } };
static struct node D nodes[24] = { { 0, 0, 1, 0, 0, 1 } };
static struct list D lst = { 0, 0, 0 };
static u8  D buf[200] = { 1 };
static u8  D buf2[200] = { 2 };
static u16 D wtab[64] = { 1 };
static u32 D ltab[40] = { 1 };
static u32 D seed = 0x1234567;
static u32 D acc = 0;

static NI u32 rnd(void) { seed = seed * 1103515245u + 12345u; return seed >> 3; }

static NI void newlist(struct list *l) { l->head = (struct node *)&l->tail; l->tail = 0; l->tailpred = (struct node *)&l->head; }
static NI void enqueue(struct list *l, struct node *n)
{
    struct node *p = l->head;
    while (p->succ && p->pri >= n->pri) p = p->succ;
    n->succ = p; n->pred = p->pred; p->pred->succ = n; p->pred = n;
}
static NI struct node *remhead(struct list *l)
{
    struct node *n = l->head;
    if (!n->succ) return 0;
    l->head = n->succ; n->succ->pred = (struct node *)&l->head;
    return n;
}
static NI u32 f_bits(struct bits *p, u32 v)
{
    p->a = v; p->b += v >> 3; p->c -= (int)v; p->d ^= v >> 9; p->e = p->c + p->a;
    return p->a + p->b * 3 + (u32)p->c + p->d + (u32)(p->e << 2);
}
static NI u32 f_mul(u32 a, u32 b, u32 c)
{
    u64 m = (u64)a * b + c;
    u32 d = (c | 1) & 0xFFFFF;
    u32 q = (u32)m, r = (u32)(m >> 32) % d;       /* 64 by 32: DIVU.L with a remainder register (no library call) */
    __asm__("divu.l %2,%1:%0" : "+d"(q), "+d"(r) : "d"(d));
    int s = (int)a / (int)(d | 3) + (int)b % 7;
    return q ^ r ^ (u32)s ^ (u32)(m >> 29);
}
static NI u32 f_copy(u8 *d, const u8 *s, int n)
{
    u32 x = 0;
    while (n--) { u8 c = *s++; *d++ = c ^ (u8)n; x = (x << 1 | x >> 31) + c; }
    return x;
}
static NI u32 f_words(u16 *t, int n, u16 k)
{
    u32 x = 0; int i;
    for (i = 0; i < n; i++) { t[i] = (u16)(t[i] * 5 + k + i); if ((short)t[i] < 0) x += (u32)(int)(short)t[i]; else x ^= t[i]; }
    return x;
}
static NI u32 f_sw(u32 k, u32 v)
{
    switch (k & 15) {
    case 0: return v + 17;      case 1: return v << 5;       case 2: return v >> 7;         case 3: return ~v;
    case 4: return v * 9;       case 5: return (u32)((int)v >> 3); case 6: return v ^ 0xA5A5A5A5; case 7: return v - k;
    case 8: return (v << 13) | (v >> 19); case 9: return v & 0x0FF0FF0F; case 10: return v | 0x10000001; case 11: return (u32)-(int)v;
    case 12: return v + (v >> 16); case 13: return (u32)(short)v; case 14: return (u32)(signed char)v; default: return v / 3;
    }
}
static NI u32 f_rec(u32 n, u32 a, u32 b, u32 c, u32 d)
{
    u32 l[6];
    l[0] = a + n; l[1] = b ^ n; l[2] = c - n; l[3] = d + a; l[4] = a * b; l[5] = c | d;
    if (n) return f_rec(n - 1, l[1], l[2], l[3], l[4]) + l[0] + l[5];
    return l[0] ^ l[1] ^ l[2] ^ l[3] ^ l[4] ^ l[5];
}
typedef u32 (*fn2)(u32, u32);
static NI u32 g_add(u32 a, u32 b) { return a + b; }
static NI u32 g_xor(u32 a, u32 b) { return a ^ (b << 1); }
static NI u32 g_rot(u32 a, u32 b) { b &= 31; return b ? (a << b) | (a >> (32 - b)) : a; }
static NI u32 g_min(u32 a, u32 b) { return (int)a < (int)b ? a : b; }
static const fn2 ftab[4] = { g_add, g_xor, g_rot, g_min };
static NI void f_sort(u32 *t, int n)
{
    int i, j;
    for (i = 1; i < n; i++) { u32 v = t[i]; for (j = i; j > 0 && t[j - 1] > v; j--) t[j] = t[j - 1]; t[j] = v; }
}

__attribute__((section(".text.entry"))) u32 run(void)
{
    u32 x = acc, i, r;
    struct node *n;
    newlist(&lst);
    for (i = 0; i < 24; i++) { nodes[i].pri = (signed char)(rnd() >> 5); nodes[i].key = rnd(); nodes[i].len = (u16)i; enqueue(&lst, &nodes[i]); }
    for (r = 0; r < 12; r++) {
        for (i = 0; i < 8; i++) x += f_bits(&bf[i], rnd() + x);
        x ^= f_mul(rnd(), x | 5, rnd());
        x += f_copy(buf2, buf, 150 + (int)(rnd() & 31));
        x ^= f_copy(buf + 3, buf2 + 1, 97);
        x += f_words(wtab, 64, (u16)x);
        for (i = 0; i < 20; i++) x = f_sw(rnd() >> 4, x) + i;
        x ^= f_rec(5 + (rnd() & 3), x, rnd(), 3, x >> 5);
        for (i = 0; i < 16; i++) x = ftab[(rnd() >> 7) & 3](x, rnd());
        for (i = 0; i < 40; i++) ltab[i] = rnd() ^ x;
        f_sort(ltab, 40);
        for (i = 0; i < 40; i += 7) x += ltab[i];
        while ((n = remhead(&lst)) && n->key & 3) { x += n->key + n->len + (u32)n->pri; n->pri = (signed char)(n->pri - 9); n->key >>= 1; enqueue(&lst, n); }
        if (n) { n->key = rnd() | 1; enqueue(&lst, n); }
    }
    acc = x;
    return x;
}
