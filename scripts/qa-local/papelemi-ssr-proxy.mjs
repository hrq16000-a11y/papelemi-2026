// Local SSR QA only. No external target can be selected by an incoming request.
import http from "node:http";
import fs from "node:fs";
import { pipeline } from "node:stream";

const { QA_SOCKET, QA_LEDGER, QA_UPSTREAM, QA_LOCAL_SERVICE_KEY, QA_LOCAL_ANON_KEY, QA_MODE, QA_BRIDGE_PORT } = process.env;
function invariant(ok, message) { if (!ok) throw new Error(message); }
invariant(QA_SOCKET?.startsWith("/tmp/papelemi-start-qa."), "invalid QA socket location");
const socketPath = QA_SOCKET;
const fail = (res, status = 403) => { res.writeHead(status, { "content-type": "application/json" }); res.end('{"error":"local QA gate rejected request"}'); };
const header = (req, key) => typeof req.headers[key] === "string" ? req.headers[key] : undefined;

if (QA_MODE === "host") {
  const origin = new URL(QA_UPSTREAM);
  invariant(origin.protocol === "http:" && origin.hostname === "127.0.0.1" && origin.port === "54321" && origin.pathname === "/" && !origin.search && !origin.hash && !origin.username && !origin.password, "upstream must be the known local Supabase port");
  invariant(QA_LEDGER?.startsWith("/tmp/papelemi-start-qa."), "invalid ledger path");
  invariant(QA_LOCAL_SERVICE_KEY && QA_LOCAL_ANON_KEY && QA_LOCAL_SERVICE_KEY !== QA_LOCAL_ANON_KEY, "missing local role keys");
  invariant(!fs.existsSync(socketPath), "refuse to replace existing socket");
  const log = (record) => fs.appendFileSync(QA_LEDGER, JSON.stringify(record) + "\n", { mode: 0o600 });
  const allow = new Set(["/rest/v1/categories", "/rest/v1/products", "/rest/v1/curated_phrases"]);
  const queryKeys = new Set(["select", "is_draft", "is_indexed", "is_active", "slug", "id", "category_id", "order", "store_key", "active", "limit"]);
  const server = http.createServer((req, res) => {
    if (req.url === "/__qa_health" && req.method === "GET") {
      res.writeHead(200, { "content-type": "text/plain" }); res.end("papelemi-qa-host-gate"); return;
    }
    const method = req.method;
    // Never interpret an absolute request-target, encoded path, or path traversal.
    if (!req.url?.startsWith("/") || req.url.startsWith("//") || req.url.includes("\\") || req.url.split("?")[0].includes("%")) {
      log({ kind: "rejected", reason: "request-target" }); return fail(res);
    }
    let url;
    try { url = new URL(req.url, origin); } catch { log({ kind: "rejected", reason: "invalid-url" }); return fail(res); }
    const schema = header(req, "accept-profile");
    const isPhrases = url.pathname === "/rest/v1/curated_phrases";
    const key = header(req, "apikey");
    const authorized = isPhrases ? key === QA_LOCAL_ANON_KEY && (!schema || schema === "public") :
      key === QA_LOCAL_SERVICE_KEY && schema === "papelemi_engine";
    if (method !== "GET" || url.origin !== origin.origin || url.pathname !== req.url.split("?")[0] || !allow.has(url.pathname) ||
        !authorized || [...url.searchParams.keys()].some(k => !queryKeys.has(k)) ||
        req.headers["transfer-encoding"] || (req.headers["content-length"] && req.headers["content-length"] !== "0")) {
      log({ kind: "rejected", reason: "method-path-profile-key-or-query" }); return fail(res);
    }
    // Only locally generated keys accepted. Reject arbitrary Authorization instead of forwarding it.
    const auth = header(req, "authorization");
    if (auth && auth !== "Bearer " + key) { log({ kind: "rejected", reason: "authorization" }); return fail(res); }
    const headers = { apikey: key };
    for (const name of ["authorization", "accept", "accept-profile", "content-type", "range", "range-unit", "prefer"]) {
      const value = header(req, name);
      if (value) headers[name] = value;
    }
    const upstream = http.request({ hostname: "127.0.0.1", port: 54321, method: "GET", path: url.pathname + url.search, headers, timeout: 10000 }, response => {
      const status = response.statusCode ?? 502;
      log({ kind: "forward", path: url.pathname, schema: schema ?? "public", status });
      // No redirects, no cookies, no external Location.
      if (status >= 300 && status < 400) { response.resume(); log({ kind: "rejected", reason: "upstream-redirect" }); return fail(res, 502); }
      const allowedHeaders = {};
      for (const name of ["content-type", "content-range", "range-unit", "cache-control", "content-encoding"]) {
        if (response.headers[name]) allowedHeaders[name] = response.headers[name];
      }
      res.writeHead(status, allowedHeaders);
      pipeline(response, res, () => {});
    });
    upstream.on("timeout", () => upstream.destroy());
    upstream.on("error", () => { log({ kind: "upstream-error" }); if (!res.headersSent) fail(res, 502); else res.destroy(); });
    upstream.end();
  });
  server.listen(socketPath, () => fs.chmodSync(socketPath, 0o600));
} else if (QA_MODE === "bridge") {
  invariant(QA_BRIDGE_PORT === "54321", "bridge port must be fixed");
  const server = http.createServer((req, res) => {
    if (!req.url?.startsWith("/") || req.url.startsWith("//")) return fail(res);
    const bridge = http.request({ socketPath, method: req.method, path: req.url, headers: req.headers, timeout: 12000 }, response => {
      res.writeHead(response.statusCode ?? 502, response.headers);
      pipeline(response, res, () => {});
    });
    bridge.on("timeout", () => bridge.destroy());
    bridge.on("error", () => { if (!res.headersSent) fail(res, 502); else res.destroy(); });
    pipeline(req, bridge, () => {});
  });
  server.listen(54321, "127.0.0.1");
} else throw new Error("unsupported QA mode");
