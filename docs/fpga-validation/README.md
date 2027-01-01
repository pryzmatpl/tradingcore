# AX7010 FPGA validation records

**Board:** ALINX AX7010 carrier, Zynq-7000 `xc7z010clg400-1` (PL JTAG IDCODE
`0x3722093`, ARM DAP `0x4ba00477`). **Cable:** Digilent JTAG-HS2 (FT232H),
`openFPGALoader -c digilent_hs2 -b zybo_z7_10`, JTAG 6.00 MHz.

This file records two boards-on validation chapters: the four-kernel
kernel-scoped JTAG run (PASS) and the G11 PS-to-PL streaming run
(`PHYSICAL_PARTIAL`). They are deliberately not merged into one verdict.

## Chapter 1 — four-kernel JTAG validation (2026-12-31)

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

## What the four-kernel record does not claim

No power/thermal measurement, no sustained throughput or hardware soak, one
board sample only, kernel-scoped JTAG top (not SoC/AXI/DMA/PCIe), and no
silicon or foundry sign-off. See `docs/VERIFICATION.md` for the full boundary.

---

## Chapter 2 — G11-RF2 PS-to-PL physical validation (2027-01-01) — `PHYSICAL_PARTIAL`

Second board run: the exact routed `rf2_shared48` seed-2 image (SHA-256
`26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089`,
2,083,887 bytes) was programmed, matching firmware started, and the PL+DMA
path was exercised against independent Python references.

| Check | Result | Boundary |
| --- | --- | --- |
| Programming | `openFPGALoader` exit 0, `Load SRAM: 100.00%`, `isc_done=1 isc_ena=0 init=1 done=1` | hardware configured |
| Firmware + GP0 | mailbox ID `0x54433131`, version `0x000b0000`, caps `0x000007ff`; ID/version reads and register write/read passed | firmware `cmd=1` overall status 1; safety sub-fields `estop_ok=1`, `dma_abort_ok=1`, `reset_ok=1` |
| Mode A mixed 67 packets | 1,720 PL cycles, output SHA-256 `a4fe39cc…0cbd9d` exact vs Python | PL+DMA kernel path, JTAG preload/read outside cycle window |
| Mode A mixed 4,096 packets | 99,092 PL cycles = 24.19 cycles/pkt = 1.982 ms = 2.067M pkt/s at 50 MHz nominal; full 262,144-byte output SHA-256 `2b99edeb…a15f3ad` exact vs Python; contains 1,024 risk packets | same boundary |
| Mode B shared stress, 60 events | 42 accepted, 6 rejected, 48 risk checks, 0 errors, 9,418 PL cycles = 188.36 µs = 318.5k events/s at 50 MHz nominal; output SHA-256 `a04ca847…663cee` exact vs Python | shared risk/exposure multiplier |
| DMA sweep | 8 / 128 / 4096 / 32768 beats: done, read=written, error_count=0 | transfer-level check |

**Not measured / not claimed:** full 50,000-vector risk corpus on hardware,
isolated physical 32-cycle latency / 33-cycle II, extended shared-multiplier /
backpressure / reset-during-activity / disabled-engine safety matrix, 10M
physically verified risk operations, complete PS-to-PL software/cache/AXI/DDR
end-to-end timing, ARM Cortex-A9 benchmark, actual on-board clock frequency and
power/thermal are **`NOT_MEASURED`**. After a validation-firmware load for the
50k corpus left the PS/debug state wedged (`JTAG-DP STICKY ERROR`, DSCR
timeout), the board needs a manual KEY1 / 5 V power cycle. No RTL or candidate
image was changed.

Raw record: `evidence/g11/rf2/` and `evidence/g11/results.json`; narrative:
[`g11/README.md`](../../g11/README.md) and
[`docs/BLOG-G11.md`](../BLOG-G11.md). Re-check with
`node tools/verify-g11-evidence.mjs`. This chapter is **`PHYSICAL_PARTIAL`**,
not a full physical pass.
