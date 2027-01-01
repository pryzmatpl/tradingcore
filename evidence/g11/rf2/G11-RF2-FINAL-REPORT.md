# G11-RF2 — Final Physical Validation Report

Branch: `feat/tradingcore-g11-rf2-physical`
Base: `addd938e875f1d3563aef01c9138932c68eefd5e` (G11-OPT6 evidence tip;
implementation commit `297d5d7b44`).
Candidate: `rf2_shared48`, placement seed 2.
Date: 2027-01-01 (UTC).

## Final status classification

| Area | Status |
|---|---|
| Exclusive USB access / board access | **`BLOCKED_BY_USB_OWNERSHIP`** |
| Manual board recovery (prior PS/debug bus state) | **`BLOCKED_BY_HARDWARE`** — manual power cycle still required, not performed |
| Physical programming / PS↔PL / GP0 | **`NOT_MEASURED`** |
| Risk gate physical vector test / latency / II | **`NOT_MEASURED`** |
| Shared multiplier physical validation | **`NOT_MEASURED`** |
| Hardware safety regression | **`NOT_MEASURED`** |
| Physical performance | **`NOT_MEASURED`** |
| Offline RTL regression/unit/stress rerun | **`SIMULATION_ONLY`** PASS |
| Bounded formal checks | **`FORMAL_BOUNDED`** PASS |
| Candidate routed build | **`ROUTED_NOT_PHYSICALLY_VALIDATED`** (preserved; no new RTL/route changes) |

**Overall: `BLOCKED_BY_USB_OWNERSHIP` (secondary `BLOCKED_BY_HARDWARE`).**

## Direct answers to the required questions

1. **Did exclusive USB access become available?** **No.**
   `/dev/bus/usb/005/002` was held by another agent's active
   `openFPGALoader` on `tt-jane-street` / `jane.bit`:
   host PIDs `4088826`/`4088827` (`timeout 420 docker run ... load_pu_inner.sh`),
   container `ab1f5a8c43c2`, inside-container PIDs `4088937`/`4088938`
   (`timeout 300 openFPGALoader ... jane.bit`; PID 4088938 held the device and
   was consuming CPU in `load program` state). Not killed/stopped/reset. Raw
   evidence: `raw/usb/usb-ownership-20270101T0851Z.log`,
   details in `BOARD-ACCESS-REPORT.md`.

2. **Was manual board recovery required?** **Yes, still outstanding.** The
   previous campaign recorded unresponsive PS/debug bus after a GP0 read hang
   and required a manual power cycle/KEY1; this campaign did not press KEY1,
   did not claim software reset equals power cycle, and did not touch the
   board.

3. **Was the exact RF2 bitstream programmed?** **No — `NOT_MEASURED`.**
   Candidate SHA-256 and metadata were verified offline:
   `26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089`,
   size 2,083,887 bytes, source/lineage and firmware pairing verified
   (`raw/metadata/RF2-CANDIDATE-PROVENANCE.json`). No programming log exists.

4. **Did the PS communicate with PL?** **No — `NOT_MEASURED`.** No firmware
   was loaded or executed.

5. **Did GP0 read/write work?** **`NOT_MEASURED`.** No JTAG/OpenOCD/GP0
   transaction was attempted after finding the USB holder.

6. **Did the risk gate pass physical exact-vector tests?** **`NOT_MEASURED`.**
   Offline `SIMULATION_ONLY` rerun: 50,000/50,000 exact vectors, 0 errors
   (`raw/verification/risk_fast2_50k.log`); this is not physical evidence.

7. **Was the 32-cycle latency physically confirmed?** **No — `NOT_MEASURED`.**
   It is the RTL contract (offline core simulation delta 32 cycles/pkt vs
   opt6), not a physical measurement.

8. **Was the 33-cycle II physically confirmed?** **No — `NOT_MEASURED`.**
   It is the RTL contract (standalone RTL spacing 33 clocks); not measured on
   hardware.

9. **Did shared risk/exposure multiplier operation pass on hardware?**
   **`NOT_MEASURED`.** Offline `SIMULATION_ONLY` rerun of the 60-event,
   42-accepted, 6-rejected Mode B stress matched the Python reference output
   hex exactly (`raw/shared/modeb_accept_stress.log`,
   `out_modeb_accept_stress.hex` vs `exp_modeb_accept_stress.hex`). No hardware
   run occurred.

10. **Did hardware safety regression pass?** **`NOT_MEASURED`.** Offline RTL
    20/20 suite and bounded formal pass (`SIMULATION_ONLY` /
    `FORMAL_BOUNDED`), including sticky e-stop, invalid/magic recovery,
    watchdog, stale, disabled-engine, DMA abort/reset and risk scenarios
    (`raw/verification/`); no physical safety test ran.

