const {chromium}=require("playwright");
const fs=require("node:fs"), assert=require("node:assert/strict");
(async()=>{
 const browser=await chromium.launch({channel:"msedge",headless:true});
 try{
  for(const mode of ["ticket","expired","manual","remote"]){
   const page=await browser.newPage();
   const origin="http://127.0.0.1:33333";
   const html=fs.readFileSync("remote/gateway/login.html","utf8").replace("{{REMOTE}}",String(mode==="remote"));
   let release;
   const pause=new Promise(resolve=>{release=resolve});
   await page.route("**/*",async route=>{
    const path=new URL(route.request().url()).pathname;
    if(path==="/cid/login")return route.fulfill({contentType:"text/html",body:html});
    if(path==="/cid/auth"){await pause;return route.fulfill({status:mode==="expired"?401:200,json:{bind:"sample"}})}
    return route.fulfill({contentType:"text/html",body:"<main>ready</main>"});
   });
   await page.goto(origin+"/cid/login"+(mode==="manual"?"":"#ticket=fixture&replace=yes"));
   const pw=page.locator("#pw");
   if(mode==="ticket"||mode==="expired"){
    assert.equal(await pw.isVisible(),false);
    assert.equal(await page.evaluate(()=>location.hash),"");
    release();
    if(mode==="ticket")await page.waitForURL(origin+"/",{timeout:5000});
    else await pw.waitFor({state:"visible",timeout:5000});
   }else{
    assert.equal(await pw.isVisible(),true);
    assert.equal(await page.locator("#code").isVisible(),mode==="remote");
   }
   console.log("PASS login",mode);await page.close();
  }
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
