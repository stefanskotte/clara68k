/*
 * ide_model: the reference model of the IDE board (docs/IDE_SPEC.md): the configured board's 64 KB as the
 * core's data port sees them, with the ROM, the task file of one emulated ATA disk and the sector buffer.
 * Original work for the clean-room 68020 project, written from docs/IDE_SPEC.md.  The RTL of row A12 is
 * checked against it.  The SD card is not in it: the disk behind the model is an array or two callbacks.
 *
 * Time: the model has no clock.  Where the hardware would show BSY for a while, the model shows BSY for
 * `busy_reads` reads of the status register (0: the new state is there at once).
 */
#ifndef IDE_MODEL_H
#define IDE_MODEL_H
#include <stdint.h>

#define IDE_BSY  0x80
#define IDE_DRDY 0x40
#define IDE_DF   0x20
#define IDE_DSC  0x10
#define IDE_DRQ  0x08
#define IDE_ERR  0x01

#define IDE_E_UNC  0x40
#define IDE_E_IDNF 0x10
#define IDE_E_ABRT 0x04

#define IDE_BOARD_SIZE 0x10000u
#define IDE_SERIAL     1u              /* the board's autoconfig numbers that the ROM's code looks at (specification 1) */
#define IDE_DIAGVEC    8u
#define IDE_ROM_SIZE   0x8000u
#define IDE_BUF_WORDS  1024            /* one block RAM: four sectors */

typedef struct ide_model ide_model;
/* a card: reads or writes one sector; returns 0, or 1 for a card error that the card reports at once.  For a
   write it may also return 2 or 3: the card takes the sector and says so, and the write fails afterwards (2: the
   card's status says so when it is read after the write; 3: the card stays busy after the write).  The disk
   then goes on with the command, and reports the failed write at the command's end (specification 4 and 7). */
typedef int (*ide_card_fn)(void *ctx, uint64_t lba, uint8_t *sector, int write);

struct ide_model {
    /* what the test sets (ide_init fills in the defaults) */
    const uint8_t *rom;        /* 32,768 bytes */
    int present;               /* 0: no card in the socket */
    uint64_t sectors;          /* the card's size */
    ide_card_fn card; void *card_ctx;
    int max_mult;              /* sectors in the largest DRQ block: 4 */
    int lba48;                 /* 1: the 48-bit commands exist */
    int busy_reads;            /* see above */

    /* the task file */
    uint8_t feat, cnt, lba[3], cnt_p, lba_p[3], dev, status, error;
    /* the command in progress */
    uint8_t cmd;
    int phase;                 /* 0 idle, 1 words go to the host, 2 words come from the host */
    int pend;                  /* what happens when BSY ends: 0 nothing, 1 next block in, 2 next block out,
                                  3 commit block, 4 final status, 5 DRQ */
    uint8_t pend_status, pend_error;
    int busy;                  /* status reads left with BSY */
    int init_left;             /* status reads that still show BSY after power-up, while the card starts (a test sets it) */
    uint16_t buf[IDE_BUF_WORDS];
    int bpos, blen;            /* in words */
    uint32_t left;             /* sectors left, the block in the buffer included */
    int blk;                   /* sectors in a block of this command */
    uint64_t cur;              /* the block's first sector */
    int mult;                  /* 0: SET MULTIPLE MODE not done */
    int late;                  /* a sector of this write was taken by the card and failed afterwards */
    int rom_all;               /* 1 from RESET until the first write to a register (a byte at an even address, a word
                                  or a long word inside $1000-$2FFF): every read of the 64 KB gives the ROM */

    /* counters, as the debug channel will have them */
    unsigned cmds[256], aborted[256];
    unsigned long rom_reads, reg_reads, reg_writes, data_words, odd_access;
    unsigned long rom_even;    /* ROM reads at the registers' addresses, while rom_all was set */
};

void ide_init(ide_model *m, const uint8_t *rom, uint8_t *disk, uint64_t sectors); /* power-up; disk NULL: no card */
void ide_reset(ide_model *m);                                                     /* the RESET line */
uint32_t ide_read(ide_model *m, uint32_t offs, int size);                         /* size 1, 2 or 4; right-justified */
void ide_write(ide_model *m, uint32_t offs, int size, uint32_t data);
void ide_identify(const ide_model *m, uint16_t w[256]);                           /* the 256 words, as ATA numbers them */

#endif
