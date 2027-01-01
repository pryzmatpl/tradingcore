# TradingCore G11: a 32-cycle risk gate, 48 DSPs, and a partial run on real silicon

*After the four-kernel AX7010 milestone passed 82 / 82 checks, TradingCore moved
from a kernel-scoped JTAG bring-up to a PS-to-PL streaming architecture. We cut
the risk gate to a 32-cycle latency / 33-cycle initiation-interval contract,
shared one 64×64 DSP multiplier with the exposure path, routed the result at
50.8311 MHz in 48 DSPs — and then the first physical run of the RF2 image
reached `PHYSICAL_PARTIAL`: exact outputs on the PL+DMA path, not a full
physical pass.*

*Part 2 of 2. The earlier four-kernel JTAG board bring-up is in
[`BLOG.md`](BLOG.md).*

---

## Where the project stood

The first TradingCore board result was four canonical kernels behind a BSCANE2
JTAG register top on an ALINX AX7010 (Zynq-7000 `xc7z010clg400-1`): **82 / 82
hardware checks, 0 failures**, a measured fabric clock of **50.0548 MHz**, and
routed timing of **52.96 MHz** against a 50 MHz constraint. That was a
kernel-scoped result — it validated the arithmetic and the specific FPGA cores,
not a SoC data path.

G11 is the next step: a real Zynq **PS-to-PL streaming design**. The Processing
System drives an AXI4-Lite control slave over MAXIGP0 (GP0 base
`0x40000000`), and a PL AXI3 master streams 8 × 64-bit packets through HP0 to
and from DDR. An on-chip packet engine supports independent Mode A requests
(OFI, fixed-point multiply, microprice, risk gate) with ordered completions,
and an integrated Mode B market-data flow that runs OFI and microprice, applies
the risk decision, and updates position and exposure. Emergency-stop,
watchdog, stale-feed and disabled-engine gating remain in the safety block.

This is still not a complete trading SoC. It is the layer that sits in front
of the order path: exact arithmetic, deterministic control and a measured data
path.

---

## Six optimization iterations — simulation numbers, clearly labelled

The first G11 build told us where the cycles were going. Microprice's exact
divider dominated Mode A mixed work (~98.5% of cycles), the DMA write channel
was serialized at two cycles per beat, the fixed multiplier and baseline risk
gate were 64-cycle LUT loops, and exposure took 192 cycles. The base design
used 17,292 / 17,600 LUTs (98.25%) with no DSPs.

Across six optimization iterations we changed the parts that were measured to
be bottlenecks:

- DSP-inferred fixed multiplier (16 DSP, 2-cycle elastic II=1) and a
  DSP-multiplied microprice with an exact radix-4 divider;
- a DMA write elastic fall-through register — one beat per cycle while keeping
  AXI stability — so the OFI/fixed floor moved from 20.1 to 13.1 cycles per
  packet;
- Mode B fetch/output overlap, removing ~19 cycles per event;
- a fast exposure unit (64 cycles vs 192, using the shared multiplier path);
- full-word configuration/DMA descriptor writes, saving 612 LUTs so the DSP
  engines could fit.

All of the numbers below are **RTL simulation at the 50 MHz model clock**, not
physical measurements:

| Workload | Baseline cycles | Optimized cycles | Gain (simulation) |
| --- | ---: | ---: | ---: |
| Mode A mixed, 4,096 packets | 200,910 | 72,605 | 2.77× |
| Mode B, 1,024 events | 212,523 | 80,978 | 2.62× |
| Microprice isolated (cycles/packet) | 196.2 | 70.1 | 2.80× |
| OFI fixed isolated (cycles/packet) | 20.1 | 13.1 | 1.54× |

The final area-constrained `opt6` build routed at **52.5679 MHz** (19.023 ns
minimum period, +0.977 ns slack at 50 MHz), **16,982 / 17,600 LUT**
(96.49%), **7,250 FF**, **48 DSP**, 0 BRAM, with bitstream SHA-256
`caee1b135db8866336f22fdb8d536373e3db5c0760bbbed18f31d4880c83485a`.
Its physical status remained `ROUTED_NOT_PHYSICALLY_VALIDATED`: the board was
not recoverable in that campaign.

We do not claim the FPGA is faster than a CPU. Host CPU measurements in the
campaign reports show the CPU is faster on every measured workload; the ARM
Cortex-A9 comparison was not measured (`NOT_MEASURED`). No physical
acceleration claim is made.

---

## The 32-cycle risk gate and the shared multiplier

The baseline risk gate took 64 cycles with a 65-cycle initiation interval. A
first 32-cycle version in G11-OPT hit 35.2 cycles/packet in simulation but
pushed the build to 17,558 / 17,600 LUT and 64 DSP — rejected for area margin.
The dedicated-64-DSP `fast2` version also packed at 16,638 LUT but nextpnr
failed placement:

```
ERROR: Failed to expand region (0,0)|_>(127,103) of 64 DSP48E1s
```

