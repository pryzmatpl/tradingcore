# G11-RF2 Physical Execution — 2027-01-01T10:06Z Campaign

Branch: `feat/tradingcore-g11-rf2-physical` at commit `3e1afb06e5` (no RTL
changes).  Candidate: `rf2_shared48` seed 2, SHA-256
`26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089`
(size 2,083,887 bytes).

## Overall result

**`PHYSICAL_PARTIAL`** — exclusive USB access became available and the exact RF2
bitstream was programmed and verified; PL/PS control, GP0 read/write, exact
Mode A mixed processing, DMA transfers, and the shared-multiplier Mode B
stress matched the independent Python reference on hardware.  The full 50,000
risk-vector hardware run, risk-only 32-cycle latency/33-cycle II measurement,
extended shared-multiplier/safety matrix, ARM CPU benchmark and complete
PS-to-PL performance were **not completed** because the board PS/debug state
wedged after loading the validation test firmware; it now requires another
manual power cycle.  Remaining items are `NOT_MEASURED` / `BLOCKED_BY_HARDWARE`.

## 1. USB ownership (exclusive access)

Read-only diagnosis at 2027-01-01 10:06:39 UTC (`raw/usb/usb-ownership-1006Z.log`):

- FT232H enumerated as `Bus 005 Device 004: ID 0403:6014`; path
  `/dev/bus/usb/005/004`.
- No `openFPGALoader`/`openocd` process, no `fuser` holder, no `ofl:local`
  container.  The previous `tt-jane-street`/`jane.bit` job had exited and
  released the device.
- Exclusive access was exercised sequentially with no concurrent loaders.

## 2. Board recovery / JTAG diagnostics

At 10:07:13 UTC (`raw/board/jtag-diagnostic-1007Z.log`):

- JTAG scan rc=0: PL TAP `0x13722093` (`mfg 0x049 Xilinx part 0x3722`), ARM
  DAP `0x4ba00477` (`mfg 0x23b ARM Ltd part 0xba00 ver 0x4`).
- AP0 reads rc=0: AP0 ID `0x44770001`, DDR word `0xea0000b8`,
  `SLCR LVL_SHFTR_EN=0x0000000f`; no sticky errors at this point.
- CPU halt rc=0: Cortex-A9 core0 examined, halted in Supervisor mode
  (`cpsr=0x000001d3`, PC `0xc0153b8c`, MMU/D-cache/I-cache enabled at that
  time — board had booted normally).
- The prior unresponsive PS/debug bus state was gone after the USB
  re-enumeration/power cycle.  No operator attestation text was separately
  captured; recovery was verified from live JTAG/DAP/PS responses.  No software
  reset was represented as a power cycle; no KEY1 press was claimed.

## 3. Candidate identity verification

`raw/metadata/candidate-verification-1008Z.log` and
`raw/metadata/risk-50k-expected.json`:

- Bitstream SHA-256 verified: `26fc44c4…b5089` (matches required value);
  size `2,083,887` bytes.  Remote copy hash after upload also matched
  (`raw/programming/remote-file-hashes-final.log`).
- Source hashes: `sha256sum -c G11-OPT6-SOURCE-HASHES.txt` — all 20 OK.
- Routed report: Fmax 50.831089 MHz, min period 19.673 ns, slack +0.327 ns;
  16,219/17,600 LUT, 6,657/35,200 FF, 1,038/4,400 CARRY4, 48/80 DSP,
  0/120 BRAM18, 1 PS7; critical path 19.673 ns (microprice divider).
- Toolchain: Yosys 0.71+220, nextpnr-xilinx 15176c33, heap placer, seed 2,
  8 threads, target 50 MHz, `xc7z010clg400-1`.
- Top/interface and firmware compatibility verified: PS7 with `.MAXIGP0RID`,
  GP0/HP0 interface; matching firmware `tc11_fw.bin` SHA
  `68020c630495384f924a32a0b99c6dbad33979099b14d204102103f729efbbaa`.
- G10/G11/opt1/other seeds were not substituted.

## 4. Physical programming

`raw/programming/programming-1010Z.log`:

