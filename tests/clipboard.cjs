// Runs only in the disposable UX container. A second X server is the outside
// browser, so this test cannot read or overwrite the user's system clipboard.
const child=require("node:child_process"),fs=require("node:fs"),net=require("node:net");
const check=require("node:assert/strict"),crypto=require("node:crypto");
const hash=value=>crypto.createHash("sha256").update(value).digest("hex");
const wait=n=>new Promise(r=>setTimeout(r,n));
const path="/tmp/clip-feedback",profile="/tmp/cid-test-web-"+process.pid;
const base="http://127.0.0.1:13301";
const run=(name,...args)=>child.execFileSync(name,args,{encoding:"utf8"}).trim();
const guest=(...args)=>run("xdotool",...args);
let listener,browser,display,socket,seq=0;
const done=new Map();
function cmd(method,params={}){
  return new Promise((resolve,reject)=>{
    const id=++seq;
    const timer=setTimeout(()=>{done.delete(id);reject(Error("timeout "+method))},10000);
    done.set(id,r=>{clearTimeout(timer);r.error?reject(Error(r.error.message)):resolve(r.result)});
    socket.send(JSON.stringify({id,method,params}));
  });
}
async function js(expression){
  const r=await cmd("Runtime.evaluate",{expression,awaitPromise:true,returnByValue:true,userGesture:true});
  if(r.exceptionDetails)throw Error(r.exceptionDetails.exception?.description || "JS error");
  return r.result.value;
}
async function until(check,label,ms=9000){
  const t=Date.now()+ms;
  do{if(await check())return;await wait(75)}while(Date.now()<t);
  throw Error("timeout "+label);
}
async function key(letter,shift=false){
  for(const down of [true,false]){
    await cmd("Input.dispatchKeyEvent",{type:down?"rawKeyDown":"keyUp",code:"Key"+letter,key:letter.toLowerCase(),modifiers:shift?10:2,
      windowsVirtualKeyCode:letter.charCodeAt(0),nativeVirtualKeyCode:letter.charCodeAt(0),
      commands:down&&letter==="V"?["Paste"]:[]});
  }
}
function arm(mode){
  fs.writeFileSync("/tmp/clip-mode",mode);
  fs.rmSync(path,{force:true});
}
async function receipt(){
  await until(()=>fs.existsSync(path),"GTK event");
  return JSON.parse(fs.readFileSync(path,"utf8"));
}
async function runTest(){
  check.ok(fs.existsSync("/tmp/cid-synthetic-only")&&process.env.DISPLAY===":0");
  const password=fs.readFileSync(0,"utf8").trim();
  check.match(password,/^[a-f0-9]{48}$/);
  listener=net.createServer(client=>{
    const server=net.connect(3000,"127.0.0.1");
    client.on("error",()=>server.destroy());server.on("error",()=>client.destroy());
    client.pipe(server).pipe(client);
  }).listen(13301,"127.0.0.1");
  const ext={...process.env,DISPLAY:":86",XAUTHORITY:"",GTK_IM_MODULE:"xim",DBUS_SESSION_BUS_ADDRESS:"disabled:"};
  display=child.spawn("Xvfb",[":86","-screen","0","1600x900x24","-nolisten","tcp"],{stdio:"ignore"});
  await wait(400);
  check.equal(display.exitCode,null);
  browser=child.spawn("/opt/google/chrome/chrome",["--no-first-run","--no-default-browser-check","--disable-background-networking","--disable-sync","--disable-extensions","--no-proxy-server","--user-data-dir="+profile,"--remote-debugging-port=0","--disable-gpu","--password-store=basic","--disable-dev-shm-usage","--ozone-platform=x11","about:blank"],{env:ext,stdio:["ignore","ignore",fs.openSync("/tmp/cid-web-test.log","w")]});
  await until(()=>fs.existsSync(profile+"/DevToolsActivePort"),"isolated Chrome");
  const port=fs.readFileSync(profile+"/DevToolsActivePort","ascii").split("\n")[0];
  const page=(await (await fetch("http://127.0.0.1:"+port+"/json/list")).json()).find(p=>p.type==="page");
  socket=new WebSocket(page.webSocketDebuggerUrl);
  socket.onmessage=({data})=>{const r=JSON.parse(data);if(done.has(r.id)){done.get(r.id)(r);done.delete(r.id)}};
  await new Promise(r=>socket.onopen=r);
  await cmd("Browser.grantPermissions",{origin:base,permissions:["clipboardReadWrite","clipboardSanitizedWrite"]});
  await cmd("Page.navigate",{url:base+"/cid/login"});
  await until(()=>js('location.pathname==="/cid/login" && document.readyState==="complete"'),"login");
  check.equal(await js('(async()=>{const r=await fetch("/cid/auth",{method:"POST",body:new URLSearchParams({password:"'+password+'",replace:"yes"})});if(!r.ok)return false;sessionStorage.setItem("cid.bind",(await r.json()).bind);return true})()'),true);
  await cmd("Page.navigate",{url:base+"/"});
  await until(()=>js('!!window.cid?.clipboard && !!document.querySelector("#cid-tools")'),"desktop");
  await wait(2100);
  for(const type of ["mouseMoved","mousePressed","mouseReleased"])
    await cmd("Input.dispatchMouseEvent",{type,x:470,y:350,button:"left",clickCount:1});
  await wait(500);
  console.log("session",await js('({tag:document.activeElement.tagName,id:document.activeElement.id,focused:document.hasFocus(),owns:cid.clipboard.owns({target:document.activeElement})})'));
  check.equal(await js('cid.clipboard.owns({target:document.activeElement})'),true);
  check.equal(await js('cid.clipboard.owns({target:document.createElement("textarea")})'),false);
  guest("search","--name","^Clipboard demo$","windowactivate");
  await wait(175);
  arm("text");await key("C");
  check.equal((await receipt()).op,"copy");
  await until(()=>js('navigator.clipboard.readText().then(s=>s==="CǐD 你好 🌍\\nline 2")'),"outbound text");
  arm("none");
  const message="CǐD to Linux 个人 CLI 😊\n".repeat(9200);
  await js('navigator.clipboard.writeText("CǐD to Linux 个人 CLI 😊\\n".repeat(9200))');
  await key("V",true);
  check.deepEqual(await receipt(),{kind:"text",shift:true,n:Buffer.byteLength(message),digest:hash(message)});
  console.log("PASS keyboard copy and multi-part text through browser, UTF-8, Shift+Ctrl+V");
  arm("png");await key("C",true);check.ok((await receipt()).shift);
  await until(()=>js('navigator.clipboard.read().then(a=>a[0].types.includes("image/png"))'),"outbound PNG");
  arm("none");await key("V");
  check.deepEqual(await receipt(),{kind:"png",width:1024,height:450,rgb:[54,105,223],shift:false});
  console.log("PASS screenshot round trip with pixel check");
  arm("none");
  const body=Buffer.alloc(460123,0x43);
  fs.writeFileSync("/tmp/CiD 文件.txt",body);
  const clip=child.spawn("xclip",["-selection","clipboard","-in","-t","text/uri-list","-quiet"],{env:ext,stdio:["pipe","ignore","ignore"]});
  try{
    clip.stdin.end("file:///tmp/CiD%20%E6%96%87%E4%BB%B6.txt\r\n");await wait(200);
    await key("V");
    check.deepEqual(await receipt(),{kind:"files",files:[["CiD 文件.txt",body.length,hash(body)]],shift:false});
    console.log("PASS browser file paste with Chinese name and SHA-256");
  }finally{clip.kill()}
  arm("none");
  // Real Thunar selections, a trusted browser download and internal paste.
  const src="/workspace/clipboard-out",dst="/workspace/clipboard-in-"+process.pid;
  fs.mkdirSync(src,{recursive:true});fs.mkdirSync(dst);
  fs.writeFileSync(src+"/样品.txt","CiD fixture 123");
  const launch=folder=>child.spawn("thunar",["-w",folder],{stdio:"ignore",detached:true}).unref();
  const select=async title=>{await wait(620);run("wmctrl","-a",title);await wait(230)};
  if(!run("wmctrl","-l").includes("clipboard-out - Thunar"))launch(src);
  await select("clipboard-out - Thunar");
  guest("key","ctrl+a");await wait(200);
  await key("C");
  await until(()=>js('!!document.querySelector("#cid-clip-message button")'),"download link");
  const files=await js('Array.from(document.querySelectorAll("#cid-clip-message button"),b=>b.textContent)');
  check.ok(files.includes("样品.txt"));
  const own=await js('navigator.clipboard.readText()');
  check.equal(own,"样品.txt");
  launch(dst);await select("clipboard-in-"+process.pid);
  await key("V");
  await until(()=>fs.existsSync(dst+"/样品.txt"),"Linux internal paste");
  check.equal(fs.readFileSync(dst+"/样品.txt","utf8"),"CiD fixture 123");
  console.log("PASS internal Linux paste from browser and named export");
  await cmd("Browser.setDownloadBehavior",{behavior:"allow",downloadPath:profile});
  const pos=await js('(()=>{const b=document.querySelector("#cid-clip-message button").getBoundingClientRect();return {x:b.x+b.width/2,y:b.y+b.height/2}})()');
  for(const type of ["mouseMoved","mousePressed","mouseReleased"])await cmd("Input.dispatchMouseEvent",{type,...pos,button:"left",clickCount:1});
  await until(()=>fs.existsSync(profile+"/样品.txt"),"browser save");
  check.equal(fs.readFileSync(profile+"/样品.txt","utf8"),"CiD fixture 123");
  console.log("PASS actual authorized browser download");
  guest("search","--name","^Clipboard demo$","windowactivate","--sync");
  await wait(250);
  const extra=await js('fetch("/api/cid-desktop",{method:"POST",headers:{"Content-Type":"application/vnd.cid.clip+json"},body:JSON.stringify({op:"put",id:"b".repeat(32),index:0,part:JSON.stringify({kind:"files",files:[{name:"../escape.txt",data:"YQ=="}]}),last:true})}).then(r=>r.json())');
  check.equal(extra.error,"file");
  await js('cid.clipboard.toggle()');check.equal(await js('cid.clipboard.enabled()'),false);
  await js('cid.clipboard.toggle()');check.equal(await js('cid.clipboard.enabled()'),true);
  console.log("PASS path rejection, optional manual mode, native input exclusion");
}
runTest().then(()=>process.exitCode=0).catch(async e=>{
  console.error(e.message,e.stack?.split("\n")[1]);
  if(socket?.readyState===1)try{console.log(await js('document.querySelector("#cid-clip-message")?.textContent'))}catch{}
  process.exitCode=1;
}).finally(async()=>{
  if(socket?.readyState===1)try{await cmd("Browser.close")}catch{}
  socket?.close();browser?.kill();display?.kill();listener?.close();
  setTimeout(()=>process.exit(process.exitCode),500);
});
