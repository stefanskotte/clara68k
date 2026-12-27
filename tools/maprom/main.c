/* tools/maprom/main.c: maprom, the MapROM program for Carol68k on the Base64 (session M1, 27 December 2026).
 *
 * Written from scratch for this project (clean-room rule in CLAUDE.md), from docs/ADAPTER_SPEC.md sections 9.1 and 11
 * and Commodore's public documentation of exec, dos and expansion.library.  No other program of this kind was looked
 * at.  The hardware part is core.s; this file reads the command, the file and the board, and says what happened.
 *
 *     maprom                 the state: the board, MapROM, the Kickstart that runs
 *     maprom CHECK file      looks at a Kickstart file and changes nothing
 *     maprom LOAD file       loads the file into the image, compares, switches MapROM on and resets the Amiga
 *     maprom OFF             switches MapROM off and resets the Amiga
 * FORCE after LOAD's or CHECK's file takes a file whose checksum or stored length is wrong.
 *
 * Only exec, dos and expansion.library are used, with calls that Kickstart 1.3 has, and no C library.  The C code is
 * compiled for the 68000, so that the program can say "no board" on any Amiga.
 */
typedef unsigned long u32;
typedef unsigned short u16;
typedef unsigned char u8;

extern u32 libcall(void *base, int lvo, u32 d0, u32 d1, u32 d2, u32 d3, u32 a0, u32 a1);
extern void sv_load(void *execbase);
extern u32 sv_tc(void *execbase, u32 *has_mmu);
extern struct mr_blk { u32 op; u32 base; u8 *buf; u32 len; u32 res; u32 at; u32 want; u32 got; } mr_blk;
extern char *cmdline;
extern u32 cmdlen;

#define EXEC (*(void **)4)
static void *dos;
static u32 con;

/* ---- text ----------------------------------------------------------------------------------------------- */
static char obuf[256];
static u32 nobuf;
static void flush(void) { if (nobuf && con) libcall(dos, -48, 0, con, (u32)obuf, nobuf, 0, 0); nobuf = 0; }   /* Write() */
static void ch(char c) { if (nobuf == sizeof obuf) flush(); obuf[nobuf++] = c; }
static void str(const char *s) { while (*s) ch(*s++); }
static void hexn(u32 v, int n) { ch('$'); while (n--) ch("0123456789ABCDEF"[(v >> (4 * n)) & 15]); }
static void dec(u32 v)                  /* (without a division: the 68000 has none for long words) */
{
    static const u32 p10[10] = { 1000000000, 100000000, 10000000, 1000000, 100000, 10000, 1000, 100, 10, 1 };
    int i, any = 0;
    for (i = 0; i < 10; i++) {
        char d = '0';
        while (v >= p10[i]) v -= p10[i], d++;
        if (d != '0' || any || i == 9) ch(d), any = 1;
    }
}
static void ver(u32 v, u32 r) { dec(v); ch('.'); dec(r); }

/* ---- a Kickstart file ------------------------------------------------------------------------------------- */
static u32 be32(const u8 *p) { return (u32)p[0] << 24 | (u32)p[1] << 16 | (u32)p[2] << 8 | p[3]; }
static u32 be16(const u8 *p) { return (u32)p[0] << 8 | p[1]; }

/* What a Kickstart for $F80000 looks like (Commodore's ROMs, as their documentation describes them: the ROM begins
 * with a word whose upper byte is $11, a JMP to its start, and the version; 20 bytes before its end stands its
 * length; the long words of the whole ROM, added with the carry added back, give $FFFFFFFF).  0: it is one.
 * 1 to 5: it cannot run from the Kickstart's place.  6: a ROM for that place (the reset vector at offset 4 says so)
 * that is not a Kickstart, DiagROM for one; 7, 8: its checksum or its stored length is wrong.  FORCE takes 6 to 8. */
static int kick_check(const u8 *b, u32 n, u32 *sum_out)
{
    u32 i, sum = 0, t;
    static const char enc[] = "AMIROMTYPE1";
    for (i = 0; i < 11 && n >= 11 && b[i] == (u8)enc[i]; i++) ;
    if (i == 11) return 1;
    if (n != 0x40000 && n != 0x80000) return 2;
    if (b[1] == 0x11 && b[3] == 0x4E && b[2] == 0xF9) return 3;          /* the two bytes of every word exchanged */
    if (b[0] != 0x11) return 4;
    t = be32(b + 4);
    if (t & 1) return 4;
    if (t < 0xF80000 || t > 0xFFFFFE) return 5;
    if (n == 0x80000 && t >= 0xF80000 + 0x80000) return 5;
    if (be16(b + 2) != 0x4EF9) return 6;
    for (i = 0; i < n; i += 4) { u32 v = be32(b + i); sum += v; if (sum < v) sum++; }
    *sum_out = sum;
    if (sum != 0xFFFFFFFF) return 7;
    if (be32(b + n - 0x14) != n) return 8;
    return 0;
}

