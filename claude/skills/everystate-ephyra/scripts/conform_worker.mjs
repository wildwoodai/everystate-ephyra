#!/usr/bin/env node
/**
 * Persistent high-throughput Bun/Node WASM `everystate conform` worker.
 *
 * Why this exists:
 *   The native Rust `everystate` crate is one-check-per-process, while spawning the
 *   `everystate` CLI on every Ephyra iteration adds ~5-20 ms of process-spawn overhead.
 *   The npm `everystate` package instantiates a fresh isolated WASM instance per `conform()`
 *   call (~2 ms in Bun, ~10 ms in Node, constant ~71-85 MB RSS, zero cross-call leakage).
 *
 * Prerequisites:
 *   Install the JS package where this worker can resolve it:
 *     npm i -D everystate   (or `bun add -d everystate` / `NODE_PATH=$(npm root -g)`)
 *
 * Usage:
 *   bun run conform_worker.mjs <Spec.tla> <Spec.cfg> <RootModuleName> [ExtraModule.tla ...]
 *   node conform_worker.mjs <Spec.tla> <Spec.cfg> <RootModuleName> [ExtraModule.tla ...]
 *
 * Protocol (stdin -> stdout JSONL, one request per line, one response per line):
 *   Request:  {"trace": [{"state": ...}, {"action": "...", "state": ...}], "hidden": 0, "stutter": false, "noconstraints": false, "limit": 100000}
 *   Response: {"status": "conforms"|"mismatch"|"invariant"|"property"|"limit"|"trace-error"|"error", ...}
 */

import { readFileSync } from 'node:fs';
import { basename, extname } from 'node:path';
import { createInterface } from 'node:readline';

const args = process.argv.slice(2);
if (args.length < 3 || args.includes('--help') || args.includes('-h')) {
  process.stderr.write(
    'Usage: node|bun conform_worker.mjs <Spec.tla> <Spec.cfg> <RootModuleName> [ExtraModule.tla ...]\n'
  );
  process.exit(args.includes('--help') || args.includes('-h') ? 0 : 2);
}

const [specPath, cfgPath, rootName, ...extraModulePaths] = args;

let conformFn;
try {
  const mod = await import('everystate');
  conformFn = mod.conform;
  if (typeof conformFn !== 'function') {
    throw new Error('Imported `everystate` module does not export `conform`');
  }
} catch (err) {
  process.stderr.write(
    `Failed to import npm package 'everystate': ${err?.message || err}\n` +
      'Install with `npm i -D everystate` or `bun add -d everystate` (or set NODE_PATH).\n'
  );
  process.exit(1);
}

const modules = {
  [rootName]: readFileSync(specPath, 'utf8'),
};
for (const modPath of extraModulePaths) {
  const modName = basename(modPath, extname(modPath));
  modules[modName] = readFileSync(modPath, 'utf8');
}
const config = readFileSync(cfgPath, 'utf8');

const rl = createInterface({ input: process.stdin, crlfDelay: Infinity });
for await (const line of rl) {
  const trimmed = line.trim();
  if (!trimmed) continue;
  try {
    const req = JSON.parse(trimmed);
    const res = conformFn({
      root: req.root ?? rootName,
      modules,
      config,
      trace: req.trace,
      hidden: req.hidden ?? 0,
      stutter: req.stutter ?? false,
      behavior: req.behavior ?? false,
      noconstraints: req.noconstraints ?? false,
      limit: req.limit ?? 100_000,
    });
    process.stdout.write(JSON.stringify(res) + '\n');
  } catch (err) {
    process.stdout.write(
      JSON.stringify({ status: 'error', message: String(err?.message || err) }) + '\n'
    );
  }
}