11. **What throughput was measured?** **None.** 0 physical events; 0 physical
    operations; physical throughput/latency/p99.9/power/thermal all
    `NOT_MEASURED`. No ARM Cortex-A9 CPU measurement exists; desktop x86
    numbers are not ARM and are not used as a physical comparison. Target
    ≥10,000,000 physically verified risk operations was not attempted.

12. **What remains unverified?** All physical items: exclusive board access,
    manual power-cycle recovery, RF2 programming, `ISC_DONE/INIT/DONE`, PL
    ID/version, firmware startup, PS responsiveness, GP0 read/write, repeated
    control/reset/timeout handling, HP0 DMA/DDR path, physical 50,000-vector
    risk test, physical 32-cycle latency/33-cycle II, physical shared
    multiplier stress/backpressure/reset/abort/e-stop, physical safety
    regression, physical performance/ARM reference/power/thermal. Also
    baseline selection: G10 `tc10.bit` is PL-only BIST (not G11 PS-PL), G11
    baseline `c1aed1c54a` lacked `.MAXIGP0RID`; opt1 RID-fixed bitstream
    `d7defe63…3602f` exists in G11-OPT evidence but is unvalidated; RF2
    includes the corrected RID and matching G11 firmware map.

## Evidence index

| File | Content |
|---|---|
| `BOARD-ACCESS-REPORT.md` | Git/branch/candidate checks, USB holder diagnosis, prior board state, unblock actions |
| `PHYSICAL-PROGRAMMING-REPORT.md` | Pre-programming verification, status `BLOCKED_BY_USB_OWNERSHIP`, exact future procedure |
| `RF2-RISK-GATE-HARDWARE-VALIDATION.md` | Risk-gate physical status, offline 50k vector/20-suite/formal rerun, physical test plan |
| `SHARED-MULTIPLIER-HARDWARE-VALIDATION.md` | Shared multiplier ownership invariant, offline stress evidence, future physical test plan |
| `SAFETY-HARDWARE-REGRESSION.md` | Physical status vs offline safety regression, required physical cases |
| `PHYSICAL-PERFORMANCE.md` | Physical all-`NOT_MEASURED`, static candidate metadata/including narrow +0.327 ns slack, future measurement plan |
| `raw/usb/` | Read-only USB ownership diagnostics and holder/container log tail |
| `raw/verification/` | Offline rerun logs: 50k risk vectors, 20/20 RTL suite, bounded formal DMA/core logs |
| `raw/shared/` | Offline Mode B 60-event shared-multiplier stress input/expected/output/log |
| `raw/programming/` | Preserved exact RF2 seed-2 bitstream copy (SHA-256 verified) |
| `raw/metadata/` | Candidate provenance JSON, routed report, source/tool hashes, source-hash verification |
| `raw/firmware/` | Matching G11 firmware BIN/ELF copies |

## Required next action

The `tt-jane-street`/`jane.bit` job owner must release USB ownership and a
person at the board must power-cycle the AX7010 (KEY1/5 V adapter). Then rerun
bounded board diagnostics and follow `PHYSICAL-PROGRAMMING-REPORT.md` and the
validation plans. Until those hardware results exist, this campaign remains
**`BLOCKED_BY_USB_OWNERSHIP` / `NOT_MEASURED`** and the RF2 implementation
remains **`ROUTED_NOT_PHYSICALLY_VALIDATED`**.

---

# NEW CAMPAIGN SECTION — 2027-01-01T10:06Z Physical Execution

Evidence root: `raw/execution-20270101T1006Z/` (see
`raw/execution-20270101T1006Z/EXECUTION-REPORT.md` and raw logs; the original
blocked campaign report above is preserved intact).

**Overall status: `PHYSICAL_PARTIAL`** (programming and partial physical
functional validation passed; full risk corpus/latency/II/safety/perf not
completed; board now needs manual power cycle: remaining work
`BLOCKED_BY_HARDWARE` / `NOT_MEASURED`).

## New-campaign answers

1. **Was the USB device exclusively available?** **Yes.** FT232H enumerated at
   `Bus 005 Device 004`, `/dev/bus/usb/005/004`; no holder process/container;
   previous `jane.bit` job released it (`raw/usb/usb-ownership-1006Z.log`).
2. **Was manual recovery performed?** Not by this agent (no KEY1 press
   claimed; no software reset claimed as power cycle). The board was found
   responsive with JTAG TAPs `0x13722093`/`0x4ba00477`, AP0 access, and CPU
   halt working (`raw/board/jtag-diagnostic-1007Z.log`); no explicit operator
   attestation text was captured. After the later validation-firmware wedge,
   the board again requires manual power cycle.
