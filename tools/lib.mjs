// Shared utilities for the standalone TradingCore release tools (pure Node ESM).
import { createHash } from "node:crypto";
import {
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  renameSync,
  statSync,
  writeFileSync,
} from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const TOOLS_DIR = path.dirname(fileURLToPath(import.meta.url));
export const TRADINGCORE_ROOT = path.resolve(TOOLS_DIR, "..");
export const DEFAULT_REPO_ROOT = path.resolve(TRADINGCORE_ROOT, "..");

export function relPosix(fromRoot, absPath) {
  return path.relative(fromRoot, absPath).split(path.sep).join("/");
}

export function toPosix(p) {
  return p.split(path.sep).join("/");
}

export function sha256Buffer(buf) {
  return createHash("sha256").update(buf).digest("hex");
}

export function sha256File(absPath) {
  return sha256Buffer(readFileSync(absPath));
}

export function readJsonSafe(absPath) {
  try {
    return JSON.parse(readFileSync(absPath, "utf8"));
  } catch {
    return null;
  }
}

export function readTextSafe(absPath) {
  try {
    return readFileSync(absPath, "utf8");
  } catch {
    return null;
  }
}

export function writeTextAtomic(absPath, content) {
  mkdirSync(path.dirname(absPath), { recursive: true });
  const tmp = `${absPath}.tmp-${process.pid}`;
  writeFileSync(tmp, content, "utf8");
  renameSync(tmp, absPath);
}

export function writeJsonAtomic(absPath, value) {
  writeTextAtomic(absPath, `${JSON.stringify(value, null, 2)}\n`);
}

export function walkFiles(absDir, options = {}) {
  const out = [];
  if (!existsSync(absDir)) return out;
  const skipDirs = new Set(options.skipDirs ?? ["node_modules", ".git", "build", "__pycache__"]);
  const visit = (dir) => {
    let entries;
    try {
      entries = readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    entries.sort((a, b) => a.name.localeCompare(b.name));
    for (const entry of entries) {
      if (entry.isDirectory()) {
        if (skipDirs.has(entry.name)) continue;
        visit(path.join(dir, entry.name));
      } else if (entry.isFile()) {
        out.push(path.join(dir, entry.name));
      }
    }
  };
  visit(absDir);
  return out;
}

export function fileSize(absPath) {
  return statSync(absPath).size;
}

export function isTextFile(absPath) {
  return (
    /\.(?:md|json|jsonl|txt|log|ts|mjs|js|py|sv|v|ys|sh|toml|yml|yaml|hex|csv)$/i.test(absPath) ||
    path.basename(absPath).toUpperCase().startsWith("LICENSE") ||
    path.basename(absPath).toUpperCase().startsWith("NOTICE")
  );
}

export function isoNow() {
  return new Date().toISOString();
}

export function parseArgs(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i += 1) {
    const item = argv[i];
    if (!item.startsWith("--")) continue;
    const key = item.slice(2);
    const next = argv[i + 1];
    if (next !== undefined && !next.startsWith("--")) {
      args[key] = next;
      i += 1;
    } else {
      args[key] = true;
    }
  }
  return args;
}
