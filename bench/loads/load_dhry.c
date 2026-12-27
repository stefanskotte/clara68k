/* Load "dhry": a load in the style of the well-known synthetic integer benchmark that the Amiga's
 * system information programs print a number for (session P1, docs/LOG.md of 27 December 2026).
 * Written for this project from general knowledge of what such a benchmark does; no benchmark's
 * source was copied.  One turn of its loop: a record copied to another through pointers, fields
 * of both changed, an enumeration tested in a switch, two strings of 30 characters copied and
 * compared, a character function, a small array and an array of arrays indexed and written,
 * global variables, integer arithmetic with one multiplication and one division, and about a
 * dozen calls of small procedures with values and addresses as arguments.
 * Built like bench c (gcc -O2 -m68020, no library, initialised data only); run() is called twice
 * and the second pass is timed. */
#define D  __attribute__((section(".data")))
#define NI __attribute__((noinline))
typedef enum { K_A, K_B, K_C, K_D, K_E } kind;
typedef struct rec {
    struct rec *next;
    kind        what;
    kind        sub;
    int         num;
    char        text[31];
} rec;

static rec  D r1 = { 0 }, D r2 = { 0 };
static rec *D gp = 0, *D gnext = 0;
static int  D gint = 0;
static char D gc1 = 0, D gc2 = 0;
static int  D gbool = 0;
static int  D arr1[50] = { 0 };
static int  D arr2[50][50] = { { 0 } };
static char D s_one[31] = "A LOAD IN THAT STYLE, 1ST TEXT";
static char D s_two[31] = "A LOAD IN THAT STYLE, 2ND TEXT";
static char D s_three[31] = "A LOAD IN THAT STYLE, 3RD TEXT";

static NI char *scopy(char *d, const char *s) { char *r = d; while ((*d++ = *s++) != 0) ; return r; }
static NI int scomp(const char *a, const char *b)
{
    while (*a == *b) { if (!*a) return 0; a++; b++; }
    return (unsigned char)*a - (unsigned char)*b;
}
static NI int is_c(kind k) { return k == K_C; }
static NI kind pick(char a, char b) { char c = a; return c != b ? K_A : (gc1 = c, K_B); }
static NI void p7(int a, int b, int *out) { *out = b + a + 2; }
static NI void p6(kind k, kind *out)
{
    *out = k;
    if (!is_c(k)) *out = K_D;
    switch (k) {
    case K_A: *out = K_A; break;
    case K_B: *out = gint > 100 ? K_A : K_D; break;
    case K_C: *out = K_B; break;
    case K_D: break;
    case K_E: *out = K_C; break;
    }
}
static NI void p3(rec **pp) { if (gp) *pp = gp->next; p7(10, gint, &gp->num); }
static NI void p1(rec *p)
{
    rec *n = p->next;
    *p->next = *gp;
    p->num = 5;
    n->num = p->num;
    n->next = p->next;
    p3(&n->next);
    if (n->what == K_A) {
        n->num = 6;
        p6(p->sub, &n->sub);
        n->next = gp->next;
        p7(n->num, 10, &n->num);
    } else
        *p = *p->next;
}
static NI void p2(int *x)
{
    int a = *x + 10; kind k = K_B;
    do {
        if (gc1 == 'A') { a--; *x = a - gint; k = K_A; }
    } while (k != K_A);
}
static NI void p4(void) { int b = gc1 == 'A'; gbool = b | gbool; gc2 = 'B'; }
static NI void p5(void) { gc1 = 'A'; gbool = 0; }
static NI void p8(int *a1, int a2[][50], int v1, int v2)
{
    int i, k = v1 + 5;
    a1[k] = v2; a1[k + 1] = a1[k]; a1[k + 30] = k;
    for (i = k; i <= k + 1; i++) a2[k][i] = k;
    a2[k][k - 1] += 1;
    a2[k + 20][k] = a1[k];
    gint = 5;
}
static NI int f2(const char *a, const char *b)
{
    int i = 2; char c = 0;
    while (i <= 2) if (pick(a[i], b[i + 1]) == K_A) { c = 'A'; i++; }
    if (c >= 'W' && c < 'Z') i = 7;
    if (c == 'R') return 1;
    if (scomp(a, b) > 0) { i += 7; gint = i; return 1; }
    return 0;
}

__attribute__((section(".text.entry"))) unsigned run(void)
{
    char t1[31], t2[31];
    int i1, i2, i3, n, turn;
    kind k;
    char c;
    unsigned sum = 0;

    gnext = &r2; gp = &r1;
    gp->next = gnext; gp->what = K_A; gp->sub = K_C; gp->num = 40;
    scopy(gp->text, s_one);
    scopy(t1, s_two);
    arr2[8][7] = 10;
    for (turn = 1; turn <= 60; turn++) {
        p5(); p4();
        i1 = 2; i2 = 3;
        scopy(t2, s_three);
        k = K_B;
        gbool = !f2(t1, t2);
        while (i1 < i2) { i3 = 5 * i1 - i2; p7(i1, i2, &i3); i1++; }
        p8(arr1, arr2, i1, i3);
        p1(gp);
        for (c = 'A'; c <= gc2; c++)
            if (k == pick(c, 'C')) { p6(K_A, &k); scopy(t2, s_two); i2 = turn; gint = turn; }
        i2 = i2 * i1;
        i1 = i2 / i3;
        i2 = 7 * (i2 - i3) - i1;
        p2(&i1);
        n = i1 + i2 + i3 + gint + gbool + arr1[8] + arr2[8][7] + gp->num + gnext->num + (int)k;
        sum = (sum << 1 | sum >> 31) ^ (unsigned)n ^ (unsigned char)t2[21];
    }
    return sum;
}
