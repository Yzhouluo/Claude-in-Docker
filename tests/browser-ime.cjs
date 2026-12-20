const {chromium}=require("playwright"),fs=require("fs"), path=require("path");
const {execFileSync}=require("child_process");
function docker(...args){return execFileSync("docker",args,{encoding:"utf8",windowsHide:true}).trim()}
const box="cid-ux-lab";
const check=require("node:assert/strict");
check.equal(docker("inspect","--format",'{{index .Config.Labels "cid.test"}}',box),"ux");
const origin="http://127.0.0.1:13301";
const password=fs.readFileSync("local/qa/desktop-password","utf8").trim();
const sleep=t=>new Promise(r=>setTimeout(r,t));
const env=["DISPLAY=:0","XAUTHORITY=/tmp/cid-session/Xauthority","DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus","XDG_RUNTIME_DIR=/tmp/cid-session","GTK_IM_MODULE=fcitx","QT_IM_MODULE=fcitx","XMODIFIERS=@im=fcitx"].flatMap(v=>["-e",v]);
const x=(...args)=>docker("exec",...env,box,...args);
(async()=>{
const browser=await chromium.launch({channel:'chrome',headless:true,args:['--no-proxy-server','--disable-background-networking','--disable-sync','--disable-extensions']});
try{
 const page=await browser.newPage({viewport:{width:1600,height:900}});
 await page.route("**/*",r=>r.request().url().startsWith(origin+"/")?r.continue():r.abort());
 const errors=[];
 page.on("pageerror", e=>errors.push(e.name));
 await page.goto(origin,{waitUntil:"domcontentloaded"});
 await page.evaluate(async password=>{const r=await fetch('/cid/auth',{method:'POST',body:new URLSearchParams({password,replace:'yes'})});if(!r.ok)throw Error("lab login"); sessionStorage.setItem('cid.bind',(await r.json()).bind)},password);
 await page.goto(origin,{waitUntil:"domcontentloaded"});await sleep(3000);
 await page.mouse.click(860,550);await sleep(750);

 const profile=x('mktemp','-d','/tmp/cid-ime-browser-XXXXXXXX');
 const file=profile+'/index.html';
 x('python3','-c',"import pathlib;pathlib.Path('"+file+"').write_text('<!doctype html><meta charset=utf-8><title>CID-Browser-Test</title><textarea autofocus style=\"width:90vw;height:80vh\"></textarea>')");
 docker('exec','-d',...env,box,'/usr/bin/google-chrome-stable','--no-first-run','--no-default-browser-check','--disable-background-networking','--password-store=basic','--user-data-dir='+profile,'--app=file://'+file);
 let win;
 for(let i=0;i<30&&!win;i++){
   await sleep(250);
   win=x('wmctrl','-l').split('\n').find(w=>w.includes("CID-Browser-Test"))?.split(' ')[0];
 }
 check.ok(win,"guest Chrome not found");
 try{
   x("wmctrl","-ia",win);
   await sleep(800);
   check.equal(await page.evaluate(()=>document.activeElement.id),'overlayInput');
   const cdp=await page.context().newCDPSession(page);
   await cdp.send('Input.enable').catch(()=>{});
   const compose=async text=>cdp.send('Input.imeSetComposition',{text,selectionStart:text.length,selectionEnd:text.length});
   const insert=async text=>cdp.send('Input.insertText',{text});
   const send=async text=>{await compose("shi");await compose("shijie");await insert(text)};
   const copy=()=>{
      x('xdotool','key','ctrl+a','ctrl+c');
      return x('xclip','-out','-selection','clipboard');
   };
   const codes=[];
   page.on('response',r=>{if(r.url().endsWith('/api/cid-input'))codes.push(r.status())});
   const verify=async expected=>{
      await sleep(600);
      const got=copy();
      console.log("raw character count",Array.from(got).length,"wanted",Array.from(expected).length,"HTTP",codes.join(","));
      check.equal(got,expected);
      x('xdotool','key','BackSpace');await sleep(180);codes.length=0;
   };
   await send("世界");await verify("世界");
   await compose("quxiao");await compose("");
   await send("重");await send("重");await send("输入，正常！");
   await verify("重重输入，正常！");
   await send("提交");await page.keyboard.press("Enter");await page.keyboard.type("OK");
   await verify("提交\nOK");
   const bulk="今天天气晴朗，一起编辑文件并检查命令的执行结果。".repeat(5);
   await send(bulk);await verify(bulk);
   await page.keyboard.type("abc123");await verify("abc123");
   check.equal(await page.evaluate(()=>window.cid.input.enabled()),true);
   await page.evaluate(()=>window.cid.input.toggle());
   check.equal(await page.evaluate(()=>window.cid.input.enabled()),false);
   await page.evaluate(()=>window.cid.input.toggle());
   console.log("PASS real browser composition, cancel, repeat, immediate Enter, long text and ASCII");
 }finally{x('wmctrl','-ic',win)}
 console.log('page errors:',errors);
 await page.evaluate(()=>window.cid.logout()).catch(()=>{});
}finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
