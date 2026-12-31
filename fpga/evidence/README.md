# TradingCore AX7010 Physical FPGA Hardware Validation

**Status: PASS — physically programmed and validated on an ALINX AX7010 (Zynq-7000 `xc7z010clg400-1`) on 2026-12-31 UTC.**

- **Hardware result:** `TC_FPGA_HW_RESULT checks=82 failures=0`
- **Measured fabric clock:** `50.054808 MHz` (100,396,570 cycles over 2.005733 s via the free-running on-chip cycle counter read over JTAG)
- **Routed timing:** `52.96 MHz` achieved at the `50.00 MHz` (20 ns) constraint on the fabric clock; `62.86 MHz` post-placement estimate; BSCANE2 DRCK `499.25 MHz`. No `ERROR: Max frequency` in the nextpnr log.
- **Bitstream:** `bitstream/tc4.bit`, 2,083,877 bytes, SHA-256 `a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80`
- **Machine-readable summary:** `MANIFEST.json` (all evidence hashes, timing/resources, test breakdown, verification checks, limitations)
- **Raw captures:** `results.json`, `logs/{build,synth,nextpnr,program,test}.log`, `logs/report.json`, `logs/run-status.txt`, `logs/tool-versions.log`, `formal/`, `sim/`

## Target and host path

| Item | Measured / configured |
| --- | --- |
| Board | ALINX AX7010 carrier with Zynq-7000 XC7Z010-CLG400-1 (`xc7z010clg400-1`) |
| Fabric clock | 50 MHz board oscillator on `PL_REFCLK` ball U18; XDC period 20.000 ns |
| JTAG chain | ARM DAP `0x4ba00477`, PL `0x3722093` |
| Programmer | Digilent JTAG-HS2 (FT232H), `openFPGALoader -c digilent_hs2 -b zybo_z7_10`, JTAG 6.00 MHz |
| Programming check | `isc_done 1 isc_ena 0 init 1 done 1` (SRAM programmed) |
| Host bridge | BSCANE2 chain 1, 39-bit scan frame (4-bit word address + 32-bit data), proven `cordic_jtag serve` binary used only as generic JTAG scan-frame master |
| Register path | indirect 32x32-bit argument mailbox; ID/version/status/control; 64-bit result, flags, cycle counter, start/done timestamps and latency registers |
| ID / version readback | `0x54434734` ("TCG4") / `0x00040000` |

This is a physical FPGA validation of the four TradingCore fixed-point kernels through a JTAG register top (`tradingcore_top_jtag_x`). It is **not** a PCIe/AXI/DMA/Ethernet/PTP validation and **not** a full SoC hardware validation.

## What was validated on the board

The test script (`fpga/test.py`) runs on the FPGA host, drives the JTAG scan master, and recomputes every expected value independently in Python arbitrary-precision arithmetic (no TypeScript import, no RTL import). It checks **82/82** items, 0 failures:

| Group | Checks | Coverage |
| --- | --- | --- |
| Identity + clock | 3 | ID `0x54434734`, version `0x00040000`, on-chip cycle counter vs wall clock (measured 50.0548 MHz) |
| `tc_fixed_mul` | 12 | Zero, Q1.0*Q1.0, signed min/max edges, `INT64_MIN`/`INT64_MAX` saturation/overflow, negative rounding, half-scale rounding, deterministic pseudo-random signed64 |
| `tc_ofi` | 37 | First-event zero delta, zeros, asymmetric volumes, repeated identical updates, random unsigned64 inputs, all-max saturation sequences, deterministic pseudo-random stream |
| `tc_microprice` | 17 | All-max exact numerator (`18446744073709551615`), zero denominator + `div_by_zero` flag, half-up rounding, extreme/random values |
| `tc_risk_gate` | 13 | Accept path plus reject codes 1–7 (kill/stale/data/price/qty/notional/position/exposure/tick/lot precedence cases) |

### Raw wrapper latency cycles

| Module | RTL contract cycles | Measured raw wrapper cycles | Note |
| --- | --- | --- | --- |
| `tc_fixed_mul` | 64 | 65 | one synchronous controller observation edge included |
| `tc_ofi` | 1 | 1 | single-cycle streaming output |
| `tc_microprice` | 193 | 194 | one synchronous controller observation edge included |
| `tc_risk_gate` | 64 | 65 | one synchronous controller observation edge included |

