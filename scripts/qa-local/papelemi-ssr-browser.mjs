// Actual Start HTTP response + fresh browser. Explicitly separate synthetic transport from local PostgREST.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { chromium } from "@playwright/test";

const BASE = "http://127.0.0.1:4173";
const { QA_LEDGER, QA_LOCAL_SERVICE_KEY, QA_REPO, QA_RESULT, PLAYWRIGHT_BROWSERS_PATH } = process.env;
const synthetic = process.env.PAPELEMI_SYNTHETIC_TRANSPORT_PROOF === "1";
const postgrest = process.env.PAPELEMI_LOCAL_POSTGREST_PROOF === "1";
assert.notEqual(synthetic, postgrest, "choose exactly one proof mode");
assert.ok(QA_LEDGER && QA_LOCAL_SERVICE_KEY && QA_REPO && QA_RESULT);
const fixed = ["/", "/loja", "/sobre", "/contato", "/kits", "/presentes", "/personalizados", "/politica-de-privacidade", "/termos-de-uso"];
const categories = ["cadernetas", "planners-blocos", "mimos-lembrancas", "brindes-personalizados"];
const products = ["caderneta-saude-ursinho-clean", "caderneta-saude-astronauta-luxo", "caderneta-saude-raio-de-sol", "planner-devocional-masculino", "bloco-anotacoes-dia-dos-pais-capa-dura", "bloco-notas-9x11-mimo-dia-dos-pais", "marca-pagina-magnetico-dia-dos-professores", "caixa-porta-chocolate-dia-dos-professores"];
const official = "https://www.papelemi.com.br";
const expected = [...fixed, ...categories.map(x => "/categoria/"+x), ...products.map(x => "/produto/"+x)].map(x => official+x).sort();
const seedImageNames = new Set(["caderneta-ursinho-clean.jpg", "planner-devocional-masculino.jpg", "marca-pagina-magnetico.jpg", "caixa-porta-chocolate.jpg", "caderneta-astronauta-luxo.jpg", "caderneta-raio-de-sol.jpg", "bloco-anotacoes-capa-dura.jpg", "bloco-notas-9x11.jpg"]);

const records = () => fs.existsSync(QA_LEDGER) ? fs.readFileSync(QA_LEDGER, "utf8").split("\n").filter(Boolean).map(line => JSON.parse(line)) : [];
const count = () => records().length;
function assertPair(from, label) {
  const rows = records().slice(from);
  assert.deepEqual(rows.filter(r => r.kind === "forward").map(r => r.path).sort(), ["/rest/v1/categories", "/rest/v1/products"], label+" expected exactly one root catalog pair");
  assert.ok(rows.every(r => r.kind === "forward" && r.schema === "papelemi_engine" && r.status >= 200 && r.status < 300 && (synthetic ? r.source === "synthetic-transport" : !r.source)), label+" rejected or wrong proof transport request");
}
function assertNoNew(from, label) { assert.equal(records().length, from, label+" made an unexpected catalog/API request"); }
function privateSafe(text, label) {
  assert.ok(!text.includes(QA_LOCAL_SERVICE_KEY), label+" leaked local service-role key");
  // No private engine table/credential marker appears in rendered catalog payload.
  for (const marker of ["shipping_audit_logs", "shipping_providers", "payment_events", "service_role_key", "provider_api_secret", "external_ref", "category_id", "QA_PRIVATE_TRANSPORT_ONLY"]) {
    assert.ok(!text.includes(marker), label+" contains unexpected private identifier "+marker);
  }
}
// Only stable diagnostic IDs; no URLs, response bodies, errors or credentials.
const stage = (name) => { if (synthetic) console.log(`PAPELEMI_QA_STAGE=${name}`); };
const report = { mode: synthetic ? "synthetic-transport-not-database" : "local-postgrest", seedRoutes: expected.length, assertions: [] };
stage("direct-ssr");
let from = count();
const response = await fetch(BASE+"/loja", { redirect: "manual" });
assert.equal(response.status, 200);
const html = await response.text();
assert.match(html, synthetic ? /QA TRANSPORT — Caderneta de Saúde/ : /Caderneta de Saúde/);
privateSafe(html, "SSR catalog HTML");
assertPair(from, "direct SSR /loja");
report.assertions.push("actual-start-ssr-single-engine-pair");

