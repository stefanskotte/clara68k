/* Load "fp": floating-point code as a C compiler makes it for a 68882 (pipeline study,
 * docs/PIPELINE_STUDY.md).  Written for this project.  A 4 x 4 matrix product, a
 * polynomial by Horner's rule, vector lengths with a square root and a division, and an
 * escape-time loop, all in double precision; integer loop control and array indexing
 * between the FP instructions, as in real programs.  Built with gcc -O2 -m68020 -m68881. */
#define D  __attribute__((section(".data")))
#define NI __attribute__((noinline))
static double D ma[4][4] = { { 1.5, 2.0, -0.5, 0.25 }, { 0.0, 1.0, 3.0, -2.0 }, { 4.0, -1.0, 0.5, 1.0 }, { 2.5, 0.75, -3.0, 1.0 } };
static double D mb[4][4] = { { 0.5, -1.0, 2.0, 0.0 }, { 1.0, 1.0, -1.0, 3.0 }, { -2.0, 0.5, 0.25, 1.0 }, { 0.0, 2.0, 1.0, -0.5 } };
static double D mc[4][4] = { { 1.0 } };
static double D co[8] = { 1.0, -0.5, 0.25, -0.125, 0.0625, -0.03125, 0.015625, -0.0078125 };
static double D vx[8] = { 3.0, 1.0, -2.0, 5.0, 0.5, -1.5, 4.0, 2.0 };
static double D vy[8] = { 4.0, 2.0, 1.0, -12.0, 1.5, 2.5, -3.0, 0.5 };
static double D vr[8] = { 1.0 };

static NI void mmul(double c[4][4], double a[4][4], double b[4][4])
{
    int i, j, k;
    for (i = 0; i < 4; i++) for (j = 0; j < 4; j++) {
        double s = 0.0;
        for (k = 0; k < 4; k++) s += a[i][k] * b[k][j];
        c[i][j] = s;
    }
}
static NI double horner(const double *c, int n, double x)
{
    double s = c[n - 1];
    int i;
    for (i = n - 2; i >= 0; i--) s = s * x + c[i];
    return s;
}
static NI void norms(double *r, const double *x, const double *y, int n)
{
    int i;
    for (i = 0; i < n; i++) { double l = __builtin_sqrt(x[i] * x[i] + y[i] * y[i]); r[i] = x[i] / l; }
}
static NI int escape(double cr, double ci)
{
    double zr = 0.0, zi = 0.0;
    int n;
    for (n = 0; n < 24; n++) {
        double r2 = zr * zr, i2 = zi * zi;
        if (r2 + i2 > 4.0) break;
        zi = 2.0 * zr * zi + ci; zr = r2 - i2 + cr;
    }
    return n;
}
__attribute__((section(".text.entry"))) int run(void)
{
    int i, sum = 0;
    double s = 0.0;
    for (i = 0; i < 3; i++) { mmul(mc, ma, mb); mb[i][i] = mc[i][i] * 0.125; }
    for (i = 0; i < 12; i++) s += horner(co, 8, 0.125 * i);
    norms(vr, vx, vy, 8);
    for (i = 0; i < 8; i++) s += vr[i];
    for (i = 0; i < 6; i++) sum += escape(-0.7 + 0.2 * i, 0.3);
    return sum + (int)(s * 1000.0);
}