Raw cycles are counted from the launch edge to the controller's synchronous capture of `out_valid`. They are kernel latency in fabric clocks and exclude host JTAG transfer time. Instrumented results are in `results.json` (`latency_*_raw_cycles`, `clockMeasurement`, `tests`).

## Timing and device utilization (routed openXC7 build)

Final nextpnr-xilinx run (seed 2, heap placer, router2, 50 MHz constraint):

| Resource / timing | Used / available or result |
| --- | --- |
| Fabric clock Fmax (routed) | **52.96 MHz** PASS at 50.00 MHz (+5.9% margin) |
| Fabric clock Fmax (post-placement) | 62.86 MHz |
| Critical path | `tc_ofi_ax7010_core` narrow arithmetic path (price compare + 66/67-bit term); nextpnr auto-names the single fabric clock domain `u_fixed_mul.clk` |
| BSCANE2 DRCK Fmax | 499.25 MHz PASS at 50.00 MHz |
| Cross-domain max delay | fabric→BSCAN 9.23 ns; BSCAN→fabric 2.88 ns |
| SLICE_LUTX | 8,679 / 17,600 (49%) |
| SLICE_FFX | 4,583 / 35,200 (13%) |
| CARRY4 | 531 / 4,400 (12%) |
| DSP48E1 | 0 / 80 (0%) |
| RAMB18E1 / RAMB36E1 | 0 / 120, 0 / 60 (0%) |
| BSCAN | 1 / 4 |

Yosys 0.71 synthesis cell mix: 1,568 LUT2, 448 LUT3, 578 LUT4, 1,961 LUT5, 1,068 LUT6, 527 CARRY4, 1,439 FDCE, 3,144 FDRE.

## Implementation changes required for production FPGA closure

The canonical RTL files in `asic/rtl/` were **not modified**. FPGA-specific, bit-exact implementations are additive:

1. **`fpga/rtl/tc_ofi_ax7010_core.sv`** — canonical `tc_ofi` uses 128-bit intermediate adders and failed 50 MHz routed timing during bring-up (46.55 MHz). The AX7010 core uses mathematically exact signed 66-bit `bidTerm`/`askTerm` and 67-bit `delta`/`total` intermediates. Proven equivalent to the 128-bit contract by the no-assumption SBY transition proof (`ax7010_tc_ofi_step`) and Z3 bounds proof; RTL and hardware vectors match bit-exactly.
2. **`fpga/rtl/tc_fixed_mul_ax7010_core.sv`** — folds the rounding offset into the initial accumulator (`+2^31` positive, `+2^31-1` negative), removing the post-multiply 128-bit negate+add chain that became the worst path. Proven bit-exact by SV transition proof (`ax7010_tc_fixed_mul_step`) and Z3 folded-rounding/clamp/overflow proofs; same 64-cycle latency / 65 initiation interval.
3. **`fpga/rtl/tc_scan_x.sv`** — hardware bring-up exposed ~1/30 dropped JTAG writes caused by the asynchronous TAP `CAPTURE`/`UPDATE` levels crossing into the 50 MHz fabric domain. Two-flop synchronizers were added before edge detection; all 82 hardware checks pass after the fix.
4. **`fpga/rtl/tradingcore_top_jtag_x.sv` + `constraints/tradingcore_ax7010.xdc`** — single JTAG-accessible top instantiating the two FPGA cores plus canonical `tc_microprice` and `tc_risk_gate`, argument mailbox, result/flags/cycle/latency registers, and the board pin/clock constraints.

## Verification chain (all reproducible from the repo)

