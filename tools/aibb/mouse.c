/* tools/aibb/mouse.c: plays mouse and key events into input.device (Kickstart 2.04 or later).
 *
 * AIBB 6.5 is worked with the mouse only.  To run it unattended in an emulator that has no way to move the
 * mouse from outside, this program runs beside it and sends the events a hand would.  AIBB stays a black box:
 * nothing of it is read or changed.  Written from Commodore's documentation of input.device and of the
 * InputEvent structure.
 *
 * The command line is a list of steps, separated by spaces, or @ and the name of a file that holds the list:
 *   wN      wait N fiftieths of a second
 *   mX,Y    put the pointer at pixel X,Y of the front screen
 *   l       press and release the left button        l1 / l0   press / release it
 *   r1 r0   press / release the right button (menus)
 *   kHH     press and release the key with raw code hex HH
 *   eCLASS,CODE,QUALIFIER[,XXXXYYYY]   any event, all in hex (for trying things out)
 *
 * Two things found while making it work (21 December 2026):
 * - before the Shell has printed anything there is no screen, and events go nowhere;
 * - AIBB plays a click through the audio hardware when a gadget is pressed and waits for the sound to end, so
 *   an emulator set up without sound interrupts leaves it deaf after the first press (uae.sh sets them).
 */
typedef unsigned char u8; typedef unsigned short u16; typedef unsigned long u32;
extern u32 libcall(void *base, int lvo, u32 d0, u32 d1, u32 d2, u32 d3, u32 a0, u32 a1);
extern char *cmdline;
#define EXEC (*(void **)4)
static u8 io[48], ev[22]; static u32 pix[2]; static char filebuf[4096];
static void *dos, *intui;

static void send(u8 cls, u8 sub, u16 code, u16 qual, u32 pos)
{
    int i; for (i = 0; i < 22; i++) ev[i] = 0;
    ev[4] = cls; ev[5] = sub; ev[6] = code >> 8; ev[7] = code; ev[8] = qual >> 8; ev[9] = qual;
    ev[10] = pos >> 24; ev[11] = pos >> 16; ev[12] = pos >> 8; ev[13] = pos;
    *(u16 *)(io + 28) = 11;                         /* IND_WRITEEVENT */
    *(u32 *)(io + 36) = 22; *(u32 *)(io + 40) = (u32)ev;
    libcall(EXEC, -456, 0, 0, 0, 0, 0, (u32)io);          /* DoIO */
}
static void wait(u32 n) { if (n) libcall(dos, -198, 0, n, 0, 0, 0, 0); }       /* Delay: D1 */
static u32 num(char **p, int base)
{
    u32 v = 0;
    for (;; (*p)++) {
        int c = **p, d = c >= '0' && c <= '9' ? c - '0' : base == 16 && c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
        if (d < 0) return v;
        v = v * base + d;
    }
}
void mouse_main(void)
{
    char *p = cmdline; void *port; u16 held = 0;
    dos = (void *)libcall(EXEC, -552, 36, 0, 0, 0, 0, (u32)"dos.library");
    intui = (void *)libcall(EXEC, -552, 36, 0, 0, 0, 0, (u32)"intuition.library");
    port = (void *)libcall(EXEC, -666, 0, 0, 0, 0, 0, 0);                      /* CreateMsgPort */
    if (!dos || !intui || !port) return;
    *(u32 *)(io + 14) = (u32)port; io[8] = 5;                            /* reply port; NT_MESSAGE */
    if (libcall(EXEC, -444, 0, 0, 0, 0, (u32)"input.device", (u32)io)) return; /* OpenDevice */
    if (*p == '@') {                                                    /* the steps are in a file */
        char *n = ++p; u32 fh; long got = 0;
        while (*p && *p != '\n' && *p != ' ') p++;
        *p = 0;
        fh = libcall(dos, -30, 0, (u32)n, 1005, 0, 0, 0);                /* Open, MODE_OLDFILE */
        if (fh) { got = libcall(dos, -42, 0, fh, (u32)filebuf, sizeof filebuf - 1, 0, 0); libcall(dos, -36, 0, fh, 0, 0, 0, 0); }
        filebuf[got > 0 ? got : 0] = 0; p = filebuf;
    }
    while (*p && *p != '\n') {
        int c = *p++;
        if (c == 'w') wait(num(&p, 10));
        else if (c == 'm') {
            u32 x = num(&p, 10), y; if (*p == ',') p++; y = num(&p, 10);
            pix[0] = *(u32 *)((u8 *)intui + 60);                         /* the front screen */
            pix[1] = x << 16 | y;
            send(0x13, 1, 0, held, (u32)pix);                            /* a new pointer position, in pixels */
        } else if (c == 'l' || c == 'r') {
            u16 code = c == 'l' ? 0x68 : 0x69, q = c == 'l' ? 0x4000 : 0x2000;
            int both = *p != '0' && *p != '1', down = both || *p == '1';
            if (!both) p++;
            if (down) { held |= q; send(2, 0, code, held | 0x8000, 0); }
            if (both) wait(5);
            if (both || !down) { held &= ~q; send(2, 0, code | 0x80, held | 0x8000, 0); }
        } else if (c == 'e') {                                           /* eCLASS,CODE,QUALIFIER[,XXXXYYYY] in hex: any event */
            u32 cl = num(&p, 16), co, q; p++; co = num(&p, 16); p++; q = num(&p, 16);
            { u32 xy = 0; if (*p == ',') { p++; xy = num(&p, 16); } send(cl, 0, co, q, xy); }
        } else if (c == 'k') {
            u16 code = num(&p, 16);
            send(1, 0, code, 0, 0); wait(3); send(1, 0, code | 0x80, 0, 0);
        }
    }
    libcall(EXEC, -450, 0, 0, 0, 0, 0, (u32)io);                               /* CloseDevice */
    libcall(EXEC, -672, 0, 0, 0, 0, (u32)port, 0);                             /* DeleteMsgPort: A0 */
}
