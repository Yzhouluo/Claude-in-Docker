#if CID_LAB
using System;
using System.IO;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    sealed partial class ClientSession {
      static async Task WaitUntil(Func<bool> ok,string step){
        for(int n=0;n<200;n++){if(ok())return;await Task.Delay(120);}
        throw new InvalidOperationException(step);
      }
      public async Task ReturnToTestDesktop(){
        await WaitUntil(()=>dashboard!=null,"open console");
        var c=dashboard;
        if(!IsWindowEnabled(desktop.Handle))throw new Exception("Blocked desktop");
        c.BeginInvoke((Action)delegate{c.Close();});
        await WaitUntil(()=>dashboard==null,"close console");
        desktop.Activate();desktop.view.Focus();
      }
      public async void TestTray(){
        var log=Path.Combine(Root,"local","qa","tray-test.log");
        Action<string> write=text=>File.AppendAllText(log,text+"\r\n");
        File.WriteAllText(log,"");
        try{
          if(!tray.Visible||!KeepTray)throw new Exception("default preference");
          await WaitUntil(()=>desktop!=null&&!desktop.busy&&desktop.view.Visible,"real desktop");
          var old=desktop;var handle=old.Handle;
          if(old.view.CoreWebView2.Source!=Origin+"/"&&old.view.CoreWebView2.Source!=Origin+"/index.html")throw new Exception("ticket page visible");
          write("PASS authenticated page visible after ticket redirect");
          old.OpenDashboard();
          await WaitUntil(()=>dashboard!=null,"open dashboard");
          Form control=dashboard;
          if(!IsWindowEnabled(handle))throw new Exception("modal dashboard");
          write("PASS real desktop and independent dashboard");
          using(var second=Process.Start(new ProcessStartInfo(Application.ExecutablePath){UseShellExecute=false})){
            await WaitUntil(()=>second.HasExited,"second process");
          }
          if(control!=dashboard)throw new Exception("duplicate console");
          IntPtr panel=(IntPtr)control.Invoke((Func<IntPtr>)(()=>control.Handle));
          ShowConsole("maintenance");
          await WaitUntil(()=>(bool)control.Invoke((Func<bool>)(()=>((ConsoleHost)control).Route=="maintenance")),"maintenance page");
          if(!IsWindowEnabled(panel))throw new Exception("modal navigation");
          if(!IsWindowEnabled(handle))throw new Exception("maintenance disabled desktop");
          old.Activate();old.view.Focus();
          await WaitUntil(()=>old.view.ContainsFocus,"webview focus");
          string result=await old.view.CoreWebView2.ExecuteScriptAsync("window.location.origin");
          if(!result.Contains(Origin))throw new Exception("WebView");
          write("PASS singleton, desktop interactive during maintenance");
          ShowConsole("home");
          await WaitUntil(()=>(bool)control.Invoke((Func<bool>)(()=>((ConsoleHost)control).Route=="home")),"back to overview");
          old.Close();
          await WaitUntil(()=>desktop==null&&old.IsDisposed,"dispose desktop");
          if(!tray.Visible||dashboard!=control)throw new Exception("console closed with desktop");
          control.BeginInvoke((Action)delegate{control.Close();});
          await WaitUntil(()=>dashboard==null&&!opening,"close dashboard");
          if(!tray.Visible)throw new Exception("tray missing");
          write("PASS viewer disposed, dashboard independent, tray-only");
          using(var primary=Process.Start(new ProcessStartInfo(Application.ExecutablePath){UseShellExecute=false})){
            await WaitUntil(()=>primary.HasExited&&dashboard!=null,"default console");
          }
          if(desktop!=null)throw new Exception("implicit desktop connection");
          write("PASS default launch opens only console");
          var primaryPanel=dashboard;
          primaryPanel.BeginInvoke((Action)delegate{primaryPanel.Close();});
          await WaitUntil(()=>dashboard==null&&!opening,"dismiss default console");
          using(var wake=Process.Start(new ProcessStartInfo(Application.ExecutablePath,"--desktop"){UseShellExecute=false})){
            await WaitUntil(()=>wake.HasExited&&desktop!=null&&!desktop.busy&&desktop.view.Visible,"tray reconnect");
          }
          menu.Items[0].PerformClick();
          await WaitUntil(()=>dashboard!=null,"tray console");
          var another=dashboard;
          if(!IsWindowEnabled(desktop.Handle))throw new Exception("tray blocked desktop");
          Func<bool> toggle=delegate{
            foreach(Control c in another.Controls.Find("KeepTray",true))if(c is CheckBox){
              var box=(CheckBox)c;box.Checked=!box.Checked;return box.Checked;
            }
            throw new Exception("checkbox missing");
          };
          another.Invoke(toggle);
          await WaitUntil(()=>!tray.Visible&&!KeepTray,"disable tray");
          another.Invoke(toggle);
          await WaitUntil(()=>tray.Visible&&KeepTray,"enable tray");
          write("PASS wake, reconnect, tray settings off/on");
          menu.Items[3].PerformClick();
        }catch(Exception e){
          write("FAIL "+e.ToString());Environment.ExitCode=22;
          SaveTray(true);Application.Exit();
        }
      }
    }
  }
}
#endif
