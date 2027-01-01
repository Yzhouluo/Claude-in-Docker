(() => {
  if(window!==top || location.origin!=="@ORIGIN@" || location.pathname!=="/") return;
  const send=window.chrome.webview.postMessage.bind(window.chrome.webview);
  const invoke=name=>send("@SCOPE@"+name);
  // Capture physical pointer gestures only. Keep the scoped sender
  // private, and leave Selkies' pointer handling completely untouched.
  let menu=null,click=null;
  const cancelMenu=()=>{menu=null;click=null};
  const onDesktop=e=>window.cid?.clipboard?.owns({target:document.activeElement}) &&
    !e.target.closest?.("#cid-tools,#cid-clip-message,button,a,select,[role=dialog]");
  addEventListener("blur",cancelMenu,true);
  addEventListener("keydown",cancelMenu,true);
  addEventListener("pointercancel",cancelMenu,true);
  addEventListener("pointerdown",e=>{
    if(!e.isTrusted || e.pointerType!=="mouse" || !onDesktop(e)){cancelMenu();return}
    click=null;
    if(menu&&performance.now()-menu.at>14000)menu=null;
    if(e.button===2){
      menu={x:e.clientX,y:e.clientY,at:performance.now()};
      invoke("menu-start");
    }else if(menu && e.button===0)menu.select=true;
    else if(e.button===0 && !e.ctrlKey && !e.altKey && !e.shiftKey && !e.metaKey){
      click={x:e.clientX,y:e.clientY,at:performance.now()};
      invoke("click-start");
    }else cancelMenu();
  },true);
  addEventListener("pointerup",e=>{
    if(!e.isTrusted || e.pointerType!=="mouse")return;
    if(click && e.button===0){
      const p=click;click=null;
      if(performance.now()-p.at<800 && Math.hypot(e.clientX-p.x,e.clientY-p.y)<8 && onDesktop(e))invoke("click-end");
    }
    if(!menu)return;
    if(performance.now()-menu.at>14000 || !onDesktop(e)){cancelMenu();return}
    if((e.button===0 && menu.select) ||
       (e.button===2 && Math.hypot(e.clientX-menu.x,e.clientY-menu.y)>12)){
      cancelMenu();invoke("menu-copy");
    }
  },true);
  const consumed=new Set();
  addEventListener("keydown",e=>{
    if(!e.isTrusted || e.altKey || e.metaKey ||
      !(e.ctrlKey&&["KeyC","KeyV"].includes(e.code) || !e.ctrlKey&&e.shiftKey&&e.code==="Insert") ||
      !window.cid?.clipboard?.owns(e))return;
    e.preventDefault();e.stopImmediatePropagation();consumed.add(e.code);
    // WebView2 reports these accelerators to WinForms before DOM dispatch.
  },true);
  addEventListener("keyup",e=>{
    if(e.isTrusted&&consumed.delete(e.code)){e.preventDefault();e.stopImmediatePropagation()}
  },true);
  let full=false;
  function label(){
    const b=document.querySelector('#cid-tools [data-window="fullscreen"]');
    if(b)b.textContent=full?'退出全屏':'进入全屏';
  }
  addEventListener("cid-window",e=>{
    full=e.detail===true;label();
    const panel=document.querySelector('#cid-tools');
    if(full&&panel)panel.open=true;
  });
  // Fallback for hotkeys reserved by another Windows application.
  addEventListener("keydown",e=>{
    if(!e.isTrusted || !e.target || !document.querySelector('#cid-tools'))return;
    let action;
    if(e.code==="F11"&&!e.ctrlKey&&!e.altKey&&!e.shiftKey)action="fullscreen";
    else if(e.ctrlKey&&e.altKey&&e.code==="Home" || full&&e.altKey&&e.code==="Space")action="console";
    if(action){e.preventDefault();e.stopImmediatePropagation();if(!e.repeat)invoke(action);}
  },true);
  const obs=new MutationObserver(()=>{
    const grid=document.querySelector("#cid-tools .cid-grid");
    if(!grid||grid.querySelector('[data-window]'))return;
    const buttons=document.createDocumentFragment();
    for(const [name,title,key] of [["fullscreen","进入全屏","F11"],["console","本机控制台","Ctrl + Alt + Home"],["minimize","最小化",""],["disconnect","断开连接","仅关闭 Windows 窗口，容器保持运行"]]){
      const b=document.createElement('button');b.type='button';b.dataset.window=name;
      b.textContent=title;b.title=key;
      if(name==='fullscreen'||name==='console'){
        b.style.background='#185dc6';b.style.color='white';b.style.fontWeight='600';
      }
      b.addEventListener('click',e=>{if(e.isTrusted)invoke(name)});
      buttons.append(b);
    }
    grid.prepend(buttons);grid.closest('details').open=true;label();invoke('state');
  });
  obs.observe(document,{childList:true,subtree:true});
})();
