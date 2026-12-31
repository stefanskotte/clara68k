// flash_model.h: a model of the module's configuration flash (Winbond W25Q256JV) as a design reads it after
// configuration, for the bench of the whole design (tb/adapter).  Original work for the clean-room 68020
// project, written from the flash's datasheet: mode 0 (the clock idles low; a bit is taken at the rising edge
// and the output changes after the falling edge), the read command with an address of four bytes ($13).
//
// The bench calls pins() once a system clock; miso() is the flash's output (high when it does not drive).
//
// Rules it checks (each a line "CHECK [flash]: ..." and one more in `errors`):
//   - the only command is $13 (rd_cmd; the SoftIce module's bench sets $03 with an address of three bytes, session SI1);
//   - the clock is low when the chip select falls, and no faster than 50 MHz (the limit of this command);
//   - the chip select does not rise inside the command's five bytes, or inside a byte of data;
//   - the chip select stays high for 10 ns at least between two commands.
#ifndef FLASH_MODEL_H
#define FLASH_MODEL_H
#include <cstdint>
#include <cstdio>
#include <vector>

struct SpiFlash {
    std::vector<uint8_t> mem;      // from address 0; what is behind it reads $FF
    long errors = 0, n_cmd = 0, n_bytes = 0;
    int pc = 1, pclk = 0, nbit = 0, nin = 0, obit = 0;
    uint8_t sh = 0, cmd = 0, cur = 0xff;
    uint32_t addr = 0;
    int out = 1;
    uint8_t rd_cmd = 0x13; int n_hdr = 5;      // the read command and its length with the address
    double t_rise = -1e18, t_up = -1e18;

    void bad(const char *s) { errors++; if (errors <= 10) fprintf(stderr, "CHECK [flash]: %s\n", s); }
    void put(uint32_t at, const uint8_t *d, size_t n) { if (mem.size() < at + n) mem.resize(at + n, 0xff); for (size_t i = 0; i < n; i++) mem[at + i] = d[i]; }
    void pins(int cs_n, int clk, int mosi, double t_ns) {
        if (!cs_n && pc) {
            if (clk) bad("the clock is high when the chip select falls");
            if (t_ns - t_up < 10.0) bad("the chip select was high for less than 10 ns");
            nbit = nin = obit = 0; n_cmd++; out = 1; addr = 0;
        }
        if (cs_n && !pc) {
            if (nin < n_hdr || nbit) bad("the chip select rises inside the command");
            else if (obit) bad("the chip select rises inside a byte of data");
            t_up = t_ns; out = 1;
        }
        if (!cs_n && clk && !pclk) {
            if (t_ns - t_rise < 19.9) bad("the clock is faster than 50 MHz");
            t_rise = t_ns;
            if (nin < n_hdr) {
                sh = (uint8_t)((sh << 1) | (mosi & 1));
                if (++nbit == 8) {
                    nbit = 0;
                    if (nin == 0) { cmd = sh; if (cmd != rd_cmd) bad(rd_cmd == 0x13 ? "a command other than $13" : "a command other than the read command"); }
                    else addr = (addr << 8) | sh;
                    nin++;
                }
            }
        }
        if (!cs_n && !clk && pclk && nin == n_hdr && cmd == rd_cmd) {
            if (obit == 0) { cur = addr < mem.size() ? mem[addr] : 0xff; addr++; n_bytes++; }
            out = (cur >> (7 - obit)) & 1; obit = (obit + 1) & 7;
        }
        pc = cs_n; pclk = clk;
    }
    int miso() const { return pc ? 1 : out; }
};
#endif
