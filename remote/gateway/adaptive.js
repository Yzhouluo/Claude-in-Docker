// Coexist with Selkies' path congestion controller. We adjust the frame-rate
// ceiling only, never fake the DPR or keep reducing a static desktop.
function cidAdapt(state, sample) {
  if (!sample || !sample.active || sample.fps < 12 || !Number.isFinite(sample.p95) ||
      !Number.isFinite(sample.drops) || state.mode === "manual") {
    state.bad = state.good = 0;
    return false;
  }
  const rates = state.rates, target = rates[state.level];
  const slow = sample.p95 > 2200 / target && sample.fps >= target * .50 && sample.fps < target * .90;
  const down = sample.drops >= .04 || slow;
  const up = sample.drops < .006 && sample.p95 < 1600 / target && sample.fps > target * .88;
  state.bad = down ? state.bad + 1 : 0;
  state.good = up ? state.good + 1 : 0;
  const next = state.bad >= 3 ? Math.max(0, state.level - 1) :
               state.good >= 6 ? Math.min(rates.length - 1, state.level + 1) : state.level;
  if (state.level === next) return false;
  state.level = next; state.good = state.bad = 0;
  return true;
}
if (typeof module !== "undefined") module.exports=cidAdapt;
if (typeof window !== "undefined") (() => {
  "use strict";
  const remote=location.protocol==="https:";
  const saved=localStorage.getItem("cid.quality");
  const labels={auto:"自动",text:"文字优先",smooth:"流畅优先",manual:"手动"};
  let mode=Object.hasOwn(labels,saved)?saved:"auto";
  let state,activeVideo,base,previous,view,report,started,intervals=[],frames=0,quietUntil=0;
  function configure(){
    const rates=mode==="text"?[24,30,45,60]:remote?[24,30,45,60]:mode==="smooth"?[30,45,60,90,120]:[24,30,45,60,90];
    state={rates,mode,bad:0,good:0,level:rates.length-1};
  }
  function apply(full=false){
    if (mode==="manual")return;
    const settings={framerate:state.rates[state.level]};
    if (full) {
      settings.rate_control_mode="crf";
      settings.video_crf=mode==="text"?11:mode==="smooth"?17:remote?16:14;
      settings.video_bitrate=remote?28000:80000;
    }
    window.postMessage({type:"settings",settings},location.origin);
  }
  configure();
  function clear(){
    frames=0;intervals=[];previous=0;started=performance.now();
    base=activeVideo?.getVideoPlaybackQuality?.();
  }
  function begin(v){
    if (!(v instanceof HTMLVideoElement) || !v.requestVideoFrameCallback || v===activeVideo || v.videoWidth<300) return;
    activeVideo=v;clear();quietUntil=performance.now()+6000;
    let initialized=false;
    function frame(now){
      if (v!==activeVideo || !v.isConnected) {if(v===activeVideo)activeVideo=null;return;}
      if(!initialized){initialized=true;apply(true)}
      if (previous && intervals.length<1500)intervals.push(now-previous);
      frames++;previous=now;
      v.requestVideoFrameCallback(frame);
    }
    v.requestVideoFrameCallback(frame);
  }
  for(const e of ["playing","loadeddata","resize"]) document.addEventListener(e,ev=>begin(ev.target),true);
  function suspend(){quietUntil=performance.now()+6000;clear();state.good=state.bad=0;}
  window.addEventListener("resize",suspend);
  document.addEventListener("visibilitychange",suspend);
  function toggle(){
    if(view){view.remove();view=null;return}
    view=document.createElement("div");
    view.setAttribute("role","dialog");view.setAttribute("aria-label","显示设置");
    view.style.cssText="position:fixed;z-index:2147483647;right:16px;top:16px;width:min(310px,90vw);padding:18px;box-sizing:border-box;background:#14242df2;color:#fff;border-radius:14px;box-shadow:0 8px 32px #0004;font:14px/1.6 system-ui;pointer-events:auto";
    const head=document.createElement("strong");head.textContent="显示设置";view.append(head);
    const summary=document.createElement("p");summary.style.whiteSpace="pre-line";summary.textContent=report||"等待有效的视频样本";view.append(summary);
    function button(label,act){
      const el=document.createElement("button");el.type="button";el.textContent=label;
      el.style.cssText="border:1px solid #84a29d;border-radius:6px;padding:6px 10px;margin:3px;background:#243d46;color:white;cursor:pointer;font:inherit";
      el.onclick=act;view.append(el);
    }
    for(const [key,label] of Object.entries(labels)){
      button((mode===key?"✓ ":"")+label,()=>{mode=key;localStorage.setItem("cid.quality",mode);configure();suspend();apply(true);toggle();toggle()});
    }
    view.append(document.createElement("hr"));
    if (window.cid.input) {
      button(window.cid.input.enabled()?"中文输入 · 本机选词":"中文输入 · 兼容模式",()=>{
        window.cid.input.toggle();toggle();toggle();
      });
      const note=document.createElement("div");
      note.textContent=window.cid.input.enabled()?"只发送已确认的文字，点击切换为 Selkies 原生输入。":"使用 Selkies 原生输入，点击恢复整段提交。";
      note.style.cssText="color:#c6d5df;font-size:12px;margin:4px 4px 10px";
      view.append(note);
    }
    button("退出登录",window.cid.logout);button("关闭",toggle);
    for(const evt of ["mousedown","pointerdown","click","touchstart","wheel"])view.addEventListener(evt,e=>e.stopPropagation());
    document.body.appendChild(view);
  }
  addEventListener("keydown",e=>{
    if(e.ctrlKey && e.altKey && e.shiftKey && e.code==="KeyD"){e.preventDefault();e.stopImmediatePropagation();toggle()}
  },true);
  window.cid.display=toggle;
  setInterval(()=>{
    const v=activeVideo;
    if(!v || !v.isConnected){document.querySelectorAll("video").forEach(begin);return;}
    const now=performance.now(), q=v.getVideoPlaybackQuality?.();
    const total=q&&base?q.totalVideoFrames-base.totalVideoFrames:0;
    const drops=total>0?Math.max(0,(q.droppedVideoFrames-base.droppedVideoFrames)/total):NaN;
    const fps=1000*frames/Math.max(1,now-started);
    intervals.sort((a,b)=>a-b);
    const p95=intervals[Math.floor(intervals.length*.95)];
    const active=!document.hidden && now>quietUntil && now-started>4000 && now-started<8000 && frames>=60;
    if(cidAdapt(state,{active,drops,fps,p95}))apply();
    const fmt=n=>Number.isFinite(n)?n.toFixed(1):"—";
    report=v.videoWidth+" × "+v.videoHeight+" · DPR "+devicePixelRatio+
      "\n"+(active?fmt(fps)+" FPS · P95 "+fmt(p95)+" ms":"静止或采样中")+
      "\n丢帧 "+fmt(drops*100)+"%"+(mode==="manual"?"":" · 上限 "+state.rates[state.level]+" FPS");
    if(view)view.querySelector("p").textContent=report;
    clear();
  },5000);
})();