So `tc11_risk_gate_fast2` time-multiplexes a **single 16-DSP 64×64 multiplier**
across the three products it needs: `price*qty`, `max_notional*1e8`, and
`(max_exposure-exposure)*1e8`. That multiplier is shared at core level with
the Mode B exposure unit. They are never concurrent: Mode B runs the risk gate
to completion before starting exposure, and Mode B blocks Mode A dispatch while
active. Total DSP usage stays at **48 / 80** instead of 64.

The risk gate keeps the exact priority and arithmetic contract: kill (1),
stale (2), invalid (7), tick (7), lot (7), max quantity (3), max notional (4),
max position (5), max exposure (6), accept (0). The exact 128-bit
`price*quantity` product and the 91-bit scaled limits are compared without
rounding, and the exact radix-4 modulo finishes in 32 cycles, giving a
**32-cycle decision latency / 33-cycle initiation interval** RTL contract.

The selected `rf2_shared48` candidate, placement seed 2, routed cleanly:

| Metric | Value |
| --- | ---: |
| LUT | 16,219 / 17,600 (92.15%, 1,381 free) |
| FF | 6,657 / 35,200 |
| CARRY4 | 1,038 / 4,400 |
| DSP48E1 | 48 / 80 |
| BRAM18 | 0 / 120 |
| Routed Fmax @ 50 MHz constraint | 50.8311 MHz |
| Minimum period / slack | 19.673 ns / +0.327 ns |
| Bitstream SHA-256 | `26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089` |
| Bitstream size | 2,083,887 bytes |

The timing margin is narrow (+0.327 ns), and the critical path is the
microprice radix-4 divider, not the new risk gate. A seed-3 reroute attempt
failed nextpnr region expansion for 48 DSP, so placer sensitivity is a
documented remaining risk; the verified seed-2 image was kept.

Offline checks, all clearly labelled as simulation/formal rather than physical:
the risk gate passed **50,000 / 50,000** exact unit vectors (structured
tick/lot/limit edges plus random full-domain inputs), exposure passed
**3,000 / 3,000**, the 20-case G11 core RTL suite passed **20/20** including
e-stop, stale, watchdog, disabled-engine, fault and backpressure scenarios, and
the 60-event Mode B shared-multiplier stress produced the exact Python
reference output. Bounded formal checks passed at DMA depth 30 and core
integration depth 25 (cutpointed engines/exposure/DMA; not unbounded proofs).
In RTL simulation, risk-only 256 packets improved from 17,187 to 8,995 cycles
(67.14 → 35.14 cycles/packet, 1.91×) and the 349-event edge suite from 13,369
to 9,529 cycles (1.40×).

---

## The first physical run: `PHYSICAL_PARTIAL`

On 2027-01-01 the FT232H was exclusively available and the board came up with
PL TAP `0x13722093` and ARM DAP `0x4ba00477`. We verified the exact candidate
before programming — SHA-256 `26fc44c4…b5089`, 2,083,887 bytes, source hashes
matching — and loaded it with `openFPGALoader`:

```
Load SRAM: 100.00%
Done
ir: 1 isc_done 1 isc_ena 0 init 1 done 1
program_rc=0
```

The matching G11 firmware started. The mailbox read back magic `0x47313152`,
ready=1, PL ID `0x54433131`, version `0x000b0000`, capabilities `0x000007ff`;
the opt mailbox read magic `0x4731314f`, version=1, ready=1. Direct GP0
read/write checks worked: `DMA_SRC` accepted `0x11223344` and read it back,
then restored `0x05000000`; `CTRL` wrote and read back `0x3f`.

Then we ran the physical functional checks. JTAG was used only to preload DDR
and read outputs outside the cycle-count window; the streaming path itself was
the PL packet engine + AXI HP0 DMA.

| Test | Hardware result | Reference |
| --- | --- | --- |
| Mode A mixed, 67 packets (536 beats) | done; reads=writes=536; **1,720 PL cycles** | output SHA-256 `a4fe39cc…0cbd9d` exact vs Python |
| Mode A mixed, 4,096 packets (32,768 beats) | done; reads=writes=32,768; **99,092 PL cycles** | full 262,144-byte output SHA-256 `2b99edebf87d3e0fc6ee0fede386a3f3f03c71e881b7e8c3255cd0818a15f3ad` exact vs Python; prefixes 64/256/1024/4096 matched |
| Mode B shared stress, 60 events | **42 accepted, 6 rejected**; decisions_rejected=6; 48 risk checks; 60 completed; error_count=0; **9,418 PL cycles** | output SHA-256 `a04ca847…663cee` exact vs Python |
| DMA size sweep (8 / 128 / 4096 / 32768 beats) | all done status `0x2`; read=written; errors=0; cycles 62 / 497 / 37,015 / 151,827 | PASS |

