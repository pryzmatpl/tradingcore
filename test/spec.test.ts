import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import {
  ENVELOPE_TIERS,
  GATE_OUTCOMES,
  assertEnvelopeTier,
  gateIsClosed,
  isGateOutcome,
  validateClaimRecord,
  type ClaimRecord,
} from "../tools/spec/tiers.js";
import {
  RISK_REJECT_CODES,
  TC_TOP_PORTS,
  TRADINGCORE_CLAIMS,
  TRADINGCORE_FIXED_POINT,
  TRADINGCORE_KERNEL_SPECS,
  TRADINGCORE_KERNELS,
  TRADINGCORE_SPEC_VERSION,
  kernelSpec,
  rejectCodeName,
  specSummary,
} from "../tools/spec/tradingcore-spec.js";

const TRADINGCORE_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

test("tier vocabulary is closed and validated", () => {
  assert.deepEqual([...ENVELOPE_TIERS], ["measured", "modelled", "derived", "absent"]);
  assert.deepEqual([...GATE_OUTCOMES], ["pass", "fail", "not_run", "inconclusive"]);
  assert.equal(assertEnvelopeTier("measured"), "measured");
  assert.throws(() => assertEnvelopeTier("probably"), /must be one of/);
  assert.equal(isGateOutcome("not_run"), true);
  assert.equal(isGateOutcome("done"), false);
  assert.equal(gateIsClosed("pass"), true);
  assert.equal(gateIsClosed("not_run"), false);
  assert.throws(() =>
    validateClaimRecord({
      subject: "x",
      tier: "measured",
      artefact: null,
      tool: "t",
      note: "n",
    } as ClaimRecord),
  );
  assert.doesNotThrow(() =>
    validateClaimRecord({
      subject: "x",
      tier: "absent",
      artefact: null,
      tool: null,
      note: "blocked: no board",
    }),
  );
  assert.throws(() =>
    validateClaimRecord({
      subject: "x",
      tier: "absent",
      artefact: "some.log",
      tool: null,
      note: "blocked",
    }),
  );
});

test("four kernels have distinct ids, ports and equations pinned by the spec", () => {
  assert.equal(TRADINGCORE_SPEC_VERSION, "tradingcore.spec/v1");
  assert.equal(TRADINGCORE_KERNELS.length, 4);
  assert.equal(TRADINGCORE_KERNEL_SPECS.length, 4);
  assert.deepEqual(TRADINGCORE_KERNEL_SPECS.map((k) => k.module).sort(), [
    "tc_fixed_mul",
    "tc_microprice",
    "tc_ofi",
    "tc_risk_gate",
  ]);
  assert.equal(new Set(TRADINGCORE_KERNEL_SPECS.map((k) => k.id)).size, 4);
  assert.deepEqual(kernelSpec("tc_ofi").inputs, ["bid_price", "bid_qty", "ask_price", "ask_qty"]);
  assert.equal(kernelSpec("tc_microprice").latencyCycles.max, 193);
  assert.equal(kernelSpec("tc_risk_gate").latencyCycles.min, 64);
  assert.match(kernelSpec("tc_fixed_mul").equations.join(" "), /saturate/);
  assert.equal(kernelSpec("tc_fixed_mul").latencyCycles.max, 64);
  assert.equal(TRADINGCORE_FIXED_POINT.scale, 100_000_000n);
  assert.equal(TRADINGCORE_FIXED_POINT.q32_32.fractionBits, 32);
});

test("risk reject codes match the RTL contract 0..7", () => {
  assert.equal(RISK_REJECT_CODES.length, 8);
  assert.deepEqual(
    RISK_REJECT_CODES.map((c) => c.code),
    [0, 1, 2, 3, 4, 5, 6, 7],
  );
  assert.equal(new Set(RISK_REJECT_CODES.map((c) => c.name)).size, 8);
  assert.equal(rejectCodeName(0), "OK");
  assert.equal(rejectCodeName(1), "KILL_SWITCH");
  assert.equal(rejectCodeName(7), "INVALID_INPUT");
  assert.equal(rejectCodeName(99), "UNKNOWN");
});

test("top-level port contract is complete and has no duplicates", () => {
  const names = TC_TOP_PORTS.map((p) => p.name);
  assert.equal(new Set(names).size, names.length);
  for (const required of [
    "clk",
    "rst_n",
    "ofi_in_valid",
    "micro_price",
    "risk_accept",
    "risk_reject_code",
    "mul_result",
  ]) {
    assert.ok(names.includes(required), `missing port ${required}`);
  }
  assert.ok(
    TC_TOP_PORTS.every((p) => p.width > 0 && (p.direction === "input" || p.direction === "output")),
  );
});

test("spec claims carry tiers and point at existing artefacts (absent claims stay absent)", () => {
  assert.ok(TRADINGCORE_CLAIMS.length >= 8);
  for (const claim of TRADINGCORE_CLAIMS) {
    validateClaimRecord(claim);
    if (claim.tier === "absent") {
      assert.equal(claim.artefact, null, claim.id);
      continue;
    }
    const rel = claim.artefact!.split("#")[0];
    const abs = path.resolve(TRADINGCORE_ROOT, rel);
    assert.ok(existsSync(abs), `${claim.id} artefact missing: ${rel}`);
  }
  const summary = specSummary();
  assert.equal(summary.kernels.length, 4);
  assert.equal(summary.claims.length, TRADINGCORE_CLAIMS.length);
  assert.ok(
    TRADINGCORE_KERNEL_SPECS.every((k) => existsSync(path.resolve(TRADINGCORE_ROOT, k.source))),
  );
});