static void kick_say(const char *name, const u8 *b, u32 n, int k, u32 sum)
{
    str(name); str(": ");
    switch (k) {
    case 1: str("an encrypted ROM file (it begins with AMIROMTYPE1).\nIt must be decrypted before it can be loaded.\n"); break;
    case 2: dec(n); if (n > 0x80000) str(" or more");
            str(" bytes.\nA Kickstart for this board is 262144 or 524288 bytes long");
            if (n > 0x80000) str(";\na ROM of 1 MB has a half for $E00000,\nwhich this board does not replace");
            str(".\n"); break;
    case 3: str("the two bytes of every word are exchanged\n(an image for EPROMs?). It is not loaded.\n"); break;
    case 4: str("not a ROM for the Kickstart's place:\nit does not begin with $11xx and an even start address.\n"); break;
    case 6: dec(n); str(" bytes, a ROM that starts at "); hexn(be32(b + 4), 8);
            str(",\nbut not a Kickstart: there is no jump ($4EF9)\nin its first long word.\n"); break;
    case 5: str("a ROM that starts at "); hexn(be32(b + 4), 8);
            str(", not one for $F80000 to $FFFFFF.\nIt cannot run from the Kickstart's place.\n"); break;
    default:
        dec(n); str(" bytes, a Kickstart, version "); ver(be16(b + 12), be16(b + 14));
        str(",\nstarts at "); hexn(be32(b + 4), 8); str(".\n");
        if (k == 7) { str("Its checksum is wrong (the sum is "); hexn(sum, 8); str(", not $FFFFFFFF):\nthe file is damaged or changed.\n"); }
        if (k == 8) { str("The length stored in it ("); hexn(be32(b + n - 0x14), 8); str(") is not the file's length.\n"); }
        if (k == 0) str("Checksum and length are right.\n");
    }
}

