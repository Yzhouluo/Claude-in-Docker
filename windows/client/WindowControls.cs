using System;
using System.IO;
using System.Windows.Forms;
using System.Runtime.InteropServices;
using Microsoft.Web.WebView2.Core;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    [DllImport("user32.dll", SetLastError=true)] static extern bool RegisterHotKey(IntPtr hwnd,int id,uint mod,uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hwnd,int id);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    const int HotScreen=0x383, HotDashboard=0x384, HotSpace=0x385;
    readonly string localScope=Guid.NewGuid().ToString("N");
    bool registeredScreen,registeredDashboard,registeredSpace;
    void BindKeys(bool focused){
      if(!IsHandleCreated)return;
      focused=focused&&Visible&&Enabled&&GetForegroundWindow()==Handle;
      if(registeredScreen)UnregisterHotKey(Handle,HotScreen);
      if(registeredDashboard)UnregisterHotKey(Handle,HotDashboard);
      if(registeredSpace)UnregisterHotKey(Handle,HotSpace);
      registeredScreen=focused&&RegisterHotKey(Handle,HotScreen,0x4000,(uint)Keys.F11);
      registeredDashboard=focused&&RegisterHotKey(Handle,HotDashboard,0x4003,(uint)Keys.Home);
      registeredSpace=focused&&fullscreen&&RegisterHotKey(Handle,HotSpace,0x4001,(uint)Keys.Space);
    }
    protected override void OnActivated(EventArgs e){base.OnActivated(e);BindKeys(true);}
    protected override void OnDeactivate(EventArgs e){BindKeys(false);base.OnDeactivate(e);}
    protected override void OnHandleDestroyed(EventArgs e){RemoveClipboardFormatListener(Handle);BindKeys(false);base.OnHandleDestroyed(e);}
    void OpenDashboard(){
      if(!Visible||!Enabled)return;
#if CID_LAB
      if(windowTest)consoleCount++;
#endif
      if(session!=null)session.ShowConsole();
    }
    void ToggleScreen(){
      if(view.CoreWebView2!=null && view.CoreWebView2.ContainsFullScreenElement){
        RunExitHtml();return;
      }
      FullScreen();
    }
    async void RunExitHtml(){
      try{await view.CoreWebView2.ExecuteScriptAsync("if(document.fullscreenElement)document.exitFullscreen().catch(()=>{});");}
      catch(Exception){}
      if(!IsDisposed&&fullscreen)FullScreen();
    }
    async void UpdateNativeLabel(){
      if(view.CoreWebView2==null)return;
      try{await view.CoreWebView2.ExecuteScriptAsync("window.dispatchEvent(new CustomEvent('cid-window',{detail:"+(fullscreen?"true":"false")+"}))");}
      catch(Exception){}
    }
    async System.Threading.Tasks.Task InstallWindowControls(CoreWebView2 core){
      // Only the native loopback WebView gets this script. No host objects or arbitrary RPC.
      string source;
      using(var reader=new StreamReader(typeof(DesktopWindow).Assembly.GetManifestResourceStream("NativeSidebar.js")))
        source=reader.ReadToEnd().Replace("@ORIGIN@",Origin).Replace("@SCOPE@",localScope);
      core.Settings.IsWebMessageEnabled=true;
      core.WebMessageReceived+=delegate(object sender,CoreWebView2WebMessageReceivedEventArgs e){
        if(!Enabled||!Visible||e.Source!=Origin+"/"||core.Source!=Origin+"/")return;
        string action;
        try{action=e.TryGetWebMessageAsString();}catch(Exception){return;}
        if(action==null||action.Length>56||!action.StartsWith(localScope,StringComparison.Ordinal))return;
        string command=action.Substring(localScope.Length);
        BeginInvoke((Action)delegate{
          if(!Enabled||IsDisposed||!Visible||core.Source!=Origin+"/")return;
          switch(command){
            case "state":UpdateNativeLabel();break;
              case "click-start":BeginMenuCopy(true);break;
              case "click-end":FinishButtonCopy();break;
              case "menu-start":BeginMenuCopy();break;
              case "menu-copy":FinishMenuCopy();break;
            case "fullscreen":ToggleScreen();break;
            case "console":OpenDashboard();break;
            case "minimize":WindowState=FormWindowState.Minimized;break;
            case "disconnect":Close();break;
          }
        });
      };
      await core.AddScriptToExecuteOnDocumentCreatedAsync(source);
    }
  }
}
