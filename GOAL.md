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

## Where it stands (2026-12-31 UTC)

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
- [x] **Write-up** — `docs/BLOG.md` documents the architecture, the three
      hardware failures, the fixes and the limits.

Still open, explicitly not claimed:

- [ ] **Power / thermal measurement** — no current probe or rail
      instrumentation; power is `NOT MEASURED`.
- [ ] **Sustained throughput + hardware soak** — vectors are launched
      individually over JTAG; no streaming throughput benchmark or long soak.
- [ ] **Full SoC/AXI/DMA/PCIe integration on hardware** — this validation is
      kernel-scoped behind a BSCANE2 JTAG top.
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
`node tools/verify-evidence.mjs` re-hashes every pinned evidence file and
checks the 82/0 result, timing, bitstream hash, simulation, formal and Z3
markers; `npm test` runs those checks plus the machine-checkable spec tests.
