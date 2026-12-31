#!/usr/bin/env node
// Scan the public release staging tree for private material/secrets.
import { readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import { DEFAULT_REPO_ROOT, isTextFile, parseArgs, relPosix, TRADINGCORE_ROOT } from "./lib.mjs";

// Patterns are assembled at runtime so this scanner's own source does not
// contain the forbidden literals it looks for in the release tree.
const FORBIDDEN = [
  { id: "gitlab-token", re: new RegExp("glp" + "at-[A-Za-z0-9_-]{8,}") },
  { id: "node-key-name", re: new RegExp("PRYZM" + "_NODE_KEY") },
  { id: "retired-pzk", re: new RegExp("\\b" + "pzk_[A-Za-z0-9]{8,}") },
  { id: "forbidden-phrase", re: new RegExp("yo-" + "momma", "i") },
  { id: "jainone-marker", re: new RegExp("_JAI" + "NONE_") },
  { id: "private-host", re: new RegExp("test\\." + "pryzmat\\.pl", "i") },
  { id: "build-host-home", re: new RegExp("/home/" + "(?:prizm|piotro)\\b") },
  { id: "private-key", re: /-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/ },
  { id: "env-file", re: /^\s*[A-Z0-9_]*(?:SECRET|TOKEN|PASSWORD)[A-Z0-9_]*\s*=\s*\S+/m },
];

export function scanPublicBoundary(dir = TRADINGCORE_ROOT) {
  const violations = [];
  const scanned = { files: 0, bytes: 0 };
  const visit = (current) => {
    for (const entry of readdirSync(current, { withFileTypes: true }).sort((a, b) =>
      a.name.localeCompare(b.name),
    )) {
      if (
        entry.name === ".git" ||
        entry.name === "node_modules" ||
        entry.name === "build" ||
        entry.name === "__pycache__"
      )
        continue;
      const abs = path.join(current, entry.name);
      if (entry.isDirectory()) {
        visit(abs);
        continue;
      }
      if (!entry.isFile()) continue;
      if (path.basename(entry.name) === ".env" || /\.(?:pem|key|p12)$/i.test(entry.name)) {
        violations.push({
          file: relPosix(dir, abs),
          rule: "forbidden-file",
          detail: "private key/env file must not be published",
        });
        continue;
      }
      if (!isTextFile(abs)) continue;
      const text = readFileSync(abs, "utf8");
      scanned.files += 1;
      scanned.bytes += statSync(abs).size;
      for (const rule of FORBIDDEN) {
        if (rule.re.test(text)) {
          violations.push({
            file: relPosix(dir, abs),
            rule: rule.id,
            detail: `matched ${rule.id}`,
          });
        }
      }
    }
  };
  visit(dir);
  return { ok: violations.length === 0, violations, scanned };
}

const args = parseArgs(process.argv.slice(2));
if (import.meta.url === `file://${process.argv[1]}`) {
  const dir = args.dir ? path.resolve(args.dir) : TRADINGCORE_ROOT;
  const result = scanPublicBoundary(dir);
  if (result.ok) {
    process.stdout.write(
      `PUBLIC_BOUNDARY_PASS files=${result.scanned.files} bytes=${result.scanned.bytes}\n`,
    );
  } else {
    process.stdout.write(`PUBLIC_BOUNDARY_FAIL violations=${result.violations.length}\n`);
    for (const v of result.violations) process.stdout.write(`  - ${v.file}: ${v.detail}\n`);
    process.exitCode = 1;
  }
}
void DEFAULT_REPO_ROOT;
