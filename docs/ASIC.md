# TradingCore — ASIC lane (IHP SG13G2, block-level pre-silicon)

**Status: block-level GDSII included for all four kernels on the IHP SG13G2
130 nm open PDK; pre-silicon only. NOT taped out, NOT foundry signed off, NO
top-level routed die, NO padframe/package, NO silicon, NO SKY130 run.**

## What exists in this repository

- Four synthesizable kernels in `src/`: `tc_fixed_mul`, `tc_microprice`,
  `tc_ofi`, `tc_risk_gate`.
- Four-kernel top-level integration tile `src/tc_top.sv` with integration
  testbench `asic/tb/tb_tc_top.sv` (15 checks, 0 failures) and generic Yosys
  synthesis (`asic/evidence/synth-top.log`, 23,745 generic cells, 204 MB peak).
- OpenLane 3 Classic configuration templates in `asic/openlane/` targeting
  `ihp-sg13g2` (`sg13g2_stdcell`, 50 MHz / 20 ns target).
- **Block-level GDSII** for all four blocks in `asic/gds/`, with hashes and
  provenance in `asic/gds/MANIFEST.json` and `asic/gds/SHA256SUMS`, plus
  KLayout screenshots in `asic/gds/screenshots/`.

| Block | Die (µm) | Std cells | Util | Setup slack @ 50 MHz | DRC / LVS / antenna | GDS |
| --- | --- | ---: | ---: | ---: | --- | --- |
| `tc_fixed_mul` | 370.5 × 389.3 | 5,109 | 54.2% | +0.933 ns | 0 / 0 / 0 | `asic/gds/tc_fixed_mul.gds` |
| `tc_ofi` | 363.8 × 382.6 | 5,116 | 51.5% | +2.851 ns | 0 / 0 / 0 | `asic/gds/tc_ofi.gds` |
| `tc_microprice` | 564.6 × 583.3 | 10,553 | 48.6% | +5.904 ns | 0 / 0 / 0 | `asic/gds/tc_microprice.gds` (G4 rerun) |
| `tc_risk_gate` | 781.4 × 800.1 | 18,813 | 41.9% | +6.305 ns | 0 / 0 / 0 | `asic/gds/tc_risk_gate.gds` |

`tc_microprice.gds` is the G4 rerun matching the 129-bit canonical RTL
(`src/tc_microprice.sv`, SHA-256 `18028966…527d839`). All four block runs are
clean on the open PDK for Magic DRC, KLayout DRC, LVS, antenna and XOR, with
positive setup and hold slack at the 50 MHz target.

![TradingCore block GDSII layouts on IHP SG13G2](../docs/img/asic-gds-layouts.jpg)

*Rendered from the GDS files in `asic/gds/` with KLayout 0.29.10. Four
block-level layouts — not a full chip.*

![Detail of the tc_ofi GDSII layout](../docs/img/asic-gds-tc_ofi-detail.jpg)

*`tc_ofi` layout detail: standard-cell rows, power straps and metal routing
from the shipped GDSII.*

## Why IHP SG13G2 and not SKY130

TradingCore's ASIC flow was built around the IHP SG13G2 open PDK and the
pinned OpenLane2 image (`ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23`); the
OpenLane configs set `"PDK": "ihp-sg13g2"` and the block results, timing
corners and DRC/LVS evidence are all IHP. There is no SKY130 PDK, config,
library or run in this repository. Porting to SKY130 would be a new physical
target requiring its own PDK/config setup, synthesis, P&R, DRC/LVS and timing
measurements — it is not claimed here.

## What is NOT established

- No top-level routed die or top-level GDS/DEF/LEF/SPEF/SDF package; the GDS
  files are the four individual blocks only.
- No padframe, IO ring, power pads, ESD/latch-up, DFT/scan, seal ring,
  clock/reset tree or package/board definition.
- No foundry-qualified PDK/NDA sign-off, density/fill/IR-drop/EM foundry decks,
  or multi-corner full-die STA. IHP SG13G2 is an open PDK; these block-level
  pre-silicon runs are not foundry sign-off.
- No mask generation, shuttle order, wafer fabrication or post-silicon bring-up.
- No SKY130 target, config or result.
- No physical FPGA claim in this ASIC lane; AX7010 FPGA validation is separate
  in `fpga/` and is kernel-scoped.

## Reproduce the synthesis and simulation

```bash
cd asic
bash sim.sh      # iverilog/vvp in the pinned openlane2 image -> evidence/tb-top.log
bash synth.sh    # generic Yosys synthesis -> evidence/synth-top.log
```

GDS generation itself used the block-level OpenLane runs in the private
PhotonIP tapeout flow (same `asic/openlane/*.json` templates, IHP SG13G2,
OpenLane2 image); the resulting GDSII is committed under `asic/gds/` and
pinned by SHA-256. The release boundary is honest: measured pre-silicon
open-PDK results are recorded; missing top-level/foundry/silicon evidence is
absent rather than inferred.
