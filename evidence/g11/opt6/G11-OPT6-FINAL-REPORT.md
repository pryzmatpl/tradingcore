# G11-OPT6-RECOVERY — Final Report

Branch: `feat/tradingcore-g11-opt6-recovery`
Base: `feat/tradingcore-g11-optimization`
`39077cef79e9cb38ff6752039ba06e7b49716472`
Implementation commit: **`297d5d7b44`**
Board: ALINX AX7010, XC7Z010CLG400-1, 50 MHz PL clock, JTAG-HS2/FT232H.
Evidence root: `evidence/g11/opt6/`.

## Direct answers to the required questions

| Question | Answer |
|---|---|
| Was the board recovered? | **No — `BLOCKED_BY_HARDWARE`.** The Digilent USB adapter is held by another agent's hung `openFPGALoader` process (`LIBUSB_ERROR_BUSY` on OpenOCD scan/AP0); the prior campaign's PS/debug bus state also requires a manual power cycle. No process of another agent was killed. |
| Was `opt6` physically programmed? | **No — `NOT_MEASURED` in this campaign.** SHA-256/size/provenance of `opt6/tc11.bit` re-verified (`caee1b13…485a`); programming was not possible. |
| Did the PS communicate with PL? | **`NOT_MEASURED`** in this campaign (no GP0 read/write, no firmware load, no AXI trace). Prior campaign only reached GP0 write pass / read hang before the board became unresponsive; that was baseline G11, not opt6. |
| Were all four engines exercised physically? | **No — `NOT_MEASURED`** (0 physical events, 0 physical tests in this campaign). |
| Measured ARM Cortex-A9 CPU throughput? | **`NOT_MEASURED`** — `cmd=13/14` are implemented/ready in firmware but were not executable on hardware. Desktop x86 measurements are explicitly labeled `HOST_CPU_ONLY_NOT_ARM_CORTEX_A9` in `ARM-CPU-VS-FPGA-BENCHMARK.md`. |
| Measured FPGA kernel throughput (physical)? | **`NOT_MEASURED`**. Only RTL simulation numbers exist and are labeled `SIMULATION_ONLY`. |
| Measured complete PS→PL throughput/latency? | **`NOT_MEASURED`**; `BLOCKED_BY_HARDWARE`. |
| Which implementation is faster for each workload? | **No physical comparison is possible**; all physical workload comparisons are `NOT_MEASURED`/`INCONCLUSIVE`. No FPGA acceleration claim is made. |
| Was the 32-cycle risk gate successfully routed? | **Yes — `PASS_ROUTED`** for `rf2_shared48` seed 2: Fmax **50.8311 MHz**, min period **19.673 ns**, slack **+0.327 ns** at 50 MHz; **16,219/17,600 LUT (92.15%)**, 6,657 FF, 1,038 CARRY4, 48/80 DSP, 0 BRAM, 1 PS7. |
| Was it physically validated? | **No — `ROUTED_NOT_PHYSICALLY_VALIDATED` / `BLOCKED_BY_HARDWARE`.** |
| LUT/FF/DSP/BRAM headroom remaining? | **1,381 LUT free** (7.85%), **28,543 FF free**, **32 DSP free** (48/80 used), **3,362 CARRY4 free**, **120 BRAM18 free**. Routed LUT 16,219 is 81 below the ~17,300 target and ≥300 LUT free target is exceeded. |
| What remains unverified? | Physical opt6 validation, physical risk-fast validation, PS↔PL/GP0/AXI/DMA/DDR/ARM streaming, physical throughput/latency/p99.9/event digests, ARM CPU reference, power/thermal, physical e-stop/watchdog proof (only RTL simulation + bounded BMC so far). |

## 1. Physical recovery

`PHYSICAL-RECOVERY-REPORT.md` records the bounded diagnostics. Summary:

- Host reachable; FTDI `0403:6014` enumerated.
- `/dev/bus/usb/005/002` held by another agent's `docker run ... openFPGALoader ... jane.bit`; both `openocd -f jtagscan.cfg` and AP0 read failed with `libusb_claim_interface() failed with LIBUSB_ERROR_BUSY`, rc=1. No JTAG TAP/IDCODE/DAP/config-pin/PS access was possible.
- Prior campaign records PS/debug bus unresponsive after the GP0-read hang session; TAPs responded but AP0/AP1 returned `JTAG-DP STICKY ERROR`, CPU halt failed, `openFPGALoader` hung at `INIT_B`, and a manual power cycle/KEY1 is required. No remote power switch exists.
- G10/G11 historical evidence and bitstreams were not modified; hashes re-verified:
  `tc10.bit` `533a47…ccfa98`, `tc10_dsp.bit` `9b7322…542c`,
  `tc4.bit` `a49ec2…3b80`, baseline G11 `tc11.bit` `101d70…d9f4`,
  opt6 `tc11.bit` `caee1b13…485a`.

## 2. opt6 validation status

