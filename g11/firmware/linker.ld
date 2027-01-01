ENTRY(_start)
MEMORY {
  DDR (rwx) : ORIGIN = 0x04000000, LENGTH = 0x000B0000
}
SECTIONS {
  . = 0x04000000;
  .vectors : { KEEP(*(.vectors)) }
  .text : { *(.text.start) *(.text*) }
  .rodata : { *(.rodata*) }
  .data : { *(.data*) }
  .bss : {
    __bss_start = .;
    *(.bss*) *(COMMON)
    __bss_end = .;
  }
  . = 0x040F0000;
  _stack_top = .;
}
