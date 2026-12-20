(() => {
  "use strict";
  // Host cookies are shared across ports. Require a separate origin-specific
  // proof on all interactive endpoints, including the WebSocket handshake.
  const proof = sessionStorage.getItem("cid.bind");
  if (!proof) { location.replace("/cid/login"); return; }
  const NativeSocket = window.WebSocket;
  const wsOrigin = location.origin.replace(/^http/, "ws");
  window.WebSocket = class extends NativeSocket {
    constructor(url, protocols) {
      const dest = new URL(url, wsOrigin);
      if (dest.origin !== wsOrigin) throw new Error("Untrusted socket origin");
      const proto = protocols == null ? [] : typeof protocols === "string" ? [protocols] : Array.from(protocols);
      super(dest, [...(proto.length?proto:["cid-v1"]), "cid." + proof]);
    }
  };
  // Selkies also opens the high-throughput media channel in a Blob worker.
  // Send the proof only with its same-origin open command. Never edit media.
  const sendWorker = Worker.prototype.postMessage;
  Worker.prototype.postMessage = function (message, ...transfer) {
    if (message && message.type === "open" && typeof message.url === "string") {
      const u = new URL(message.url, wsOrigin);
      if (u.origin === wsOrigin && u.pathname === "/api/websockets") {
        const protocols=message.protocols || [];
        message={...message, protocols:[...(typeof protocols==="string"?[protocols]:protocols.length?protocols:["cid-v1"]),"cid."+proof]};
      }
    }
    return sendWorker.call(this,message,...transfer);
  };
  const nativeFetch = window.fetch.bind(window);
  window.fetch = (input, init) => {
    const url = new URL(input instanceof Request ? input.url : String(input), location.href);
    if (url.origin !== location.origin) return nativeFetch(input, init);
    const request = new Request(input, init);
    request.headers.set("X-Cid-Bind", proof);
    return nativeFetch(request);
  };
  // Selkies 2.3 streams uploads by XHR, not fetch. Only the same origin
  // and that exact POST target can receive the session proof.
  const xhrOpen=XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open=function(method,url,...rest){
    const dest=new URL(url,location.href);
    const result=xhrOpen.call(this,method,url,...rest);
    if(dest.origin===location.origin && dest.pathname==="/api/upload" && method.toUpperCase()==="POST")
      this.setRequestHeader("X-Cid-Bind",proof);
    return result;
  };
  // Let the browser download directly, with neither the bind value in a URL
  // nor an in-memory copy of a large file in the page.
  const click=HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click=function(){
    const url=new URL(this.href,location.href);
    if(!this.hasAttribute("download") || url.origin!==location.origin ||
       !(url.pathname.startsWith("/api/files/")||url.pathname==="/api/file-manager/zip"))
      return click.call(this);
    const target=url.pathname+url.search;
    fetch("/cid/download?to="+encodeURIComponent(target),{method:"POST"}).then(async r=>{
      if(!r.ok)throw new Error("Download authorization failed");
      const key=await r.text();
      if(!/^[a-zA-Z0-9_-]{43}$/.test(key))throw new Error("No download authorization");
      const anchor=document.createElement("a");
      url.searchParams.set("cid_dl",key);anchor.href=url.href;anchor.download="";
      document.body.appendChild(anchor);click.call(anchor);anchor.remove();
    }).catch(()=>alert("下载未授权，请重新登录后再试。"));
  };
  async function logout(){
    const res=await fetch("/cid/logout",{method:"POST"});
    if (res.ok || res.status===401) {
      sessionStorage.removeItem("cid.bind"); location.replace("/cid/login");
    }
  }
  addEventListener("keydown",e=>{
    if(e.ctrlKey && e.altKey && e.shiftKey && e.code==="KeyL"){
      e.preventDefault();e.stopImmediatePropagation();logout();
    }
  },true);
  window.cid = {logout};
  const style=document.createElement("style");
  style.textContent="video,canvas{image-rendering:auto!important}";
  document.head.appendChild(style);
  function align(v) {
    if (!(v instanceof HTMLVideoElement)) return;
    const dpr = devicePixelRatio || 1;
    const exact = v.videoWidth && v.videoHeight && v.style.width.endsWith("px") &&
      v.style.height.endsWith("px") && Math.abs(parseFloat(v.style.width)*dpr-v.videoWidth)<=3 &&
      Math.abs(parseFloat(v.style.height)*dpr-v.videoHeight)<=3;
    v.style.maxWidth = exact ? v.videoWidth/dpr + "px" : "";
    v.style.maxHeight = exact ? v.videoHeight/dpr + "px" : "";
  }
  const size = new ResizeObserver(entries=>requestAnimationFrame(()=>entries.forEach(e=>align(e.target))));
  function track(video) {
    if (!(video instanceof HTMLVideoElement)) return;
    size.observe(video);requestAnimationFrame(()=>align(video));
  }
  for (const name of ["loadedmetadata","playing","resize"]) document.addEventListener(name,e=>track(e.target),true);
  addEventListener("resize",()=>requestAnimationFrame(()=>document.querySelectorAll("video").forEach(align)));
})();
