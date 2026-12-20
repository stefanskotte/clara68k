/* tb/restart: the run-time and the set-ups at $08010000, the table of cases at $08020000, the instructions under
   test at $08030000, one to a block of 256 bytes. */
R1 = 0x08060000; R2 = 0x08062000; SSP0 = 0x08064780;
SECTIONS {
  . = 0x08010000; .text : { *(.text) *(.data) *(.bss) }
  . = 0x08020000; .tab : { *(.tab) }
  . = 0x08030000; .tcode : { *(.tcode) }
  /DISCARD/ : { *(.comment) *(.note*) }
}
