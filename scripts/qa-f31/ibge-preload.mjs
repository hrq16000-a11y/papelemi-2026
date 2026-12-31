// QA-only preload; never imported by application code.
import assert from "node:assert/strict";
import fs from "node:fs";
assert.equal(process.env.PAPELEMI_SYNTHETIC_F31, "1");
assert.equal(process.env.SUPABASE_URL, "http://127.0.0.1:54321");
assert.equal(process.env.SUPABASE_SERVICE_ROLE_KEY, "qa-transport-only-service-not-a-credential");
const nativeFetch = globalThis.fetch;
globalThis.fetch = async (input, init) => {
  const url = new URL(input instanceof Request ? input.url : String(input));
  const method = (init?.method ?? (input instanceof Request ? input.method : "GET")).toUpperCase();
  if (method === "GET" && url.origin === "https://servicodados.ibge.gov.br" &&
      ["/api/v1/localidades/estados/PR/municipios", "/api/v1/localidades/municipios"].includes(url.pathname) &&
      url.search === "?orderBy=nome" && !url.hash) {
    fs.appendFileSync(process.env.QA_LEDGER, JSON.stringify({kind:"ibge-fixture"})+"\n", {mode:0o600});
    return new Response(JSON.stringify([{ id:4106902, nome:"Curitiba", UF:{sigla:"PR"} }]), { status:200, headers:{"content-type":"application/json"} });
  }
  // Even if a tool/handler attempts an external request, fail closed; never redirect or forward it.
  if (url.protocol !== "http:" || url.hostname !== "127.0.0.1" || !["54321","4173"].includes(url.port) || url.username || url.password) {
    fs.appendFileSync(process.env.QA_LEDGER, JSON.stringify({kind:"nonlocal-fetch-rejected"})+"\n", {mode:0o600});
    throw new Error("F31_QA_NONLOCAL_FETCH_REJECTED");
  }
  return nativeFetch(input, { ...init, redirect:"error" });
};