`OPT6-PS-PL-VALIDATION.md` documents provenance and full firmware command
mapping (`cmd=1` verify, `cmd=2` benchmark, `cmd=3` CPU selftest, `cmd=11`
opt throughput, `cmd=12` opt latency histograms, `cmd=13` ARM CPU packet
reference, `cmd=14` ARM CPU kernel-only). No command was executed because the
board was blocked.

Verified `opt6` facts: SHA-256 matches expected
`caee1b135db8866336f22fdb8d536373e3db5c0760bbbed18f31d4880c83485a`;
size is 2,083,882 bytes vs task-stated 2,083,877. The 5-byte delta is the
longer `xc7frames2bit` header design path (`...-opt6`), not a different image;
see `raw/opt6/OPT6-PROVENANCE.md`. Routed metrics (from G11-OPT evidence):
52.5679 MHz @ 50 MHz, +0.977 ns slack, 16,982/17,600 LUT, 7,250 FF, 48 DSP,
0 BRAM — `ROUTED_NOT_PHYSICALLY_VALIDATED`.

## 3. Risk-gate optimization result (offline verified)

`RISK-FAST-OPTIMIZATION.md` contains the full iteration table, RTL details,
candidate comparison and verification. Summary:

- New `tc11_risk_gate_fast2`: exact 32-cycle latency / 33-cycle II (64→32
  cycles per risk operation; 2x). It removes the v1 92-bit sequential
  limit-scaler registers, precomputes single-bit simple checks at accept, and
  time-multiplexes one 64x64 16-DSP multiplier for `price*qty`,
  `max_notional*1e8`, and `(max_exposure-exposure)*1e8` in the first cycles
  while radix-4 resting modulo processes two dividend bits per cycle over 32
  cycles.
- One shared core-level 16-DSP multiplier is time-shared with the Mode B
  exposure unit (never concurrent by construction: risk completes before
  exposure starts; Mode B blocks Mode A dispatch). This keeps the design at
  **48/80 DSP** instead of 64/80. A dedicated 64-DSP variant packed at 16,638
  LUT but failed nextpnr placement
  (`Failed to expand region ... of 64 DSP48E1s`), so it was rejected.
- Selected routed candidate `rf2_shared48` (seed 2 heap):
  **16,219/17,600 LUT (92.15%, 1,381 free)**, 6,657/35,200 FF (18.91%),
  1,038/4,400 CARRY4 (23.59%), 48/80 DSP (60%), 0 BRAM, 1 PS7;
  **Fmax 50.8311 MHz**, min period 19.673 ns, **+0.327 ns slack** at 50 MHz;
  bitstream SHA-256
  `26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089`,
  2,083,887 bytes. Source hashes of the exact built RTL match the committed
  worktree (verified).
- Hierarchy synthesis shows the risk gate module itself is **smaller** than
  the baseline: `tc_risk_gate` 1,736 primitive LUTs / 1,471 FF / 236 CARRY4
  vs `tc11_risk_gate_fast2` 1,442 / 750 / 168 (+ shared core multiplier).
- RTL simulation-only gains vs opt6: risk-only 256 pkts 17,187→8,995 cycles
  (67.14→35.14 cycles/pkt, **1.91x**); single risk DMA job 102→70 cycles;
  edge 349 events 13,369→9,529 (**1.40x**); Mode B 80 events 6,849→6,721
  (−128 cycles with 4 accepted candidates); mixed/Mode B 1024 unchanged in
  this vector (no accepted candidates). These are `SIMULATION_ONLY`.
- Verification: risk-gate exact 50,000/50,000 vectors (5,000 structured
  tick/lot/limit edges + 45,000 random 64-bit domain), exposure fast
  3,000/3,000 exact, full G11 RTL suite **20/20 PASS** including
  e-stop/sticky/wrong-key/magic-recovery/watchdog/stale/disabled scenarios
  plus a 60-event Mode B stress (42 accepted/6 rejected) exercising the
  shared risk/exposure multiplier back-to-back with exact output hex,
  bounded formal DMA BMC depth 30 PASS and core BMC depth 25 PASS (bounded,
  engines/exposure/DMA cutpointed).
- A seed-3 reroute attempt to improve timing margin failed nextpnr region
  expansion for 48 DSP; the verified seed-2 bitstream above is retained and
  its logs are preserved in `raw/candidates/rf2_shared48_seed3_failed/`.
  This placer sensitivity is a documented remaining risk.

## 4. Correctness and safety status

| Gate | Status |
|---|---|
| Risk gate exact arithmetic (full 64-bit operands, arbitrary tick/lot, signed position, limits/exposure, priority) | **PASS** in RTL unit vectors 50,000/50,000 |
| Exposure exact divide/overflow with shared product | **PASS** 3,000/3,000 |
| Full G11 core regression (20 comparisons/output digests) | **PASS 20/20** (`PASS_RTL_SIMULATED`) |
| E-stop sticky through soft reset, invalid recovery rejected, magic recovery only | **PASS** RTL scenarios `s2_*`, `s3_*`, `s4_*` |
| Watchdog / stale feed / disabled-engine blocking | **PASS** RTL scenarios `s4_wd`, `s4_stale`, `s5_disabled` |
| DMA abort/error/reset/backpressure | **PASS** RTL `fault`, `s2/s3/s4`, `mixa_bp` |
| Formal DMA BMC depth 30 | **PASS** (`FORMAL_BOUNDED`; assumptions in log) |
| Formal core integration BMC depth 25 | **PASS** (`FORMAL_BOUNDED`; cutpointed engines/exposure/DMA) |
| Physical hardware correctness | **NOT_MEASURED** (`BLOCKED_BY_HARDWARE`) |

