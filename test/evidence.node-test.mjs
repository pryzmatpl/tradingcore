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
    "src/tc_fixed_mul.sv",
    "src/tc_microprice.sv",
    "src/tc_ofi.sv",
    "src/tc_risk_gate.sv",
    "src/tc_top.sv",
    "asic/openlane/tc_ofi.config.json",
    "asic/gds/MANIFEST.json",
    "asic/gds/SHA256SUMS",
    "asic/gds/tc_fixed_mul.gds",
    "asic/gds/tc_ofi.gds",
    "asic/gds/tc_microprice.gds",
    "asic/gds/tc_risk_gate.gds",
    "asic/gds/screenshots/tc_ofi.png",
    "docs/img/asic-gds-layouts.jpg",
    "docs/img/asic-gds-tc_ofi-detail.jpg",
    "fpga/rtl/tc_fixed_mul_ax7010_core.sv",
    "fpga/rtl/tc_ofi_ax7010_core.sv",
    "fpga/rtl/tc_scan_x.sv",
    "fpga/rtl/tradingcore_top_jtag_x.sv",
    "fpga/constraints/tradingcore_ax7010.xdc",
    "fpga/formal/ax7010_tc_fixed_mul_step.sby",
    "fpga/formal/ax7010_tc_ofi_step.sby",
    "docs/ARCHITECTURE.md",
    "docs/VERIFICATION.md",
    "docs/ASIC.md",
    "docs/BLOG.md",
    "docs/fpga-validation/README.md",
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
  const fpgaDoc = readFileSync(path.join(ROOT, "fpga/README.md"), "utf8");
  assert.match(fpgaDoc, /82\s*\/\s*82 checks/);
  assert.match(fpgaDoc, /52\.96 MHz/);
  assert.match(fpgaDoc, /NOT MEASURED/);
  const asicDoc = readFileSync(path.join(ROOT, "docs/ASIC.md"), "utf8");
  assert.match(asicDoc, /NOT taped out/i);
  assert.match(asicDoc, /NOT foundry signed\s+off/i);
  assert.match(asicDoc, /IHP SG13G2/);
  assert.match(asicDoc, /not SKY130/i);
  assert.match(asicDoc, /asic-gds-layouts\.jpg/);
  const verificationDoc = readFileSync(path.join(ROOT, "docs/VERIFICATION.md"), "utf8");
  assert.match(verificationDoc, /82 \/ 82 checks, 0 failures/);
  assert.match(verificationDoc, /NOT MEASURED/);
  const blogDoc = readFileSync(path.join(ROOT, "docs/BLOG.md"), "utf8");
  assert.match(blogDoc, /a49ec23b/);
  assert.match(blogDoc, /31,489/);
  assert.match(blogDoc, /How AI was used/);
});
