#!/usr/bin/env node
// Sets the app's version everywhere it's kept, for a release:
//   node scripts/set-version.mjs 2.0.1
// tauri.conf.json (the version the app reports and the updater compares),
// package.json and package-lock.json, Cargo.toml and Cargo.lock. The release
// workflow refuses a tag that doesn't match all of them.
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const version = process.argv[2];
if (!/^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/.test(version ?? "")) {
  console.error("usage: node scripts/set-version.mjs <major.minor.patch>");
  process.exit(1);
}
const app = join(import.meta.dirname, "..");
const edit = (file, change) => {
  const path = join(app, file);
  const before = readFileSync(path, "utf8");
  const after = change(before);
  if (after === before) throw new Error(`${file}: version not found (or already ${version})`);
  writeFileSync(path, after);
  console.log(`${file}: ${version}`);
};
const json = (file, set) => edit(file, (t) => JSON.stringify(set(JSON.parse(t)), null, 2) + "\n");

json("src-tauri/tauri.conf.json", (c) => ({ ...c, version }));
json("package.json", (c) => ({ ...c, version }));
json("package-lock.json", (c) => {
  c.version = version;
  if (c.packages?.[""]) c.packages[""].version = version;
  return c;
});
edit("src-tauri/Cargo.toml", (t) => t.replace(/^version = "[^"]*"/m, `version = "${version}"`));
edit("src-tauri/Cargo.lock", (t) => t.replace(/(\[\[package\]\]\nname = "sundayloops"\nversion = )"[^"]*"/, `$1"${version}"`));