- `openFPGALoader -c digilent_hs2 -b zybo_z7_10 --freq 1000000` loaded exact
  RF2 image; full progress to 100%, `Done`, exit code **0**.
- Approximate post-load config status printed:
  `ir: 1 isc_done 1 isc_ena 0 init 1 done 1` (ISC_DONE=1, INIT=1, DONE=1).

## 5. Firmware startup, PL identity and GP0 read/write

`raw/firmware/firmware-load-mailbox-1012Z.log`, `raw/board/regdump-1016Z.log`:

- Original matching G11 firmware `tc11_fw.bin` loaded at `0x04000000`
  (OpenOCD exit 0; CPU halted Supervisor, caches disabled for load).
- Main mailbox: magic `0x47313152`, ready=1, ID `0x54433131`, version
  `0x000b0000`, capabilities `0x000007ff`.  Opt mailbox: magic `0x4731314f`,
  version=1, ready=1.  Firmware read PL ID/version over AXI GP0 (read path OK).
- Direct GP0 write/read tests via AXI-Lite: wrote `DMA_SRC=0x11223344`, read
  back `0x11223344`, restored `0x05000000` and read back; wrote `CTRL=0x3f`,
  read back `0x3f`.  Repeated register reads at different times returned
  consistent values.
- Firmware `cmd=1` (`raw/firmware/cmd1-verify-1014Z.log`) ran CPU selftest
  (0 pass), e-stop/watchdog/DMA-abort/recovery safety sub-tests
  (`estop_ok=1`, `dma_abort_ok=1`, `reset_ok=1`, `cpu_selftest=0`) but overall
  `status=1`: Mode A 4096 returned error 100 (DMA job-status busy timeout on
  first cold run); subsequent diagnostic run returned 103/203 digest mismatch
  (`cmd1-live-diagnostic-1020Z.log`), and inspection showed the bare-metal
  firmware only manages L1 caches while Zynq L2 was enabled
  (`L2_CTRL=0x1` read later).  These firmware-level failures are not reported
  as hardware pass; direct hardware tests below isolated exactness.
- Detailed firmware command semantics (cmd=1/2/3/11/12/13/14, addresses,
  side effects) remain as documented in `../opt6/G11-OPT6-FINAL-REPORT.md`.

## 6. Direct physical PL/DMA correctness tests

JTAG was used only for preloading DDR inputs, starting/polling the PL job and
reading outputs after completion; it was not the streaming data path, and the
cycle counts are the on-device PL `DMA_LAST_CYCLES` counter (nominal 50 MHz
clock constraint; actual on-board clock frequency not independently measured).

| Test | Hardware result | Reference comparison | Evidence |
|---|---|---|---|
| `mixa` 67 packets (536 beats) | PL DMA job done, reads=writes=536, cycles=0x6b8 = 1,720 | Output SHA-256 `a4fe39cc…0cbd9d` identical to Python reference | `raw/board/direct-mixa-67-dma-1022Z.log` |
| Firmware-generated Mode A 4096 packets (32,768 beats) | PL DMA job done, reads=writes=32,768, cycles=0x18314 = 99,092 | Full 262,144-byte output identical to Python reference (prefixes 64/256/1024 also matched) | `raw/board/fw-mixa-prefix-test-1024Z.log` |
| Mode B shared-multiplier stress: 60 events | 42 accepted, 6 rejected, decisions_rejected=6, 48 risk checks, 60 completed, error_count=0; cycles=0x24ca = 9,418 | Output SHA-256 `a04ca847…663cee` identical to Python reference | `raw/shared/modeb-stress-1028Z.log` |
| DMA size sweep 8/128/4096/32768 beats | all done status=0x2, read=written=beats, error_count=0; cycles 62/497/37,015/151,827 | transfer counts/status checks PASS | `raw/board/dma-size-test-1018Z.log` |

Mode A 4096 contains 1,024 Mode A risk engine packets (eng=3 every fourth
packet) with per-packet side/kill/stale flags and varied operands; its exact
full output match against the independent Python reference physically
exercises the 32-cycle risk-fast gate and shared multiplier path inside the
integrated core.  The Mode B stress specifically exercises shared
risk/exposure multiplier ownership back-to-back with 42 sequential accepted
candidates/exposure operations and matches the Python reference exactly.

