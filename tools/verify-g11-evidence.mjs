#!/usr/bin/env node
// Verify the public G11 evidence subset: source/evidence hashes, the RF2
// physical-partial records, optimization/offline records, and explicit
// NOT_MEASURED boundaries. A missing board result is never promoted to pass.
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const ROOT = path.resolve(HERE, "..");
const EV = "evidence/g11";

const shaFile = (rel, root = ROOT) =>
  createHash("sha256").update(readFileSync(path.join(root, rel))).digest("hex");
const read = (rel, root = ROOT) => readFileSync(path.join(root, rel), "utf8");
const readJson = (rel, root = ROOT) => JSON.parse(read(rel, root));

export function verifyG11Evidence(root = ROOT) {
  const failures = [];
  const ok = (name, cond, detail = "") => {
    if (!cond) failures.push(`${name}${detail ? `: ${detail}` : ""}`);
    return cond;
  };

  const manifestPath = path.join(root, EV, "MANIFEST.json");
  ok("G11 manifest exists", existsSync(manifestPath));
  if (!existsSync(manifestPath)) return { ok: false, failures };
  const manifest = readJson(`${EV}/MANIFEST.json`, root);
  ok("G11 manifest schema", manifest.schema === "tradingcore.g11-evidence/v1");
  ok("G11 manifest status PHYSICAL_PARTIAL", manifest.overallStatus === "PHYSICAL_PARTIAL");
  ok("G11 manifest remaining blocker", manifest.remainingBlocker === "BLOCKED_BY_HARDWARE");
  const expectedBitstreamSha =
    "26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089";
  ok("G11 manifest bitstream sha", manifest.bitstreamSha256 === expectedBitstreamSha);

  for (const rec of manifest.sourceFiles ?? []) {
    const abs = path.join(root, rec.path);
    ok(`G11 source exists ${rec.path}`, existsSync(abs));
    if (!existsSync(abs)) continue;
    ok(`G11 source hash ${rec.path}`, shaFile(rec.path, root) === rec.sha256);
    ok(`G11 source size ${rec.path}`, readFileSync(abs).length === rec.sizeBytes);
  }
  ok("G11 source files include core/risk/firmware", ["g11/rtl/tc11_core.sv", "g11/rtl/tc11_risk_gate_fast2.sv", "g11/firmware/firmware.c"].every((rel) => (manifest.sourceFiles ?? []).some((f) => f.path === rel)));

  for (const rec of manifest.files ?? []) {
    const abs = path.join(root, EV, rec.path);
    ok(`G11 evidence exists ${rec.path}`, existsSync(abs));
    if (!existsSync(abs)) continue;
    ok(`G11 evidence hash ${rec.path}`, shaFile(`${EV}/${rec.path}`, root) === rec.sha256);
    ok(`G11 evidence size ${rec.path}`, readFileSync(abs).length === rec.sizeBytes);
  }
  ok("G11 manifest lists results + raw logs", ["results.json", "rf2/raw/programming/rf2_shared48_seed2_tc11.bit", "rf2/G11-RF2-EXECUTION-REPORT.md", "rf2/raw/usb/usb-ownership-1006Z.log"].every((rel) => (manifest.files ?? []).some((f) => f.path === rel)));
  const sums = read(`${EV}/SHA256SUMS`, root);
  for (const rel of ["results.json", "rf2/raw/programming/rf2_shared48_seed2_tc11.bit"]) {
    const rec = (manifest.files ?? []).find((f) => f.path === rel);
    if (rec) ok(`SHA256SUMS lists ${rel}`, sums.includes(`${rec.sha256}  ${rel}`));
  }

  const results = readJson(`${EV}/results.json`, root);
  ok("results schema", results.schema === "tradingcore.g11-rf2-physical-results/v1");
  ok("results status PHYSICAL_PARTIAL", results.overall_status === "PHYSICAL_PARTIAL");
  ok("results blocker BLOCKED_BY_HARDWARE", results.remaining_blocker === "BLOCKED_BY_HARDWARE");
  ok("candidate rf2_shared48 seed 2", results.candidate?.name === "rf2_shared48" && results.candidate?.placement_seed === 2);
  ok("candidate RTL 32-cycle latency / 33-cycle II", results.candidate?.risk_latency_cycles === 32 && results.candidate?.risk_ii_cycles === 33);
  ok("candidate shared DSP count", results.candidate?.shared_multiplier_dsp === 16 && results.candidate?.routed?.dsp_used === 48);
  ok("candidate routed metrics", results.candidate?.routed?.fmax_mhz === 50.8311 && results.candidate?.routed?.min_period_ns === 19.673 && results.candidate?.routed?.slack_ns === 0.327 && results.candidate?.routed?.lut_used === 16219 && results.candidate?.routed?.lut_available === 17600 && results.candidate?.routed?.ff_used === 6657 && results.candidate?.routed?.carry4_used === 1038 && results.candidate?.routed?.bram_used === 0);
  ok("candidate bitstream hash/size", results.candidate?.bitstream_sha256 === expectedBitstreamSha && results.candidate?.bitstream_size_bytes === 2083887);
  const bitRel = `${EV}/rf2/raw/programming/rf2_shared48_seed2_tc11.bit`;
  ok("bitstream copy exists and matches hash", existsSync(path.join(root, bitRel)) && shaFile(bitRel, root) === expectedBitstreamSha && readFileSync(path.join(root, bitRel)).length === 2083887);
  const fwRel = `${EV}/rf2/raw/firmware/tc11_fw.bin`;
  ok("firmware binary hash matches", existsSync(path.join(root, fwRel)) && shaFile(fwRel, root) === results.candidate?.firmware_bin_sha256);

  const p = results.physical ?? {};
  ok("exclusive USB access true", p.exclusive_usb_access === true);
  ok("exact candidate verified before programming", p.exact_candidate_verified_before_programming === true);
  ok("programmed true / exit 0", p.programmed === true && p.openfpgaloader_exit_code === 0);
  ok("config status isc_done/init/done", p.config_status?.isc_done === 1 && p.config_status?.isc_ena === 0 && p.config_status?.init === 1 && p.config_status?.done === 1);
  ok("firmware started + mailbox", p.firmware_started === true && p.mailbox?.magic === "0x47313152" && p.mailbox?.ready === 1 && p.mailbox?.pl_id === "0x54433131" && p.mailbox?.pl_version === "0x000b0000" && p.mailbox?.capabilities === "0x000007ff");
  ok("opt mailbox started", p.opt_mailbox?.magic === "0x4731314f" && p.opt_mailbox?.ready === 1);
  ok("GP0 read/write fields", p.gp0_read_write?.pl_id_version_read === true && p.gp0_read_write?.dma_src_written === "0x11223344" && p.gp0_read_write?.dma_src_read_back === "0x11223344" && p.gp0_read_write?.dma_src_restored === "0x05000000" && p.gp0_read_write?.ctrl_written === "0x0000003f" && p.gp0_read_write?.ctrl_read_back === "0x0000003f");
  ok("firmware cmd1 honest partial fields", p.firmware_cmd1?.overall_status === 1 && p.firmware_cmd1?.cpu_selftest === 0 && p.firmware_cmd1?.estop_ok === 1 && p.firmware_cmd1?.dma_abort_ok === 1 && p.firmware_cmd1?.reset_ok === 1);

  const t = p.tests ?? {};
  ok("Mode A 67 result", t.mode_a_67?.packets === 67 && t.mode_a_67?.beats === 536 && t.mode_a_67?.cycles === 1720 && t.mode_a_67?.output_sha256 === "a4fe39cc49d40efcf69e4cfc8a74dea0314429c8a0e3aa289dc91be1120cbd9d" && t.mode_a_67?.matches_python_reference === true);
  ok("Mode A 4096 result", t.mode_a_4096?.packets === 4096 && t.mode_a_4096?.beats === 32768 && t.mode_a_4096?.cycles === 99092 && t.mode_a_4096?.output_bytes === 262144 && t.mode_a_4096?.output_sha256 === "2b99edebf87d3e0fc6ee0fede386a3f3f03c71e881b7e8c3255cd0818a15f3ad" && t.mode_a_4096?.embedded_risk_packets === 1024 && t.mode_a_4096?.matches_python_reference === true);
  ok("Mode B 60 result", t.mode_b_stress_60?.events === 60 && t.mode_b_stress_60?.accepted === 42 && t.mode_b_stress_60?.rejected === 6 && t.mode_b_stress_60?.decisions_rejected === 6 && t.mode_b_stress_60?.risk_checks === 48 && t.mode_b_stress_60?.completed === 60 && t.mode_b_stress_60?.error_count === 0 && t.mode_b_stress_60?.cycles === 9418 && t.mode_b_stress_60?.output_sha256 === "a04ca8472e77af24cd7220e6fe41af89cc9af6ba1805f0671036d85dfd663cee" && t.mode_b_stress_60?.matches_python_reference === true);
  ok("DMA sweep result", JSON.stringify(t.dma_size_sweep?.beats) === JSON.stringify([8, 128, 4096, 32768]) && JSON.stringify(t.dma_size_sweep?.cycles) === JSON.stringify([62, 497, 37015, 151827]) && t.dma_size_sweep?.read_written_match === true && t.dma_size_sweep?.error_count === 0);

  const measured = p.pl_dma_measurements_nominal_50mhz ?? {};
  ok("nominal 50 MHz measurement record", measured.mode_a_4096_cycles === 99092 && measured.mode_a_4096_cycles_per_packet === 24.19 && measured.mode_a_4096_ms === 1.982 && measured.mode_a_4096_packets_per_second === 2066766 && measured.mode_b_stress_60_cycles === 9418 && measured.mode_b_stress_60_cycles_per_event === 156.97 && measured.mode_b_stress_60_us === 188.36 && measured.mode_b_stress_60_events_per_second === 318539);
  ok("measurement boundary disclaims end-to-end/actual clock", /NOT_MEASURED/.test(measured.boundary ?? "") && /actual on-board clock/.test(measured.boundary ?? ""));

  const unmeasured = new Set(p.not_measured ?? []);
  for (const needle of [
    "full 50,000-vector risk corpus on hardware",
    "isolated physical risk-gate 32-cycle latency and 33-cycle initiation interval",
    "extended shared-multiplier/backpressure/reset-during-activity/disabled-engine safety matrix",
    "10,000,000 physically verified risk operations",
    "complete PS-to-PL software/cache/AXI/DDR end-to-end timing",
    "ARM Cortex-A9 CPU benchmark",
    "actual on-board PL clock frequency",
    "power and thermal",
  ]) {
    ok(`NOT_MEASURED includes: ${needle}`, unmeasured.has(needle));
  }

  // Cross-check candidate numbers against the selected-candidate JSON.
  const candidates = readJson(`${EV}/opt6/G11-OPT6-CANDIDATES.json`, root);
  const rf2c = candidates.candidates?.find((c) => c.id === "rf2_shared48");
  ok("candidates JSON has rf2_shared48", !!rf2c);
  if (rf2c) {
    ok("candidates JSON agrees on route metrics", rf2c.fmax_mhz === results.candidate.routed.fmax_mhz && rf2c.min_period_ns === results.candidate.routed.min_period_ns && rf2c.slack_ns === results.candidate.routed.slack_ns && rf2c.routed_lut === results.candidate.routed.lut_used && rf2c.ff === results.candidate.routed.ff_used && rf2c.carry4 === results.candidate.routed.carry4_used && rf2c.dsp_used === results.candidate.routed.dsp_used && rf2c.bram === results.candidate.routed.bram_used);
    ok("candidates JSON agrees on bitstream", rf2c.bitstream_sha256 === results.candidate.bitstream_sha256 && rf2c.bitstream_size_bytes === results.candidate.bitstream_size_bytes);
    ok("candidates JSON agrees on simulation cycles", rf2c.sim_risk_only_cycles_256 === results.optimization?.risk_only_256_sim_cycles?.rf2 && rf2c.sim_risk_only_cycles_per_pkt === results.optimization?.risk_only_256_sim_cycles_per_packet?.rf2 && rf2c.sim_edge_cycles_349 === results.optimization?.edge_349_sim_cycles?.rf2);
  }
  const history = readJson(`${EV}/opt/G11-OPT-BENCHMARK-HISTORY.json`, root);
  const iter6 = history.iterations?.find((i) => i.iteration === "iter6");
  ok("optimization history opt6 route agrees", iter6?.fmax_mhz === results.optimization?.opt6_candidate?.routed_fmax_mhz && iter6?.bitstream_sha256 === results.optimization?.opt6_candidate?.bitstream_sha256);
  ok("optimization history opt6 sim cycles agree", iter6?.sim_cycles?.mixa4096 === results.optimization?.mode_a_mixed_4096_sim_cycles?.opt6 && iter6?.sim_cycles?.modeb1024 === results.optimization?.mode_b_1024_sim_cycles?.opt6 && iter6?.sim_cycles?.risk_only === results.optimization?.risk_only_256_sim_cycles?.opt6 && iter6?.sim_cycles?.edge === results.optimization?.edge_349_sim_cycles?.opt6);

  // Raw physical log markers.
  const usb = read(`${EV}/rf2/raw/usb/usb-ownership-1006Z.log`, root);
  ok("USB log shows FT232H + no holders", usb.includes("0403:6014") && usb.includes("---FUSER---") && !/openFPGALoader.*jane\.bit/.test(usb));
  const prog = read(`${EV}/rf2/raw/programming/programming-1010Z.log`, root);
  ok("programming log exit 0 + config status", /Load SRAM:.*100\.00%/.test(prog) && prog.includes("ir: 1 isc_done 1 isc_ena 0 init 1 done 1") && prog.includes("program_rc=0"));
  const fwload = read(`${EV}/rf2/raw/firmware/firmware-load-mailbox-1012Z.log`, root);
  ok("firmware load log mailbox startup", fwload.includes("load_fw_rc=0") && /MB 0 0x47313152/.test(fwload) && /MB 1 0x00000001/.test(fwload) && /MB 6 0x54433131/.test(fwload) && /MB 7 0x000b0000/.test(fwload) && /MB 8 0x000007ff/.test(fwload) && /OPT 0 0x4731314f/.test(fwload) && /OPT 1 0x00000001/.test(fwload) && /OPT 2 0x00000001/.test(fwload));
  const regdump = read(`${EV}/rf2/raw/board/regdump-1016Z.log`, root);
  ok("GP0 read/write log markers", regdump.includes("ID=0x54433131 VER=0x000b0000 CAP=0x000007ff") && regdump.includes("DMA_SRC_WRITTEN=0x11223344") && regdump.includes("DMA_SRC_RESTORED=0x05000000") && regdump.includes("CTRL_WRITTEN=0x0000003f"));
  const cmd1 = read(`${EV}/rf2/raw/firmware/cmd1-verify-1014Z.log`, root);
  ok("firmware cmd1 log markers", /MB 5 0x00000001/.test(cmd1) && /MB 9 0x00000000/.test(cmd1) && /MB 24 0x00000001/.test(cmd1) && /MB 26 0x00000001/.test(cmd1) && /MB 27 0x00000001/.test(cmd1) && /MB 55 0x53594e54/.test(cmd1));
  const mixa67 = read(`${EV}/rf2/raw/board/direct-mixa-67-dma-1022Z.log`, root);
  ok("Mode A 67 log markers", mixa67.includes("read=0x00000218 written=0x00000218 cycles=0x000006b8") && mixa67.includes("a4fe39cc49d40efcf69e4cfc8a74dea0314429c8a0e3aa289dc91be1120cbd9d"));
  const fwtest = read(`${EV}/rf2/raw/board/fw-mixa-prefix-test-1024Z.log`, root);
  const compare = read(`${EV}/rf2/raw/board/fw-mixa-prefix-compare-1502Z.txt`, root);
  ok("Mode A 4096 log + comparison markers", fwtest.includes("N=4096 done=1 status=0x00000002 read=0x00008000 written=0x00008000 cycles=0x00018314") && compare.includes("N=4096 bytes=262144") && compare.includes("2b99edebf87d3e0fc6ee0fede386a3f3f03c71e881b7e8c3255cd0818a15f3ad") && compare.includes("cmp=MATCH"));
  ok("Mode A prefixes 64/256/1024 match", ["N=64 bytes=4096", "N=256 bytes=16384", "N=1024 bytes=65536"].every((m) => compare.includes(m)) && compare.match(/cmp=MATCH/g)?.length === 4);
  const stress = read(`${EV}/rf2/raw/shared/modeb-stress-1028Z.log`, root);
  ok("Mode B stress log markers", stress.includes("read=0x000001e0 written=0x000001e0 cycles=0x000024ca err=0x00000000") && stress.includes("input=0x0000003c") && stress.includes("risk=0x00000030") && stress.includes("accepted=0x0000002a") && stress.includes("rejected=0x00000006") && stress.includes("decisions_rej=0x00000006") && stress.includes("pkts_comp=0x0000003c") && stress.includes("PHYSICAL_STRESS_MATCH") && stress.includes("a04ca8472e77af24cd7220e6fe41af89cc9af6ba1805f0671036d85dfd663cee"));
  const dma = read(`${EV}/rf2/raw/board/dma-size-test-1018Z.log`, root);
  for (const line of [
    "beats=8 done=1 polls=0 status=0x00000002 read=0x00000008 written=0x00000008 cycles=0x0000003e errcnt=0x00000000",
    "beats=128 done=1 polls=0 status=0x00000002 read=0x00000080 written=0x00000080 cycles=0x000001f1 errcnt=0x00000000",
    "beats=4096 done=1 polls=0 status=0x00000002 read=0x00001000 written=0x00001000 cycles=0x00009097 errcnt=0x00000000",
    "beats=32768 done=1 polls=0 status=0x00000002 read=0x00008000 written=0x00008000 cycles=0x00025113 errcnt=0x00000000",
  ]) ok(`DMA sweep log: ${line.split(" ")[0]}`, dma.includes(line));
  const fwval = read(`${EV}/rf2/raw/risk/fwval-50k-run-1030Z.log`, root);
  ok("validation firmware did not complete", fwval.includes("FWVAL_DONE=0") && fwval.includes("done=0x"));
  const crash = read(`${EV}/rf2/raw/board/post-crash-observations-1035Z.md`, root);
  ok("post-wedge observations markers", crash.includes("L2_CTRL=0x1") && crash.includes("JTAG-DP STICKY ERROR") && crash.includes("timeout waiting for DSCR bit change") && crash.includes("manual KEY1/5 V power") && crash.includes("power cycle"));

  // Offline records.
  const offline = results.offline_verification ?? {};
  ok("offline records remain simulation/formal only", offline.simulation_only === true && offline.risk_exact_vectors === "50000/50000" && offline.exposure_exact_vectors === "3000/3000" && offline.core_rtl_suite === "20/20");
  const riskLog = read(`${EV}/opt6/raw/sim/rf2s/risk_fast2_50k.log`, root);
  ok("offline 50k risk vector log PASS", riskLog.includes("DONE n=50000 errors=0"));
  const expLog = read(`${EV}/opt6/raw/sim/rf2s/exposure_fast_3k.log`, root);
  ok("offline 3k exposure vector log PASS", expLog.includes("DONE n=3000 errors=0"));
  const resTxt = read(`${EV}/opt6/raw/sim/rf2s/results.txt`, root);
  ok("offline RTL suite 20/20 PASS", (resTxt.match(/ PASS$/gm) ?? []).length === 20 && !resTxt.includes("FAIL"));
  const simSummary = readJson(`${EV}/opt6/raw/sim/rf2s/RTL-SIM-SUMMARY.json`, root);
  ok("offline sim summary unit vectors + stress", simSummary.unit_vectors?.risk_fast2_50k === "PASS 50000/50000" && simSummary.unit_vectors?.exposure_fast_3k === "PASS 3000/3000" && simSummary.stress_mode_b_accept?.events === 60 && simSummary.stress_mode_b_accept?.accepted === 42 && simSummary.stress_mode_b_accept?.rejected === 6);
  ok("offline acceptance stress log", read(`${EV}/opt6/raw/sim/rf2s/modeb_accept_stress.log`, root).includes("REG ACCEPTED 0000002a"));
  const formalDma = read(`${EV}/opt6/raw/formal/dma.log`, root);
  const formalCore = read(`${EV}/opt6/raw/formal/core.log`, root);
  ok("bounded formal DMA depth 30 PASS marker", formalDma.includes("-t 30") && /DONE \(PASS/.test(formalDma));
  ok("bounded formal core depth 25 PASS marker", formalCore.includes("-t 25") && /DONE \(PASS/.test(formalCore));

  const reportOpt = read(`${EV}/opt/G11-OPT-FINAL-REPORT.md`, root);
  ok("optimization report holds the cited simulation figures", reportOpt.includes("200,910") && reportOpt.includes("72,605") && reportOpt.includes("2.77x") && reportOpt.includes("212,523") && reportOpt.includes("80,978") && reportOpt.includes("2.62x") && reportOpt.includes("196.2") && reportOpt.includes("70.1"));
  const reportOpt6 = read(`${EV}/opt6/RISK-FAST-OPTIMIZATION.md`, root);
  ok("risk-fast report holds 32/33 + shared DSP facts", reportOpt6.includes("32 / 33") && reportOpt6.includes("50,000/50,000") && reportOpt6.includes("3,000/3,000") && reportOpt6.includes("+0.327 ns"));
  const reportRf2 = read(`${EV}/rf2/G11-RF2-FINAL-REPORT.md`, root);
  ok("RF2 report holds PHYSICAL_PARTIAL + unmeasured boundaries", reportRf2.includes("PHYSICAL_PARTIAL") && reportRf2.includes("NOT_MEASURED") && reportRf2.includes("BLOCKED_BY_HARDWARE") && reportRf2.includes("50,000"));

  return { ok: failures.length === 0, failures };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const result = verifyG11Evidence(ROOT);
  if (result.ok) {
    console.log("G11_EVIDENCE_PASS");
  } else {
    console.error(`G11_EVIDENCE_FAIL failures=${result.failures.length}`);
    for (const f of result.failures) console.error(`  - ${f}`);
    process.exitCode = 1;
  }
}
