/* The program of bench test 0f since its revision 3 (rtl/a7/a7_sdhs_sys.v has 32 KB): code and constants in
   $0000-$5FFF (the block RAM cannot be written there), variables in $6000-$77FF, the stack from $8000
   downwards.  Written for this project. */
MEMORY { rom : ORIGIN = 0x0000, LENGTH = 0x6000  ram : ORIGIN = 0x6000, LENGTH = 0x1800 }
SECTIONS {
    .text : { *crt0*.o(.text) *(.text*) *(.rodata*) } > rom
    .data : { *(.data*) } > ram
    .bss  : { . = ALIGN(4); __bss_start = .; *(.bss*) *(COMMON) . = ALIGN(4); __bss_end = .; } > ram
    /DISCARD/ : { *(.comment) *(.eh_frame) *(.note*) }
}