## 7. Physical measurements obtained (PL + DMA kernel path)

Nominal 50 MHz PL constraint-derived values (actual on-board clock
`NOT_MEASURED`; JTAG excluded from cycle interval; PS software/cache/polling
`NOT_MEASURED`):

| Workload | Events | PL cycles | Cycles/event | Time @50MHz | Throughput @50MHz | Boundary |
|---|---:|---:|---:|---:|---:|---|
| Mode A mixed (firmware generator seed, 4096 pkts) | 4,096 | 99,092 | 24.19 | 1.982 ms | 2.067M pkt/s | PL packet engine + AXI HP0 DMA, DDR preloaded via JTAG |
| Mode A mixed (sim vector, 67 pkts) | 67 | 1,720 | 25.67 | 34.40 us | 1.948M pkt/s | same, short job includes fixed overhead |
| Mode B shared stress (60 events, 42 accepted) | 60 | 9,418 | 156.97 | 188.36 us | 318.5k ev/s | PL Mode B + AXI HP0 DMA, DDR preloaded |

These are **not** PS-to-PL end-to-end, not ARM CPU, and not isolated risk-only
kernel latency/II measurements.  No physical ARM Cortex-A9 `cmd=13/14`
benchmark was executed.

## 8. Failed validation-firmware load and board blocker

A new test firmware `raw/scripts/firmware_risk_validate.c` was built to run the
exact 50,000-vector risk table with per-vector CSR reconfiguration and compare
outputs/digest (`risk_table_50k.bin` SHA-256
`e12996040a816561c6fc825c128ffca4ab83c811470aee6857be1fd05417cdc4`,
expected FNV digest `0x1569ba533bd3de65`, expected 22 accepted / 49,978 rejected
from the independent Python reference; expected data
`raw/metadata/risk-50k-expected.json`).

When loaded via JTAG with the table at `0x08000000`, the CPU did not reach the
result marker and entered Undefined/FIQ high-vector state; subsequent reloads
of the original firmware/minimal branch also failed, and AP0 later returned
`JTAG-DP STICKY ERROR` while CPU examination failed with
`timeout waiting for DSCR bit change` (`raw/risk/fwval-50k-run-1030Z.log`,
`raw/board/post-crash-observations-1035Z.md`).  L2 control was read as
enabled (`L2_CTRL=0x1`); a bounded attempt to clean/invalidate/disable L2 did
not restore execution.  Hardware operations were stopped; manual power cycle
is required before continuation.  No further JTAG/PS commands were issued.
The candidate bitstream was not modified or replaced.

## 9. Status and remaining work

- **Exclusive USB access:** yes.
- **Manual recovery:** board was found recovered/responsive at campaign start
  (no explicit operator statement captured); no KEY1 press by agent.
- **Exact RF2 programmed + config status:** **YES (`PHYSICAL_PARTIAL` subset)**.
- **PS↔PL / GP0 read/write / firmware startup:** **YES** for ID/version/capabilities
  reads and direct register write/read tests.
- **Risk gate full 50,000-vector physical corpus:** **`NOT_MEASURED`** (partial
  exactness via 1,024 embedded Mode A risk packets + 48 Mode B stress risk
  checks, all exact vs Python).
- **Risk-only 32-cycle latency / 33-cycle II:** **`NOT_MEASURED`** physically.
- **Shared multiplier 60-event stress:** **PASS physically** (`PHYSICAL_PARTIAL`
  overall until extended matrix completed).
- **Thermal/reset/backpressure/e-stop during active DMA / disabled engine /
  exhaustive safety matrix:** partial (`cmd=1` estop/watchdog/DMA-abort/reset
  sub-tests reported pass; full hardware matrix not completed) —
  **`NOT_MEASURED`** for unrun cases.
- **Physical performance:** measured PL+DMA Mode A/Mode B above; isolated
  risk-only and complete PS-to-PL/ARM **`NOT_MEASURED`**.
- **ARM Cortex-A9 benchmark:** **`NOT_MEASURED`**.
- **Board state:** **`BLOCKED_BY_HARDWARE`** — manual power cycle required
  again after validation-firmware load wedge.
