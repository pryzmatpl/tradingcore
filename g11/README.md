# TradingCore G11 — PS-to-PL streaming integration

**Status: `PHYSICAL_PARTIAL`.** The exact `rf2_shared48` seed-2 candidate was
programmed and partially validated on an ALINX AX7010 on 2027-01-01: PL/PS
control, GP0 read/write, Mode A mixed streams (67 and 4,096 packets), Mode B
shared-multiplier stress (60 events) and DMA transfers all matched the
independent Python reference. The full 50,000-vector risk corpus, isolated
32-cycle latency / 33-cycle II physical timing, the extended safety matrix,
ARM Cortex-A9 reference and complete PS-to-PL performance remain
**`NOT_MEASURED`**. The board needs a manual KEY1/5 V power cycle after the
validation-firmware load wedged the PS/debug state.

## Architecture

`tc11_top.sv` instantiates the Zynq PS7 hard block plus `tc11_core`:

- **Control plane:** PS `MAXIGP0` (32-bit AXI3) → AXI4-Lite slave in
  `tc11_core`; base `0x40000000`; register map in `register-map.json`
  (ID `0x54433131`, version `0x000b0000`, capabilities `0x000007ff`).
- **Data plane:** PL `tc11_dma_axi3_master` on `SAXIHP0` (64-bit AXI3, 8-beat
  64-byte bursts, 16 × 64-bit input/output FIFOs). Every 8 × 64-bit input
  packet produces exactly one output packet.
- **Mode A:** concurrently runnable OFI, fixed-multiply, microprice and risk
  engines with ordered output completion.
- **Mode B:** integrated market-data flow: OFI + microprice, risk decision,
  position/exposure update; one 16-DSP 64×64 multiplier is shared between the
  risk gate and Mode B exposure and is never concurrently owned.
- **Safety:** sticky emergency-stop surviving soft reset (recovery requires
  magic `0xA5A50001`), watchdog, stale-feed and disabled-engine blocking.
- **Clock/reset:** external 50 MHz PL reference on U18; `rst_n` on N15.

`tc11_risk_gate_fast2.sv` implements the exact **32-cycle latency / 33-cycle
initiation-interval** risk gate. `tc11_core.sv` uses the existing validated
`fpga/rtl/tc_ofi_ax7010_core.sv` plus `tc11_fixed_mul_dsp.sv`,
`tc11_microprice_fast.sv` and `tc11_exposure_fast.sv`.

## Files

| Path | Role |
| --- | --- |
| `rtl/tc11_top.sv` | PS7 + core top |
| `rtl/tc11_core.sv` | AXI-Lite CSR, packet engine, Mode A/B, shared multiplier, safety |
| `rtl/tc11_dma_axi3_master.sv` | AXI3 HP0 DMA master |
| `rtl/tc11_risk_gate_fast2.sv` | exact 32/33 risk gate (shared multiplier) |
| `rtl/tc11_risk_gate_fast.sv` | earlier 32-cycle candidate kept for lineage |
| `rtl/tc11_microprice_fast.sv` | exact fast microprice (radix-4 divider) |
| `rtl/tc11_fixed_mul_dsp.sv` | DSP-inferred fixed multiplier |
| `rtl/tc11_exposure_fast.sv` | fast exposure unit using the shared product |
| `rtl/tc11_exposure_unit.sv` | baseline exposure unit |
| `rtl/tc_sync_fifo.sv` | synchronous FIFO helper |
| `rtl/tc11_regs.svh` | register offsets |
| `constraints/tc11_ax7010.xdc` | AX7010 pin/clock constraints |
| `firmware/` | bare-metal Cortex-A9 firmware and reference model |
| `tb/tb_tc11_core.sv` | AXI-Lite/AXI3 core testbench |
| `synth.ys`, `build.sh` | openXC7 Yosys/nextpnr build entry point |

The G11 RTL reuses `fpga/rtl/tc_ofi_ax7010_core.sv` from the four-kernel
release. The G11 build script stages both trees.

## Routed candidate (static timing, not physical clock)

`rf2_shared48`, placement seed 2, `xc7z010clg400-1`, top `tc11_top`, 50 MHz
constraint:

| Resource | Value |
| --- | ---: |
| LUT | 16,219 / 17,600 (92.15%) |
| FF | 6,657 / 35,200 |
| CARRY4 | 1,038 / 4,400 |
| DSP48E1 | 48 / 80 |
| BRAM18 | 0 / 120 |
| Fmax | 50.8311 MHz |
| Min period / slack | 19.673 ns / +0.327 ns |
| Bitstream | `evidence/g11/rf2/raw/programming/rf2_shared48_seed2_tc11.bit` |
| SHA-256 | `26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089` |

The critical path is the microprice radix-4 divider. Placer sensitivity was
observed: a seed-3 reroute failed nextpnr region expansion for 48 DSPs, so the
verified seed-2 route is retained.

## Physical result and boundary

See `evidence/g11/rf2/G11-RF2-EXECUTION-REPORT.md` and
`evidence/g11/results.json`. Summary:

- Exact RF2 image programmed (`openFPGALoader` exit 0; `isc_done=1 isc_ena=0
  init=1 done=1`), matching `tc11_fw.bin` started, PL ID/version/capabilities
  read over GP0, direct GP0 register write/read passed.
- Mode A mixed 67 packets: 1,720 PL cycles, exact vs Python reference.
- Mode A mixed 4,096 packets: 99,092 PL cycles, 24.19 cycles/packet, 1.982 ms,
  2.067M packets/s at 50 MHz nominal constraint, full 262,144-byte output exact
  vs Python reference (contains 1,024 risk packets).
- Mode B 60-event stress: 42 accepted, 6 rejected, 48 risk checks, 0 errors,
  9,418 PL cycles, 188.36 µs, 318.5k events/s at 50 MHz, exact output.
- DMA size sweep 8/128/4096/32768 beats: all completed with read=written and
  zero errors.
- Firmware `cmd=1` overall status was 1 (firmware-level Mode A/B digest path
  failed on the cold run) while safety sub-fields `estop_ok=1`,
  `dma_abort_ok=1`, `reset_ok=1` passed; L2 was enabled (`L2_CTRL=0x1`) while
  the bare-metal firmware only managed L1.

Not claimed: full physical pass, full 50,000-vector physical corpus, isolated
physical 32/33 timing, extended safety matrix, 10M physical operations, ARM
Cortex-A9 measurement, full PS-to-PL end-to-end timing, measured board clock,
power or thermal.