No reference mismatches were observed in the RTL/unit simulations above. No
physical tests were executed, so no physical correctness claim exists.

## 5. Microprice and DMA investigation (remaining bottlenecks)

- **Microprice** remains the dominant latency path. Hierarchy synthesis for
  `tc11_microprice_fast` is 2,362 cells (1,384 primitive LUTs), 16 DSP48E1,
  781 FF, 179 CARRY4; it is 67-cycle latency/68 II (~70.1 cycles/pkt including
  DMA overhead). The opt6/new routed critical path is the radix-4 exact
  divider (`u_microprice.rem_r` through two 65-bit subtract stages); in the
  new seed-2 route its delay is 19.673 ns (Fmax 50.8311 MHz, +0.327 ns
  slack). A radix-8 (3 bits/cycle) divider would reduce the divider from 65
  cycles to ~44 cycles (a potential ~70→~49 cycles/pkt simulation gain,
  ~1.4x), but adds a third cascaded 65-bit subtract stage in the same cycle,
  increasing the already-critical logic depth by roughly 50% and endangering
  the 50 MHz constraint; pipelining it would change initiation interval/state
  or require extra divider datapath area. A parallel second microprice engine
  would consume the remaining headroom (16 DSP + ~1.4k LUT primitives + 781
  FF), leaving almost no LUT margin after routing and likely worsening the
  50 MHz path unless carefully pipelined. Zero-denominator behavior (1-cycle
  response, value 0, dbz flag) and full 129-bit numerator/half-up rounding
  were preserved in the existing fast engine (5,010 unit vectors exact).
  **Decision:** do not integrate a more complex microprice divider/parallel
  engine without physical end-to-end measurements; record radix-8 with
  registered carry-select compare and pipelined/parallel microprice as next
  experiments.
- **DMA**: hierarchy `tc11_dma_axi3_master` is 1,228 cells (623 primitive
  LUTs), 92 CARRY4, 511 FDCE, two 16-deep x 64-bit FIFOs (22 RAM32M), 8-beat
  bursts. Current verified simulation floor is ~13.1 cycles/pkt for
  OFI/fixed/risk isolated (8 beats + ~5 handshake/gap cycles); Mode A mixed
  and Mode B are engine-limited. A 16-beat AXI3 burst (AxLEN=15) could
  amortize burst setup over two packets (ideal ~10–11 cycles/pkt, ~20%
  high-throughput gain if DDR/PS bandwidth permits), but requires 32-deep
  BRAM FIFOs, remainder/odd-packet handling, burst/backpressure/reset/abort
  changes, and physical DDR measurement to prove end-to-end benefit. Existing
  backpressure/reset/abort behavior is covered by RTL `mixa_bp`, `fault`,
  and `s2/s3/s4` tests (all PASS); no 16-beat variant was integrated without
  physical data. **Decision:** keep the verified 8-beat/16-deep DMA for this
  bitstream; record 16-beat bursts + deeper BRAM FIFO as the next
  high-throughput experiment after physical recovery.

## 6. Final status

| Item | Status |
|---|---|
| Board recovery | `BLOCKED_BY_HARDWARE` |
| Physical opt6 validation | `NOT_MEASURED` |
| Physical ARM/PS/PL benchmark | `NOT_MEASURED` |
| Risk-fast RTL simulation | `SIMULATION_ONLY` / PASS (20/20 + 50k vectors) |
| Formal | `FORMAL_BOUNDED` (DMA depth 30, core depth 25 PASS) |
| Risk-fast 32-cycle routed build | `ROUTED_NOT_PHYSICALLY_VALIDATED` — PASS_ROUTED Fmax 50.8311 MHz, +0.327 ns slack, 16,219 LUT, 48 DSP |
| Physical validation of risk-fast | `NOT_PHYSICALLY_VALIDATED` |
| Physical e-stop/risk regression | `NOT_MEASURED` (RTL simulation only PASS) |
| Power/thermal | `NOT_MEASURED` |

## 7. Final objective assessment

- RTL optimization target **achieved offline**: 32-cycle exact risk gate fits
  with **1,381 free LUT**, **32 free DSP**, positive timing slack, 0 BRAM,
  no LUT/DSP overflow, no unconstrained constraints, and no simulation/formal
  regression.
- Physical demo objective **blocked**: no board recovery/programming/benchmark
  was possible. The honest final status is `ROUTED_NOT_PHYSICALLY_VALIDATED`
  for the new bitstream and `BLOCKED_BY_HARDWARE` / `NOT_MEASURED` for all
  physical runtime claims. Manual power cycle plus freeing the JTAG adapter
  are required before the first physical opt6/risk-fast measurement.
