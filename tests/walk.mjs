// UI walk through the INSTALLED easyPrax app via tauri-driver (W3C WebDriver on 127.0.0.1:4444), no npm deps.
// First start -> new practice (made-up data, local only, no sync code) -> recovery sheet -> confirm -> practice
// settings -> client -> session -> invoice draft (PDF preview drawn) -> finalise without mail -> System -> Über
// shows the expected version. Screenshots go to OUT.
// Usage: node walk.mjs <path to app binary> <expected version> <screenshot dir>
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const [app, version, out] = process.argv.slice(2);
if (!app || !version || !out) throw new Error("usage: node walk.mjs <app> <version> <outdir>");
mkdirSync(out, { recursive: true });
const WD = process.env.WD_URL ?? "http://127.0.0.1:4444";
const PASS = "ci test nur erfunden 42 passphrase";
const EL = "element-6066-11e4-a52f-4a5dbd8d1ff8";

async function wd(method, path, body) {
  const r = await fetch(WD + path, { method, headers: { "content-type": "application/json" }, body: body === undefined ? undefined : JSON.stringify(body) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || j.value?.error) throw new Error(`${method} ${path}: ${j.value?.error ?? r.status} ${j.value?.message ?? ""}`.slice(0, 600));
  return j.value;
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ---- session (tauri-driver starts the app) ----
let sid;
// WD_CAPS: own capabilities as JSON, "APP" = the app path (e.g. native msedgedriver without tauri-driver)
const capsList = process.env.WD_CAPS ? [JSON.parse(process.env.WD_CAPS.replaceAll('"APP"', JSON.stringify(app)))]
  : [{ browserName: "wry", "tauri:options": { application: app } }, { "tauri:options": { application: app } }];
for (const caps of capsList) {
  try { sid = (await wd("POST", "/session", { capabilities: { alwaysMatch: caps } })).sessionId; break; }
  catch (e) { console.log(`· session with ${JSON.stringify(Object.keys(caps))} failed: ${e.message}`); }
}
if (!sid) throw new Error("no WebDriver session: the app could not be started or driven");
const S = `/session/${sid}`;
const js = (script, ...args) => wd("POST", `${S}/execute/sync`, { script, args });
let n = 0;
const shot = async (name) => {
  try { writeFileSync(join(out, `${String(++n).padStart(2, "0")}-${name}.png`), Buffer.from(await wd("GET", `${S}/screenshot`), "base64")); }
  catch (e) { console.log(`· screenshot ${name} failed: ${e.message}`); }
};
const step = (m) => console.log(`· ${m}`);
async function until(what, script, args = [], ms = 30000) {
  const end = Date.now() + ms;
  let last;
  for (;;) {
    try { const v = await js(script, ...args); if (v) return v; } catch (e) { last = e; }
    if (Date.now() > end) {
      const alert = await js("return [...document.querySelectorAll('[role=alert]')].map(e => e.innerText).join(' | ')").catch(() => "");
      throw new Error(`timeout: ${what}${alert ? ` (alert on page: ${alert})` : ""}${last ? ` (${last.message})` : ""}`);
    }
    await sleep(300);
  }
}
const FIND_BUTTON = `
  const [name, exact, scope] = arguments;
  const norm = (s) => s.replace(/\\s+/g, " ").trim();
  const root = scope ? document.querySelector(scope) : document;
  if (!root) return null;
  return [...root.querySelectorAll("button, a, [role=button]")].find((b) => b.offsetParent !== null && !b.disabled
    && (exact ? norm(b.textContent) === name : norm(b.textContent).includes(name))) ?? null;`;
// Elements never travel through execute/sync (WebKitWebDriver and msedgedriver differ there): a script marks the
// element with data-wd, then the driver finds it by CSS.
let marks = 0;
async function find(what, finder, args = [], ms = 30000) {
  const id = `m${++marks}`;
  await until(what, `const el = (function () { ${finder} }).apply(null, arguments[1]); if (!el) return false; el.setAttribute("data-wd", arguments[0]); return true;`, [id, args], ms);
  const ref = await wd("POST", `${S}/element`, { using: "css selector", value: `[data-wd="${id}"]` });
  const el = ref?.[EL] ?? ref?.ELEMENT ?? Object.values(ref ?? {})[0];
  if (!el) throw new Error(`driver gave no element reference for ${what}: ${JSON.stringify(ref)}`);
  return el;
}
const byCss = (css) => `return document.querySelector(${JSON.stringify(css)})`;
async function clickEl(id, css) {
  try { await wd("POST", `${S}/element/${id}/click`, {}); }
  catch { await js(`document.querySelector(arguments[0]).click()`, css); }
}
async function click(name, { exact = true, scope = "", ms = 30000 } = {}) {
  const id = await find(`button "${name}"`, FIND_BUTTON, [name, exact, scope], ms);
  await clickEl(id, `[data-wd="m${marks}"]`);
}
async function fill(css, text) {
  const id = await find(`field ${css}`, byCss(css));
  await wd("POST", `${S}/element/${id}/clear`, {}).catch(() => {});
  // WebKitWebDriver's clear fires no input event, so a bound field (money "0,00") came back: empty it via JS too
  await js("const e = document.querySelector(arguments[0]); e.value = ''; e.dispatchEvent(new Event('input', { bubbles: true }));", css);
  await wd("POST", `${S}/element/${id}/value`, { text });
}
const text = (t, ms) => until(`text "${t}"`, "return document.body.innerText.includes(arguments[0])", [t], ms);
const go = (hash) => js("location.hash = arguments[0]", hash);
const PDF_DRAWN = `
  const c = document.querySelector(arguments[0] + " .pdf canvas");
  if (!c || !c.width) return false;
  const d = c.getContext("2d").getImageData(0, 0, c.width, c.height).data;
  let dark = 0;
  for (let i = 0; i < d.length; i += 28) if (d[i + 3] > 0 && d[i] + d[i + 1] + d[i + 2] < 380) dark++;
  return dark > 200;`;
const ackDialogs = async () => { for (let i = 0; i < 3; i++) { const b = await js(`const b = (function () { ${FIND_BUTTON} }).apply(null, arguments); if (b) b.click(); return !!b;`, "Verstanden", true, ""); if (!b) break; await sleep(500); } };

try {
  await text("Willkommen", 90000);
  await shot("welcome");
  step("app started, welcome page");

  // ---- setup ----
  await click("Neue Praxis einrichten", { exact: false });
  await fill("#su-name", "Testpraxis CI (erfunden)");
  await fill("#su-device", "CI-Runner");
  await fill("#su-pp-1", PASS);
  await fill("#su-pp-2", PASS);
  await click("Weiter");
  await until("14 recovery groups", "return document.querySelectorAll('.keyshow li b').length === 14", [], 120000);
  const groups = await js("return [...document.querySelectorAll('.keyshow li b')].map(b => b.textContent.trim())");
  step("setup begun, recovery key shown");
  await click("Wiederherstellungsblatt drucken");
  await until("recovery sheet PDF drawn", PDF_DRAWN, ["dialog[open]"], 60000);
  await shot("recovery-sheet");
  await click("Schließen", { scope: "dialog[open]" });
  const box = await find("checkbox", "return [...document.querySelectorAll('input[type=checkbox]')].find(b => b.offsetParent !== null) ?? null");
  await clickEl(box, `[data-wd="m${marks}"]`);
  await click("Weiter");
  const labels = await until("confirm fields", "const l = [...document.querySelectorAll('.keygroups label')]; return l.length ? l.map(x => x.textContent.replace(/\\D/g, '')) : null");
  for (let i = 0; i < labels.length; i++) await fill(`.keygroups label:nth-of-type(${i + 1}) input`, groups[Number(labels[i]) - 1]);
  await click("Einrichtung abschließen");
  await until("main navigation", "return !!document.querySelector('nav.main')", [], 120000);
  await sleep(1500);
  await shot("dashboard");
  await ackDialogs();
  step("setup confirmed, app unlocked");

  // ---- practice settings ----
  await go("#/einstellungen/praxis");
  await fill("#p-head", "Testpraxis CI\nMag.a Erika Beispiel\nBeispielweg 1, 1010 Wien");
  await fill("#p-holder", "Erika Beispiel");
  await fill("#p-iban", "AT00 0000 0000 0000 0000");
  await click("Speichern", { scope: "form" });
  await text("Einstellungen gespeichert");
  // the standard fee lives on the clients' settings page since 0.1.3
  await go("#/klienten/einstellungen");
  await fill("#c-fee", "90");
  await click("Speichern", { scope: "form" });
  await text("Einstellungen gespeichert");
  step("practice settings stored");

  // ---- client, session, invoice ----
  await go("#/klienten/neu");
  await fill("#c-first", "Vera");
  await fill("#c-last", "Versuch");
  await js("const s = document.querySelector('#c-gender'); s.value = 'F'; s.dispatchEvent(new Event('change', { bubbles: true }))");
  await fill("#c-email", "vera.versuch@example.at");
  await click("Speichern");
  await until("client page", "return [...document.querySelectorAll('h1, h2')].some(h => h.textContent.includes('Vera Versuch'))");
  await shot("client");
  step("client created");
  await click("Neue Sitzung", { exact: false });
  await fill("textarea", "Erstgespräch (CI-Test, erfunden).");
  await click("Speichern");
  await click("Rechnung erstellen");
  await until("invoice PDF drawn", PDF_DRAWN, [""], 60000);
  await text("Entwurf");
  await shot("invoice-draft");
  step("session and invoice draft, PDF preview drawn");
  await click("Ohne E-Mail abschließen");
  await click("Abschließen");
  await until("finalised invoice", "return [...document.querySelectorAll('h1, h2')].some(h => h.textContent.includes('Abgeschlossen'))", [], 60000);
  const number = (await js("return document.querySelector('h1')?.textContent ?? ''")).replace(/\D/g, "");
  if (!/^\d{7}$/.test(number)) throw new Error(`no invoice number after finalising: "${number}"`);
  await until("final invoice PDF drawn", PDF_DRAWN, [""], 60000);
  await shot("invoice-final");
  step(`invoice ${number} finalised without mail, stored PDF drawn`);

  // ---- version ----
  await go("#/system/ueber");
  await text("Über easyPrax");
  const shown = await js("const dt = [...document.querySelectorAll('dt')].find(d => d.textContent.trim() === 'Version'); return dt?.nextElementSibling?.textContent ?? ''");
  await shot("about");
  if (!shown.trim().startsWith(version)) throw new Error(`System → Über shows "${shown.trim()}", expected ${version}`);
  step(`System → Über: ${shown.trim()}`);
  console.log("WALK OK");
} catch (e) {
  await shot("failure");
  console.error(`WALK FAILED: ${e.message}`);
  process.exitCode = 1;
} finally {
  await wd("DELETE", S).catch(() => {});
}
