import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { scanPublicBoundary } from "../tools/verify-public-boundary.mjs";
import { verifyEvidence } from "../tools/verify-evidence.mjs";
import { verifyG11Evidence } from "../tools/verify-g11-evidence.mjs";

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

test("G11 RF2 physical-partial evidence chain verifies", () => {
  const result = verifyG11Evidence(ROOT);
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
    "docs/BLOG-G11.md",
    "docs/fpga-validation/README.md",
    "g11/rtl/tc11_core.sv",
    "g11/rtl/tc11_risk_gate_fast2.sv",
    "g11/firmware/firmware.c",
    "g11/register-map.json",
    "g11/build.sh",
    "evidence/g11/MANIFEST.json",
    "evidence/g11/results.json",
    "evidence/g11/rf2/G11-RF2-EXECUTION-REPORT.md",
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
  const g11Blog = readFileSync(path.join(ROOT, "docs/BLOG-G11.md"), "utf8");
  assert.match(g11Blog, /PHYSICAL_PARTIAL/);
  assert.match(g11Blog, /50\.8311/);
  assert.match(g11Blog, /NOT_MEASURED/);
  assert.match(g11Blog, /26fc44c4/);
  const g11Doc = readFileSync(path.join(ROOT, "g11/README.md"), "utf8");
  assert.match(g11Doc, /32-cycle/);
  assert.match(g11Doc, /PHYSICAL_PARTIAL/);
  assert.match(g11Doc, /NOT_MEASURED/);
});
