/* a7b.h: what the two bench tests' programs share (fw/a7b/, rtl/a7/a7_bench.v has the registers).
   Written from scratch for this project (clean-room rule in CLAUDE.md). */
typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned long u32;

#define REG(o) (*(volatile u32 *)(0x00F00000 + (o)))
#define TXD REG(0x00)
#define LEDS REG(0x04)
#define CLOCKS REG(0x08)
#define CFG REG(0x0C)
#define CLK_HZ REG(0x10)
#define SPI_DATA REG(0x20)
#define SPI_CTRL REG(0x24)
#define SPI_BURST REG(0x28)
#define SPI_CRC REG(0x2C)
#define SPI_STAT REG(0x30)
#define GREEN 1
#define RED 2
#define BLUE 4

static void putch(char c) { while (TXD & 1) ; TXD = (u8)c; }
static void put(const char *s) { while (*s) { if (*s == '\n') putch('\r'); putch(*s++); } }
static void hexn(u32 v, int n) { while (n--) putch("0123456789ABCDEF"[(v >> (4 * n)) & 15]); }
static void hex2(u32 v) { hexn(v, 2); }
static void hex8(u32 v) { hexn(v, 8); }
static void dec(u32 v) {
    char b[11]; int n = 0;
    do { b[n++] = '0' + v % 10; v /= 10; } while (v);
    while (n) putch(b[--n]);
}
static void bytes(const u8 *p, int n) { while (n--) { hex2(*p++); if (n) putch(' '); } }

/* time: the clock counter has 32 bits (50 s at 85 MHz); differences of less than that are right */
static u32 now(void) { return CLOCKS; }
static u32 us_since(u32 t0) { return (CLOCKS - t0) / (CLK_HZ / 1000000); }
static void wait_ms(u32 ms) { u32 t0 = now(), n = ms * (CLK_HZ / 1000); while (CLOCKS - t0 < n) ; }

/* the SPI master.  h: clocks in half a period of the SPI clock; s: the sample point */
static u32 spi_ctl;
static void spi_set(int cs, int oe, u32 h, u32 s) {
    while (SPI_STAT & 1) ;
    spi_ctl = (s << 16) | ((h - 1) << 8) | (oe << 1) | cs;
    SPI_CTRL = spi_ctl;
}
static void spi_cs(int cs) { while (SPI_STAT & 1) ; spi_ctl = (spi_ctl & ~1UL) | cs; SPI_CTRL = spi_ctl; }
static u8 spi(u8 tx) { u32 r; SPI_DATA = tx; while ((r = SPI_DATA) & 0x80000000UL) ; return (u8)r; }
static void spi_skip(u32 n) { if (n) { SPI_BURST = n; while (SPI_STAT & 1) ; } }
static int spi_blocked(void) { return (SPI_STAT >> 1) & 1; }

void trapped(u32 vec, u32 pc) {
    LEDS = RED;
    put("\nEXCEPTION, vector offset "); hexn(vec, 3); put(" at "); hex8(pc); put(": the test program starts again\n");
    wait_ms(CFG & 1 ? 1 : 1000);
}
