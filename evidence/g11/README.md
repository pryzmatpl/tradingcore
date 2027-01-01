# G11 evidence index

**Overall status: `PHYSICAL_PARTIAL`** — exact `rf2_shared48` seed-2 candidate
programmed and partially validated on AX7010; full risk corpus, isolated
32/33 physical timing, extended safety matrix, ARM CPU and complete PS-to-PL
performance remain `NOT_MEASURED`; board now needs a manual KEY1/5 V power
cycle (`BLOCKED_BY_HARDWARE`).

`MANIFEST.json` pins every public evidence file and the `g11/` source tree by
SHA-256; `results.json` is the structured claim record used by the blog claim
gate; `SHA256SUMS` is a flat file checklist. `node tools/verify-g11-evidence.mjs`
re-hashes and re-checks the physical markers, counts, digests and explicit
`NOT_MEASURED` boundaries.

## Layout

| Path | Contents |
| --- | --- |
| `results.json` | Structured record: candidate metrics, physical tests, measurements, optimization simulation context, unmeasured items |
| `MANIFEST.json`, `SHA256SUMS` | Hashes and sizes |
| `opt/` | G11-OPT final report, timing/utilization, benchmark history |
| `opt6/` | G11-OPT6 final report, risk-fast optimization report, candidate comparison JSON, offline simulation/formal logs |
| `rf2/G11-RF2-FINAL-REPORT.md` | Full report; preserves the earlier blocked campaign section and adds the 2027-01-01 physical execution section |
| `rf2/G11-RF2-EXECUTION-REPORT.md` | New-campaign execution report, direct answers and evidence links |
| `rf2/raw/` | Selected raw logs (USB ownership, JTAG, programming, firmware mailbox, GP0, DMA, Mode A/B physical runs, validation-firmware wedge notes), exact bitstream copy and matching firmware binary |
| `rf2/raw/board/fw-mixa-prefix-compare-1502Z.txt` | Read-only host comparison of the existing raw dumps against reference output files (no board/USB operation) |

The earlier blocked-campaign raw logs referenced by the historical first
section of `G11-RF2-FINAL-REPORT.md` are not part of this public staged subset;
the new-campaign evidence and its logs are complete here. Host-specific paths
were removed or mapped to this tree; hashes of copied raw logs are therefore
pinned as public copies in `MANIFEST.json`.

## What is verified by `verify-g11-evidence.mjs`

- `g11/` source tree and all `MANIFEST.json` files match their pinned hashes/sizes.
- Candidate bitstream SHA-256 and size match the result record; firmware binary
  hash matches.
- Physical logs contain the programming status (`isc_done 1`, `init 1`,
  `done 1`), firmware mailbox values, GP0 read/write values, Mode A 67/4096,
  Mode B 60-event counts/cycles/output SHA, DMA size sweep results, and the
  validation-firmware wedge markers (`JTAG-DP STICKY ERROR`, DSCR timeout).
- `results.json` physical numbers agree with the raw logs and the selected
  candidate JSON; simulation/formal numbers agree with the offline logs and
  reports.
- The status stays `PHYSICAL_PARTIAL`; unmeasured items remain explicitly
  listed and no claim upgrades them to pass.
