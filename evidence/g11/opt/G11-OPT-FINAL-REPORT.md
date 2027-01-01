# G11-OPT Final Report — Adaptive Optimization Campaign

Branch: `feat/tradingcore-g11-optimization` (base G11 `c1aed1c54a`).
Implementation commit: `7a2485a2b1`.
Physical validation status: **BLOCKED / NOT_PHYSICALLY_VALIDATED** (board PS
debug/system bus unresponsive; manual power cycle required).

## A. Speed — was the FPGA faster?

**No positive FPGA acceleration claim is made.**

| Comparison | Result |
|---|---|
| Optimized G11 FPGA vs host CPU C `-O3` | Host CPU faster on every measured workload (even comparing host CPU against **RTL simulation** of the optimized FPGA): Mode A mixed 1.86x, Mode B 3.04x, OFI 21.5x, fixed_mul 19.8x, microprice 3.60x, risk_gate 68.7x CPU-faster. |
| Optimized G11 FPGA vs ARM Cortex-A9 | **INCONCLUSIVE / NOT_MEASURED** — ARM firmware benchmark commands exist but were not physically executed. |
| Full PS→DMA→PL→DMA→PS vs CPU | **INCONCLUSIVE / BLOCKED** — no physical optimized streaming. |
| G10 physical kernel baseline vs host CPU | `CPU_FASTER` on all five measured engines (G10 evidence: OFI 50.06M vs 113.6M, fixed_mul 0.77M vs 172.6M, microprice 0.258M vs 2.215M, risk 0.77M vs 34.4M, DSP fixed 25.03M vs 172.6M). |

Workloads that improved substantially in **simulation** (not physical):
- Mode A mixed 4096: 200,910 → 72,605 cycles (**2.77x**; 1.019M → 2.821M pkt/s sim).
- Mode B 1024: 212,523 → 80,978 cycles (**2.62x**; 240.9k → 632.3k ev/s sim).
- OFI/fixed isolated: 20.1 → 13.1 cycles/pkt (**1.54x**).
- Microprice isolated: 196.2 → 70.1 cycles/pkt (**2.80x**).
- Edge vectors: 26,603 → 13,369 cycles (**1.99x**).
- Mode A backpressure: 3,359 → 2,694 cycles (**1.25x**).
- Risk gate isolated: 67.2 → 67.1 cycles/pkt (unchanged; fast 32-cycle
  candidate rejected for LUT area — it achieved 35.2 cycles/pkt = 1.91x).

Host CPU median (5 runs): Mode A mixed 5.26M/s, Mode B 1.92M/s, OFI 82.0M/s,
fixed_mul 75.4M/s, microprice 2.57M/s, risk 51.2M/s. Host CPU single-event
p50: Mode B 360 ns, microprice 341 ns, OFI 30 ns, fixed_mul 30 ns, risk 50 ns;
optimized PL-only simulation single-event cycles: OFI 38 (760 ns), fixed 39
(780 ns), microprice 105 (2.10 us), risk 102 (2.04 us), Mode B 107 (2.14 us),
before adding PS/DMA software overhead.

## B. Bottlenecks

1. **Initially limiting**: microprice 194-cycle II dominated Mode A mixed
   (~98.5% of cycles) and Mode B; DMA write channel was serialized at 2
   cycles/beat; fixed_mul/risk were 64-cycle LUT loops; exposure was 192
   cycles; LUT utilization was 98.25%.
2. **Largest delay**: microprice (64-cycle shift-add multiply + 129-cycle
   radix-2 divider); Mode B also serialized input fetch/output drain
   (~19 cycles/event overhead).
3. **Changes that removed bottlenecks**:
   - DSP-inferred fixed multiplier (16 DSP, 2-cycle elastic II=1) and
     microprice (16 DSP time-mux + exact radix-4 divider, 67-cycle II).
   - DMA write elastic fall-through register: 1 beat/cycle, AXI stability
     preserved; OFI/fixed floor 20.1 → 13.1 cycles/pkt.
   - Mode B fetch/output overlap: 80,985 vs 89,169 cycles for 1,024 events.
   - Exposure fast (DSP + radix-4 divide by 1e8, 64 cycles vs 192).
   - Config/DMA descriptor full-word writes saved 612 LUT cells, enabling the
     DSP engines to fit (final pack 16,982/17,600 LUT = 96.49%).
4. **Current dominant limitation**: microprice exact divider (~68-cycle II)
   and baseline risk gate (~65-cycle II) for engine-limited workloads; DMA
   packet floor ~13.1 cycles/pkt for OFI/fixed/risk; and **physical validation
   is blocked** by board PS state.

## C. Optimization progress

