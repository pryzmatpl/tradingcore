#!/usr/bin/env node
// Verify the pinned TradingCore evidence: AX7010 physical hardware captures,
// bitstream hash, FPGA simulation/formal/Z3 logs, canonical RTL evidence and
// ASIC top-level integration simulation/synthesis logs.
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const ROOT = path.resolve(HERE, "..");
const EV = "fpga/evidence";

const shaFile = (rel, root = ROOT) =>
  createHash("sha256").update(readFileSync(path.join(root, rel))).digest("hex");
const read = (rel, root = ROOT) => readFileSync(path.join(root, rel), "utf8");
const readJson = (rel, root = ROOT) => JSON.parse(read(rel, root));

export function verifyEvidence(root = ROOT) {
  const failures = [];
  const ok = (name, cond, detail = "") => {
    if (!cond) failures.push(`${name}${detail ? `: ${detail}` : ""}`);
    return cond;
  };

  ok("AX7010 evidence manifest exists", existsSync(path.join(root, EV, "MANIFEST.json")));
  if (!existsSync(path.join(root, EV, "MANIFEST.json"))) return { ok: false, failures };

  const manifest = readJson(`${EV}/MANIFEST.json`, root);
  ok("manifest schema", manifest.schema === "tradingcore.ax7010-hardware-evidence/v1");
  ok("manifest PASS classification", manifest.classification === "PHYSICAL_FPGA_VALIDATED_ON_ALINX_AX7010_XC7Z010_FOR_FOUR_TRADINGCORE_KERNELS_VIA_JTAG_TOP");
  ok("target part xc7z010clg400-1", manifest.target?.part === "xc7z010clg400-1");
  ok("hardware 82 checks 0 failures", manifest.result?.status === "PASS" && manifest.result?.checks === 82 && manifest.result?.failed === 0);
  ok("hardware test counts", JSON.stringify(manifest.result?.hardwareTestCaseCounts) === JSON.stringify({
    fixed_mul: 12,
    ofi: 37,
    microprice: 17,
    risk_gate: 13,
    identity_and_clock: 3,
  }));
  ok("measured fabric clock ~50.0548 MHz", Math.abs((manifest.result?.measuredFabricClockMHz ?? 0) - 50.05480814821162) < 1e-6);
  ok("routed timing passes 50 MHz", (manifest.timingAndResources?.routedFmaxMHz?.["u_fixed_mul.clk"]?.achieved ?? 0) >= 50);
  const expectedBitstreamSha = "a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80";
  ok("bitstream hash pinned in manifest", manifest.bitstream?.sha256 === expectedBitstreamSha);
  ok("bitstream file exists and matches hash", existsSync(path.join(root, EV, "bitstream/tc4.bit")) && shaFile(`${EV}/bitstream/tc4.bit`, root) === expectedBitstreamSha);
  ok("bitstream size pinned", manifest.bitstream?.sizeBytes === 2083877);

  const results = readJson(`${EV}/results.json`, root);
  ok("results schema", results.schema === "tradingcore.g4-fpga-hardware-test/v1");
  ok("results 82/0", results.checks === 82 && results.failed === 0 && Array.isArray(results.failures) && results.failures.length === 0);
  ok("results 82 tests all ok", Array.isArray(results.tests) && results.tests.length === 82 && results.tests.every((t) => t.ok === true));
  ok("raw wrapper latencies pinned", results.latency_fixed_mul_raw_cycles === 65 && results.latency_ofi_raw_cycles === 1 && results.latency_microprice_raw_cycles === 194 && results.latency_risk_gate_raw_cycles === 65);

  const testLog = read(`${EV}/logs/test.log`, root);
  ok("hardware test log PASS", testLog.includes("TC_FPGA_HW_RESULT checks=82 failures=0"));
  ok("program log isc_done", /isc_done\s+1/.test(read(`${EV}/logs/program.log`, root)));
  ok("nextpnr no timing error", !read(`${EV}/logs/nextpnr.log`, root).includes("ERROR: Max frequency"));
  ok("SHA256SUMS matches bitstream", read(`${EV}/bitstream/SHA256SUMS`, root).includes(expectedBitstreamSha));

  const sim = read(`${EV}/sim/ax7010-sim.log`, root);
  ok("host BSCAN sim PASS", sim.includes("TC_FPGA_SIM_PASS checks=7 failures=0"));
  ok("core equivalence sim PASS", sim.includes("AX7010_CORE_EQUIV_PASS checks=31489 failures=0"));
  ok("Verilator lint PASS", sim.includes("VERILATOR_AX7010_LINT_PASS tc_fixed_mul_ax7010_core") && sim.includes("VERILATOR_AX7010_LINT_PASS tc_ofi_ax7010_core"));

  const formal = read(`${EV}/formal/ax7010-formal.log`, root);
  ok("fixed_mul transition proof PROVED", formal.includes("FORMAL_PROVED ax7010_tc_fixed_mul_step"));
  ok("OFI transition proof PROVED", formal.includes("FORMAL_PROVED ax7010_tc_ofi_step"));

  const math = readJson(`${EV}/formal/math-proofs.json`, root);
  ok("Z3 9/9 proved", math.summary?.total === 9 && math.summary?.proved === 9 && math.summary?.failed === 0);

  const rtlSim = read("evidence/rtl/rtl-iverilog-sim.log", root);
  ok("canonical RTL deterministic sim PASS", /RTL_SIM_PASS checks=63 failures=0/.test(rtlSim));
  const rtlRandom = read("evidence/rtl/rtl-random-iverilog-sim.log", root);
  ok("canonical RTL randomized sim PASS", /RTL_SIM_PASS checks=416 failures=0/.test(rtlRandom));
  const rtlFormal = read("evidence/rtl/rtl-formal.log", root);
  for (const job of ["tc_fixed_mul", "tc_ofi", "tc_microprice_control", "tc_microprice_zero", "tc_risk_gate"]) {
    ok(`canonical formal ${job}`, rtlFormal.includes(`FORMAL_PROVED ${job}`));
  }
  ok("canonical lint PASS", read("evidence/rtl/rtl-verilator-lint.log", root).includes("VERILATOR_LINT_PASS"));
  ok("ASIC top integration sim PASS", read("asic/evidence/tb-top.log", root).includes("TB_TOP PASS checks=15 failures=0"));
  ok("ASIC top generic synthesis log complete", read("asic/evidence/synth-top.log", root).includes("End of script"));

  ok("ASIC GDS manifest exists", existsSync(path.join(root, "asic/gds/MANIFEST.json")));
  if (existsSync(path.join(root, "asic/gds/MANIFEST.json"))) {
    const gds = readJson("asic/gds/MANIFEST.json", root);
    ok("GDS manifest schema", gds.schema === "tradingcore.gds-blocks/v1");
    ok("GDS manifest has four blocks", Array.isArray(gds.blocks) && gds.blocks.length === 4);
    ok("GDS manifest PDK is ihp-sg13g2", gds.pdk?.name === "ihp-sg13g2");
    ok("GDS manifest states no SKY130", /No SKY130 run/.test(gds.scope || ""));
    const sums = read("asic/gds/SHA256SUMS", root);
    for (const b of gds.blocks || []) {
      const gdsPath = b.gds;
      ok(`GDS exists ${b.block}`, existsSync(path.join(root, gdsPath)));
      if (existsSync(path.join(root, gdsPath))) {
        ok(`GDS hash ${b.block}`, shaFile(gdsPath, root) === b.sha256);
        ok(`GDS bytes ${b.block}`, readFileSync(path.join(root, gdsPath)).length === b.bytes);
      }
      ok(`GDS block clean ${b.block}`, b.magic_drc_errors === 0 && b.klayout_drc_errors === 0 && b.lvs_errors === 0 && b.antenna_violating_nets === 0 && b.antenna_violating_pins === 0 && b.xor_difference_count === 0 && b.checks_clean === true);
      ok(`GDS block positive setup slack ${b.block}`, b.setup_slack_ns > 0);
      ok(`GDS screenshot exists ${b.block}`, existsSync(path.join(root, b.screenshot)));
      ok(`SHA256SUMS lists ${b.block}`, sums.includes(`${b.sha256}  ${b.block}.gds`));
    }
  }
  ok("GDS layout montage exists", existsSync(path.join(root, "docs/img/asic-gds-layouts.jpg")));
  ok("GDS tc_ofi detail screenshot exists", existsSync(path.join(root, "docs/img/asic-gds-tc_ofi-detail.jpg")));

  for (const [rel, rec] of Object.entries(manifest.files ?? {})) {
    const abs = path.join(root, EV, rel);
    if (!existsSync(abs)) {
      ok(`manifest file exists ${rel}`, false);
      continue;
    }
    ok(`manifest file hash ${rel}`, shaFile(`${EV}/${rel}`, root) === rec.sha256);
    ok(`manifest file size ${rel}`, existsSync(abs) && readFileSync(abs).length === rec.sizeBytes);
  }
  ok("manifest lists bitstream + results + README", ["bitstream/tc4.bit", "results.json", "README.md"].every((f) => Object.hasOwn(manifest.files ?? {}, f)));
  return { ok: failures.length === 0, failures };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const result = verifyEvidence(ROOT);
  if (result.ok) {
    console.log("AX7010_EVIDENCE_PASS");
  } else {
    console.error(`AX7010_EVIDENCE_FAIL failures=${result.failures.length}`);
    for (const f of result.failures) console.error(`  - ${f}`);
    process.exitCode = 1;
  }
}
