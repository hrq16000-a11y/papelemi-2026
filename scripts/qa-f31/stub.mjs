// Deterministic synthetic transport ONLY. No DB, no Docker, no upstream network.
import http from "node:http";
import fs from "node:fs";
import assert from "node:assert/strict";
import { categories, products } from "../../src/data/catalog.ts";

const marker = "QA TRANSPORT — ";
assert.equal(process.env.PAPELEMI_SYNTHETIC_TRANSPORT, "1");
assert.equal(process.env.PAPELEMI_SYNTHETIC_F31, "1");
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

const targetSlug = "caderneta-saude-ursinho-clean";
const target = productRows.find(p => p.slug === targetSlug);
assert.ok(target);
target.price=30; target.original_price=null;
const fixtureShip = { singleton:true, is_enabled:false, origin_zip_code:"80000000", default_box_weight_kg:0.15, shipping_markup_percentage:0, handling_fee:0, free_shipping_enabled:false, pickup_enabled:false };
const paths = new Map([
  ["/rest/v1/categories", catRows], ["/rest/v1/products", productRows],
  ["/rest/v1/shipping_settings", [fixtureShip]], ["/rest/v1/shipping_providers", []], ["/rest/v1/shipping_rules", []],
]);
const filterKeys = new Set(["is_draft","is_indexed","is_active","slug","id","category_id","singleton"]);
const service=process.env.SUPABASE_SERVICE_ROLE_KEY;
const control="fixture-f31-no-credential";
const orders=new Map();
let scenario="preflight", armed=false;
const allowedCases = new Set(["preflight","rpc","shipping"]);
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const hash=/^[a-f0-9]{64}$/;
function json(res,status,body) { res.writeHead(status,{"content-type":"application/json"}); res.end(JSON.stringify(body)); }
function reject(res,why) { log({kind:"rejected",reason:why}); json(res,403,{error:"synthetic checkout gate rejected request"}); }
async function bodyOf(req) {
  if (String(req.headers["content-type"]??"").split(";")[0]!=="application/json") throw new Error("content");
  let size=0,buf=[];for await(const chunk of req){size+=chunk.length;if(size>12000)throw new Error("size");buf.push(chunk);}
  const body=JSON.parse(Buffer.concat(buf).toString("utf8"));
  if (!body||typeof body!=="object"||Array.isArray(body))throw new Error("body");
  return body;
}
const { createHash } = await import("node:crypto");
const digestId = id => createHash("sha256").update(id).digest("hex");
function rpcError(res,code) { json(res,400,{code:"P0001",details:null,hint:null,message:code}); }
async function handle(req,res) {
  if (req.method==="GET"&&req.url==="/__qa_health") {
    res.writeHead(200,{"content-type":"text/plain"});res.end("papelemi-qa-synthetic-transport");return;
  }
  if(req.method==="POST"&&req.url==="/__qa_control"&&req.headers["x-qa-control"]===control){
    const body=await bodyOf(req);
    if(Object.keys(body).length!==1)return reject(res,"control-shape");
    if(allowedCases.has(body.reset)){
      scenario=body.reset;armed=false;target.price=30;fixtureShip.is_enabled=false;orders.clear();log({kind:"control",stage:"reset",scenario});return json(res,200,{ok:true});
    }
    if(body.arm===true&&!armed){
      armed=true;if(scenario==="preflight")target.price=35;
      if(scenario==="shipping")fixtureShip.is_enabled=true;
      log({kind:"control",stage:"armed",scenario});return json(res,200,{ok:true});
    }
    return reject(res,"control-case");
  }
  if(req.headers.apikey!==service||(req.headers.authorization&&req.headers.authorization!=="Bearer "+service))return reject(res,"credential");
  if(req.method==="POST"&&req.headers["content-profile"]==="papelemi_engine"&&
      ["/rest/v1/rpc/consume_shipping_quote_rate_limit","/rest/v1/rpc/create_order_with_items"].includes(req.url)){
    if(req.headers.authorization!=="Bearer "+service)return reject(res,"post-auth");
    const body=await bodyOf(req);
    if(req.url.endsWith("consume_shipping_quote_rate_limit")){
      if(Object.keys(body).sort().join(",")!=="_ip_hash,_limit,_window_start"||!hash.test(body._ip_hash)||body._limit!==20||typeof body._window_start!=="string"||
        !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:00\.000Z$/.test(body._window_start))return reject(res,"rate-limit-shape");
      log({kind:"rate-limit-fixture",scenario});return json(res,200,1);
    }
    // The only simulated create-order RPC accepts literal fictional QA identity and item, no general writes.
    const order=body._order, items=body._items, item=items?.[0];
    if(Object.keys(body).sort().join(",")!=="_items,_order"||!order||!Array.isArray(items)||items.length!==1||
      order.customer_name!=="Fixture QA"||order.customer_email!=="qa@example.invalid"||order.customer_phone!=="41000000000"||
      order.address_cep!=="80000000"||order.address_city!=="Curitiba"||order.address_state!=="PR"||order.address_street!=="Rua QA"||order.address_number!=="1"||
      order.address_neighborhood!=="Bairro QA"||order.address_complement!==""||order.accepted_privacy!==true||order.source!=="storefront"||
      order.payment_method!==null||order.customer_notes!==""||order.coupon_code!==null||
      !uuid.test(order.request_id)||!hash.test(order.request_hash)||item.product_slug!==targetSlug||item.quantity!==2||
      ![30,35].includes(item.unit_price)||order.expected_subtotal!==item.unit_price*2||order.expected_total!==order.expected_subtotal||
      order.expected_shipping!==0||order.expected_discount!==0||!armed)return reject(res,"order-shape");
    const id=digestId(order.request_id);
    if(scenario==="rpc"&&target.price===30){target.price=35;log({kind:"order-fixture",outcome:"price-rejected",id,scenario});return rpcError(res,"PRICE_CHANGED");}
    if(item.unit_price!==target.price)return reject(res,"stale-order-reached-rpc");
    const prior=orders.get(id);
    if(prior&&prior.hash!==order.request_hash){log({kind:"order-fixture",outcome:"conflict",id,scenario});return rpcError(res,"ORDER_REQUEST_CONFLICT");}
    // In-memory synthetic response only; no disk database, external request or real order.
    if(!prior)orders.set(id,{hash:order.request_hash,total:order.expected_total});
    log({kind:"order-fixture",outcome:prior?"idempotent":"synthetic-confirmed",id,scenario});
    return json(res,200,{id:"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",total:order.expected_total});
  }
  if(req.method!=="GET"||!req.url?.startsWith("/")||req.url.startsWith("//")||req.headers["accept-profile"]!=="papelemi_engine"||
    req.headers["transfer-encoding"]||(req.headers["content-length"]&&req.headers["content-length"]!=="0"))return reject(res,"method-profile");
  let url;try{url=new URL(req.url,"http://127.0.0.1:54321");}catch{return reject(res,"url");}
  const rawPath=req.url.split("?")[0];
  if(url.origin!=="http://127.0.0.1:54321"||url.pathname!==rawPath||!paths.has(rawPath))return reject(res,"path");
  let rows=[...paths.get(rawPath)],select="*";
  for(const [key,value] of url.searchParams){
    if(key==="select"){if(value!=="*"&&!/^[a-z_]+(?:,[a-z_]+)*$/.test(value))return reject(res,"select");select=value;}
    else if(key==="order"){
      const sorts=value.split(",");if(sorts.some(v=>!/^(position|name|priority)\.(asc|desc)$/.test(v)))return reject(res,"order");
      rows.sort((a,b)=>{for(const sort of sorts){const [field,dir]=sort.split(".");const delta=typeof a[field]==="number"&&typeof b[field]==="number"?a[field]-b[field]:String(a[field]).localeCompare(String(b[field]));if(delta)return dir==="desc"?-delta:delta;}return 0;});
    } else if(filterKeys.has(key)&&value.startsWith("eq.")){const expected=value.slice(3);rows=rows.filter(row=>String(row[key])===expected);}
    else if(["slug","id","category_id"].includes(key)&&/^in\.\([a-z0-9-]+(?:,[a-z0-9-]+)*\)$/.test(value)){
      const wanted=value.slice(4,-1).split(",");if(wanted.some(v=>!rows.some(row=>String(row[key])===v)))return reject(res,"in-unrecognized");rows=rows.filter(row=>wanted.includes(String(row[key])));
    } else if(key==="limit"&&/^[0-9]{1,3}$/.test(value)){rows=rows.slice(0,Number(value));}
    else return reject(res,"query");
  }
  if(select!=="*"){const fields=select.split(",");if(rows.some(row=>fields.some(key=>!(key in row))))return reject(res,"unknown-field");rows=rows.map(row=>Object.fromEntries(fields.map(key=>[key,row[key]])));}
  const objectMode=String(req.headers.accept??"").includes("application/vnd.pgrst.object+json");
  const status=objectMode&&rows.length!==1?406:200;
  const body=status===406?{code:"PGRST116",details:"fixture row count",hint:null,message:"JSON object requested, multiple (or no) rows returned"}:objectMode?rows[0]:rows;
  log({kind:"read-fixture",path:rawPath,status,scenario});json(res,status,body);
}
const server=http.createServer((req,res)=>{void handle(req,res).catch(()=>{if(!res.headersSent)reject(res,"invalid-request");else res.destroy();});});
server.listen(54321,"127.0.0.1");