/* ---- the command line: words, a word in double quotes may hold spaces ------------------------------------------- */
static char words[3][160];
static int nwords;
static void parse(void)
{
    const char *p = cmdline; u32 n = cmdlen;
    while (n && nwords < 3) {
        int q = 0; u32 l = 0;
        while (n && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r')) p++, n--;
        if (!n) break;
        if (*p == '"') q = 1, p++, n--;
        while (n && *p != '\n' && *p != '\r' && (q ? *p != '"' : (*p != ' ' && *p != '\t'))) { if (l < 159) words[nwords][l++] = *p; p++; n--; }
        if (n && q) p++, n--;
        words[nwords++][l] = 0;
    }
}
static int is(const char *a, const char *b)       /* the same word, capitals or not */
{
    for (; *a && *b; a++, b++) if ((*a | 32) != (*b | 32)) return 0;
    return !*a && !*b;
}

/* ---- the board ------------------------------------------------------------------------------------------------ */
static u32 find_board(void)             /* the control board's address, or 0; says why not */
{
    void *x = (void *)libcall(EXEC, -552, 0, 0, 0, 0, 0, (u32)"expansion.library");      /* OpenLibrary() */
    u32 cd, base = 0;
    if (!x) { str("expansion.library cannot be opened.\n"); return 0; }
    cd = libcall(x, -72, 5194, 14, 0, 0, 0, 0);                    /* FindConfigDev(none, manufacturer, product) */
    if (cd) base = *(u32 *)(cd + 32);                              /* cd_BoardAddr */
    libcall(EXEC, -414, 0, 0, 0, 0, 0, (u32)x);                    /* CloseLibrary() */
    if (!base) { str("No Carol68k control board in this Amiga\n(manufacturer 5194, product 14).\nMapROM needs the Base64 with the Carol68k core.\n"); return 0; }
    if (*(volatile u16 *)(base + 0xF000) != 0x544D) {
        str("The board at "); hexn(base, 8); str(" does not answer as a control board.\n"); return 0;
    }
    return base;
}
static u16 ctl(u32 base) { return *(volatile u16 *)(base + 0xF008); }

static void state(u32 base)
{
    u16 c = ctl(base), v = *(volatile u16 *)(base + 0xF002);
    u8 *eb = (u8 *)EXEC; const volatile u8 *rom = (const volatile u8 *)0xF80000;
    u32 mmu = 0, tc;
    str("Carol68k control board at "); hexn(base, 8); str(", version "); ver(v >> 8, v & 255); str(".\n");
    str("MapROM is ");
    if (c & 2) str("ACTIVE:\nthe Kickstart is read from the image in the board's memory.\n");
    else str("off:\nthe Kickstart is read from the ROM in the socket.\n");
    if (c & 1) str("(The load bit is set:\nwrites to $F80000-$FFFFFF go to the image.)\n");
    str("The Kickstart that runs: version "); ver(be16((const u8 *)rom + 12), be16((const u8 *)rom + 14));
    str(", exec "); ver(be16(eb + 20), be16(eb + 22)); str(".\n");
    tc = sv_tc(EXEC, &mmu);
    if (mmu && (tc & 0x80000000)) str("The 68030's MMU translates addresses now:\nLOAD and OFF will do nothing.\n");
}

static void usage(void)
{
    str("maprom             the state\n"
        "maprom CHECK file  looks at a Kickstart file, changes nothing\n"
        "maprom LOAD file   loads it, compares, switches MapROM on,\n                   RESETS the Amiga\n"
        "maprom OFF         switches MapROM off, RESETS the Amiga\n"
        "FORCE after the file's name takes a file with a wrong\nchecksum, or a ROM for $F80000 that is not a Kickstart.\n");
}

static void refused(void)
{
    if (mr_blk.res == 1)
        str("Nothing was done: the 68030's MMU translates addresses now.\n"
            "Start the Amiga without the program that uses the MMU,\nthen try again.\n");
    else if (mr_blk.res == 2) {
        str("The image does not read back as it was written:\nat "); hexn(mr_blk.at, 8); str(" the file has ");
        hexn(mr_blk.want, 8); str(", the image "); hexn(mr_blk.got, 8); str(".\nMapROM is off. Nothing else was changed.\n");
    } else str("Nothing was done: the control board did not answer.\n");
}

int maprom_main(void)
{
    u32 base, fh, n, sum = 0, size = 0x80000 + 16;
    u8 *buf;
    int k, rc = 0, force;
    dos = (void *)libcall(EXEC, -552, 0, 0, 0, 0, 0, (u32)"dos.library");
    if (!dos) return 20;
    con = libcall(dos, -60, 0, 0, 0, 0, 0, 0);                     /* Output() */
    parse();
    if (nwords == 0 || is(words[0], "STATUS")) {
        base = find_board();
        if (base) state(base); else rc = 20;
    } else if (is(words[0], "OFF") && nwords == 1) {
        base = find_board();
        if (!base) rc = 20;
        else if (!(ctl(base) & 3)) str("MapROM is off already. Nothing was done.\n");
        else {
            str("MapROM off: the Amiga resets now\nand starts from the ROM in its socket.\n"); flush();
            libcall(dos, -198, 0, 75, 0, 0, 0, 0);                 /* Delay(): 1.5 s, for the text and the disks */
            mr_blk.op = 2; mr_blk.base = base;
            sv_load(EXEC);
            refused(); rc = 10;
        }
    } else if ((is(words[0], "LOAD") || is(words[0], "CHECK")) && nwords >= 2 && (nwords == 2 || is(words[2], "FORCE"))) {
        int load = is(words[0], "LOAD");
        force = nwords == 3;
        base = load ? find_board() : 0;
        if (load && !base) { rc = 20; goto out; }
        buf = (u8 *)libcall(EXEC, -198, size, 1, 0, 0, 0, 0);      /* AllocMem(size, MEMF_PUBLIC) */
        if (!buf) { str("Not enough memory for the file (512 KB).\n"); rc = 20; goto out; }
        fh = libcall(dos, -30, 0, (u32)words[1], 1005, 0, 0, 0);   /* Open(name, MODE_OLDFILE) */
        if (!fh) { str(words[1]); str(": cannot be opened.\n"); rc = 10; goto freeit; }
        n = libcall(dos, -42, 0, fh, (u32)buf, size, 0, 0);        /* Read() */
        libcall(dos, -36, 0, fh, 0, 0, 0, 0);                      /* Close() */
        if ((long)n < 12) { str(words[1]); str(": cannot be read, or is no ROM file.\n"); rc = 10; goto freeit; }
        k = kick_check(buf, n, &sum);
        kick_say(words[1], buf, n, k, sum);
        if (k && !(k >= 6 && force)) {
            if (k >= 6) str("It is not loaded.\n(FORCE after the name loads it all the same.)\n");
            rc = 10; goto freeit;
        }
        if (!load) goto freeit;
        if (k) str("FORCE: it is loaded all the same.\n");
        str("Loading it into the MapROM image.\nThe Amiga RESETS when the image has been compared\nwith the file, and starts from it.\n");
        flush();
        libcall(dos, -198, 0, 75, 0, 0, 0, 0);                     /* Delay(): 1.5 s, for the text and the disks */
        mr_blk.op = 1; mr_blk.base = base; mr_blk.buf = buf; mr_blk.len = n;
        sv_load(EXEC);
        refused(); rc = 10;
freeit: libcall(EXEC, -210, size, 0, 0, 0, 0, (u32)buf);          /* FreeMem() */
    } else { usage(); rc = 5; }
out:
    flush();
    libcall(EXEC, -414, 0, 0, 0, 0, 0, (u32)dos);
    return rc;
}