- Iterations completed: **6** (iter0 baseline, iter1 RID fix, iter2 DSP
  fixed/micro, iter3 risk/exposure fast + 16-DSP micro, iter4 Mode B overlap,
  iter5 DMA write streaming, iter6 final area-constrained integration).
- Candidates rejected: **3** (iter2 placement failure 48 DSP; iter3 103% LUT;
  risk-fast area candidate 17,558/17,600 LUT + 64 DSP rejected for final).
- Improvements retained: **5** (RID fix, DSP fixed_mul, fast microprice,
  fast exposure, Mode B overlap, DMA write streaming, config write
  optimization — counted as 7 retained changes across 6 iterations).
- Baseline → best (simulation): latency/throughput:
  - Mode A mixed cycles 200,910 → 72,605 (2.77x)
  - Mode B cycles 212,523 → 80,978 (2.62x)
  - OFI isolated cycles/pkt 20.1 → 13.1 (1.54x)
  - Microprice cycles/pkt 196.2 → 70.1 (2.80x)
  - Edge cycles 26,603 → 13,369 (1.99x)
- p99.9: **no physical p99.9 measured** (board blocked). Host CPU p99.9
  measured from 200k samples (Mode B 671 ns, microprice 440 ns; p99.9
  supported by top 200 observations). No FPGA p99.9 claim is made.

## D. Hardware

- Best built bitstream: `raw/candidates/opt6/tc11.bit`, SHA-256
  `caee1b135db8866336f22fdb8d536373e3db5c0760bbbed18f31d4880c83485a`
  (2,083,877 bytes).
- Routed static Fmax: **52.5679 MHz** at 50 MHz constraint (min period
  19.023 ns, **+0.977 ns slack**), `PASS_ROUTED`.
- Utilization: **16,982 / 17,600 LUT (96.49%)**, 7,250 / 35,200 FF (20.60%),
  1,107 / 4,400 CARRY4 (25.16%), 48 / 80 DSP (60.00%), 0 BRAM, 1/1 PS7.
- Physical test status: **NOT_PHYSICALLY_VALIDATED**; baseline G11 physical
  session reached GP0 write pass/read hang (missing `.MAXIGP0RID`), then
  board PS debug/system bus became unresponsive after SLCR soft reset;
  manual power cycle required. No optimized bitstream was physically
  programmed/measured. Power/thermal `NOT_MEASURED`.
- Preserved: G10 `tc10.bit` `533a4724…ccfa98`, `tc10_dsp.bit`
  `9b732248…542c`, `tc4.bit` `a49ec23b…3b80`; baseline G11 `tc11.bit`
  `101d7023…d9f4`; all G10/G11 evidence untouched.

## E. Correctness

- Reference mismatches: **0** in RTL simulation (20/20 comparisons pass:
  Mode A mixed, 4096 mixed, Mode B, 1024 Mode B, reject, 349 edge vectors,
  backpressure, fault/safety/reset/e-stop/watchdog, disabled engine).
- Engine unit tests: microprice 5,010 vectors exact; fixed_mul 5,144 exact;
  exposure 3,000 exact; risk_fast 3,000 exact (candidate).
- Formal: DMA AXI safety BMC depth 30 **PASS**; core integration BMC depth 25
  **PASS** (engines/exposure/DMA cutpointed); both bounded, not unbounded.
- Hardware failures: baseline G11 GP0 read hang due missing `.MAXIGP0RID`
  (fixed in iter1); later board PS unresponsive/blocked. No hardware
  functional failure was observed for any optimized candidate because none
  could be physically tested.
- E-stop/risk regression: RTL simulation `s2_*`, `s3_*`, `s4_*`, `fault`,
  `s5_disabled` all PASS; sticky e-stop through soft reset, invalid recovery
  ignored, magic recovery only, watchdog/stale/disabled gating preserved.

## F. Final verdict

**`INCONCLUSIVE`** for physically verified optimized G11 (physical
infrastructure blocked — stop condition D). On all available actual physical
evidence (G10 baseline) and host CPU measurements, the CPU is faster; the
optimized FPGA shows large simulation-only gains but remains
`NOT_PHYSICALLY_VALIDATED`. Do not claim FPGA outperforms CPU.

## G. Next optimization

1. Recover board via manual power cycle; validate opt6 physically and run
   firmware profiling (`cmd=1/11/12/13/14`) to replace simulation estimates
   with physical PS/PL stage latencies.
2. Area-optimize and re-enable the 32-cycle risk gate (prune telemetry/BRAM
   buffers) for risk-heavy/Mode B candidate workloads.
3. Continue microprice latency reduction (radix-8/pipelined divider) or
   duplicate microprice engines once LUT area is freed; optimize 16-beat
   AXI3 DMA bursts/deeper BRAM FIFOs for high-throughput profile.
