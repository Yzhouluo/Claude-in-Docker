// Only the two Selkies composition hosts receive this adapter. Sidebar text,
// password dialogs, ordinary shortcuts and the Linux IME stay on their own paths.
(() => {
  "use strict";
  if (!window.cid) return;
  const native = () => localStorage.getItem("cid.ime") !== "compat";
  const owns = e => native() && (e.target?.id === "overlayInput" ||
                                   e.target?.id === "keyboard-input-assist");
  let composing=null, last=null, generation=0, notice=null, pending=0;
  let queue=Promise.resolve(), locked=false, held=[];
  function warn(){
    notice?.remove();
    const n=document.createElement("div");
    n.textContent="文字未确认，请检查输入位置。可在画面设置中切换到兼容输入。";
    n.setAttribute("role","status");
    n.style.cssText="position:fixed;bottom:22px;left:50%;transform:translateX(-50%);padding:10px 16px;border-radius:10px;background:#192733f5;color:white;font:14px/1.6 system-ui;z-index:2147483646;pointer-events:none";
    document.body.appendChild(n);notice=n;setTimeout(()=>n.remove(),4000);
  }
  async function request(text){
    const ac=new AbortController(),tm=setTimeout(()=>ac.abort(),3000);
    try{
      const r=await fetch("/api/cid-input",{method:"POST",cache:"no-store",redirect:"error",
        signal:ac.signal,headers:{"Content-Type":"text/plain; charset=utf-8"},body:text});
      if(!r.ok) return "";
      return text==="?" ? await r.text() : r.status===204 ? "+" : "";
    }catch{ return ""; }
    finally{clearTimeout(tm)}
  }
  function reset(){
    generation++;composing=last=null;held.length=0;
  }
  function submit(group,text){
    if(!text)return;
    if(pending>=32||/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/.test(text)||
        new TextEncoder().encode(text).length>8192){warn();return}
    pending++;
    queue=queue.then(async()=>{
      const token=await group.token;
      if(group.generation!==generation || !document.hasFocus() ||
          document.activeElement!==group.target || !/^[a-f0-9]{32}$/.test(token) ||
          !await request(token+"\n"+text)){
        // On an uncertain commit never retry or emit a subsequent Enter.
        reset();warn();
      }
    }).catch(()=>{reset();warn()}).finally(()=>{
      if(--pending===0 && held.length){
        const events=held;held=[];
        locked=true;
        try{for(const e of events)if(e.target===document.activeElement)e.target.dispatchEvent(e.event)}
        finally{locked=false}
      }
    });
  }
  const begin=e=>({target:e.target,token:request("?"),generation});
  function finish(e,text){
    const g=composing||begin(e);composing=null;
    if(text){
      const tag={target:e.target,text};last=tag;
      setTimeout(()=>{if(last===tag)last=null},100);
      submit(g,text);
    }
    const host=e.target;
    setTimeout(()=>{if(!composing)host.value=""},0);
  }
  addEventListener("compositionstart",e=>{
    if(!owns(e))return;
    e.stopImmediatePropagation();last=null;composing=begin(e);
  },true);
  addEventListener("compositionupdate",e=>{
    if(owns(e)&&composing)e.stopImmediatePropagation();
  },true);
  addEventListener("compositionend",e=>{
    if(!owns(e) || !composing)return;
    e.stopImmediatePropagation();finish(e,e.data);
  },true);
  // Chromium emits beforeinput/textInput on some commits, often before
  // compositionend. Suppress the echo, without swallowing repeated characters.
  for(const type of ["beforeinput","textInput","input"])addEventListener(type,e=>{
    if(!owns(e))return;
    if(composing || e.isComposing){e.stopImmediatePropagation();return}
    if(last && last.target===e.target && e.data===last.text){
      e.stopImmediatePropagation();return;
    }
    if(type==="beforeinput" && e.inputType==="insertText" && /[^\x00-\x7f]/.test(e.data||"")){
      e.stopImmediatePropagation();if(e.cancelable)e.preventDefault();finish(e,e.data);
    }
  },true);
  for(const type of ["keydown","keyup","keypress"])addEventListener(type,e=>{
    if(locked || !owns(e))return;
    if(composing||e.isComposing||e.keyCode===229||e.key==="Process"){
      e.stopImmediatePropagation();return;
    }
    if(type==="keydown")last=null;
    // Keep immediate punctuation and Enter behind an in-flight commit.
    if(pending && !e.ctrlKey && !e.metaKey && !e.altKey && !["Control","Shift","Alt","Meta"].includes(e.key)){
      e.stopImmediatePropagation();if(e.cancelable)e.preventDefault();
      if(held.length<96)held.push({target:e.target,event:new KeyboardEvent(type,e)});
      else {reset();warn()}
    }
  },true);
  addEventListener("blur",reset);
  addEventListener("pointerdown",()=>{if(composing||pending)reset()},true);
  window.cid.input={enabled:native,toggle(){reset();localStorage.setItem("cid.ime",native()?"compat":"native")}};
})();
