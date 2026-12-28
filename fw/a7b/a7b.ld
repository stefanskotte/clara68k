/* The bench tests' programs: code and constants in $0000-$2FFF (the block RAM cannot be written there),
   variables in $3000-$3FFF, the stack from $4000 downwards.  Written for this project. */
MEMORY { rom : ORIGIN = 0x0000, LENGTH = 0x3000  ram : ORIGIN = 0x3000, LENGTH = 0x0C00 }
SECTIONS {
    .text : { *crt0.o(.text) *(.text*) *(.rodata*) } > rom
    .high : { *(.high*) } > ram     /* code that no longer fits below $3000 (a7_0f_sdhs.c, revision 2); it is part of the block RAM's first contents like the rest */
    .data : { *(.data*) } > ram
    .bss  : { . = ALIGN(4); __bss_start = .; *(.bss*) *(COMMON) . = ALIGN(4); __bss_end = .; } > ram
    /DISCARD/ : { *(.comment) *(.eh_frame) *(.note*) }
}
