// Teste la chaine Claude -> serveur MCP -> plugin Revit, sans redemarrer Claude.
// node test_connection.mjs <index.js> [--handshake : serveur seul, sans Revit]
// Codes : 0 ok | 2 Revit n'ecoute pas | 3 autre programme sur le port | 4 commandes inactives | 5 serveur en panne | 6 Revit occupe ou erreur
import net from "node:net";
import { spawn } from "node:child_process";
const [serverJs, flag] = process.argv.slice(2);
const out = (code, msg) => { console.log(msg); try { child?.kill(); } catch {} process.exit(code); };
let child;

// 1. le serveur MCP
child = spawn(process.execPath, ["--dns-result-order=ipv4first", serverJs], { stdio: ["pipe", "pipe", "pipe"] });
let err = "", buf = "";
const wait = new Map();
child.stderr.on("data", (d) => (err += d));
child.on("exit", (c) => out(5, `[!!] Le serveur s'est arrete (code ${c}).\n${err.slice(-1500)}`));
child.stdout.on("data", (d) => {
  buf += d;
  let i;
  while ((i = buf.indexOf("\n")) >= 0) {
    const line = buf.slice(0, i); buf = buf.slice(i + 1);
    try { const m = JSON.parse(line); wait.get(m.id)?.(m); wait.delete(m.id); } catch {}
  }
});
let id = 0;
const rpc = (method, params, ms) => new Promise((res, rej) => {
  const n = ++id;
  wait.set(n, res);
  setTimeout(() => rej(new Error("delai depasse : " + method)), ms);
  child.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: n, method, params }) + "\n");
});

try {
  await rpc("initialize", { protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "revit-connect-test", version: "1" } }, 40000);
  child.stdin.write(JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" }) + "\n");
  const t = await rpc("tools/list", {}, 20000);
  const n = t.result?.tools?.length || 0;
  if (!n) out(5, "[!!] Le serveur demarre mais ne propose aucun outil.");
  console.log(`[OK] Serveur : ${n} outils`);
} catch (e) { out(5, `[!!] Serveur : ${e.message}\n${err.slice(-1500)}`); }
if (flag === "--handshake") out(0, "[OK] Serveur pret");

// 2. le plugin Revit, en direct
const probe = await new Promise((res) => {
  const s = net.connect(8080, "127.0.0.1");
  let data = "", open = false;
  const done = (r) => { s.destroy(); res(r); };
  setTimeout(() => done({ open, data, timeout: true }), 25000);
  s.on("connect", () => { open = true; s.write(JSON.stringify({ jsonrpc: "2.0", method: "get_current_view_info", params: {}, id: "t1" })); });
  s.on("data", (d) => { data += d; try { JSON.parse(data); done({ open, data }); } catch { if (/^HTTP\//.test(data)) done({ open, data }); } });
  s.on("error", () => done({ open, data }));
  s.on("close", () => done({ open, data }));
});
if (!probe.open) out(2, "[!!] Revit n'ecoute pas. Ouvrir un projet dans Revit, puis Complements > Revit MCP Switch (la fenetre doit dire Open Server).");
let r;
try { r = JSON.parse(probe.data); } catch {}
if (!r || r.jsonrpc !== "2.0") {
  if (probe.timeout && !probe.data) out(6, "[!!] Le port repond mais rien ne revient. Fermer toute fenetre ouverte dans Revit ; sinon un autre programme occupe le port 8080 (voir -Action check).");
  out(3, "[!!] Un autre programme occupe le port 8080 (voir -Action check).");
}
if (r.error && /not found/i.test(r.error.message)) out(4, "[!!] Revit repond, mais les commandes ne sont pas actives : -Action mode, puis redemarrer Revit.");
if (r.error) out(6, `[!!] Revit repond avec une erreur : ${r.error.message}\n     Fermer les fenetres ouvertes dans Revit, terminer la commande en cours (Echap), puis reessayer.`);
console.log("[OK] Plugin Revit : repond");

// 3. toute la chaine
try {
  const c = await rpc("tools/call", { name: "get_current_view_info", arguments: {} }, 40000);
  const txt = c.result?.content?.[0]?.text || JSON.stringify(c);
  if (c.error || c.result?.isError || /failed:/.test(txt)) out(6, `[!!] Chaine complete : ${txt}`);
  console.log("[OK] Chaine complete. Vue active :\n" + txt.slice(0, 800));
  out(0, "CONNEXION REUSSIE");
} catch (e) { out(6, `[!!] Chaine complete : ${e.message}`); }