| Layer | Evidence | Result |
| --- | --- | --- |
| Host/JTAG/BSCAN top simulation (iverilog 12, pinned image) | `sim/ax7010-sim.log` | `TC_FPGA_SIM_PASS checks=7 failures=0` |
| Cycle-by-cycle AX7010 core vs canonical RTL (fixed_mul + OFI, edge + seeded random + backpressure) | `sim/ax7010-sim.log` | `AX7010_CORE_EQUIV_PASS checks=31489 failures=0` (216 fixed_mul ops, 761 OFI events) |
| Verilator lint of both FPGA cores | `sim/ax7010-sim.log` | `VERILATOR_AX7010_LINT_PASS` |
| SBY/Bitwuzla no-assumption full-width transition proofs | `formal/ax7010-formal.log` | `ax7010_tc_fixed_mul_step` PROVED, `ax7010_tc_ofi_step` PROVED |
| Z3 full-domain arithmetic transformation proofs | `formal/math-proofs.json` | 9/9 PROVED (4 fixed_mul folded rounding, 5 OFI narrow bounds/equivalence) |
| Repo-layout Yosys synthesis check | Yosys 0.46 local check (see `logs/tool-versions.log`) | Succeeds on committed `fpga-*_ax7010_core.sv` layout |
| openXC7 synth + nextpnr + bitstream | `logs/{build,synth,nextpnr}.log`, `logs/report.json` | Timing PASS at 50 MHz; `bitstream/tc4.bit` pinned by SHA-256 |
| Physical programming + hardware vectors | `logs/program.log`, `logs/test.log`, `results.json` | **82/82 checks PASS, 0 failures**, measured 50.0548 MHz |

Reproduction commands (run from the repository root):

```bash
# Host simulation + core equivalence + Verilator lint (Docker pinned image)
bash fpga/sim.sh

# SBY transition proofs (Docker pinned image; bitwuzla from image nix store)
TRADINGCORE_FORMAL_CPUSET=8-9 bash fpga/formal.sh

# Z3 arithmetic transformation proofs (requires z3-solver Python package)
python3 fpga/math-proofs.py

# Build on a host with OSS CAD Suite + openXC7 toolchain
TRADINGCORE_FPGA_WORK=/path/to/work bash fpga/build.sh

# Program + run hardware vectors on the FPGA host (writes raw evidence)
TRADINGCORE_FPGA_WORK=/path/to/work \
TRADINGCORE_FPGA_EVIDENCE_DIR=/path/to/evidence \
bash fpga/run.sh

# Validate evidence and regenerate MANIFEST.json
python3 fpga/evidence-manifest.py
```

Build-script environment overrides: `OPENXC7_HOME`, `OSS_HOME`, `FREQ_MHZ` (default 50), `NPNR_SEED` (default 2), `NPNR_THREADS` (default 4), `NPNR_ROUTER` (default router2), `NPNR_EXTRA`. Hardware test overrides: `TRADINGCORE_JTAG_TOOL`, `TRADINGCORE_JTAG_LIBDIR`, `TRADINGCORE_FPGA_RESULTS`.

## Build provenance note

The archived bitstream was produced on the FPGA host from the optimized FPGA cores staged as `rtl/tc_ofi.sv` and `rtl/tc_fixed_mul.sv` before the additive target-specific rename to `tc_ofi_ax7010_core` / `tc_fixed_mul_ax7010_core`. The committed FPGA files differ only by module name and header comment (verified by diff); the top-level instantiations match. The committed repo-layout synthesis script was re-checked with Yosys (syntax/elaboration pass); bit-for-bit bitstream reproducibility from the renamed layout is expected but the exact renamed-layout bitstream was not re-programmed during this run.

## Scope boundaries and honest limitations

- **Physical validation is AX7010-specific and kernel-scoped**: four fixed-point kernels via a BSCANE2 JTAG register top on one board. Full SoC (SRAM FIFO, DMA, dual-clock CDC, AXI/PCIe/Ethernet/PTP) is **not** physically validated here.
- **No power/thermal measurement**: no current probe, rail instrumentation, or thermal chamber was used. Power is **NOT MEASURED**.
- **No sustained throughput or long-duration hardware soak**: tests launch individual vectors through JTAG; host JTAG transfer time is not kernel latency/throughput. Streaming II behavior is established by RTL simulation/formal contracts, not by a hardware throughput benchmark.
- **Latency observation offset**: multicycle raw cycles include one controller observation edge over the RTL contract cycles (table above).
- **Single board/sample**: no voltage/temperature corners, aging, or batch yield characterization.
- **Other targets remain scoped**: PRYZM ECP5/iCE40/PCIe target packages are separate and are not validated by this AX7010 run.
- **No silicon/foundry signoff**: this does not change silicon or foundry-readiness status.
