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
[assembly:AssemblyVersion("1.13.0.0")]
[assembly:AssemblyFileVersion("1.13.0.0")]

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
    static string Origin;
    static string ReadOrigin(){
      string path=Path.Combine(Root,".env"),port=null;
      if(File.Exists(path))foreach(string line in File.ReadAllLines(path)){
        if(!System.Text.RegularExpressions.Regex.IsMatch(line,@"(?i)^\s*(export\s+)?CID_LOCAL_PORT\b"))continue;
        if(port!=null||!System.Text.RegularExpressions.Regex.IsMatch(line,@"^CID_LOCAL_PORT=(13300|[23][0-9]{4}|4[0-8][0-9]{3})$"))throw new InvalidDataException();
        port=line.Substring("CID_LOCAL_PORT=".Length);
      }
      return "http://127.0.0.1:"+(port??"13300");
    }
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
        MenuSetup();ClipCleanup();ObserveRevision();AddClipboardFormatListener(Handle);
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
      Resize+=delegate{PlaceRetry();};
      Shown+=delegate{AdjustViewer();};
      view.KeyDown+=delegate(object s,KeyEventArgs e){
        WatchClipKey(e);
        if(e.KeyCode==Keys.F11){e.SuppressKeyPress=e.Handled=true;if(!registeredScreen)BeginInvoke((Action)ToggleScreen);}
        if(e.Control&&e.Alt&&e.KeyCode==Keys.Home){e.SuppressKeyPress=e.Handled=true;if(!registeredDashboard)BeginInvoke((Action)OpenDashboard);}
      };
    }
    void PlaceRetry(){
      retry.Left=(ClientSize.Width-retry.Width)/2;
      retry.Top=Math.Min(ClientSize.Height-retry.Height-8,ClientSize.Height/2+status.Font.Height*3);
    }
    int viewerDpi;
    void AdjustViewer(){
      if(IsDisposed||!IsHandleCreated||WindowState==FormWindowState.Minimized)return;
      int dpi=MonitorDpi(this);
      var display=Screen.FromControl(this);
      if(viewerDpi!=dpi){
        viewerDpi=dpi;
        status.Font=new Font("Microsoft YaHei UI",13*dpi/72f,GraphicsUnit.Pixel);
        retry.Font=new Font("Microsoft YaHei UI",10*dpi/72f,GraphicsUnit.Pixel);
        retry.Padding=new Padding(16*dpi/96,6*dpi/96,16*dpi/96,6*dpi/96);
      }
      if(fullscreen)Bounds=display.Bounds;
      else if(WindowState==FormWindowState.Normal&&!display.WorkingArea.IntersectsWith(Bounds))
        Bounds=InsideWorkArea(Bounds,display.WorkingArea);
      PlaceRetry();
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
      Native.AppendMenu(m,0,(UIntPtr)MenuAccess,"密码与验证器…");
      Native.AppendMenu(m,0,(UIntPtr)MenuTools,"系统维护…");
#endif
      Native.AppendMenu(m,0,(UIntPtr)MenuLogout,"退出登录\tCtrl+Alt+Shift+L");
    }
    protected override void WndProc(ref Message message) {
      if(message.Msg==0x031d)ObserveRevision();
      if(message.Msg==0x001c&&message.WParam==IntPtr.Zero)BindKeys(false);
      if(message.Msg==0x0006)BindKeys((message.WParam.ToInt64()&0xffff)!=0);
      if(message.Msg==0x0312 && Enabled && GetForegroundWindow()==Handle){
        int id=message.WParam.ToInt32();
        if(id==HotScreen){BeginInvoke((Action)ToggleScreen);return;}
        if(id==HotDashboard||id==HotSpace){BeginInvoke((Action)OpenDashboard);return;}
      }
      if(message.Msg==0x0112){
        switch(message.WParam.ToInt32()&0xfff0){
          case MenuDashboard:BeginInvoke((Action)OpenDashboard);return;
          case MenuQuality:RunClientAction(true);return;
          case MenuFullscreen:ToggleScreen();return;
          case MenuReconnect:BeginInvoke((Action)(async delegate{await Connect();}));return;
          case MenuAccess:BeginInvoke((Action)(()=>session.ShowConsole("credentials")));return;
          case MenuTools:BeginInvoke((Action)(()=>session.ShowConsole("maintenance")));return;
          case MenuLogout:RunClientAction(false);return;
        }
      }
      base.WndProc(ref message);
      if((message.Msg==0x02E0||message.Msg==0x007E||message.Msg==0x001A)&&IsHandleCreated&&Visible)
        BeginInvoke((Action)AdjustViewer);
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
        Bounds=InsideWorkArea(bounds,Screen.FromRectangle(bounds).WorkingArea);WindowState=previous;MenuSetup();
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
    static async Task<string> LocalLogin(){
      return Origin+"/cid/login#ticket="+await Ticket()+"&replace=yes";
    }
    // Keep the cover in place across the ticket page and its redirect.
    async Task EnterDesktop(){
      view.Visible=false;status.Visible=true;status.Text="正在连接桌面…";
      var core=view.CoreWebView2;
      string url=await LocalLogin();
      if(IsDisposed)return;
      var done=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
      EventHandler<CoreWebView2NavigationCompletedEventArgs> loaded=(sender,a)=>{
        if(!a.IsSuccess){
          if(a.WebErrorStatus!=CoreWebView2WebErrorStatus.OperationCanceled)done.TrySetResult(false);
          return;
        }
        if(core.Source==Origin+"/"||core.Source==Origin+"/index.html")done.TrySetResult(true);
      };
      core.NavigationCompleted+=loaded;
      try{
        core.Navigate(url);
        if(await Task.WhenAny(done.Task,Task.Delay(16000))!=done.Task||!await done.Task){
          Fail("连接超时或凭据已失效，请重新连接。");return;
        }
        if(!IsDisposed){status.Visible=false;view.Visible=true;view.Focus();}
      }finally{if(!IsDisposed)core.NavigationCompleted-=loaded;}
    }
    void Fail(string message){
      if(IsDisposed)return;
      status.Text=message;view.Visible=false;status.Visible=true;
      retry.Visible=true;PlaceRetry();retry.BringToFront();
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
        if(!IsTrusted(a.Uri))a.Cancel=true;else ResetClip();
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
      var p=new ProcessStartInfo(Shell(),"-NoLogo -NoProfile -NonInteractive -File \""+Path.Combine(Root,@"windows\Ensure-Desktop.ps1")+"\" -ExpectedPort "+new Uri(Origin).Port);
      p.WorkingDirectory=Root;p.UseShellExecute=false;p.CreateNoWindow=true;
      using(var job=Process.Start(p)){
        job.WaitForExit();
        switch(job.ExitCode){
          case 0:return null;
          case 11:return "需要安装 Docker Desktop。请从安装向导检查系统环境。";
          case 12:return "Docker Desktop 暂未就绪。请确认已启动 Linux 容器引擎。";
          case 13:return "未找到完整的 CǐD 桌面。请双击项目目录中的 Setup.cmd。";
          case 14:return "已有另一个目录中的 CǐD 正在使用本机容器，请从原目录启动。";
          case 15:return "当前 SSH 或公网模式与容器不一致。请检查访问设置。";
          case 16:return "本机入口验证失败，未发送登录凭据。请在控制台检查网络隔离。";
          case 17:return "网关或桌面未就绪。请检查节点和 Docker Desktop，再重新连接。";
          case 18:return "自动解锁未完成。已保留密钥环。请在控制台查看密钥环设置。";
          default:return "暂时无法启动。请等安装或更新结束后重试。";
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
        await EnterDesktop();
      }catch(WebView2RuntimeNotFoundException){Fail("请安装 Microsoft Edge WebView2 Runtime。");}
       catch(FileNotFoundException){Fail("本机组件不完整。请双击项目目录中的 Setup.cmd 检查安装。");}
       catch(Exception){Fail("连接失败。请检查 Docker Desktop 和代理节点，再重试。");}
      finally{busy=false;}
    }
    [System.Runtime.InteropServices.DllImport("advapi32.dll", SetLastError=true)]
    static extern bool GetKernelObjectSecurity(IntPtr h,uint flags,byte[] data,uint size,out uint length);
    [System.Runtime.InteropServices.DllImport("advapi32.dll", SetLastError=true)]
    static extern bool SetKernelObjectSecurity(IntPtr h,uint flags,byte[] data);
    static void ProtectClient(){
      var path=Path.Combine(Root,@"local\hostrun\sid");
      if(!File.Exists(path))return;
      var sid=new System.Security.Principal.SecurityIdentifier(File.ReadAllText(path).Trim());
      if(sid.IsWellKnown(System.Security.Principal.WellKnownSidType.LocalSystemSid)||!sid.IsAccountSid()||
         sid.Equals(System.Security.Principal.WindowsIdentity.GetCurrent().User))throw new InvalidDataException();
      using(var proc=System.Diagnostics.Process.GetCurrentProcess()){
        uint n;var acl=new byte[65536];
        if(!GetKernelObjectSecurity(proc.Handle,4,acl,(uint)acl.Length,out n))throw new System.ComponentModel.Win32Exception();
        var sd=new System.Security.AccessControl.RawSecurityDescriptor(acl,0);
        sd.DiscretionaryAcl.InsertAce(0,new System.Security.AccessControl.CommonAce(
          System.Security.AccessControl.AceFlags.None,System.Security.AccessControl.AceQualifier.AccessDenied,
          0x1fffff,sid,false,null));
        var result=new byte[sd.BinaryLength];sd.GetBinaryForm(result,0);
        if(!SetKernelObjectSecurity(proc.Handle,4,result))throw new System.ComponentModel.Win32Exception();
      }
    }
    [STAThread] public static int Main(string[] args){
      try{ProtectClient();}catch{MessageBox.Show("无法保护控制台进程，请检查工作账户和本机权限。","CǐD");return 17;}
#if !CID_LAB
      try{Origin=ReadOrigin();}catch{
        if(args.Length==0||args[0]!="--self-test")MessageBox.Show("无法确定本机入口。请用安装向导检查本机端口。","CǐD");
        return 16;
      }
#endif
      Native.SetCurrentProcessExplicitAppUserModelID("ClaudeInDocker.Desktop."+ProfileName);
      if(args.Length==1 && args[0]=="--self-test"){
        if(DiskLevel(40)!=0||DiskLevel(39.9)!=1||DiskLevel(15)!=1||DiskLevel(14.9)!=2)return 7;
        if(!IsTrusted(Origin+"/")||IsTrusted(Origin+"@example.org/")||IsTrusted("http://127.0.0.1:3000/")||IsTrusted("file:///C:/"))return 3;
        if(!DownloadLink(Origin+"/api/files/file.txt?cid_dl="+new string('a',43))||
           DownloadLink(Origin+"/api/files/file.txt")||DownloadLink(Origin+"/api/other?cid_dl="+new string('x',43)))return 6;
        if(Icon.ExtractAssociatedIcon(Application.ExecutablePath)==null || String.IsNullOrEmpty(CoreWebView2Environment.GetAvailableBrowserVersionString(null)))return 4;
        return File.Exists(Path.Combine(Root,"local",FolderName,"desktop-password"))?0:5;
      }
      if(args.Length==1 && args[0]=="--maintenance-test"){
        Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
        Directory.CreateDirectory(Path.Combine(Root,"local","qa"));
        using(var w=new DesktopWindow())w.Maintenance(false,true);
        return Environment.ExitCode;
      }
      if(args.Length==1 && (args[0]=="--ui-preview"||args[0]=="--layout-test")){
        Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
        return PreviewConsole(args[0]=="--layout-test");
      }
      if(args.Length==1 && args[0]=="--backups-preview"){
        Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
        using(var w=new DesktopWindow())w.Backups(null,false,true);return Environment.ExitCode;
      }
      if(args.Length==1&&(args[0]=="--console-preview"||args[0]=="--console-demo")){
        Directory.CreateDirectory(Path.Combine(Root,"local","qa"));
        Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
        using(var window=new DesktopWindow())window.Dashboard(true,true,args[0]=="--console-demo");
        return Environment.ExitCode;
      }
      return StartSession(args);
    }
  }
}
