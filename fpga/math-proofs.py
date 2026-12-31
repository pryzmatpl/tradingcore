#!/usr/bin/env python3
"""Z3 mathematical proofs for the AX7010 FPGA-specific TradingCore cores.

Proves the two arithmetic transformations used by the FPGA cores are
bit-exact with the canonical TradingCore contracts over the full input domain:
  - tc_fixed_mul_ax7010_core: folded rounding offset (2^31 positive /
    2^31-1 negative) with unsigned magnitude saturation equals the canonical
    signed product -> add 2^31 -> arithmetic shift -> clamp/overflow contract.
  - tc_ofi_ax7010_core: signed 66-bit bidTerm/askTerm, 67-bit delta/total
    intermediates never overflow/truncate over the full unsigned 64-bit input
    and signed 64-bit accumulator domain, so narrow arithmetic equals the
    128-bit contract.
Also written to ${TRADINGCORE_FPGA_EVIDENCE_DIR}/formal/math-proofs.json.
"""
from __future__ import annotations

import datetime
import json
import os
import platform
import sys
from pathlib import Path

import z3

HERE = Path(__file__).resolve().parent
OUT_DIR = Path(os.environ.get(
    "TRADINGCORE_FPGA_EVIDENCE_DIR",
    str(HERE / "evidence"),
)) / "formal"
OUT_DIR.mkdir(parents=True, exist_ok=True)

RESULTS = []


def prove(name: str, module: str, statement: str, constraints: list, prop) -> None:
    s = z3.Solver()
    s.set("timeout", 15000)
    s.add(constraints)
    anti_vacuous = s.check()  # constraints must be satisfiable
    s.push()
    s.add(z3.Not(prop))
    res = s.check()
    s.pop()
    status = "PROVED" if res == z3.unsat else ("FAILED" if res == z3.sat else "UNKNOWN")
    RESULTS.append({
        "name": name,
        "module": module,
        "statement": statement,
        "status": status,
        "constraintsSatisfiable": anti_vacuous == z3.sat,
        "solverResult": str(res),
    })
    print(f"{status:7s} {name}: {statement}")
    if status != "PROVED":
        if res == z3.sat:
            print("  counterexample:", s.model())


def clamp64(x, lo, hi):
    return z3.If(x > hi, hi, z3.If(x < lo, lo, x))


