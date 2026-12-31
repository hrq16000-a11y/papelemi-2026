// Real Start SSR + serialized server functions + Chromium UI. Only the isolated fixture answers.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import {createHash} from "node:crypto";
import { chromium, expect } from "@playwright/test";

const BASE="http://127.0.0.1:4173", STUB="http://127.0.0.1:54321";
const {QA_LEDGER,QA_RESULT,QA_REPO,QA_LOCAL_SERVICE_KEY,PLAYWRIGHT_BROWSERS_PATH}=process.env;
assert.equal(process.env.PAPELEMI_SYNTHETIC_F31,"1");
assert.equal(process.env.PAPELEMI_SYNTHETIC_TRANSPORT_PROOF,"1");
assert.equal(process.env.SUPABASE_URL,STUB);
assert.ok(QA_REPO&&QA_LEDGER&&QA_RESULT&&QA_LOCAL_SERVICE_KEY);
const slug="caderneta-saude-ursinho-clean";
const line={id:"qa-f31-line",slug,qty:2,options:{Nome:"Fixture QA"}};
const recordKey="papelemi-order-request-v1";
const stage=name=>console.log("PAPELEMI_QA_STAGE="+name);
const records=()=>fs.existsSync(QA_LEDGER)?fs.readFileSync(QA_LEDGER,"utf8").split("\n").filter(Boolean).map(JSON.parse):[];
const digest=id=>createHash("sha256").update(id).digest("hex");
const seedImageNames=new Set(["caderneta-ursinho-clean.jpg","planner-devocional-masculino.jpg","marca-pagina-magnetico.jpg","caixa-porta-chocolate.jpg","caderneta-astronauta-luxo.jpg","caderneta-raio-de-sol.jpg","bloco-anotacoes-capa-dura.jpg","bloco-notas-9x11.jpg"]);
const assertions=[];
function devServerFn(url,file,exportName){
  try{
    const id=url.pathname.slice("/_serverFn/".length);
    if(!/^[A-Za-z0-9_-]+$/.test(id)||Buffer.from(id,"base64url").toString("base64url")!==id)return false;
    const decoded=JSON.parse(Buffer.from(id,"base64url").toString("utf8"));
    return Object.keys(decoded).sort().join(",")==="export,file"&&decoded.file===file+"?tss-serverfn-split"&&decoded.export===exportName+"_createServerFn_handler";
  }catch{return false;}
}
function exactCityPayload(raw){
  try{
    const parsed=JSON.parse(raw),root=parsed.t, data=root.p.v[0], query=data.p.v[0];
    return root.t===10&&JSON.stringify(root.p.k)==='["data"]'&&root.p.v.length===1&&data.t===10&&JSON.stringify(data.p.k)==='["query"]'&&data.p.v.length===1&&query.t===1&&query.s==="Curiti";
  }catch{return false;}
}
async function control(body){
  const r=await fetch(STUB+"/__qa_control",{method:"POST",headers:{"content-type":"application/json","x-qa-control":"fixture-f31-no-credential"},body:JSON.stringify(body),redirect:"error"});
  assert.equal(r.status,200);assert.deepEqual(await r.json(),{ok:true});
}

