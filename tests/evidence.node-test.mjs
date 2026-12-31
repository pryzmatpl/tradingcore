import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { scanPublicBoundary } from "../tools/verify-public-boundary.mjs";
import { verifyEvidence } from "../tools/verify-evidence.mjs";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

test("TradingCore public boundary has no private material", () => {
  const result = scanPublicBoundary(ROOT);
  assert.equal(result.ok, true, JSON.stringify(result.violations, null, 2));
  assert.ok(result.scanned.files > 20);
});

test("pinned AX7010 hardware/evidence chain verifies", () => {
  const result = verifyEvidence(ROOT);
  assert.equal(result.ok, true, JSON.stringify(result.failures, null, 2));
});

test("FPGA and ASIC source/contract files exist", () => {
  for (const rel of [
    "asic/rtl/tc_fixed_mul.sv",
    "asic/rtl/tc_microprice.sv",
    "asic/rtl/tc_ofi.sv",
    "asic/rtl/tc_risk_gate.sv",
    "asic/rtl/tc_top.sv",
    "asic/openlane/tc_ofi.config.json",
    "fpga/rtl/tc_fixed_mul_ax7010_core.sv",
    "fpga/rtl/tc_ofi_ax7010_core.sv",
    "fpga/rtl/tc_scan_x.sv",
    "fpga/rtl/tradingcore_top_jtag_x.sv",
    "fpga/constraints/tradingcore_ax7010.xdc",
    "fpga/formal/ax7010_tc_fixed_mul_step.sby",
    "fpga/formal/ax7010_tc_ofi_step.sby",
    "spec/tradingcore-microarchitecture-spec.md",
    "spec/tradingcore-fpga-path.md",
    "spec/tradingcore-asic-lane.md",
  ]) {
    assert.ok(existsSync(path.join(ROOT, rel)), rel);
  }
});

test("docs state measured results and honest boundaries", () => {
  const rootReadme = readFileSync(path.join(ROOT, "README.md"), "utf8");
  assert.match(rootReadme, /82\s*\/\s*82/);
  assert.match(rootReadme, /50\.0548/);
  assert.match(rootReadme, /NOT MEASURED/);
  assert.match(rootReadme, /https:\/\/github\.com\/pryzmatpl\/tradingcore/);
  const fpgaDoc = readFileSync(path.join(ROOT, "spec/tradingcore-fpga-path.md"), "utf8");
  assert.match(fpgaDoc, /82\/82 checks/);
  assert.match(fpgaDoc, /52\.96 MHz/);
  assert.match(fpgaDoc, /NOT MEASURED/);
  const asicDoc = readFileSync(path.join(ROOT, "spec/tradingcore-asic-lane.md"), "utf8");
  assert.match(asicDoc, /NOT taped out/i);
  assert.match(asicDoc, /NOT foundry signed\s+off/i);
});
