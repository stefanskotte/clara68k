/* tools/ide/cstress/selftest.c: every piece of gen.py and the two task routines on the core alone (the bench
 * tb_p30: memory at 0, a status written to $7F000004 ends the run), compared with the generator's model: the status
 * is 0, or the number of the first piece that gave another result (1 to NB, then NB+1 and NB+2 for the tasks'),
 * or $EE for an exception.  Session T2. */
typedef unsigned long u32;
#include "gen.h"
extern char blobs[]; extern u32 tk0(u32), tk1(u32);
u32 selftest(void)
{
    u32 k, s, sum = 0, n = 0, p, r;
    for (p = 0; p < PASSES; p++) for (k = 0; k < NB; k++) {
        u32 (*f)(u32) = (u32 (*)(u32))(blobs + k * BS);
        r = f(SEED0); if (r != want[k][0]) return k + 1; sum = (((sum << 5) | (sum >> 27)) ^ r) + n++;
        r = f(SEED1); if (r != want[k][1]) return k + 1; sum = (((sum << 5) | (sum >> 27)) ^ r) + n++;
    }
    for (s = 0; s < 8; s++) { if (tk0(s) != twant[0][s]) return NB + 1; if (tk1(s) != twant[1][s]) return NB + 2; }
    return sum == TOTAL ? 0 : NB + 3;
}
