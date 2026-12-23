using System;
using System.Drawing;
using System.IO;
using System.Threading;
using System.Windows.Forms;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    ClientSession session;
    static string TrayPreference {get{return Path.Combine(PrivateFolder,"tray.off");}}
    static bool KeepTray {get{return !File.Exists(TrayPreference);}}
    static void SaveTray(bool enabled){
      Directory.CreateDirectory(PrivateFolder);
      if(enabled)File.Delete(TrayPreference);
      else if(!File.Exists(TrayPreference))using(File.Open(TrayPreference,FileMode.CreateNew,FileAccess.Write)){}
      if(KeepTray!=enabled)throw new IOException();
    }

    // The tray owns the message loop. Closing the viewer disposes WebView2 and
    // the clipboard hooks, leaving no hidden streaming desktop in the tray.
    sealed partial class ClientSession:ApplicationContext {
      [DllImport("user32.dll")] static extern IntPtr GetLastActivePopup(IntPtr hwnd);
      [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
      [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr h);
      readonly Control dispatcher=new Control();
      readonly ContextMenuStrip menu=new ContextMenuStrip();
      readonly NotifyIcon tray=new NotifyIcon();
      readonly Icon logo=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
      readonly RegisteredWaitHandle[] listeners=new RegisteredWaitHandle[4];
      DesktopWindow desktop;
      IntPtr viewerHandle;
      Form dashboard;
      bool opening,exiting,finished;
      string pendingRoute;
      public ClientSession(EventWaitHandle[] requests){
        dispatcher.CreateControl();
        menu.Items.Add("本机控制台",null,delegate{ShowConsole();});
        menu.Items.Add("打开桌面",null,delegate{ShowDesktop(false);});
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("退出客户端",null,delegate{Quit();});
        tray.Text="CǐD · Claude-in-Docker";
        tray.Icon=logo;tray.ContextMenuStrip=menu;
        tray.MouseDoubleClick+=delegate(object sender,MouseEventArgs e){if(e.Button==MouseButtons.Left)ShowConsole();};
        tray.Visible=KeepTray;
#if CID_LAB
        if(Array.IndexOf(Environment.GetCommandLineArgs(),"--tray-test")<0)tray.Visible=false;
#endif
        for(int i=0;i<requests.Length;i++){
          int kind=i;
          listeners[i]=ThreadPool.RegisterWaitForSingleObject(requests[i],delegate{Post(()=>Request(kind));},null,Timeout.Infinite,false);
        }
      }
      public void Post(Action action){
        try{dispatcher.BeginInvoke((Action)delegate{if(!finished)action();});}
        catch(InvalidOperationException){} // application already exited
      }
      public void Request(int kind){
        if(kind==3)ShowConsole("credentials");else if(kind==1)ShowConsole();else ShowDesktop(kind==2);
      }
      static void Raise(Form f){
        if(f.IsDisposed||!f.IsHandleCreated)return;
        if(f.WindowState==FormWindowState.Minimized)Native.ShowWindowAsync(f.Handle,9);
        var last=GetLastActivePopup(f.Handle);
        if(last==IntPtr.Zero)last=f.Handle;
        if(IsIconic(last))Native.ShowWindowAsync(last,9);
        Native.SetForegroundWindow(last);
      }
      public async void ShowDesktop(bool reconnect){
        if(exiting)return;
        if(desktop==null){
          var w=new DesktopWindow{session=this};
          desktop=w;
          w.HandleCreated+=delegate{Interlocked.Exchange(ref viewerHandle,w.Handle);};
          w.HandleDestroyed+=delegate{Interlocked.Exchange(ref viewerHandle,IntPtr.Zero);};
          w.FormClosed+=delegate{desktop=null;Post(Idle);};
          w.Show();
        }else{
          Raise(desktop);
          if(reconnect||desktop.retry.Visible)await desktop.Connect();
        }
      }
      public void CloseViewer(){if(desktop!=null)desktop.Close();}
      public void DesktopChanged(bool stopped){
        Post(delegate{
          if(desktop==null)return;
          if(stopped)desktop.Fail("桌面已停止。重新连接时会自动启动。");
          else ShowDesktop(true);
        });
      }
      // Console operations never block the desktop WebView thread.
      public void ShowConsole(string page=null){
        if(exiting)return;
        if(dashboard!=null){
          var f=dashboard;
          try{f.BeginInvoke((Action)delegate{
            if(f.IsDisposed)return;
            Raise(f);
            if(IsWindowEnabled(f.Handle)&&page!=null)((Action<string>)f.Tag)(page);
          });}catch(InvalidOperationException){}
          return;
        }
        if(opening){if(page!=null)pendingRoute=page;return;}
        pendingRoute=null;opening=true;
        var thread=new Thread(new ThreadStart(delegate{
          try{
            using(var controller=new DesktopWindow{session=this})controller.Unified(page);
          }catch(Exception){
            Post(()=>MessageBox.Show("无法打开本机控制台，请重新打开客户端。","CǐD",MessageBoxButtons.OK,MessageBoxIcon.Warning));
          }finally{
            Post(delegate{opening=false;dashboard=null;if(exiting&&desktop!=null)desktop.Close();Idle();});
          }
        }));
        thread.SetApartmentState(ApartmentState.STA);thread.Start();
      }
      public void ReturnFocus(Form f){
        // Transfer foreground permission before Windows destroys the console HWND.
        // Never pull focus away from another app or restore a minimized viewer.
        if(GetForegroundWindow()!=f.Handle)return;
        var h=Interlocked.CompareExchange(ref viewerHandle,IntPtr.Zero,IntPtr.Zero);
        if(h!=IntPtr.Zero&&!IsIconic(h)&&IsWindowEnabled(h))Native.SetForegroundWindow(h);
      }
      public void ConsoleReady(Form f){
        Post(delegate{
          opening=false;dashboard=f;
          if(exiting)CloseConsole();
          else if(pendingRoute!=null){var page=pendingRoute;pendingRoute=null;ShowConsole(page);}
        });
      }
      public void PreferenceChanged(){Post(delegate{tray.Visible=KeepTray;Idle();});}
      void Idle(){
        if(opening||dashboard!=null||desktop!=null||finished)return;
        if(exiting||!tray.Visible){finished=true;ExitThread();}
      }
      void CloseConsole(){
        Form f=dashboard;
        try{f.BeginInvoke((Action)delegate{
          if(f.IsDisposed)return;
          if(IsWindowEnabled(f.Handle))f.Close();
          if(f.IsDisposed||!f.Visible||!f.IsHandleCreated)return;
          Raise(f);
          Post(delegate{
            exiting=false;
          });
        });}catch(InvalidOperationException){}
      }
      public void Quit(){
        if(exiting)return;
        if(desktop!=null&&!IsWindowEnabled(desktop.Handle)){Raise(desktop);return;}
        if(dashboard!=null||opening){
          exiting=true;
          if(dashboard!=null)CloseConsole();
          return;
        }
        exiting=true;
        if(desktop!=null)desktop.Close();
        Idle();
      }
      protected override void Dispose(bool disposing){
        if(disposing){
          foreach(var watch in listeners)if(watch!=null)watch.Unregister(null);
          tray.Visible=false;tray.Dispose();menu.Dispose();logo.Dispose();dispatcher.Dispose();
        }
        base.Dispose(disposing);
      }
    }
    static int StartSession(string[] args){
      // An unrecognized invocation must never take over a desktop session.
      int kind=1;
      if(args.Length==1&&args[0]=="--access")kind=3;
      if(args.Length==1&&args[0]=="--desktop")kind=0;
      if(args.Length==1&&args[0]=="--connect")kind=2;
#if CID_LAB
      if(args.Length>0&&(args[0]=="--tray-test"||args[0]=="--window-test"||args[0]=="--clipboard-test"))kind=0;
#endif
      string id;
      using(var sha=SHA256.Create())
        id=MutexName+"."+BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(AppDir.ToUpperInvariant())),0,10);
      // Fixed requests only. No window titles, process discovery, or command strings.
      var requests=new EventWaitHandle[4];
      try{
        for(int i=0;i<requests.Length;i++)requests[i]=new EventWaitHandle(false,EventResetMode.AutoReset,id+"."+i);
        bool owner;
        using(var guard=new Mutex(true,id,out owner)){
          if(!owner){requests[kind].Set();return 0;}
          Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
          using(var app=new ClientSession(requests)){
            app.Post(()=>app.Request(kind));
#if CID_LAB
            if(args.Length==1&&args[0]=="--tray-test")app.Post(app.TestTray);
#endif
            Application.Run(app);
          }
        }
      }finally{foreach(var signal in requests)if(signal!=null)signal.Dispose();}
      return Environment.ExitCode;
    }
  }
}
