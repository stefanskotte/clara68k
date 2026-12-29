// sdpins.h: the card model of a bench and how it is joined to the design's pins.
// Original work for the clean-room 68020 project (session S4, 29 December 2026).
// With SD4 defined: the card with all its lines (sdcard4_model.h) on b64_sdc.v's pins.  Without: the card in SPI
// mode (sdcard_model.h) on b64_sdspi.v's, as before.
#ifndef SDPINS_H
#define SDPINS_H
#ifdef SD4
#include "sdcard4_model.h"
typedef SdCard4 SdCardT;
#define SD_LEVELS(top, sd, t) do { (top)->cmd_i = (sd)->cmd_in(t); (top)->dat_i = (sd)->dat_in(t); } while (0)
#define SD_PINS(top, sd, t) (sd)->pins4((top)->sd_clk, (top)->cmd_o, (top)->cmd_t, (top)->dat_o, (top)->dat_t, t)
#else
#include "sdcard_model.h"
typedef SdCard SdCardT;
#define SD_LEVELS(top, sd, t) (top)->sd_miso = (sd)->miso(t)
#define SD_PINS(top, sd, t) (sd)->pins((top)->sd_cs_n, (top)->sd_clk, (top)->sd_mosi, t)
#endif
#endif
