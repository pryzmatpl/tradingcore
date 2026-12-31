# TradingCore — ASIC lane

**Status: pre-silicon RTL integration only. NOT taped out, NOT foundry signed
off, NO top-level routed die, NO padframe/package, NO silicon.**

## What exists in this repository

- Four synthesizable kernels in `asic/rtl/`: `tc_fixed_mul`,
  `tc_microprice`, `tc_ofi`, `tc_risk_gate`.
- Four-kernel top-level integration tile `asic/rtl/tc_top.sv`.
- Integration testbench `asic/tb/tb_tc_top.sv` with measured simulation
  evidence in `asic/evidence/tb-top.log` (15 checks, 0 failures).
- Generic Yosys synthesis of `tc_top` in `asic/evidence/synth-top.log`
  (23,745 generic cells, 204 MB peak; synthesis only — not timing, power or
  silicon).
- OpenLane 3 Classic configuration templates in `asic/openlane/` targeting the
  open IHP SG13G2 PDK (`sg13g2_stdcell`). These are templates, not a claimed
  physical closure; `tc_top.config.json` is a template only and has no run.

## What is NOT established

- No top-level routed die or routed GDS/DEF/LEF/SPEF/SDF package in this
  repository.
- No padframe, IO ring, power pads, ESD/latch-up, DFT/scan, seal ring,
  clock/reset tree or package/board definition.
- No foundry-qualified PDK/NDA sign-off, density/fill/IR-drop/EM foundry decks,
  or multi-corner full-die STA. IHP SG13G2 is an open PDK; pre-silicon runs are
  not foundry sign-off.
- No mask generation, shuttle order, wafer fabrication or post-silicon bring-up.
- No physical FPGA claim in this ASIC lane; AX7010 FPGA validation is separate
  in `fpga/` and is kernel-scoped.

## Reproduce the synthesis and top integration simulation

```bash
cd asic
bash sim.sh      # iverilog/vvp in the pinned openlane2 image -> evidence/tb-top.log
bash synth.sh    # generic Yosys synthesis -> evidence/synth-top.log
```

The release boundary is honest: simulation and generic synthesis are measured
pre-silicon tool results; missing foundry/silicon evidence is absent rather
than inferred.
