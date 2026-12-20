// Explicit keyboard gestures only. No focus-time reads or background mirroring.
// This file comes from the Linux desktop, also through existing remote relays.
(() => {
  "use strict";
  if (!window.cid || top !== window || location.pathname !== "/") return;
  const enabled=()=>localStorage.getItem("cid.clipboard")!=="manual";
  const limit=8*1024*1024;
  const owns=e=>enabled() && !e.isComposing && !document.hidden && document.hasFocus() &&
    !!document.querySelector('#overlayInput,#keyboard-input-assist') && (e.target===document.body ||
      ["overlayInput","keyboard-input-assist"].includes(e.target?.id) || /^(CANVAS|VIDEO)$/.test(e.target?.tagName));
  let fileCopy=null, current=null, serial=0, pending=0, chain=Promise.resolve(), pasteKey=null;
  const errors={size:"超出限制。文字最多 1 MiB，图片或文件共 8 MiB，最多 8 个文件。",
    file:"此文件不支持快捷复制，请检查文件名、格式或改用侧栏文件交换。",
    image:"图片格式不支持，请使用 PNG 或侧栏文件交换。",focus:"焦点已变化，请重新选择粘贴位置。",
    empty:"没有可用内容，可尝试侧栏剪贴板。",busy:"剪贴板正在处理，请稍后重试。"};
  function notice(label,items=[]){
    current?.close();
    const box=document.createElement("div");
    box.id="cid-clip-message";box.setAttribute("role","status");box.textContent=label;
    box.style.cssText="position:fixed;z-index:2147483646;bottom:24px;left:50%;transform:translateX(-50%);background:#17273ef5;color:#fff;border:1px solid #8fb4e259;padding:12px 18px;border-radius:12px;font:14px/1.5 system-ui;box-shadow:0 5px 18px #09133030;max-width:85vw;overflow-wrap:anywhere";
    for(const [name,run] of items){
      const b=document.createElement("button");
      b.type="button";b.textContent=name;
      b.style.cssText="display:block;background:#265bb6;max-width:100%;color:white;border:1px solid #739ad7;border-radius:7px;margin:6px 0 0;padding:5px 11px;cursor:pointer;overflow-wrap:anywhere";
      b.onclick=async e=>{if(!e.isTrusted)return;try{await run();b.remove();if(!box.querySelector("button"))close()}catch{notice("浏览器未授权，请使用侧栏剪贴板。")}};
      box.append(b);
    }
    function close(){box.remove();if(current?.close===close)current=null;clearTimeout(timer)}
    const timer=setTimeout(close,items.length?30000:4200);
    current={close};document.body.append(box);
  }
  const fail=e=>notice(errors[e.message]||"剪贴板传输未确认。可在桌面管理中切换到手动模式。");
  function enqueue(fn){
    if(pending>=4){notice(errors.busy);return}
    const epoch=serial;
    pending++;
    chain=chain.then(async()=>{if(enabled() && epoch===serial && document.hasFocus())await fn(epoch)})
      .catch(fail).finally(()=>pending--);
  }
  const checkFocus=epoch=>{
    if(!enabled() || !document.hasFocus() || document.hidden || epoch!==serial)throw Error("focus");
  };
  async function send(payload){
    const controller=new AbortController(), timer=setTimeout(()=>controller.abort(),16000);
    try{
      const res=await fetch("/api/cid-desktop",{method:"POST",credentials:"same-origin",cache:"no-store",
        redirect:"error",headers:{"Content-Type":"application/vnd.cid.clip+json"},
        signal:controller.signal,body:JSON.stringify(payload)});
      if(!res.ok)throw Error(res.status===413?"size":"request");
      const reply=await res.json();
      if(reply.error)throw Error(reply.error);
      return reply;
    }finally{clearTimeout(timer)}
  }
  function decode(data,type){
    if(typeof data!=="string" || data.length>11184812)throw Error("size");
    const raw=atob(data);
    if(raw.length>limit)throw Error("size");
    const buf=new Uint8Array(raw.length);
    for(let i=0;i<buf.length;i++)buf[i]=raw.charCodeAt(i);
    return new Blob([buf],{type});
  }
  const encode=file=>new Promise((resolve,reject)=>{
    const reader=new FileReader();
    reader.onload=()=>resolve(reader.result.split(",")[1]);
    reader.onerror=()=>reject(Error("file"));reader.readAsDataURL(file);
  });
  async function copy(epoch,shift){
    const result=await send({op:"copy",shift});
    checkFocus(epoch);
    if(result.kind==="none")return;
    if(result.kind==="files"){
      // Browsers do not expose an OS file-drop clipboard. Keep local file
      // copies inside Linux, and offer explicitly selected downloads.
      const links=result.files.map(f=>[f.name,()=>{
        const a=document.createElement("a"),url=URL.createObjectURL(decode(f.data,"application/octet-stream"));
        a.download=f.name;a.href=url;a.rel="noopener";document.body.append(a);
        a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
      }]);
      // Preserve in-desktop Thunar copy/paste without downloading files twice.
      // The marker has no authority. The ticket stays in this tab's memory.
      const marker=crypto.randomUUID(), span=document.createElement("span");
      span.dataset.cidSelection=marker;span.textContent=result.files.map(f=>f.name).join("\n");
      try{
        await navigator.clipboard.write([new ClipboardItem({
          "text/plain":new Blob([span.textContent],{type:"text/plain"}),
          "text/html":new Blob([span.outerHTML],{type:"text/html"})
        })]);
        fileCopy={marker,ticket:result.ticket};
      }catch{
        links.unshift(["粘贴到桌面",()=>send({op:"local",ticket:result.ticket})]);
      }
      notice("已复制到桌面。要保存到这台设备，请点击文件名。",links);
      return;
    }
    const write=()=>result.kind==="text"?navigator.clipboard.writeText(result.text):
      navigator.clipboard.write([new ClipboardItem({"image/png":decode(result.data,"image/png")})]);
    try{await write()}catch{notice("已复制到桌面。浏览器需要再次确认。",[["复制到本机",write]])}
  }
  async function incoming(files,text){
    if(files.length){
      if(files.length>8 || files.reduce((n,f)=>n+f.size,0)>limit)throw Error("size");
      if(files.length===1 && files[0].type==="image/png" && /^image\.png$/i.test(files[0].name))
        return {kind:"png",data:await encode(files[0])};
      return {kind:"files",files:await Promise.all(files.map(async f=>({name:f.name,data:await encode(f)})))};
    }
    if(!text)throw Error("empty");
    if(new TextEncoder().encode(text).length>1024*1024)throw Error("size");
    return {kind:"text",text:text.replace(/\r\n/g,"\n")};
  }
  async function paste(epoch,shift,value){
    const id=crypto.randomUUID().replaceAll("-","");
    const wire=JSON.stringify(value), chunk=value.kind==="text"?130000:365000;
    for(let start=0,index=0;start<wire.length;index++){
      let end=Math.min(start+chunk,wire.length);
      if(/[\ud800-\udbff]/.test(wire[end-1]))end--;
      checkFocus(epoch);
      const ack=await send({op:"put",id,index,part:wire.slice(start,end),last:end===wire.length,shift});
      if(ack.kind!=="ok")throw Error("request");
      start=end;
    }
  }
  function cancel(){serial++;pasteKey=null;current?.close()}
  addEventListener("blur",cancel);
  addEventListener("pagehide",cancel);
  addEventListener("pointerdown",e=>{if(!e.target.closest?.("#cid-clip-message"))cancel()},true);
  const keys=new Set();
  addEventListener("keydown",e=>{
    if(!e.isTrusted || !owns(e) || e.altKey || !(e.ctrlKey||e.metaKey) ||
        !["KeyC","KeyV"].includes(e.code))return;
    e.stopImmediatePropagation();keys.add(e.code);
    if(e.repeat){e.preventDefault();return}
    if(e.code==="KeyC"){
      e.preventDefault();enqueue(epoch=>copy(epoch,e.shiftKey));
    }else{
      // Preserve the browser's trusted paste event, including DataTransfer.files.
      const key=pasteKey={shift:e.shiftKey};
      setTimeout(()=>{if(key===pasteKey){pasteKey=null;notice("浏览器未提供粘贴内容，请使用侧栏剪贴板。")}},1500);
    }
  },true);
  addEventListener("keyup",e=>{if(e.isTrusted && keys.delete(e.code))e.stopImmediatePropagation()},true);
  addEventListener("paste",e=>{
    if(!e.isTrusted || !owns(e) || !e.clipboardData)return;
    const shift=!!pasteKey?.shift;pasteKey=null;
    e.preventDefault();e.stopImmediatePropagation();
    if(fileCopy && e.clipboardData.getData("text/html").includes(fileCopy.marker)){
      const ticket=fileCopy.ticket;
      enqueue(async epoch=>{checkFocus(epoch);await send({op:"local",ticket,shift})});
      return;
    }
    const files=Array.from(e.clipboardData.files);
    const text=files.length?"":e.clipboardData.getData("text/plain");
    enqueue(async epoch=>paste(epoch,shift,await incoming(files,text)));
  },true);
  window.cid.clipboard={enabled,owns,notice,toggle(){
    fileCopy=null;cancel();localStorage.setItem("cid.clipboard",enabled()?"manual":"keys");
  }};
})();
