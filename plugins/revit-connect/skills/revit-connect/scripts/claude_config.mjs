// Declare (ou retire) le serveur MCP "revit" dans la configuration de Claude, sans toucher au reste.
// node claude_config.mjs add|remove|status <node.exe> <index.js> [--desktop] [--remove-old]
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const [verb, nodeExe, serverJs, ...flags] = process.argv.slice(2);
const NAME = "revit";
const OLD = ["mcp-server-for-revit", "mcp-servers-for-revit", "revit-mcp"];
// ipv4first : le plugin Revit n'ecoute qu'en IPv4, alors que "localhost" peut donner ::1
const entry = { command: nodeExe, args: ["--dns-result-order=ipv4first", serverJs], env: {} };

const codeCfg = path.join(process.env.CLAUDE_CONFIG_DIR || os.homedir(), ".claude.json");
const targets = [{ label: "Claude Code", file: codeCfg, entry: { type: "stdio", ...entry } }];
if (flags.includes("--desktop") || verb !== "add") {
  const dirs = [path.join(process.env.APPDATA || "", "Claude")];
  const pk = path.join(process.env.LOCALAPPDATA || "", "Packages"); // version Microsoft Store
  if (fs.existsSync(pk)) for (const d of fs.readdirSync(pk)) if (/^Claude_/i.test(d)) dirs.push(path.join(pk, d, "LocalCache", "Roaming", "Claude"));
  const found = dirs.filter((d) => fs.existsSync(d));
  if (!found.length && verb === "add") console.log("Application Claude introuvable : reglage du chat ignore.");
  for (const d of found) targets.push({ label: "Application Claude (chat)", file: path.join(d, "claude_desktop_config.json"), entry });
}

function load(file) {
  if (!fs.existsSync(file)) return {};
  const txt = fs.readFileSync(file, "utf8").replace(/^﻿/, "");
  if (!txt.trim()) return {};
  try { return JSON.parse(txt); }
  catch (e) { console.error(`ARRET : ${file} est illisible (${e.message}). Rien n'a ete modifie.`); process.exit(1); }
}
function save(file, data) {
  if (fs.existsSync(file)) {
    const bak = file + ".bak-revit";
    if (!fs.existsSync(bak)) { fs.copyFileSync(file, bak); console.log(`Sauvegarde : ${bak}`); }
  }
  const tmp = file + ".tmp-revit";
  fs.writeFileSync(tmp, JSON.stringify(data, null, 2));
  fs.renameSync(tmp, file);
}

let ok = false;
for (const t of targets) {
  const data = load(t.file);
  const s = data.mcpServers || {};
  const old = OLD.filter((n) => s[n]);
  if (verb === "status") {
    const good = s[NAME]?.command === nodeExe && s[NAME]?.args?.includes(serverJs);
    if (good) ok = true;
    if (good) console.log(`[OK] declare a ${t.label}`);
    else if (t.label === "Claude Code") console.log(`[!!] pas declare a ${t.label}`);
    if (old.length) console.log(`[i]  ancienne declaration dans ${t.label} : ${old.join(", ")} (a retirer avec -RemoveOld)`);
    continue;
  }
  const before = JSON.stringify(s);
  if (verb === "add") s[NAME] = t.entry;
  if (verb === "remove") delete s[NAME];
  if (flags.includes("--remove-old")) for (const n of old) delete s[n];
  if (JSON.stringify(s) === before) { if (verb === "add") console.log(`Deja declare a ${t.label}. Rien a changer.`); }
  else { data.mcpServers = s; save(t.file, data); console.log(`${verb === "add" ? "Declare a" : "Retire de"} ${t.label} : ${t.file}`); }
  if (verb === "add" && old.length && !flags.includes("--remove-old")) console.log(`Ancienne declaration aussi presente : ${old.join(", ")} (-RemoveOld pour la retirer)`);
}
if (verb === "status") process.exit(ok ? 0 : 1);
if (verb === "add") console.log("Ouvre une nouvelle conversation Claude pour charger les outils Revit.");
