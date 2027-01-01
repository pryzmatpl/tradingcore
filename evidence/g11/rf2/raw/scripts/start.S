// G11 bare-metal Cortex-A9 startup (Zynq-7000, loaded at 0x04000000).
.section .vectors, "ax"
.global _vectors
_vectors:
  b _start
  b _hang
  b _hang
  b _hang
  b _hang
  b _hang
  b _hang
  b _hang
  b _hang

.section .text.start, "ax"
.global _start
_start:
  ldr sp, =_stack_top
  ldr r0, =_vectors
  mcr p15, 0, r0, c12, c0, 0   // VBAR (Cortex-A9)
  // Zero BSS.
  ldr r0, =__bss_start
  ldr r1, =__bss_end
  mov r2, #0
1:
  cmp r0, r1
  bhs 2f
  str r2, [r0], #4
  b 1b
2:
  bl main
_hang:
  wfe
  b _hang
