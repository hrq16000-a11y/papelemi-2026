// Deterministic synthetic transport ONLY. No DB, no Docker, no upstream network.
import http from "node:http";
import fs from "node:fs";
import assert from "node:assert/strict";
import { categories, products } from "../../src/data/catalog.ts";

const marker = "QA TRANSPORT — ";
assert.equal(process.env.PAPELEMI_SYNTHETIC_TRANSPORT, "1");
assert.equal(process.env.SUPABASE_URL, "http://127.0.0.1:54321");
assert.equal(process.env.SUPABASE_SERVICE_ROLE_KEY, "qa-transport-only-service-not-a-credential");
assert.equal(process.env.SUPABASE_PUBLISHABLE_KEY, "qa-transport-only-anon-not-a-credential");
const ledger = process.env.QA_LEDGER;
const root = process.env.QA_ROOT;
assert.ok(root?.startsWith("/") && root.split("/").at(-1)?.startsWith("papelemi-transport-qa.") && ledger === root+"/ledger.jsonl");
const log = record => fs.appendFileSync(ledger, JSON.stringify(record)+"\n", { mode: 0o600 });
const catRows = categories.map((c, i) => ({
  id: "qa-category-"+(i+1), slug: c.slug, name: marker+c.name, description: c.description,
  image_url: c.image, image_ref: c.image, position: i+1, is_indexed: true, is_draft: false,
  external_ref: "QA_PRIVATE_TRANSPORT_ONLY",
}));
const productRows = products.map((p, i) => ({
  id: "qa-product-"+(i+1), slug: p.slug, name: marker+p.name, description: p.description,
  category_id: catRows.find(c => c.slug === p.category)?.id, images: p.images,
  price: p.promoPrice ?? p.price, original_price: p.promoPrice == null ? null : p.price,
  colors: p.colors, sizes: p.sizes, finishes: p.finishes, production_days: Number.parseInt(p.productionDays, 10),
  stock: p.stock ?? 0, is_active: p.published, featured_weight: p.bestSeller ? 100 : 0,
  personalization_enabled: p.personalizable, personalization_options: p.personalization,
  min_quantity: p.minQty ?? 1, weight_kg: p.weightKg ?? 0, length_cm: p.lengthCm ?? null,
  width_cm: p.widthCm ?? null, height_cm: p.heightCm ?? null, requires_shipping: p.requiresShipping ?? true,
  external_ref: "QA_PRIVATE_TRANSPORT_ONLY",
}));
assert.equal(catRows.length, 4);
assert.equal(productRows.length, 8);
assert.ok(productRows.every(p => p.category_id));
const paths = new Map([["/rest/v1/categories", catRows], ["/rest/v1/products", productRows]]);
const filterKeys = new Set(["is_draft", "is_indexed", "is_active", "slug", "id", "category_id"]);
function reject(res, why) {
  log({ kind: "rejected", reason: why });
  res.writeHead(403, { "content-type": "application/json" });
  res.end('{"error":"synthetic transport gate rejected request"}');
}
const service = process.env.SUPABASE_SERVICE_ROLE_KEY;
const server = http.createServer((req, res) => {
  if (req.method === "GET" && req.url === "/__qa_health") {
    res.writeHead(200, { "content-type": "text/plain" }); res.end("papelemi-qa-synthetic-transport"); return;
  }
  if (req.method !== "GET" || !req.url?.startsWith("/") || req.url.startsWith("//") ||
      (req.headers.authorization && req.headers.authorization !== "Bearer "+service) ||
      req.headers.apikey !== service || req.headers["accept-profile"] !== "papelemi_engine" ||
      req.headers["transfer-encoding"] || (req.headers["content-length"] && req.headers["content-length"] !== "0")) return reject(res, "method-profile-credential");
  let url;
  try { url = new URL(req.url, "http://127.0.0.1:54321"); } catch { return reject(res, "url"); }
  const rawPath = req.url.split("?")[0];
  if (url.origin !== "http://127.0.0.1:54321" || url.pathname !== rawPath || !paths.has(rawPath)) return reject(res, "path");
  let rows = [...paths.get(rawPath)];
  let select = "*";
  for (const [key, value] of url.searchParams) {
    if (key === "select") {
      if (value !== "*" && !/^[a-z_]+(?:,[a-z_]+)*$/.test(value)) return reject(res, "select");
      select = value;
    } else if (key === "order") {
      // Only orders used by the public catalog repository; no arbitrary SQL syntax.
      const orders = value.split(",");
      if (orders.some(v => !/^(position|name)\.(asc|desc)$/.test(v))) return reject(res, "order");
      rows.sort((a,b) => {
        for (const order of orders) {
          const [field, direction] = order.split(".");
          const delta = typeof a[field] === "number" && typeof b[field] === "number" ? a[field]-b[field] : String(a[field]).localeCompare(String(b[field]));
          if (delta) return direction === "desc" ? -delta : delta;
        }
        return 0;
      });
    } else if (filterKeys.has(key) && value.startsWith("eq.")) {
      const expected = value.slice(3);
      rows = rows.filter(row => String(row[key]) === expected);
    } else if (key === "limit" && /^[0-9]{1,3}$/.test(value)) {
      rows = rows.slice(0, Number(value));
    } else return reject(res, "query");
  }
  if (select !== "*") {
    const fields = select.split(",");
    if (rows.some(row => fields.some(key => !(key in row)))) return reject(res,"unknown-select-field");
    rows = rows.map(row => Object.fromEntries(fields.map(key => [key,row[key]])));
  }
  // Supabase GET maybeSingle normally accepts array JSON; support singular Accept explicitly.
  const objectMode = String(req.headers.accept ?? "").includes("application/vnd.pgrst.object+json");
  const status = objectMode && rows.length !== 1 ? 406 : 200;
  const body = status === 406 ? { code: "PGRST116", details: "The result contains "+rows.length+" rows", hint: null, message: "JSON object requested, multiple (or no) rows returned" } : objectMode ? rows[0] : rows;
  log({ kind: "forward", path: rawPath, schema: "papelemi_engine", status, source: "synthetic-transport" });
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(body));
});
server.listen(54321, "127.0.0.1");
