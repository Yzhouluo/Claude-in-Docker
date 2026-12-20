using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

[assembly:AssemblyTitle("Claude-in-Docker")]
[assembly:AssemblyProduct("Claude-in-Docker")]
[assembly:AssemblyDescription("CǐD · 本机桌面")]
[assembly:AssemblyVersion("1.5.1.0")]
[assembly:AssemblyFileVersion("1.5.1.0")]

namespace ClaudeInDocker {
  static class Native {
    [DllImport("shell32.dll",CharSet=CharSet.Unicode)] internal static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
    [DllImport("user32.dll")] internal static extern IntPtr GetSystemMenu(IntPtr hwnd,bool revert);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] internal static extern bool AppendMenu(IntPtr menu,uint flags,UIntPtr id,string caption);
    [DllImport("user32.dll")] internal static extern bool ShowWindowAsync(IntPtr h,int how);
    [DllImport("user32.dll")] internal static extern bool SetForegroundWindow(IntPtr h);
  }

  public partial class DesktopWindow : Form {
#if CID_LAB
    const string TitleText="CǐD · 输入测试";
    const string Origin="http://127.0.0.1:13301";
    const string FolderName="qa";
    const string ProfileName="test-webview";
    const string MutexName=@"Local\ClaudeInDockerInputTest";
#else
    const string TitleText="CǐD · Claude-in-Docker";
    const string Origin="http://127.0.0.1:13300";
    const string FolderName="secrets";
    const string ProfileName="client";
    const string MutexName=@"Local\ClaudeInDockerDesktop";
#endif
    const int MenuQuality=0x2100,MenuFullscreen=0x2110,MenuReconnect=0x2120,MenuLogout=0x2130,MenuAccess=0x2140,MenuTools=0x2150;
    static readonly string AppDir=AppDomain.CurrentDomain.BaseDirectory;
    static readonly string Root=Path.GetFullPath(Path.Combine(AppDir,@"..\.."));
    static readonly string PrivateFolder=Path.Combine(Root,"local",ProfileName);
    readonly WebView2 view = new WebView2();
    readonly Label status=new Label();
    readonly Button retry=new Button();
    bool busy=false,fullscreen=false;
    FormWindowState previous;
    Rectangle bounds;
    public DesktopWindow() {
      Text=TitleText;Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
      StartPosition=FormStartPosition.CenterScreen;MinimumSize=new Size(720,480);
      Width=1320;Height=875;WindowState=FormWindowState.Maximized;
#if CID_LAB
      WindowState=FormWindowState.Normal;Width=1536;Height=1000;
#endif
      BackColor=Color.FromArgb(244,247,250);
      view.Dock=DockStyle.Fill;view.Visible=false;view.AllowExternalDrop=false;
      Controls.Add(view);
      status.Dock=DockStyle.Fill;status.TextAlign=ContentAlignment.MiddleCenter;
      status.Font=new Font("Microsoft YaHei UI",13f);status.ForeColor=Color.FromArgb(33,54,75);
      status.Text="正在连接 Claude-in-Docker…";Controls.Add(status);
      retry.Text="重新连接";retry.AutoSize=true;retry.Visible=false;
      retry.Anchor=AnchorStyles.None;retry.Padding=new Padding(16,6,16,6);
      retry.Click+=async delegate{await Connect();};Controls.Add(retry);retry.BringToFront();
      Shown+=async delegate {
        MenuSetup();ClipCleanup();
#if !CID_LAB
        diskTimer.Tick+=delegate{MonitorDisk();};diskTimer.Start();MonitorDisk();
        FormClosed+=delegate{diskTimer.Dispose();};
#endif
        await Connect();
#if CID_LAB
        if(windowTest)await WindowTest();
        if(clipboardTest)await ClipboardTest();
#endif
      };
      Resize+=delegate {retry.Left=(ClientSize.Width-retry.Width)/2;retry.Top=ClientSize.Height/2+60;};
      view.KeyDown+=delegate(object s,KeyEventArgs e){
        WatchClipKey(e);
        if(e.KeyCode==Keys.F11){e.SuppressKeyPress=e.Handled=true;if(!registeredScreen)BeginInvoke((Action)ToggleScreen);}
        if(e.Control&&e.Alt&&e.KeyCode==Keys.Home){e.SuppressKeyPress=e.Handled=true;if(!registeredDashboard)BeginInvoke((Action)OpenDashboard);}
      };
    }
    void MenuSetup(){
      Native.GetSystemMenu(Handle,true);
      IntPtr m=Native.GetSystemMenu(Handle,false);
      Native.AppendMenu(m,0x800,UIntPtr.Zero,null);
#if !CID_LAB
      Native.AppendMenu(m,0,(UIntPtr)MenuDashboard,"CǐD 控制台…\tCtrl+Alt+Home");
#endif
      Native.AppendMenu(m,0,(UIntPtr)MenuQuality,"画面设置\tCtrl+Alt+Shift+D");
      Native.AppendMenu(m,0,(UIntPtr)MenuFullscreen,"切换全屏\tF11");
      Native.AppendMenu(m,0,(UIntPtr)MenuReconnect,"重新连接");
#if !CID_LAB
      Native.AppendMenu(m,0,(UIntPtr)MenuAccess,"本机凭据和远程验证器…");
      Native.AppendMenu(m,0,(UIntPtr)MenuTools,"检查环境与更新应用…");
#endif
      Native.AppendMenu(m,0,(UIntPtr)MenuLogout,"退出登录\tCtrl+Alt+Shift+L");
    }
    protected override void WndProc(ref Message message) {
      if(message.Msg==0x0006)BindKeys((message.WParam.ToInt64()&0xffff)!=0);
      if(message.Msg==0x0312 && Enabled && GetForegroundWindow()==Handle){
        int id=message.WParam.ToInt32();
        if(id==HotScreen){BeginInvoke((Action)ToggleScreen);return;}
        if(id==HotDashboard||id==HotSpace){BeginInvoke((Action)OpenDashboard);return;}
      }
      if(message.Msg==ConnectMessage&&IsHandleCreated){BeginInvoke((Action)(async delegate{await Connect();}));return;}
      if(message.Msg==0x0112){
        switch(message.WParam.ToInt32()&0xfff0){
          case MenuDashboard:BeginInvoke((Action)OpenDashboard);return;
          case MenuQuality:RunClientAction(true);return;
          case MenuFullscreen:ToggleScreen();return;
          case MenuReconnect:BeginInvoke((Action)(async delegate{await Connect();}));return;
          case MenuAccess:BeginInvoke((Action)(()=>AccessCard()));return;
          case MenuTools:BeginInvoke((Action)(()=>Maintenance()));return;
          case MenuLogout:RunClientAction(false);return;
        }
      }
      base.WndProc(ref message);
    }
    async void RunClientAction(bool quality) {
      if(view.CoreWebView2==null||!IsTrusted(view.Source.AbsoluteUri))return;
      try {await view.CoreWebView2.ExecuteScriptAsync(quality?"window.cid?.display?.()":"window.cid?.logout?.()");}
      catch(InvalidOperationException){}
      catch(COMException){}
    }
    void FullScreen(){
      if(!fullscreen){
        previous=WindowState;bounds=WindowState==FormWindowState.Normal?Bounds:RestoreBounds;
        Rectangle screen=Screen.FromControl(this).Bounds;
        WindowState=FormWindowState.Normal;FormBorderStyle=FormBorderStyle.None;
        Bounds=screen;fullscreen=true;
      }else{
        fullscreen=false;FormBorderStyle=FormBorderStyle.Sizable;
        Bounds=bounds;WindowState=previous;MenuSetup();
      }
      BindKeys(GetForegroundWindow()==Handle);UpdateNativeLabel();
    }
    static bool IsTrusted(string text) {
      Uri uri;
      return Uri.TryCreate(text,UriKind.Absolute,out uri)&&uri.Scheme==Uri.UriSchemeHttp
        &&uri.Host=="127.0.0.1"&&uri.Port==new Uri(Origin).Port&&uri.UserInfo.Length==0;
    }
    static async Task<string> Ticket(){
      string token=File.ReadAllText(Path.Combine(Root,"local",FolderName,"desktop-password")).Trim();
      if(!Regex.IsMatch(token,@"\A[0-9A-Fa-f]{48}\z"))throw new InvalidDataException();
      var req=(HttpWebRequest)WebRequest.Create(Origin+"/cid/ticket");
      req.Proxy=null;req.Method="POST";req.ContentLength=0;req.AllowAutoRedirect=false;
      req.Headers[HttpRequestHeader.Authorization]="Bearer "+token;
      using(var timeout=new CancellationTokenSource(6500))
      using(timeout.Token.Register(req.Abort))
      using(var reply=(HttpWebResponse)await req.GetResponseAsync())
      using(var stream=new StreamReader(reply.GetResponseStream())){
        if(reply.StatusCode!=HttpStatusCode.OK||reply.ContentLength>128)throw new InvalidDataException();
        string data=(await stream.ReadToEndAsync()).Trim();
        if(!Regex.IsMatch(data,@"\A[A-Za-z0-9_-]{43}\z"))throw new InvalidDataException();
        return data;
      }
    }
    void Fail(string message){
      if(IsDisposed)return;
      status.Text=message;view.Visible=false;status.Visible=true;
      retry.Visible=true;retry.Left=(ClientSize.Width-retry.Width)/2;retry.Top=ClientSize.Height/2+60;retry.BringToFront();
    }
    async Task SetUp(){
      Directory.CreateDirectory(PrivateFolder);
      var opt=new CoreWebView2EnvironmentOptions();
      opt.AdditionalBrowserArguments="--no-proxy-server --disable-features=msEdgeTranslate,Translate";
      var env=await CoreWebView2Environment.CreateAsync(null,Path.Combine(PrivateFolder,"profile"),opt);
      await view.EnsureCoreWebView2Async(env);
      CoreWebView2 core=view.CoreWebView2;
      var s=core.Settings;
      s.AreDevToolsEnabled=false;s.AreHostObjectsAllowed=false;s.IsWebMessageEnabled=false;
      s.IsStatusBarEnabled=false;s.IsZoomControlEnabled=false;
      s.IsGeneralAutofillEnabled=false;s.IsPasswordAutosaveEnabled=false;
      s.AreDefaultContextMenusEnabled=false;
      s.AreBrowserAcceleratorKeysEnabled=false;
      s.IsSwipeNavigationEnabled=false;
      s.IsPinchZoomEnabled=false;
      core.NavigationStarting+=delegate(object sender,CoreWebView2NavigationStartingEventArgs a){
        if(!IsTrusted(a.Uri))a.Cancel=true;
      };
      core.NewWindowRequested+=delegate(object sender,CoreWebView2NewWindowRequestedEventArgs a){a.Handled=true;};
      core.PermissionRequested+=delegate(object sender,CoreWebView2PermissionRequestedEventArgs a){a.State=CoreWebView2PermissionState.Deny;};
      core.DownloadStarting+=OnDownload;
      await InstallWindowControls(core);
      core.ContainsFullScreenElementChanged+=delegate{if(fullscreen!=core.ContainsFullScreenElement)FullScreen();};
      core.NavigationCompleted+=delegate(object sender,CoreWebView2NavigationCompletedEventArgs a){
        if(!a.IsSuccess && a.WebErrorStatus!=CoreWebView2WebErrorStatus.OperationCanceled)Fail("本机桌面暂时不可用，请检查 Docker Desktop 和容器状态。");
      };
      core.ProcessFailed+=delegate(object sender,CoreWebView2ProcessFailedEventArgs a){
        if(a.ProcessFailedKind==CoreWebView2ProcessFailedKind.BrowserProcessExited)Fail("窗口组件已停止，请退出并重新打开 CǐD。");
      };
      view.ZoomFactor=1.0;
    }
    // The only permitted downloads are the manual Selkies links issued
    // for an authenticated user. Always ask where to save. No auto-open.
    static bool DownloadLink(string address){
      if(!IsTrusted(address))return false;
      Uri u=new Uri(address);
      return (u.AbsolutePath.StartsWith("/api/files/",StringComparison.Ordinal)
       ||u.AbsolutePath=="/api/file-manager/zip")
       && Regex.IsMatch(u.Query,@"(?:^\?|&)cid_dl=[A-Za-z0-9_-]{43}(?:&|$)");
    }
    void OnDownload(object sender,CoreWebView2DownloadStartingEventArgs a){
      a.Handled=true;
      if(!DownloadLink(a.DownloadOperation.Uri)){a.Cancel=true;return;}
      var def=a.GetDeferral();
      SynchronizationContext.Current.Post(delegate(object _){
        try{
          if(IsDisposed){a.Cancel=true;return;}
          using(var save=new SaveFileDialog()){
            save.Title="CǐD · 从桌面保存文件";
            save.InitialDirectory=Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            string name=Path.GetFileName(a.ResultFilePath);
            foreach(char ch in Path.GetInvalidFileNameChars())name=name.Replace(ch,'_');
            name=Regex.Replace(name,@"[\u202a-\u202e\u2066-\u2069]","_");
            save.FileName=String.IsNullOrWhiteSpace(name)?"download.bin":name;
            save.CheckPathExists=true;save.OverwritePrompt=true;save.RestoreDirectory=true;
            if(save.ShowDialog(this)!=DialogResult.OK){a.Cancel=true;return;}
            // Active Windows content still gets an explicit second confirmation.
            if(Regex.IsMatch(save.FileName,@"\.(exe|com|msi|scr|bat|cmd|ps1|reg|js|vbs|hta|lnk|url|dll|iso|pif|chm|wsf|cpl)$",RegexOptions.IgnoreCase)
               && MessageBox.Show(this,"这个文件可能在 Windows 上执行代码。仍要保存吗？",TitleText,
                    MessageBoxButtons.YesNo,MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2)!=DialogResult.Yes){
              a.Cancel=true;return;
            }
            a.ResultFilePath=save.FileName;
          }
        }catch(Exception){a.Cancel=true;}
        finally{def.Complete();}
      },null);
    }
    static string Shell(){
      string[] candidates={Path.Combine(Root,@"local\tools\shell\pwsh.exe"),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),@"PowerShell\7\pwsh.exe")};
      foreach(string f in candidates)if(File.Exists(f))return f;
      throw new FileNotFoundException();
    }
    static string Prepare(){
#if CID_LAB
      return null;
#else
      // No commands from the page, no automatic image replacement or profile reset.
      var p=new ProcessStartInfo(Shell(),"-NoLogo -NoProfile -NonInteractive -File \""+Path.Combine(Root,@"windows\Ensure-Desktop.ps1")+"\"");
      p.WorkingDirectory=Root;p.UseShellExecute=false;p.CreateNoWindow=true;
      using(var job=Process.Start(p)){
        job.WaitForExit();
        switch(job.ExitCode){
          case 0:return null;
          case 11:return "需要安装 Docker Desktop。请从安装向导检查系统环境。";
          case 12:return "Docker Desktop 暂未就绪。请确认已启动 Linux 容器引擎。";
          case 13:return "未找到完整的 CǐD 桌面。请双击项目目录中的 Setup.cmd。";
          case 14:return "已有另一个目录中的 CǐD 正在使用本机容器，请从原目录启动。";
          case 15:return "当前 SSH 或公网模式与容器不一致。请运行 cid.cmd doctor 核对。";
          case 16:return "本机入口验证失败，未发送登录凭据。请运行 cid.cmd check。";
          case 17:return "网关或桌面未就绪。请检查节点和 Docker Desktop，再重新连接。";
          case 18:return "自动解锁未完成。已保留密钥环。请从 CǐD 控制台检查托管或切换为手动解锁。";
          default:return "暂时无法启动。请等待安装或更新结束，再运行 cid.cmd doctor。";
        }
      }
#endif
    }
    async Task Connect(){
      if(busy)return;busy=true;retry.Visible=false;
      try{
        status.Text="正在检查 Docker 和 CǐD 桌面…\n首次启动 Docker 可能需要一两分钟。";
        status.Visible=true;
        string issue=await Task.Run(new Func<string>(Prepare));
        if(IsDisposed)return;
        if(issue!=null){Fail(issue);return;}
        status.Text="正在连接本机桌面…";
        if(view.CoreWebView2==null)await SetUp();
        string ticket=await Ticket();
        if(IsDisposed)return;
        status.Visible=false;view.Visible=true;
        view.CoreWebView2.Navigate(Origin+"/cid/login#ticket="+ticket+"&replace=yes");
        view.Focus();
      }catch(WebView2RuntimeNotFoundException){Fail("请安装 Microsoft Edge WebView2 Runtime。");}
       catch(FileNotFoundException){Fail("本机组件不完整。请双击项目目录中的 Setup.cmd 检查安装。");}
       catch(Exception e){Fail("无法连接 Claude-in-Docker。请运行 cid.cmd doctor 查看状态。\n"+e.GetType().Name);}
      finally{busy=false;}
    }
    void Maintenance(bool preview=false){
      using(var f=new Form()){
        StyleDialog(f,"维护与更新",660,448);
        LabelAt(f,"维护与更新",24,14,546,40,16,Ink,true);
        LabelAt(f,"查看运行版本，检查网络，或准备下一次应用更新。",25,55,604,28,9.5f,Quiet);
        var choose=new ComboBox{Left=25,Top=105,Width=430,DropDownStyle=ComboBoxStyle.DropDownList,Font=new Font("Microsoft YaHei UI",10f)};
        choose.Items.AddRange(new object[]{"状态与版本","网络和隔离检查","准备 Chrome 更新","准备 Claude Desktop 更新","准备 Claude Code 稳定版更新","准备全部应用更新","备份并应用已准备的版本"});
        choose.SelectedIndex=0;
        var run=ActionAt(f,"开始检查",471,98,164,true);
        var box=new Panel{Left=25,Top=156,Width=610,Height=225,BackColor=Color.White,Padding=new Padding(14)};
        var result=new TextBox{Dock=DockStyle.Fill,Multiline=true,ReadOnly=true,ScrollBars=ScrollBars.Vertical,BorderStyle=BorderStyle.None,
          BackColor=Color.White,ForeColor=Ink,Text=preview?"Chrome    159.0\r\nClaude Code    2.1\r\n桌面运行正常，网络已连接。":"选择一项操作，然后点击右侧按钮。准备更新会下载软件并在后台构建候选镜像。"};
        f.Controls.Add(choose);box.Controls.Add(result);f.Controls.Add(box);
        LabelAt(f,"检查与准备不会关闭桌面。应用更新前请保存工作。",25,391,610,39,9,Quiet);
        f.Shown+=delegate{FitToScreen(f);};if(preview)PreviewDialog(f,"maintenance");
        choose.SelectedIndexChanged+=delegate{run.Text=choose.SelectedIndex<2?"开始检查":choose.SelectedIndex==6?"应用并重启":"准备更新";};
        f.FormClosing+=delegate(object s,FormClosingEventArgs e){if(!run.Enabled)e.Cancel=true;};
        run.Click+=async delegate{
          int index=choose.SelectedIndex;
          string[] commands={"apps list","check","apps upgrade chrome","apps upgrade desktop","apps upgrade cli","apps upgrade all","apps apply"};
          if(index==6&&MessageBox.Show(f,"这将关闭桌面里的应用，备份数据并重启 CǐD。已保存工作并准备切换吗？",
               f.Text,MessageBoxButtons.YesNo,MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2)!=DialogResult.Yes)return;
          choose.Enabled=run.Enabled=false;result.Text=index<2?"正在检查…":"正在处理，请保持 Docker Desktop 运行。下载和构建可能需要几分钟。";
          try{
            var p=new ProcessStartInfo(Shell(),"-NoProfile -NoLogo -NonInteractive -File \""+Path.Combine(Root,"cid.ps1")+"\" "+commands[index]);
            p.WorkingDirectory=Root;p.UseShellExecute=false;p.CreateNoWindow=true;
            p.RedirectStandardOutput=p.RedirectStandardError=true;
            p.StandardOutputEncoding=p.StandardErrorEncoding=System.Text.Encoding.UTF8;
            using(var job=Process.Start(p)){
              var output=job.StandardOutput.ReadToEndAsync();var err=job.StandardError.ReadToEndAsync();
              await Task.WhenAll(output,err);job.WaitForExit();
              if(job.ExitCode!=0)result.Text="未完成，请在项目目录中运行 cid.cmd doctor，检查网络、应用和 Docker 状态。";
              else{
                result.Text=index<2?output.Result.Replace("\r\n","\n").Replace("\n","\r\n"):
                  index==6?"切换完成。关闭本窗口后重新连接。":"候选版本已验证。确认保存工作后，可选择“备份并应用已准备的版本”。";
                result.SelectionStart=0;result.SelectionLength=0;result.ScrollToCaret();
                if(index==6)f.Tag=true;
              }
            }
          }catch{result.Text="无法运行维护工具，请检查安装目录。";}
          finally{choose.Enabled=run.Enabled=true;}
        };
        f.ResumeLayout(true);if(Visible)f.ShowDialog(this);else f.ShowDialog();
        if(f.Tag!=null){
          if(Visible)BeginInvoke((Action)(async delegate{await Connect();}));
          else Process.Start(new ProcessStartInfo(Application.ExecutablePath,"--connect"){UseShellExecute=false});
        }
      }
    }
    [STAThread] public static int Main(string[] args){
      Native.SetCurrentProcessExplicitAppUserModelID("ClaudeInDocker.Desktop."+ProfileName);
      if(args.Length==1 && args[0]=="--self-test"){
        if(DiskLevel(40)!=0||DiskLevel(39.9)!=1||DiskLevel(15)!=1||DiskLevel(14.9)!=2)return 7;
        if(!IsTrusted(Origin+"/")||IsTrusted(Origin+"@example.org/")||IsTrusted("http://127.0.0.1:3000/")||IsTrusted("file:///C:/"))return 3;
        if(!DownloadLink(Origin+"/api/files/file.txt?cid_dl="+new string('a',43))||
           DownloadLink(Origin+"/api/files/file.txt")||DownloadLink(Origin+"/api/other?cid_dl="+new string('x',43)))return 6;
        if(Icon.ExtractAssociatedIcon(Application.ExecutablePath)==null || String.IsNullOrEmpty(CoreWebView2Environment.GetAvailableBrowserVersionString(null)))return 4;
        return File.Exists(Path.Combine(Root,"local",FolderName,"desktop-password"))?0:5;
      }
      if(args.Length==1 && args[0]=="--ui-preview"){
        Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
        AccessCard(true);using(var w=new DesktopWindow()){w.Maintenance(true);w.Backups(null,true);}return 0;
      }
      if(args.Length==1 && args[0]=="--backups-preview"){
        Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
        using(var w=new DesktopWindow())w.Backups(null,false,true);return Environment.ExitCode;
      }
      if(args.Length==1 && args[0]=="--access"){Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);AccessCard();return 0;}
      if(args.Length==1&&(args[0]=="--console"||args[0]=="--console-preview")){
        Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
        using(var window=new DesktopWindow())window.Dashboard(true,args[0]=="--console-preview");
        return 0;
      }
      bool owner;
      using(var guard=new Mutex(true,MutexName,out owner)){
        if(!owner){
          int id=Process.GetCurrentProcess().Id;
          foreach(var p in Process.GetProcessesByName(Process.GetCurrentProcess().ProcessName)){
            if(p.Id!=id&&p.MainWindowTitle.StartsWith(TitleText,StringComparison.Ordinal)){if(p.MainWindowHandle!=IntPtr.Zero){Native.ShowWindowAsync(p.MainWindowHandle,9);Native.SetForegroundWindow(p.MainWindowHandle);
            if(args.Length==1&&args[0]=="--connect")PostMessage(p.MainWindowHandle,ConnectMessage,IntPtr.Zero,IntPtr.Zero);break;}}
          }
          return 0;
        }
        Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new DesktopWindow());
      }
      return 0;
    }
  }
}