stage("browser-launch");
const browser=await chromium.launch({headless:true,env:{PATH:process.env.PATH,HOME:process.env.HOME,PLAYWRIGHT_BROWSERS_PATH}});
try{
  for(const scenario of ["preflight","rpc","shipping"]){
    await control({reset:scenario});
    const from=records().length;
    const ctx=await browser.newContext({serviceWorkers:"block",viewport:{width:390,height:844}});
    const unexpected=[],errors=[],scriptChecks=[],submits=[],quotes=[],municipality=[];
    await ctx.addInitScript(({line,base})=>{if(location.origin===base&&!localStorage.getItem("qa-f31-seeded")){localStorage.setItem("papelemi-cart",JSON.stringify([line]));localStorage.setItem("qa-f31-seeded","1");}}, {line,base:BASE});
    await ctx.route("**/*",async route=>{
      const request=route.request(),url=new URL(request.url()),method=request.method();
      if(url.origin===BASE&&["GET","HEAD"].includes(method))return route.continue();
      if(url.origin===BASE&&method==="POST"&&/^\/_serverFn\/[a-zA-Z0-9_.%$=-]{1,300}$/.test(url.pathname)&&!url.search&&
        request.headers()["x-tsr-serverfn"]==="true"&&(request.headers()["content-type"]??"").startsWith("application/json")){
        const body=request.postData()??"";
        // TanStack's serialized payload includes the actual fixture field names. Only these two
        // checkout call shapes are accepted here; RPC stub independently validates identity/body.
        if(body.length<=1000&&devServerFn(url,"/src/lib/brazilian-municipalities.functions.ts","searchPapeLemiMunicipalityOptions")&&exactCityPayload(body)){
          municipality.push(1);return route.continue();
        }
        if(body.length<=12000&&body.includes(slug)&&body.includes('"items"')){
          if(devServerFn(url,"/src/lib/shop.functions.ts","createOrder")&&body.includes('"requestId"')&&body.includes("qa@example.invalid")&&body.includes('"quoteToken"')){submits.push(1);return route.continue();}
          if(devServerFn(url,"/src/lib/shop.functions.ts","getOrderQuote")&&!body.includes('"requestId"')&&!body.includes('"customer"')){quotes.push(1);return route.continue();}
        }
      }
      if(method==="GET"&&["papelemi.com.br","www.papelemi.com.br"].includes(url.hostname)&&url.protocol==="https:"&&!url.search&&!url.hash&&url.pathname.startsWith("/images/papelemi/")){
        const name=url.pathname.slice("/images/papelemi/".length);
        if(seedImageNames.has(name))return route.fulfill({path:path.join(QA_REPO,"public/images/papelemi",name),contentType:"image/jpeg"});
      }
      unexpected.push({kind: url.origin===BASE && method==="POST" ? (!url.pathname.startsWith("/_serverFn/") ? "local-post-path" : !request.headers()["x-tsr-serverfn"] ? "local-post-header" : !request.postData()?.includes(slug) ? "local-post-fixture-slug" : !request.postData()?.includes('"items"') ? "local-post-payload" : "local-post-other") : url.origin===BASE ? "local-other" : "external-other"});
      return route.abort("blockedbyclient");
    });
    const page=await ctx.newPage();
    page.on("pageerror",()=>errors.push("pageerror"));
    page.on("console",message=>{if(message.type()==="error")errors.push("console-error");});
    page.on("response",response=>{
      if(response.request().resourceType()==="script"&&response.url().startsWith(BASE+"/")){
        scriptChecks.push(response.body().then(bytes=>{if(bytes.includes(Buffer.from(QA_LOCAL_SERVICE_KEY)))errors.push("service-key-leak");}).catch(()=>errors.push("script-body-unavailable")));
      }
    });
    try{
      stage(scenario+"-navigate");
      const res=await page.goto(BASE+"/checkout",{waitUntil:"domcontentloaded",timeout:30000});
      assert.equal(res.status(),200);
      stage(scenario+"-initial-quote");
      const total=page.getByText("Total de referência",{exact:true}).locator("..");
      await expect(total).toContainText(/60,00/,{timeout:30000});
      stage(scenario+"-fields");
      await page.getByRole("textbox",{name:"Nome completo",exact:true}).fill("Fixture QA");
      await page.getByRole("textbox",{name:"E-mail",exact:true}).fill("qa@example.invalid");
      await page.getByRole("textbox",{name:"Telefone com DDD",exact:true}).fill("41000000000");
      await page.getByRole("textbox",{name:"Bairro",exact:true}).fill("Bairro QA");
      await page.getByRole("textbox",{name:"Rua / avenida",exact:true}).fill("Rua QA");
      await page.getByRole("textbox",{name:"Número",exact:true}).fill("1");
      stage(scenario+"-city");
      await page.getByRole("combobox",{name:/Cidade e UF/}).fill("Curiti");
      await page.getByRole("option",{name:"Curitiba/PR",exact:true}).click({timeout:20000});
      assert.equal(municipality.length,1,"one exact synthetic municipality search");
      stage(scenario+"-freight");
      await page.getByRole("textbox",{name:"CEP",exact:true}).fill("80000000");
      await page.getByRole("radio",{name:/Frete a combinar/}).click({timeout:20000});
      stage(scenario+"-ready");
      await page.getByRole("checkbox").check();
      const submit=page.getByRole("button",{name:"Registrar solicitação",exact:true});
      await expect(submit).toBeEnabled({timeout:20000});
      await expect(total).toContainText(/60,00/);
      assert.ok(quotes.length>=2);
      assert.equal(submits.length,0);
      await control({arm:true});
      stage(scenario+"-rejection");
      await submit.click();
      await expect(page.getByText(/Revise este resumo atualizado/)).toBeVisible({timeout:30000});
      assert.equal(submits.length,1,"no implicit resubmit");
      const saved=await page.evaluate(key=>JSON.parse(localStorage.getItem(key)),recordKey);
      assert.ok(saved.id&&saved.confirmed===false);
      assert.equal(await page.evaluate(()=>JSON.parse(localStorage.getItem("papelemi-cart")).length),1);
      const firstRpc=records().slice(from).filter(r=>r.kind==="order-fixture");
      if(scenario==="rpc"){
        assert.equal(firstRpc.length,1);assert.equal(firstRpc[0].outcome,"price-rejected");assert.equal(firstRpc[0].id,digest(saved.id));
        await expect(total).toContainText(/70,00/);
        await expect(submit).toBeEnabled({timeout:20000});
      }else if(scenario==="preflight"){
        assert.equal(firstRpc.length,0);
        await expect(total).toContainText(/70,00/);
        await expect(submit).toBeEnabled({timeout:20000});
      }else{
        assert.equal(firstRpc.length,0);
        await expect(total).toContainText(/60,00/);
        await expect(submit).toBeDisabled();
        const newChoice=page.getByRole("radio",{name:/Entrega local/});
        await expect(newChoice).not.toBeChecked();
        await newChoice.check();
        await expect(submit).toBeEnabled({timeout:20000});
      }
      assert.equal(submits.length,1);
      assert.ok(!(await page.locator("body").innerText()).includes("PRICE_CHANGED"));
      assert.ok(!(await page.locator("body").innerText()).includes("SHIPPING_CHANGED"));
      stage(scenario+"-retry");
      await submit.click();
      await expect(page.getByRole("heading",{name:"Encomenda recebida com carinho"})).toBeVisible({timeout:30000});
      assert.equal(submits.length,2);
      const allRpc=records().slice(from).filter(r=>r.kind==="order-fixture");
      const confirms=allRpc.filter(r=>r.outcome==="synthetic-confirmed");
      assert.equal(confirms.length,1);assert.equal(confirms[0].id,digest(saved.id));
      assert.equal(allRpc.length,scenario==="rpc"?2:1);
      assert.equal(await page.evaluate(()=>localStorage.getItem("papelemi-cart")),"[]");
      const html=await page.content();
      assert.ok(!html.includes(QA_LOCAL_SERVICE_KEY));
      await Promise.all(scriptChecks);
      // The browser may record HTTP error console messages for a server response, but any actual page error is fatal.
      assert.deepEqual(unexpected,[]);
      assert.deepEqual(errors,[]);
      assertions.push(scenario+"-actual-start-transport-and-explicit-retry");
    }catch(e){
      // Fixed markers only; never include browser messages, request bodies, URLs or data.
      for(const item of unexpected)console.log("PAPELEMI_F31_DIAG="+item.kind);
      for(const error of errors)console.log("PAPELEMI_F31_DIAG="+error);
      for(const row of records().slice(from))if(row.kind==="rejected")console.log("PAPELEMI_F31_DIAG=stub-"+row.reason);else if(row.kind==="nonlocal-fetch-rejected")console.log("PAPELEMI_F31_DIAG=nonlocal-fetch-rejected");
      console.log("PAPELEMI_F31_DIAG="+(quotes.length?"quote-post-present":"quote-post-absent"));
      console.log("PAPELEMI_F31_DIAG="+(submits.length?"order-post-present":"order-post-absent"));
      console.log("PAPELEMI_F31_DIAG="+(municipality.length?"municipality-post-present":"municipality-post-absent"));
      console.log("PAPELEMI_F31_DIAG="+(records().slice(from).some(r=>r.kind==="ibge-fixture")?"ibge-present":"ibge-absent"));
      throw e;
    }finally{await ctx.close();}
  }
  stage("browser-privacy");
  const ledger=records();
  assert.ok(ledger.some(r=>r.kind==="ibge-fixture"),"server IBGE preload not exercised");
  assert.ok(ledger.every(r=>["control","read-fixture","rate-limit-fixture","order-fixture","ibge-fixture"].includes(r.kind)),"unexpected fixture/network rejection");
  stage("write-report");
  fs.writeFileSync(QA_RESULT,JSON.stringify({mode:"synthetic-transport-not-database",assertions,realDatabase:false,realOrders:false,payment:false},null,2)+"\n",{mode:0o600});
  console.log("PAPELEMI_F31_START_BROWSER_SYNTHETIC_PASS",assertions.length);
}finally{await browser.close();}
