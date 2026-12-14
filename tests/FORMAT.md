# Test record format (`.t68`)

A `.t68` file is plain text. It holds single-instruction tests for a
68020: the processor state and memory before one instruction, and the
state and memory after it. Files under `tests/ref/` are gzip-compressed.

All numbers are hexadecimal without a prefix, except the interrupt level
(`Q`) and the vector number (`E`), which are decimal.

## One record

A record starts with a `T` line and ends with a line holding a single
full stop. Lines come in this order. The ones marked "result" are added
by the tools and are absent from generator output.

| line | meaning |
| --- | --- |
| `T name` | Start. The name is `instruction:addressing#seed.index`, with `irqN+` in front when an interrupt level is asserted. It has no spaces. |
| `S seed` | Seed of the default memory contents (see below). |
| `R v0 … v24` | The 25 register values before the test, in this order: D0–D7, A0–A6, USP, ISP, MSP, SR, PC, VBR, SFC, DFC, CACR, CAAR. A7 is whichever of USP, ISP and MSP the S and M bits of SR select. |
| `V base` | Vector table: for n = 0 to 255, the long word at VBR + 4n holds `base + 8n`. So an exception through vector n ends with PC = `base + 8n`. |
| `C addr bytes` | The instruction under test, at `addr` (equal to PC). |
| `M addr bytes` | Other memory contents the test sets up. Later lines win over earlier ones, and over `V`. |
| `Q level` | Interrupt level (1–7) held on the IPL input from before the instruction until the record ends. No `Q` line means level 0. |
| `F reg=value …` | Result: every register whose value changed, by name (`d0`…`d7`, `a0`…`a6`, `usp`, `isp`, `msp`, `sr`, `pc`, `vbr`, `sfc`, `dfc`, `cacr`, `caar`). A register not listed is unchanged. |
| `W addr bytes` | Result: memory bytes written, with their final values. Adjacent bytes are merged into one line. |
| `E n` or `E -` | Result: the vector number of the last exception taken, or `-` for none. |
| `X flags` | Result: `stopped` if the processor ended in the stopped state (STOP); `reset=1` if the RESET instruction pulsed the reset output. |
| `U mask [addr …]` | Result: condition-code bits the manual leaves undefined for this result (bit 0 = C … bit 4 = X). The mask applies to the low byte of the final SR and to the memory byte at each listed address (the CCR byte of an SR image the test pushed on a stack). |
| `K tag` | Result: Musashi's answer was replaced by the manual-derived model's, for the reason `tag` (see `tests/README.md`). |
| `.` | End of record. |

## Default memory contents

The whole 4 GB address space is readable and writable memory. A byte
that no `V`, `C` or `M` line sets has this value, a function of the
record's seed and the byte's address (32-bit unsigned arithmetic):

```c
uint8_t mem_default(uint32_t seed, uint32_t addr)
{
    uint32_t x = addr + seed * 0x9E3779B9u;
    x ^= x >> 16;  x *= 0x7FEB352Du;
    x ^= x >> 15;  x *= 0x846CA68Bu;
    x ^= x >> 16;
    return (uint8_t)x;
}
```

Addresses wrap at 32 bits: the byte after `$FFFFFFFF` is `$00000000`.

## What a record means

1. Build memory (default contents, then `V`, `C`, `M`) and load the
   registers. Drive the IPL input with the `Q` level.
2. Let the processor do exactly one of these:
   - If the interrupt is accepted (level 7, or a level above the mask in
     SR), it does interrupt exception processing with the autovector
     (vector 24 + level) and executes nothing.
   - Otherwise it executes the one instruction at PC, with all the
     exception processing that instruction causes: its own trap, and
     then a trace exception if the T bits call for one.
3. Stop before the next instruction (the first instruction of the
   handler, if an exception was taken) executes. Compare:
   - every register with `R` as changed by `F` (SR masked by `U`);
   - memory: every byte in a `W` line must have that value, and any
     other byte the processor wrote must still hold its initial value.
     Which bytes get rewritten with an unchanged value is not checked
     (a bit-field instruction may or may not touch a neighbouring byte);
   - `stopped` and `reset=1` against the processor's state and output.

There are no bus errors: every access succeeds. Records never jump to an
odd address.

## What records never contain

The generator leaves these out, because the manual does not define the
result or because the oracle cannot give it:

- T1 and T0 both set in the starting SR; an SR image with both set is
  loaded only by MOVE to SR, RTE and the like, where it has no effect
  within the record.
- Reserved encodings of the full-format extension word; MULS.L/MULU.L
  with a 64-bit result in one register twice; DIVS.L/DIVU.L with a
  64-bit dividend and remainder and quotient in the same register; CAS2
  with the two compare registers the same, or with the two memory
  operands within 8 bytes of each other; MOVES of an address register
  to or from its own (An)+ or –(An).
- BCD instructions with digits above 9.
- CHK2/CMP2 with the lower bound above the upper bound both as signed
  and as unsigned numbers.
- An instruction that writes over itself or over the 16 bytes after it.
- RTE with a frame of format $9, $A or $B.
- An instruction that lowers the interrupt mask below a level that is
  being asserted and was not accepted before it.
- Jumps and returns to odd addresses (address error).
