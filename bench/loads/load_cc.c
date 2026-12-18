/* Load "cc": integer code as a C compiler makes it (pipeline study, docs/PIPELINE_STUDY.md).
 * Written for this project.  The kinds of work an Amiga C program does between system
 * calls: sorting, a symbol table with hashing and string compares, a linked list, a small
 * byte-code interpreter with a switch, number to text with divisions, a checksum by bits,
 * recursion.  Built like bench c (gcc -O2 -m68020, no library, initialised data only);
 * run() is called twice and the second pass is timed. */
#define D  __attribute__((section(".data")))
#define NI __attribute__((noinline))
typedef unsigned char u8; typedef unsigned short u16; typedef unsigned int u32;

static u32 D seed = 12345;
static NI u32 rnd(void) { seed = seed * 1103515245u + 12345u; return seed >> 8; }

/* ---- sort */
static int D tab[48] = { 1 };
static NI void qs(int *a, int lo, int hi)
{
    while (lo < hi) {
        int p = a[(lo + hi) >> 1], i = lo, j = hi, t;
        while (i <= j) {
            while (a[i] < p) i++;
            while (a[j] > p) j--;
            if (i <= j) { t = a[i]; a[i] = a[j]; a[j] = t; i++; j--; }
        }
        if (j - lo < hi - i) { qs(a, lo, j); lo = i; } else { qs(a, i, hi); hi = j; }
    }
}

/* ---- symbol table */
typedef struct sym { struct sym *next; u16 hash; u16 uses; char name[12]; } sym;
static sym  D pool[24] = { { 0 } };
static sym *D bucket[16] = { 0 };
static int  D npool = 0;
static const char *D words[12] = { "window", "screen", "gadget", "intuition", "bitmap", "rastport",
                                         "layer", "message", "library", "device", "task", "signal" };
static NI u16 hashs(const char *s) { u16 h = 0; while (*s) h = (u16)(h * 31 + (u8)*s++); return h; }
static NI int same(const char *a, const char *b) { while (*a == *b) { if (!*a) return 1; a++; b++; } return 0; }
static NI sym *look(const char *s)
{
    u16 h = hashs(s);
    sym *p;
    for (p = bucket[h & 15]; p; p = p->next) if (p->hash == h && same(p->name, s)) { p->uses++; return p; }
    if (npool == 24) return 0;
    p = &pool[npool++];
    { char *d = p->name; while ((*d++ = *s++)) ; }
    p->hash = h; p->uses = 1; p->next = bucket[h & 15]; bucket[h & 15] = p;
    return p;
}

/* ---- byte-code interpreter */
enum { PUSH, ADD, SUB, MUL, DUP, SWAP, JNZ, DEC, STORE, LOAD, HALT };
static u8 D prog[] = { PUSH, 9, STORE, 0, PUSH, 1, STORE, 1,
                             LOAD, 1, LOAD, 0, MUL, PUSH, 3, ADD, STORE, 1,
                             LOAD, 0, DEC, DUP, STORE, 0, JNZ, 8, LOAD, 1, HALT };
static int D vars[4] = { 0 };
static NI int vm(const u8 *pc0)
{
    int st[8], *sp = st, t;
    const u8 *pc = pc0;
    for (;;) {
        switch (*pc++) {
        case PUSH:  *sp++ = *pc++; break;
        case ADD:   sp--; sp[-1] += sp[0]; break;
        case SUB:   sp--; sp[-1] -= sp[0]; break;
        case MUL:   sp--; sp[-1] *= sp[0]; break;
        case DUP:   sp[0] = sp[-1]; sp++; break;
        case SWAP:  t = sp[-1]; sp[-1] = sp[-2]; sp[-2] = t; break;
        case JNZ:   t = *pc++; if (*--sp) pc = pc0 + t; break;
        case DEC:   sp[-1]--; break;
        case STORE: vars[*pc++] = *--sp; break;
        case LOAD:  *sp++ = vars[*pc++]; break;
        default:    return sp[-1];
        }
    }
}

/* ---- number to text, checksum, recursion */
static char D txt[16] = "";
static NI int utoa(u32 v, char *d)
{
    char b[12]; int n = 0, i;
    do { b[n++] = (char)('0' + v % 10); v /= 10; } while (v);
    for (i = 0; i < n; i++) d[i] = b[n - 1 - i];
    d[n] = 0;
    return n;
}
static NI u32 crc(const u8 *p, int n)
{
    u32 c = 0xFFFFFFFFu; int k;
    while (n--) { c ^= *p++; for (k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & -(c & 1)); }
    return ~c;
}
static NI int fib(int n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }

__attribute__((section(".text.entry"))) int run(void)
{
    int i, sum = 0;
    for (i = 0; i < 48; i++) tab[i] = (int)(rnd() & 1023) - 512;
    qs(tab, 0, 47);
    for (i = 1; i < 48; i++) if (tab[i - 1] > tab[i]) sum += 1000000;
    sum += tab[0] + tab[47];
    for (i = 0; i < 40; i++) { sym *p = look(words[rnd() % 12]); if (p) sum += p->uses; }
    sum += vm(prog);
    for (i = 0; i < 6; i++) sum += utoa(rnd() * 977u, txt) + txt[0];
    sum ^= (int)crc((const u8 *)words[3], 9);
    sum += fib(9);
    return sum;
}
