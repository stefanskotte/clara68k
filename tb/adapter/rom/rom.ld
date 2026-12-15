/* The adapter's test ROM: a 512 KB ROM's place, $F80000. */
SECTIONS { . = 0x00F80000; .text : { *(.text*) *(.rodata*) } /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) *(.data*) *(.bss*) } }
