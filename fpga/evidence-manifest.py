#!/usr/bin/env python3
"""Validate and summarize AX7010 hardware-validation evidence; write MANIFEST.json."""
from __future__ import annotations

import datetime
import hashlib
import json
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
EV = HERE / "evidence"


def sha(rel: str) -> str:
    return hashlib.sha256((EV / rel).read_bytes()).hexdigest()


def read(rel: str) -> str:
    return (EV / rel).read_text()


def main() -> None:
    results = json.loads(read("results.json"))
    report = json.loads(read("logs/report.json"))
    math = json.loads(read("formal/math-proofs.json"))
    test_log = read("logs/test.log")
    program_log = read("logs/program.log")
    formal_log = read("formal/ax7010-formal.log")
    sim_log = read("sim/ax7010-sim.log")
    nextpnr_log = read("logs/nextpnr.log")
    synth_log = read("logs/synth.log")

    checks = {
        "hardware82NoFailures": results.get("checks") == 82 and results.get("failed") == 0 and len(results.get("failures", [])) == 0,
        "hardwareTestLogPass": "TC_FPGA_HW_RESULT checks=82 failures=0" in test_log,
        "programmedAndDone": bool(re.search(r"isc_done\s+1", program_log)) and "done 1" in program_log,
        "timingConstraintMet": all(
            v["achieved"] >= v["constraint"] for v in report.get("fmax", {}).values()
        ) and "ERROR: Max frequency" not in nextpnr_log,
        "bitstreamShaPinned": sha("bitstream/tc4.bit") == "a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80",
        "simPass": "TC_FPGA_SIM_PASS checks=7 failures=0" in sim_log
                   and "AX7010_CORE_EQUIV_PASS checks=31489 failures=0" in sim_log
                   and "VERILATOR_AX7010_LINT_PASS tc_fixed_mul_ax7010_core" in sim_log
                   and "VERILATOR_AX7010_LINT_PASS tc_ofi_ax7010_core" in sim_log,
        "formalTransitionProofs": all(f"FORMAL_PROVED {job}" in formal_log for job in ["ax7010_tc_fixed_mul_step", "ax7010_tc_ofi_step"]),
        "mathProofs": math.get("summary", {}).get("failed") == 0 and math.get("summary", {}).get("total") == math.get("summary", {}).get("proved"),
    }
    if not all(checks.values()):
        raise SystemExit(json.dumps({"evidenceChecks": checks}, indent=2))

    counts = {"fixed_mul": 0, "ofi": 0, "microprice": 0, "risk_gate": 0, "identity_and_clock": 0}
    for t in results.get("tests", []):
        n = t["name"]
        if n.startswith("fixed_mul"):
            counts["fixed_mul"] += 1
        elif n.startswith("ofi"):
            counts["ofi"] += 1
        elif n.startswith("microprice"):
            counts["microprice"] += 1
        elif n.startswith("risk_gate"):
            counts["risk_gate"] += 1
        else:
            counts["identity_and_clock"] += 1

    files = sorted(
        p.relative_to(EV).as_posix()
        for p in EV.rglob("*")
        if p.is_file() and p.name not in {"MANIFEST.json"}
    )
    manifest = {
        "schema": "tradingcore.ax7010-hardware-evidence/v1",
        "generatedAtIso": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z"),
        "classification": "PHYSICAL_FPGA_VALIDATED_ON_ALINX_AX7010_XC7Z010_FOR_FOUR_TRADINGCORE_KERNELS_VIA_JTAG_TOP",
        "target": {
            "board": "ALINX AX7010 (Zynq-7000)",
            "part": "xc7z010clg400-1",
            "fabricClockSource": "50 MHz board oscillator on PL_REFCLK ball U18 (XDC 20.000 ns constraint)",
            "programmer": "Digilent JTAG-HS2 (FT232H)",
            "jtagChain": ["ARM DAP 0x4ba00477", "PL 0x3722093"],
            "interface": "BSCANE2 chain 1, 39-bit scan frames (4-bit address + 32-bit data), indirect 32x32-bit argument mailbox, result/flag/cycle/latency registers",
        },
        "result": {
            "status": "PASS",
            "checks": results["checks"],
            "failed": results["failed"],
            "hardwareTestCaseCounts": counts,
            "measuredFabricClockMHz": results["clockMeasurement"]["measuredFabricMHz"],
            "clockMeasurement": results["clockMeasurement"],
            "rawWrapperLatencyCycles": {
                "fixed_mul": results["latency_fixed_mul_raw_cycles"],
                "ofi": results["latency_ofi_raw_cycles"],
                "microprice": results["latency_microprice_raw_cycles"],
                "risk_gate": results["latency_risk_gate_raw_cycles"],
            },
            "rtlContractLatencyCycles": {"fixed_mul": 64, "ofi": 1, "microprice": 193, "risk_gate": 64},
            "latencyNote": results["latency_note"],
            "resultsTimestamp": results["timestamp"],
            "hardwareRunHost": results["host"],
        },
        "timingAndResources": {
            "constraintMHz": 50,
            "routedFmaxMHz": report["fmax"],
            "postPlacementFmaxMHz": {"u_fixed_mul.clk": 62.86, "u_scan.bscan_drck": 606.43},
            "criticalPath": "tc_ofi_ax7010_core narrow arithmetic (price compare + 66/67-bit term path); nextpnr auto-names the single fabric clock domain 'u_fixed_mul.clk'",
            "nonZeroUtilization": {
                k: v for k, v in sorted(report["utilization"].items()) if v.get("used", 0) > 0
            },
            "synthCells": {"LUT2": 1568, "LUT3": 448, "LUT4": 578, "LUT5": 1961, "LUT6": 1068, "CARRY4": 527, "FDCE": 1439, "FDRE": 3144},
        },
        "bitstream": {
            "path": "bitstream/tc4.bit",
            "sha256": sha("bitstream/tc4.bit"),
            "sizeBytes": (EV / "bitstream/tc4.bit").stat().st_size,
        },
        "verification": {
            "hostBscanSimulation": "TC_FPGA_SIM_PASS checks=7 failures=0",
            "coreEquivalenceSimulation": "AX7010_CORE_EQUIV_PASS checks=31489 failures=0 (216 fixed_mul ops, 761 ofi events)",
            "verilatorLint": "PASS tc_fixed_mul_ax7010_core, tc_ofi_ax7010_core",
            "sbyTransitionProofs": {"ax7010_tc_fixed_mul_step": "PROVED", "ax7010_tc_ofi_step": "PROVED"},
            "z3MathProofs": math["summary"],
            "checks": checks,
        },
        "toolVersions": {
            "yosys": "Yosys 0.71+220 (git sha1 0717fcbab) for bitstream build; Yosys 0.46 for repo-layout syntax check",
            "nextpnrXilinx": "Version 15176c33 (openXC7)",
            "prjxray": "fasm2frames + xc7frames2bit from openXC7 toolchain (zynq7 database)",
            "openFPGALoader": "ofl:local, -c digilent_hs2 -b zybo_z7_10, JTAG 6.00 MHz",
            "rtlSimFormalImage": "ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23",
            "formal": "SymbiYosys 0.46 + bitwuzla unstable-2022-10-03",
            "z3": math["tool"],
        },
        "scopeAndLimitations": [
            "Physical validation covers the four TradingCore kernels (tc_fixed_mul, tc_ofi, tc_microprice, tc_risk_gate) behind the BSCANE2 JTAG register top on one ALINX AX7010 board; it is not a full SoC/AXI/DMA/PCIe/Ethernet/PTP hardware validation.",
            "No power, current, thermal or PVT-corner measurement; no external probe instrumentation.",
            "No sustained hardware throughput or long-duration soak measurement; host JTAG serial overhead is not kernel latency or throughput.",
            "Multicycle raw wrapper latency includes one synchronous controller observation edge over RTL contract cycle counts (fixed_mul 65 vs 64, microprice 194 vs 193, risk_gate 65 vs 64); OFI is 1 vs 1.",
            "Physical validation is scoped to the four TradingCore kernels behind the AX7010 BSCANE2 JTAG top on one board; it is not full SoC, AXI/DMA, PCIe, Ethernet, PTP, power, throughput-soak or PVT validation.",
            "The archived bitstream was built on the FPGA host from the optimized FPGA cores before the target-specific module rename (tc_ofi_ax7010_core / tc_fixed_mul_ax7010_core); the committed files differ only by module name and header comment and are the same logic. Repo-layout Yosys synthesis script was re-checked locally with Yosys 0.46.",
        ],
        "files": {
            rel: {"sha256": sha(rel), "sizeBytes": (EV / rel).stat().st_size} for rel in files
        },
    }
    (EV / "MANIFEST.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(json.dumps({"manifest": "fpga/evidence/MANIFEST.json", "checks": checks, "files": len(files)}, indent=2))


if __name__ == "__main__":
    main()