The 4,096-packet workload contains 1,024 Mode A risk packets; its exact match
physically exercised the 32-cycle risk-fast path and shared multiplier inside
the integrated core. The 60-event Mode B stress exercises back-to-back shared
risk/exposure ownership with 42 sequential accepted candidates and matches the
Python reference exactly.

Measured PL+DMA kernel-path timing at the nominal 50 MHz constraint (actual
on-board clock `NOT_MEASURED`; JTAG excluded; PS software/cache/polling
`NOT_MEASURED`):

- Mode A mixed 4,096 packets: **99,092 cycles** = 24.19 cycles/packet =
  **1.982 ms** = **2.067M packets/s** at 50 MHz.
- Mode A mixed 67 packets: 1,720 cycles = 25.67 cycles/packet (short job
  includes fixed overhead).
- Mode B 60-event stress: 9,418 cycles = 156.97 cycles/event = **188.36 µs** =
  **318.5k events/s** at 50 MHz.

These are **not** PS-to-PL end-to-end application timings, not isolated
risk-only kernel latency/II, and not ARM CPU measurements.

---

## What went wrong, and what is still unmeasured

Firmware `cmd=1` returned overall `status=1` on the cold run (Mode A/B
digest-path errors), while its safety sub-tests reported `estop_ok=1`,
`dma_abort_ok=1`, `reset_ok=1` and `cpu_selftest=0`. Later inspection showed
Zynq L2 was enabled (`L2_CTRL=0x1`) while the bare-metal firmware only managed
L1 caches — an honest firmware-level failure, not reported as a hardware pass.

When we tried to load a separate validation firmware to run the full
**50,000-vector risk corpus**, the CPU did not reach the result marker and
entered the Undefined/FIQ high-vector state. Reloads of the original firmware
and a minimal branch also failed; AP0 later returned `JTAG-DP STICKY ERROR`
and CPU examination failed with `timeout waiting for DSCR bit change`. A
bounded attempt to clean/invalidate and disable L2 did not recover it. Hardware
operations stopped; the board now requires another manual KEY1 / 5 V power
cycle. No RTL or candidate image was changed.

So the honest classification is **`PHYSICAL_PARTIAL`**, with the remainder
`BLOCKED_BY_HARDWARE` / `NOT_MEASURED`:

- Full 50,000-vector risk corpus on hardware: **`NOT_MEASURED`** (partial
  exactness via 1,024 embedded risk packets + 48 Mode B risk checks).
- Isolated physical 32-cycle risk latency and 33-cycle initiation interval:
  **`NOT_MEASURED`** — those remain the RTL contract.
- Extended alternating/backpressure/reset-during-activity/disabled-engine
  safety matrix: **`NOT_MEASURED`** (unrun cases; firmware safety sub-tests
  passed).
- 10,000,000 physically verified risk operations: **`NOT_MEASURED`**.
- Complete PS-to-PL software/cache/AXI/DDR end-to-end timing: **`NOT_MEASURED`**.
- ARM Cortex-A9 CPU benchmark: **`NOT_MEASURED`**.
- Actual on-board PL clock frequency: **`NOT_MEASURED`** (the 50 MHz value is
  the timing constraint used to convert cycles to time).
- Power and thermal: **`NOT_MEASURED`**.
- Full physical risk-gate pass: **NO**. A successful bitstream programming and
  partial function checks are not a full physical validation pass.

No FPGA-versus-CPU or FPGA-versus-ARM speedup is claimed.

---

## How AI was used

AI wrote the G11 RTL changes, ran the open-source Yosys/nextpnr flows, built the
bare-metal Cortex-A9 test firmware, ran the offline vector/formal checks, and
drove the physical diagnostics. Its most useful contribution was keeping
simulation, formal, routed and physical evidence in separate buckets and
refusing to promote a `NOT_MEASURED` item to a pass. Its least useful
contribution was the usual one: plausible explanations for a failure that had
not been isolated. The rule stays the same:

> **A number with no artefact behind it is not a result.** If a check was not
> run, it is `NOT_MEASURED`, never `pass`.

## Where to check it yourself

| | |
| --- | --- |
| the repository | `https://github.com/pryzmatpl/tradingcore` |
| G11 RTL, firmware and register map | `g11/` |
| G11 evidence and structured results | `evidence/g11/`, `evidence/g11/results.json` |
| RF2 physical execution report | `evidence/g11/rf2/G11-RF2-EXECUTION-REPORT.md` |
| optimization and risk-fast reports | `evidence/g11/opt/`, `evidence/g11/opt6/` |
| four-kernel baseline | `README.md`, `fpga/`, `docs/BLOG.md` |

```bash
# Re-verify the pinned evidence without a board
npm run boundary
npm run evidence
npm test

# Build the G11 AX7010 bitstream (openXC7 + OSS CAD Suite)
OPENXC7_HOME=/path/to/oxc7 OSS_HOME=/path/to/oss-cad-suite bash g11/build.sh
```

*Published on the Pryzm insights site: https://pryzm.at/insights/tradingcore-g11-32-cycle-risk-gate.*