stage("sitemap");
from = count();
const sitemap = await fetch(BASE+"/sitemap.xml", { redirect: "manual" });
assert.equal(sitemap.status, 200);
const xml = await sitemap.text();
const actual = [...xml.matchAll(/<loc>([^<]+)<\/loc>/g)].map(m => m[1]).sort();
assert.deepEqual(actual, expected, "versioned seed sitemap (not live official inventory)");
assertPair(from, "sitemap read");
report.assertions.push("seed-sitemap-exact-21");

stage("browser-launch");
const browser = await chromium.launch({ headless: true, env: { PATH: process.env.PATH, HOME: process.env.HOME, PLAYWRIGHT_BROWSERS_PATH } });
stage("browser-context");
const ctx = await browser.newContext({ serviceWorkers: "block", viewport: { width: 1440, height: 900 } });
const unexpected = [];
await ctx.route("**/*", async route => {
  const req = route.request(), url = new URL(req.url());
  if (url.origin === BASE && ["GET", "HEAD"].includes(req.method())) {
    // No browser mutation or form submission is permitted.
    return route.continue();
  }
  // Source seed uses public absolute image URLs. Read identical checked-in asset bytes locally; never request origin.
  if (req.method() === "GET" && ["papelemi.com.br", "www.papelemi.com.br"].includes(url.hostname) && url.protocol === "https:" && !url.search && !url.hash && url.pathname.startsWith("/images/papelemi/")) {
    const name = url.pathname.slice("/images/papelemi/".length);
    if (seedImageNames.has(name)) return route.fulfill({ path: path.join(QA_REPO, "public/images/papelemi", name), contentType: "image/jpeg" });
  }
  unexpected.push({ method: req.method(), kind: req.resourceType(), local: url.hostname === "127.0.0.1" });
  return route.abort("blockedbyclient");
});
const page = await ctx.newPage();
const errors = [];
const scriptChecks = [];
page.on("response", response => {
  if (response.request().resourceType() === "script" && response.url().startsWith(BASE+"/")) {
    scriptChecks.push(response.body().then(bytes => { if (bytes.includes(Buffer.from(QA_LOCAL_SERVICE_KEY))) errors.push("service-key-in-script"); }).catch(() => errors.push("script-body-unavailable")));
  }
});
page.on("pageerror", () => errors.push("pageerror"));
page.on("console", msg => { if (msg.type() === "error") errors.push("console-error"); });
try {
  stage("hydration-navigate");
  from = count();
  const direct = await page.goto(BASE+"/loja", { waitUntil: "domcontentloaded", timeout: 30000 });
  assert.equal(direct.status(), 200);
  // Engine Header exposes "Carregando carrinho" on SSR. Only the CartProvider
  // effect may transition a fresh, empty browser to "Carrinho, 0 itens".
  // Require that observable React readiness before the single real click.
  stage("hydration-ready");
  await page.getByRole("link", { name: "Carrinho, 0 itens", exact: true }).waitFor({ state: "visible", timeout: 30000 });
  stage("hydration-click");
  await page.getByRole("button", { name: "Abrir busca", exact: true }).click({ timeout: 15000 });
  stage("hydration-expanded");
  await page.locator('button[aria-label="Abrir busca"][aria-expanded="true"]').waitFor({ state: "visible", timeout: 15000 });
  stage("hydration-textbox");
  await page.getByRole("textbox", { name: "Buscar produtos", exact: true }).waitFor({ state: "visible", timeout: 15000 });
  // A real click on a React state-driven control proves hydration, not just HTML availability.
  await page.waitForTimeout(1000);
  stage("hydration-assertions");
  const hydratedHtml = await page.content();
  if (synthetic) assert.match(hydratedHtml, /QA TRANSPORT — Caderneta de Saúde/);
  privateSafe(hydratedHtml, "hydrated catalog");
  assertPair(from, "fresh browser SSR+hydration");
  report.assertions.push("fresh-browser-hydration-no-second-catalog");

  stage("client-navigation");
  from = count();
  await page.getByRole("link", { name: "PapeLemi — início", exact: true }).first().click();
  await page.waitForURL(BASE+"/");
  await page.waitForTimeout(1000);
  assertPair(from, "public client navigation");
  report.assertions.push("navigation-revalidates-once");

  stage("admin-ssr");
  from = count();
  if (synthetic) {
    // Transport stub deliberately does not simulate auth. Verify actual admin entry SSR, not login.
    const admin = await fetch(BASE+"/admin/login", { redirect: "manual" });
    assert.equal(admin.status, 200);
    assert.match(await admin.text(), /Painel administrativo/);
    assertNoNew(from, "admin SSR (synthetic transport; no login)");
  } else {
    const admin = await page.goto(BASE+"/admin/login", { waitUntil: "domcontentloaded" });
    assert.equal(admin.status(), 200);
    await page.getByText("Painel administrativo", { exact: false }).first().waitFor({ state: "visible", timeout: 15000 });
    assertNoNew(from, "admin SSR/hydration");
  }
  report.assertions.push(synthetic ? "admin-ssr-no-catalog-no-auth-simulated" : "admin-no-catalog-request");

  stage("unknown-404");
  const afterAdmin = count();
  const missing = await fetch(BASE+"/qa-nao-existe", { redirect: "manual" });
  assert.equal(missing.status, 404);
  privateSafe(await missing.text(), "unknown SSR");
  assertNoNew(afterAdmin, "unknown SSR");
  report.assertions.push("unknown-404-no-catalog");

  // Use HTTP rather than clicking every product: this checks the real Start server route contract
  // while avoiding checkout, tracking, payment, login, and mutations entirely.
  stage("detail-routes");
  for (const target of [...categories.map(x => "/categoria/"+x), ...products.map(x => "/produto/"+x)]) {
    const res = await fetch(BASE+target, { redirect: "manual" });
    assert.equal(res.status, 200, target);
    const body = await res.text();
    assert.ok(body.includes(official+target), target+" missing canonical URL");
    assert.ok(body.includes("application/ld+json"), target+" missing JSON-LD");
    privateSafe(body, target);
  }
  stage("fixed-routes");
  for (const target of fixed) {
    const res = await fetch(BASE+target, { redirect: "manual" });
    assert.equal(res.status, 200, target);
    privateSafe(await res.text(), target);
  }
  stage("missing-details");
  assert.equal((await fetch(BASE+"/produto/qa-inexistente", { redirect: "manual" })).status, 404);
  assert.equal((await fetch(BASE+"/categoria/qa-inexistente", { redirect: "manual" })).status, 404);
  report.assertions.push("all-21-local-seed-routes-and-missing-detail-404");
  stage("browser-privacy");
  await Promise.all(scriptChecks);
  assert.deepEqual(unexpected, [], "unexpected browser requests blocked (no external fallback)");
  assert.deepEqual(errors, [], "browser console/page errors (details withheld)");
  assert.ok(records().every(r => r.kind === "forward"), "local proxy rejected or failed a request");
  report.assertions.push("no-proxy-rejections-browser-external-or-service-key-leaks");
  stage("write-report");
  fs.writeFileSync(QA_RESULT, JSON.stringify(report, null, 2)+"\n", { mode: 0o600 });
  console.log(synthetic ? "PAPELEMI_SYNTHETIC_TRANSPORT_SSR_QA_PASS_NOT_DATABASE" : "PAPELEMI_LOCAL_POSTGREST_SSR_QA_PASS", report.assertions.length);
} finally { await ctx.close(); await browser.close(); }
