# TradingCore block GDSII — IHP SG13G2 (pre-silicon, block-level)

This directory ships the GDSII layouts for the four TradingCore blocks, built
from the canonical RTL in `src/` with OpenLane on the **IHP SG13G2 130 nm open
PDK** (`ihp-sg13g2`). They were produced by block-level pre-silicon runs — not
a top-level chip, not a foundry tapeout, and **not SKY130**.

| Block | Die (µm) | Std cells | Util | Setup slack @ 50 MHz | DRC / LVS / antenna | GDS |
| --- | --- | ---: | ---: | ---: | --- | --- |
| `tc_fixed_mul` | 370.5 × 389.3 | 5,109 | 54.2% | +0.933 ns | 0 / 0 / 0 | `tc_fixed_mul.gds` (4.6 MB) |
| `tc_ofi` | 363.8 × 382.6 | 5,116 | 51.5% | +2.851 ns | 0 / 0 / 0 | `tc_ofi.gds` (4.8 MB) |
| `tc_microprice` | 564.6 × 583.3 | 10,553 | 48.6% | +5.904 ns | 0 / 0 / 0 | `tc_microprice.gds` (9.8 MB) |
| `tc_risk_gate` | 781.4 × 800.1 | 18,813 | 41.9% | +6.305 ns | 0 / 0 / 0 | `tc_risk_gate.gds` (17.1 MB) |

`tc_microprice.gds` is the G4 rerun on the 129-bit canonical RTL (RTL SHA-256
`18028966…527d839`); the other blocks are the clean baseline block runs.
Per-block details, hashes and provenance are in [`MANIFEST.json`](MANIFEST.json)
and [`SHA256SUMS`](SHA256SUMS).

Screenshots rendered from these GDS files with KLayout 0.29.10 are in
[`screenshots/`](screenshots/) and in `docs/img/asic-gds-layouts.jpg` /
`docs/img/asic-gds-tc_ofi-detail.jpg`.

## What this is and is not

- **Is:** clean block-level pre-silicon layouts on an open PDK: positive setup
  and hold slack at 50 MHz, zero Magic/KLayout DRC errors, zero LVS errors,
  zero antenna violations, zero XOR differences, with the OpenLane config
  templates in `../openlane/`.
- **Is not:** a top-level routed die, a padframe/IO ring/ESD/DFT/seal ring or
  package; **not** foundry-qualified sign-off (IHP SG13G2 is an open PDK);
  **not** a tapeout, mask set or silicon; and **not** SKY130. No SKY130 PDK,
  config or run exists in this repository.

See [`../../docs/ASIC.md`](../../docs/ASIC.md) for the full ASIC-lane boundary.
