#if CID_LAB
using System;
using System.IO;
using System.Windows.Forms;
using System.Threading.Tasks;
using System.Runtime.InteropServices;
using Microsoft.Web.WebView2.Core;
namespace ClaudeInDocker {
  public partial class DesktopWindow {

    bool windowTest=Array.IndexOf(Environment.GetCommandLineArgs(),"--window-test")>=0;
    int consoleCount;
    async Task MouseTest(string xy){
      foreach(var kind in new[]{"mouseMoved","mousePressed","mouseReleased"}){
        await view.CoreWebView2.CallDevToolsProtocolMethodAsync("Input.dispatchMouseEvent","{\"type\":\""+kind+"\","+xy+(kind=="mouseMoved"?"":",\"button\":\"left\",\"clickCount\":1")+"}");
      }
      await Task.Delay(600);
    }
    async Task ClickTest(string name){
      string args=await view.CoreWebView2.ExecuteScriptAsync("(()=>{const b=document.querySelector('[data-window="+name+"]');b.scrollIntoView({block:'nearest'});const r=b.getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2}})()");
      await MouseTest(args.Trim('{','}'));
    }
    async Task KeyTest(string key){
      for(int i=0;i<15;i++){
        Native.SetForegroundWindow(Handle);Activate();view.Focus();await Task.Delay(180);
        if(GetForegroundWindow()==Handle&&view.ContainsFocus)break;
      }

      File.AppendAllText(Path.Combine(Root,"local","qa","keytrace.log"),key+" registered="+registeredScreen+"/"+registeredDashboard+" active="+(Form.ActiveForm==this)+" foreground="+(GetForegroundWindow()==Handle)+" focused="+view.ContainsFocus+"\n");
      if(GetForegroundWindow()!=Handle||!view.ContainsFocus)throw new InvalidOperationException("foreground");
      SendKeys.SendWait(key);await Task.Delay(750);
    }
    async Task WindowTest(){
      string dir=Path.Combine(Root,"local","qa");
      string log=Path.Combine(dir,"keys.log");
      string stage="login";
      try{
        var core=view.CoreWebView2;
        for(int i=0;i<45;i++){
          await Task.Delay(500);
          if(await core.ExecuteScriptAsync("document.querySelectorAll('aside.sidebar #cid-tools [data-window]').length")=="4")break;
        }
        if(core.Source!=Origin+"/"||await core.ExecuteScriptAsync("!!document.querySelector('[data-window=console]')")!="true")throw new Exception();
        stage="sidebar";
        await Task.Delay(1400);
        await MouseTest("\"x\":10,\"y\":"+await core.ExecuteScriptAsync("Math.floor(innerHeight/2)"));
        await Task.Delay(1000);
        stage="native labels";
        var styles=await core.ExecuteScriptAsync("Array.from(document.querySelectorAll('#cid-tools [data-window]'),b=>{let s=getComputedStyle(b);return [b.textContent,s.visibility,s.opacity,s.color,s.backgroundColor,b.offsetWidth,b.offsetHeight]})");
        File.WriteAllText(Path.Combine(dir,"controls.log"),styles);
        if(await core.ExecuteScriptAsync("Array.from(document.querySelectorAll('#cid-tools [data-window]')).every(b=>b.checkVisibility({opacityProperty:true,visibilityProperty:true})&&b.textContent&&b.offsetWidth>40&&b.offsetHeight>24)")!="true")throw new Exception();
        using(var f=File.Create(Path.Combine(dir,"native.png")))await core.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png,f);
        stage="enter";
        await ClickTest("fullscreen");
        if(!fullscreen||FormBorderStyle!=FormBorderStyle.None)throw new Exception();
        stage="sidebar console";
        await ClickTest("console");
        if(consoleCount!=1)throw new Exception();
        await session.ReturnToTestDesktop();
        stage="exit";
        await ClickTest("fullscreen");
        if(fullscreen||FormBorderStyle!=FormBorderStyle.Sizable)throw new Exception();
        stage="guest focus";
        const string open="document.querySelector('.toggle-handle').getBoundingClientRect().x>20";
        if(await core.ExecuteScriptAsync(open)=="true"){
          string handle=await core.ExecuteScriptAsync("(()=>{const r=document.querySelector('.toggle-handle').getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2}})()");
          await MouseTest(handle.Trim('{','}'));
        }
        await MouseTest("\"x\":640,\"y\":360");
        if(await core.ExecuteScriptAsync(open)=="true")throw new Exception();
        await core.ExecuteScriptAsync("window.testKeys=0;window.addEventListener('keydown',e=>{if(['F11','Home','Space'].includes(e.code))window.testKeys++},true)");
        stage="F11";
        await KeyTest("{F11}");
        if(!fullscreen)throw new Exception();
        stage="ctrl alt home";
        await KeyTest("^%{HOME}");
        if(consoleCount!=2)throw new Exception();
        await session.ReturnToTestDesktop();
        stage="alt space";
        await KeyTest("% ");
        if(consoleCount!=3)throw new Exception();
        await session.ReturnToTestDesktop();
        stage="restore";
        await KeyTest("{F11}");
        if(fullscreen || await core.ExecuteScriptAsync("window.testKeys")!="0")throw new Exception();
        File.WriteAllText(log,"PASS sidebar enter/console/exit, F11, Ctrl+Alt+Home, Alt+Space, F11 restore, 0 guest shortcuts");
      }catch(Exception e){Environment.ExitCode=23;File.WriteAllText(log,"FAIL "+stage+" "+e.GetType().Name+" bind "+registeredScreen+"/"+registeredDashboard+" count "+consoleCount);}
      finally{session.Quit();}
    }
  }
}
#endif
