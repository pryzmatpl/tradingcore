# AX7010 FPGA validation record

**Board:** ALINX AX7010 carrier, Zynq-7000 `xc7z010clg400-1` (PL JTAG IDCODE
`0x3722093`, ARM DAP `0x4ba00477`). **Cable:** Digilent JTAG-HS2 (FT232H),
`openFPGALoader -c digilent_hs2 -b zybo_z7_10`, JTAG 6.00 MHz.

**Result: 82 / 82 checks passed, 0 failures.** Measured fabric clock
**50.0548 MHz**; routed timing **52.96 MHz** against the 50 MHz constraint.
Bitstream `fpga/evidence/bitstream/tc4.bit` (2,083,877 bytes), SHA-256
`a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80`.

The raw record is `fpga/evidence/` with a machine-readable
`MANIFEST.json`; the full narrative is in [`../BLOG.md`](../BLOG.md) and the
board flow in [`../../fpga/README.md`](../../fpga/README.md).

## Sequence that produced the result

1. **Build from repo RTL** — `fpga/build.sh` stages `src/tc_microprice.sv`,
   `src/tc_risk_gate.sv` and the FPGA cores from `fpga/rtl/`, runs Yosys
   0.71, nextpnr-xilinx (openXC7, heap placer, router2, seed 2, 4 threads),
   fasm2frames and xc7frames2bit.
2. **Program** — `openFPGALoader` writes the PL SRAM; the log records
   `isc_done 1 isc_ena 0 init 1 done 1` (`evidence/logs/program.log`).
3. **Test** — `fpga/test.py` runs 82 vectors over JTAG and recomputes each
   answer independently in Python arbitrary precision:
   `TC_FPGA_HW_RESULT checks=82 failures=0`
   (`evidence/logs/test.log`, `evidence/results.json`).
4. **Verify** — `npm run evidence` re-hashes every file in the evidence
   manifest and checks the result, timing, simulation, formal and Z3 markers.

## Findings from the board

| Finding | Measured symptom | Fix | Evidence |
| --- | --- | --- | --- |
| Canonical 128-bit OFI timing | 46.55 MHz max on first build, 50 MHz constraint missed | Exact signed 66/67-bit FPGA core; SBY + Z3 + 31,489-check equivalence sim | `fpga/evidence/README.md`, `fpga/evidence/formal/` |
| JTAG scan bridge lost writes | ~1/30 argument writes dropped; fixed_mul vectors failed | Two-flop synchronizers on TAP `CAPTURE`/`UPDATE` before edge detection | `fpga/rtl/tc_scan_x.sv` |
| Fixed-multiply critical path | Old fixed_mul timing marginal; negative rounding path worst | Fold rounding offset (+2^31 / +2^31−1) into initial accumulator | `fpga/rtl/tc_fixed_mul_ax7010_core.sv`, `fpga/evidence/formal/` |

## Raw result summary

| Module | Checks | Raw wrapper latency (cycles) | RTL contract (cycles) |
| --- | ---: | ---: | ---: |
| identity + clock | 3 | — | — |
| `tc_fixed_mul` | 12 | 65 | 64 |
| `tc_ofi` | 37 | 1 | 1 |
| `tc_microprice` | 17 | 194 | 193 |
| `tc_risk_gate` | 13 | 65 | 64 |

The multicycle raw wrapper cycle count includes one synchronous controller
observation edge over the RTL contract. Host JTAG accesses are not included in
the kernel latency.

## What this record does not claim

No power/thermal measurement, no sustained throughput or hardware soak, one
board sample only, kernel-scoped JTAG top (not SoC/AXI/DMA/PCIe), and no
silicon or foundry sign-off. See `docs/VERIFICATION.md` for the full boundary.
