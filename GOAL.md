# tradingcore — Goal

## Primary objective

Deliver TradingCore as a credible open hardware release: four fixed-point
market-data / risk kernels with exact contracts, a complete formal and
simulation evidence chain, a physically validated ALINX AX7010 FPGA port, and
an honest pre-silicon ASIC boundary.

**Physically validated** is not a metaphor here. It means: a bitstream built
from this repository's sources was loaded onto a real AX7010 board, all four
kernels returned bit-exact results for 82 independent vectors, and the
measurement clock, timing report, tests and artefact digests are all recorded
in `fpga/evidence/`.

## Where it stands (2027-01-01 UTC)

Done, each with a number and an artefact:

- [x] **Canonical RTL and spec** — four kernels + `tc_top`, machine-checkable
      ports/risk codes/latency claims, 63 deterministic + 416 randomized RTL
      checks, Verilator lint + Yosys synthesis.
- [x] **Formal chain** — bounded SBY/Bitwuzla jobs, no-assumption step proofs
      and Z3 arithmetic lemmas; FPGA cores proved equivalent to canonical.
- [x] **AX7010 physical validation** — 82/82 hardware checks, 0 failures,
      measured 50.0548 MHz, routed 52.96 MHz at 50 MHz constraint, bitstream
      SHA-256 `a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80`.
- [x] **Public evidence integrity** — `npm run boundary`, `npm run evidence`,
      `npm test`, `npm run typecheck` pass; evidence hashes are regenerated
      and checked.
- [x] **ASIC pre-silicon lane** — `tc_top` 15/15 integration checks, generic
      Yosys synthesis (23,745 cells), OpenLane templates and block-level GDSII
      for all four kernels on IHP SG13G2 (clean block DRC/LVS/antenna, positive
      setup slack at 50 MHz, SHA-256 manifest + KLayout screenshots).
- [x] **G11 PS-to-PL streaming + optimization** — AXI4-Lite control/AXI3 HP0
      DMA, Mode A/B packet engine, six optimization iterations, and a 32-cycle
      exact risk gate sharing one 16-DSP multiplier with exposure (48 DSP
      total). Routed `rf2_shared48` seed 2: 16,219/17,600 LUT, 6,657 FF,
      1,038 CARRY4, 48/80 DSP, 0 BRAM, 50.8311 MHz, +0.327 ns slack; bitstream
      SHA-256 `26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089`.
- [x] **G11-RF2 first physical run — `PHYSICAL_PARTIAL`** — exact image
      programmed (`isc_done=1 init=1 done=1`), firmware started, GP0 read/write
      passed, Mode A 67/4,096 board outputs exact vs Python reference
      (4,096 packets: 99,092 PL cycles), Mode B 60-event shared stress exact
      (42 accepted, 6 rejected, 9,418 PL cycles), DMA sweep passed. **Not a
      full physical pass.**
- [x] **Write-ups** — `docs/BLOG.md` (four-kernel board bring-up) and
      `docs/BLOG-G11.md` (G11 optimization + partial physical validation),
      both with claim gates.

Still open, explicitly not claimed:

- [ ] **G11 full physical validation** — the RF2 run is `PHYSICAL_PARTIAL`.
      Remaining: full 50,000-vector risk corpus on hardware; isolated physical
      32-cycle latency / 33-cycle II; extended shared-multiplier/backpressure/
      reset-during-activity/disabled-engine safety matrix; 10M physically
      verified risk operations; complete PS-to-PL software/cache/AXI/DDR
      end-to-end timing; ARM Cortex-A9 reference; actual board clock. The board
      needs a manual KEY1 / 5 V power cycle after the validation-firmware load
      wedged the PS/debug state.
- [ ] **Power / thermal measurement** — no current probe or rail
      instrumentation; power is `NOT MEASURED`.
- [ ] **Sustained throughput + hardware soak for G11** — the four-kernel
      vectors are launched individually over JTAG; no long-duration G11 soak.
- [ ] **Full SoC/PCIe/Ethernet/PTP integration on hardware** — the four-kernel
      validation is kernel-scoped behind a BSCANE2 JTAG top; G11 has PS-PL
      AXI/DMA but not the full SoC/network stack.
- [ ] **ASIC top-level closure / tapeout / foundry sign-off / silicon** —
      block-level pre-silicon GDSII exists on IHP SG13G2, but there is no
      top-level routed die, padframe, package, mask set, foundry-qualified
      sign-off or fabricated silicon; no SKY130 run exists.

## Non-negotiables

- A `not_run` or `absent` is a valid result. Report it as such; never upgrade
  it.
- Never claim a gate is closed without the number and the artefact behind it.
- The numbers and the provenance are the claim: if the artefact disagrees
  with the copy, the copy is wrong.
- A board result is kernel-scoped. Do not turn it into a silicon, SoC or
  power claim.
- Do not ship a design whose evidence disagrees with its source.

## How the gate is run

`node tools/verify-public-boundary.mjs` scans the tree for private material;
`node tools/verify-evidence.mjs` re-hashes every pinned four-kernel evidence
file and checks the 82/0 result, timing, bitstream hash, simulation, formal and
Z3 markers; `node tools/verify-g11-evidence.mjs` does the same for G11
(`PHYSICAL_PARTIAL` status, RF2 bitstream/log/result markers, explicit
`NOT_MEASURED` list); `npm test` runs those checks plus the machine-checkable
spec tests.
