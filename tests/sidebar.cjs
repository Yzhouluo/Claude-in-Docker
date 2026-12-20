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
await page.mouse.click(11,450);
const panel=page.locator('#cid-tools');
await panel.locator('summary').click({timeout:6000});await sleep(400);
await page.screenshot({path:'local/qa/sidebar-new.png'});
check.equal(await page.evaluate(async()=>(await fetch('/api/cid-desktop',{method:'POST',body:'stop'})).status),400);
for (const [text,expected] of [['缩放 175%','168'],['缩放 200%','192'],['深色外观','CǐD-Dark'],['浅色外观','CǐD-Light'],['快捷操作','quick']]){
 await panel.getByText(text,{exact:true}).click({timeout:5000});
 await sleep(1900);
 const result=expected==='quick'? x("wmctrl","-l").includes("快捷操作"):x("xfconf-query","-c","xsettings","-p",expected.startsWith("C")?"/Net/ThemeName":"/Xft/DPI")===expected;
 console.log(text,await panel.locator("output").textContent(),result);
 check.ok(result);
}
check.ok(await panel.getByText("画质与输入").isVisible());
await panel.getByText("画质与输入").click();await page.getByRole('dialog',{name:'显示设置'}).waitFor({timeout:4000});check.equal(errors.length,0);
}finally{await browser.close()} })().catch(e=>{console.error(e);process.exit(1)})
