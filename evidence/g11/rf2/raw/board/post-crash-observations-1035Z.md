# Post-test board state observations (terminal capture)

These are exact excerpts from the terminal output captured after the failed
validation-firmware load; the board was then left untouched (no resets, no
further programming).  Hardware operations were stopped because CPU
examination/AP0 failed and the prior campaign showed this state requires a
manual power cycle.

1. After first validation-firmware load (`fw_risk.bin` + 4.6 MB table at
   `0x08000000`, CPU resumed at `0x04000000`), the result block at
   `0x04100400` was never updated.  Halting CPU showed:

```text
target halted in ARM state due to debug-request, current mode: Undefined instruction
cpsr: 0x000001db pc: 0xffff00a0
MMU: disabled, D-Cache: disabled, I-Cache: disabled
```

2. Re-loading the previously working `tc11_fw.bin` and zeroing its mailbox
   produced no mailbox writes; halt showed:

```text
target halted in ARM state due to debug-request, current mode: Undefined instruction
cpsr: 0x000001db pc: 0xffff0080
MEM mailbox = zeros
```

3. L2 cache controller read via halted CPU debug memory access:

```text
L2_ID=0x410000c8 L2_TYPE=0x9e300300 L2_CTRL=0x1 L2_AUX=0x76760001 ACTLR=0x4f
```

4. L2 clean/invalidate-by-way `0xFF` and disable (`L2_CTRL=0`) were attempted
   read-modify-write; `L2_AFTER=0x0`.  A minimal `b .` (`0xeafffffe`) at
   `0x04000000` still immediately entered FIQ/Undefined high-vector state;
   `step` landed at `cpsr 0x1d1 pc 0xffff001c` (FIQ mode/vector), then
   `0xffff0020`; resuming from `0x04080000` likewise halted in Undefined
   `pc 0xffff0260`.

5. AP0 read attempts after this point returned `JTAG-DP STICKY ERROR` while
   TAP IDCODEs still read (`0x13722093`, `0x4ba00477`); a later CPU target
   examination failed with `Error: timeout waiting for DSCR bit change` /
   `Error: [zynq.cpu0] Examination failed`.

6. Last successful firmware marker before the wedge (normal firmware load):
   main mailbox `magic=0x47313152`, `ready=1`, `id=0x54433131`,
   `version=0x000b0000`, `capabilities=0x000007ff`; opt mailbox
   `magic=0x4731314f`, `version=1`, `ready=1`.

No root cause is assigned as proven; L2 was enabled (read 0x1) despite the
bare-metal firmware managing only L1, and the validation firmware load changed
CPU code/data without a known-good reset recovery step.  The prior campaign
documented the same class of PS/debug-bus unresponsiveness requiring a manual
power cycle.  Remaining physical tests require another manual KEY1/5 V power
cycle before continuing.  No RTL or candidate image changes were made.