3. **Was the exact RF2 bitstream programmed?** **Yes.** Hash verified
   `26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089`,
   size 2,083,887 bytes; `openFPGALoader` exit 0, 100%, status
   `isc_done=1 isc_ena=0 init=1 done=1`
   (`raw/programming/programming-1010Z.log`).
4. **Did the PS communicate with PL?** **Yes (partial).** Matching firmware
   started; main mailbox magic `0x47313152`, ready=1, ID `0x54433131`,
   version `0x000b0000`, caps `0x000007ff`; opt mailbox magic `0x4731314f`,
   ready=1 (`raw/firmware/firmware-load-mailbox-1012Z.log`).
5. **Did GP0 read/write work?** **Yes** for ID/version/capabilities reads and
   direct `DMA_SRC` write/read (`0x11223344` read back, restored) and `CTRL`
   write/read `0x3f` (`raw/board/regdump-1016Z.log`). Firmware `cmd=1`
   returned overall status=1 (Mode A/B errors 100/103, 200/203) while its
   safety sub-fields `estop_ok=1`, `dma_abort_ok=1`, `reset_ok=1` passed
   (`raw/firmware/cmd1-verify-1014Z.log`); later inspection showed L2 was
   enabled (`L2_CTRL=0x1`) while bare-metal firmware managed only L1.
6. **Did the risk gate pass physical exact-vector tests?** **Partial.**
   Direct hardware Mode A mixed 4,096-packet output (contains 1,024 risk
   packets) and 67-packet vector matched Python reference byte-for-byte
   (`raw/board/fw-mixa-prefix-test-1024Z.log`,
   `raw/board/direct-mixa-67-dma-1022Z.log`); Mode B stress matched with 48
   risk checks. The full 50,000-vector physical corpus was **not run**
   (`NOT_MEASURED`): validation firmware load wedged CPU before result.
7. **Were 32-cycle latency and 33-cycle II physically confirmed?** **No —
   `NOT_MEASURED`.** RTL contract remains 32/33; no isolated physical
   risk-only latency/II measurement completed.
8. **Did shared risk/exposure operation pass?** **Yes for the reproduced
   60-event stress**: 42 accepted, 6 rejected, 6 decisions_rejected, 48 risk
   checks, 60 completed, 0 errors, output SHA
   `a04ca847…663cee` exactly matches Python reference, 9,418 PL cycles
   (`raw/shared/modeb-stress-1028Z.log`). Extended alternating/backpressure/
   reset-during-activity matrix not completed (`PHYSICAL_PARTIAL`).
9. **Was hardware safety regression completed?** **Partial.** Firmware
   `cmd=1` safety sub-tests reported `estop_ok=1` (sticky e-stop, bad/good
   recovery keys, watchdog), `dma_abort_ok=1`, `reset_ok=1`; kill/stale risk
   packet behavior is covered by exact Mode A output match. Disabled-engine,
   active-DMA e-stop/reset/backpressure matrix not completed.
10. **What physical throughput/latency were measured?** PL+DMA kernel path
    (buffers loaded via JTAG; JTAG excluded from cycle counter; nominal 50 MHz
    constraint; actual clock `NOT_MEASURED`): Mode A mixed 4,096 packets
    **99,092 PL cycles = 24.19 cycles/pkt = 1.982 ms = 2.067M pkt/s**; Mode A
    67 packets 1,720 cycles = 25.67/pkt; Mode B 60-event stress 9,418 cycles
    = 156.97 cycles/event = 188.36 us = 318.5k ev/s. These are not PS
    software end-to-end and not isolated risk-only latency. Complete PS→PL
    and ARM CPU performance: **`NOT_MEASURED`**.
11. **Was ARM Cortex-A9 performance measured?** **No — `NOT_MEASURED`.**
12. **What remains unverified?** Full 50k risk-vector physical corpus;
    physical risk-only 32-cycle latency/33-cycle II; extended Mode B/
    backpressure/reset/e-stop/disabled-engine safety matrix; 10M physical
    risk operations; complete PS-to-PL software/cache/DMA/AXI/DDR end-to-end
    timing; ARM Cortex-A9 reference; actual on-board clock frequency;
    power/thermal. **Board currently requires manual KEY1/5 V power cycle**
    after validation-firmware load led to PS debug/CPU exception state
    (`JTAG-DP STICKY ERROR`, CPU examination timeout; see
    `raw/board/post-crash-observations-1035Z.md`). No RTL/candidate image was
    changed.
