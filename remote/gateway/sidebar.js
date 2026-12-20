// The Linux gate serves this separately so older authenticated relays pass it through.
(() => {
  "use strict";
  if (!window.cid || window !== top) return;
  const style = document.createElement("style");
  style.textContent = `
  aside.sidebar .sidebar-header h2 {font-size:14px!important;letter-spacing:0!important}
  #cid-tools {font: 13px/1.45 system-ui,sans-serif; margin:0 0 10px; color:inherit}
  #cid-tools summary {display:flex;justify-content:space-between;align-items:center;cursor:pointer;
    padding:11px 13px;font-weight:650;border-radius:11px;background:#2684ed17;color:inherit;border:1px solid #438bec66}
  #cid-tools summary:after {content:"＋"} #cid-tools[open] summary:after {content:"−"}
  #cid-tools .cid-grid {display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:6px;margin-top:8px}
  #cid-tools button {font:inherit;cursor:pointer;padding:8px 2px;border-radius:8px;
    background:#7788a413;color:inherit;border:1px solid #8298b744}
  #cid-tools button:hover,#cid-tools button:focus-visible {background:#328fff29;border-color:#4698ee}
  #cid-tools output {display:block;font-size:12px;margin:6px 2px}
  #cid-tools output:empty {display:none}`;
  document.head.append(style);
  function attach(){
    const side=document.querySelector('aside.sidebar');
    const section=side?.querySelector('.sidebar-section');
    if(!section || side.querySelector('#cid-tools'))return;
    const card=document.createElement('details');
    card.id='cid-tools';
    const title=document.createElement('summary');
    title.textContent='CǐD · 桌面管理';
    const grid=document.createElement('div');grid.className='cid-grid';
    const note=document.createElement('output');note.setAttribute('aria-live','polite');
    const help=document.createElement('small');
    help.textContent='系统备份与恢复请使用 Windows 本机控制台';
    help.style.cssText='display:block;margin:8px 2px 0;font-size:11px;opacity:.82';
    card.append(title,grid,note,help);
    for(const [label,name] of [['画质与输入','display'],['快捷操作','quick'],['浅色外观','light'],['深色外观','dark'],['缩放 175%','standard'],['缩放 200%','larger'],['文件交换','transfer'],['系统设置','settings']]){
      const button=document.createElement('button');button.type='button';button.textContent=label;
      button.onclick=async()=>{
        if(name==='display'){window.cid.display();return}
        button.disabled=true;note.textContent='正在处理…';
        try {
          const r=await fetch('/api/cid-desktop',{method:'POST',body:name,redirect:'error',cache:'no-store'});
          note.textContent=r.status===202?'已发送至桌面':r.status===429?'操作进行中，请稍后重试':'请重新连接桌面';
          if(r.status===202 && ['quick','settings','transfer'].includes(name)) note.textContent='已发送，点击侧边把手返回桌面';
        } catch {note.textContent='连接中断，请重试'}
        finally {button.disabled=false}
      };
      grid.append(button);
    }
    if(window.cid.clipboard){
      const clip=document.createElement('button');clip.type='button';clip.id='cid-clipboard';
      clip.style.cssText='width:100%;margin-top:7px';
      const instructions=document.createElement('small');
      instructions.style.cssText=help.style.cssText;
      function refresh(){
        const on=window.cid.clipboard.enabled();
        clip.setAttribute('aria-pressed',String(on));
        clip.textContent=on?'快捷剪贴板 · 开启':'剪贴板 · 仅手动';
        instructions.textContent=on?'Ctrl+C / V 互传文字、截图和小文件。终端加 Shift。浏览器导出文件时点击文件名保存。':'使用下方 Selkies 原生剪贴板和文件交换。';
      }
      clip.onclick=()=>{window.cid.clipboard.toggle();refresh()};
      refresh();grid.after(clip,instructions);
    }
    section.before(card);
  }
  const observer=new MutationObserver(attach);
  observer.observe(document.documentElement,{subtree:true,childList:true});attach();
})();