def main() -> int:
    # ------------------------------------------------------------------
    # tc_fixed_mul_ax7010_core folded-offset rounding
    # ------------------------------------------------------------------
    D = 2 ** 32
    OFF = 2 ** 31
    MIN64 = -(2 ** 63)
    MAX64 = 2 ** 63 - 1
    M = z3.Int("M_fixed_mul_magnitude")
    neg = z3.Bool("neg_fixed_mul")
    fixed_constr = [M >= 0, M <= 2 ** 126]

    # Canonical tc_fixed_mul contract: signed product = -M or +M, add 2^31,
    # arithmetic shift right 32 (floor division), then saturate.
    signed_product = z3.If(neg, -M, M)
    old_rounded = (signed_product + OFF) / D
    old_overflow = z3.Or(old_rounded > MAX64, old_rounded < MIN64)
    old_clamped = clamp64(old_rounded, MIN64, MAX64)

    # AX7010 RTL: acc starts at OFF (pos) or OFF-1 (neg); after 64 shift-add
    # steps acc_next = M + offset. Output magnitude = floor(acc_next / 2^32).
    offset = z3.If(neg, OFF - 1, OFF)
    acc_next = M + offset
    new_mag = acc_next / D
    new_result = z3.If(
        neg,
        z3.If(new_mag > 2 ** 63, MIN64, -new_mag),
        z3.If(new_mag > MAX64, MAX64, new_mag),
    )
    new_overflow = z3.If(neg, new_mag > 2 ** 63, new_mag > MAX64)

    prove(
        "fixed.folded_round_identity", "tc_fixed_mul_ax7010_core",
        "floor((-M+2^31)/2^32) == -floor((M+2^31-1)/2^32); floor((M+2^31)/2^32) unchanged",
        fixed_constr,
        old_rounded == z3.If(neg, -new_mag, new_mag),
    )
    prove(
        "fixed.folded_clamp_overflow_equiv", "tc_fixed_mul_ax7010_core",
        "AX7010 folded-offset saturation result and overflow flag equal canonical signed add/shift contract",
        fixed_constr,
        z3.And(old_clamped == new_result, old_overflow == new_overflow),
    )
    prove(
        "fixed.accumulator_fits_unsigned_128", "tc_fixed_mul_ax7010_core",
        "initial offset + full 64x64 product magnitude fits unsigned 128-bit without wrap",
        fixed_constr,
        z3.And(acc_next >= 0, acc_next < 2 ** 127),
    )
    prove(
        "fixed.neg_twos_complement_min", "tc_fixed_mul_ax7010_core",
        "when folded rounded magnitude equals 2^63, two's complement bits represent INT64_MIN without overflow",
        fixed_constr + [neg, new_mag == 2 ** 63],
        z3.And(new_result == MIN64, new_overflow == False),
    )

    # ------------------------------------------------------------------
    # tc_ofi_ax7010_core narrow exact intermediates
    # ------------------------------------------------------------------
    U64MAX = 2 ** 64 - 1
    bp, bq, ap, aq = z3.Ints("bp bq ap aq")
    pbp, pbq, pap, paq = z3.Ints("pbp pbq pap paq")
    has_prev = z3.Bool("has_prev")
    acc = z3.Int("acc")
    ofi_constr = [
        bp >= 0, bp <= U64MAX, bq >= 0, bq <= U64MAX,
        ap >= 0, ap <= U64MAX, aq >= 0, aq <= U64MAX,
        pbp >= 0, pbp <= U64MAX, pbq >= 0, pbq <= U64MAX,
        pap >= 0, pap <= U64MAX, paq >= 0, paq <= U64MAX,
        acc >= MIN64, acc <= MAX64,
    ]
    bid_term = z3.If(
        has_prev,
        z3.If(bp >= pbp, bq, 0) - z3.If(bp <= pbp, pbq, 0),
        0,
    )
    ask_term = z3.If(
        has_prev,
        z3.If(ap <= pap, aq, 0) - z3.If(ap >= pap, paq, 0),
        0,
    )
    delta = bid_term - ask_term
    total = acc + delta
    canonical_acc_next = clamp64(total, MIN64, MAX64)

    prove(
        "ofi.term_bounds_66bit", "tc_ofi_ax7010_core",
        "bidTerm and askTerm fit signed 66-bit [-2^65, 2^65-1] for all unsigned 64-bit inputs",
        ofi_constr,
        z3.And(bid_term >= -(2 ** 65), bid_term <= 2 ** 65 - 1,
               ask_term >= -(2 ** 65), ask_term <= 2 ** 65 - 1),
    )
    prove(
        "ofi.delta_bounds_67bit", "tc_ofi_ax7010_core",
        "delta fits signed 67-bit [-2^66, 2^66-1] without truncation",
        ofi_constr,
        z3.And(delta >= -(2 ** 66), delta <= 2 ** 66 - 1),
    )
    prove(
        "ofi.total_bounds_67bit", "tc_ofi_ax7010_core",
        "sign-extended accumulator + delta fits signed 67-bit [-2^66, 2^66-1] without wrap",
        ofi_constr,
        z3.And(total >= -(2 ** 66), total <= 2 ** 66 - 1),
    )
    prove(
        "ofi.first_event_zero_delta", "tc_ofi_ax7010_core",
        "first event (has_prev=false) has delta=0, matching canonical contract",
        ofi_constr,
        z3.Implies(z3.Not(has_prev), delta == 0),
    )
    # Bit-level 67-bit wrap model: signed 67-bit two's complement range is
    # [-2^66, 2^66-1]; prove the mathematical total is in range (so bit
    # representation equals integer) and the saturating clamp matches.
    wrapped67 = ((total + 2 ** 66) % (2 ** 67)) - 2 ** 66
    prove(
        "ofi.narrow_bitlevel_equals_canonical", "tc_ofi_ax7010_core",
        "67-bit two's-complement total equals mathematical total and saturates identically to 128-bit contract",
        ofi_constr,
        z3.And(wrapped67 == total, clamp64(wrapped67, MIN64, MAX64) == canonical_acc_next),
    )

    summary = {
        "total": len(RESULTS),
        "proved": sum(1 for r in RESULTS if r["status"] == "PROVED"),
        "failed": sum(1 for r in RESULTS if r["status"] != "PROVED"),
    }
    out = {
        "schema": "tradingcore.ax7010-math-proofs/v1",
        "generatedAtIso": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z"),
        "tool": {
            "name": "z3",
            "version": z3.get_version_string(),
            "python": platform.python_version(),
        },
        "scope": "AX7010 FPGA-specific implementation transformations vs canonical TradingCore arithmetic contracts (full-width integer domain); complements the no-assumption SBY/Bitwuzla transition proofs and existing canonical math proofs.",
        "results": RESULTS,
        "summary": summary,
        "by_module": {
            "tc_fixed_mul_ax7010_core": {
                "total": sum(1 for r in RESULTS if r["module"] == "tc_fixed_mul_ax7010_core"),
                "proved": sum(1 for r in RESULTS if r["module"] == "tc_fixed_mul_ax7010_core" and r["status"] == "PROVED"),
            },
            "tc_ofi_ax7010_core": {
                "total": sum(1 for r in RESULTS if r["module"] == "tc_ofi_ax7010_core"),
                "proved": sum(1 for r in RESULTS if r["module"] == "tc_ofi_ax7010_core" and r["status"] == "PROVED"),
            },
        },
    }
    out_path = OUT_DIR / "math-proofs.json"
    out_path.write_text(json.dumps(out, indent=2) + "\n")
    print(json.dumps({"out": str(out_path), "summary": summary}, indent=2))
    return 0 if summary["failed"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
