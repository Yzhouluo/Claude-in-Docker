using System;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Drawing;
using System.Windows.Forms;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Security.Cryptography;
using System.Reflection;
using System.Security.Principal;
using System.Security.AccessControl;
[assembly:AssemblyTitle("CǐD 安装向导")]
[assembly:AssemblyProduct("Claude-in-Docker")]
[assembly:AssemblyVersion("1.11.0.0")]
[assembly:AssemblyFileVersion("1.11.0.0")]
namespace ClaudeInDocker {
sealed class Setup : Form {
  static readonly string Root=AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
  static string FileAt(string relative){return Path.Combine(Root,relative);}
  static readonly string Local=FileAt("local");
  static readonly Color TextColor=Color.FromArgb(22,39,63), Hint=Color.FromArgb(77,96,120), Blue=Color.FromArgb(22,93,211);
  readonly bool installed=File.Exists(FileAt(@"local\secrets\node.json"));
  readonly bool pending=File.Exists(FileAt(@"local\setup.pending"));
  readonly TextBox node=new TextBox(), pin=new TextBox();
  readonly CheckBox resolve=new CheckBox(),cpu=new CheckBox(),quad=new CheckBox(),mirror=new CheckBox();
  readonly Panel access=new Panel();
  readonly ComboBox zone=new ComboBox();
  readonly CheckBox remote=new CheckBox();
  readonly TextBox domain=new TextBox(),address=new TextBox();
  readonly Panel entry=new Panel(),tracker=new Panel();
  readonly Button action=new Button(),file=new Button(),aux=new Button();
  readonly Label heading=new Label(),sub=new Label(),detail=new Label(),stepTitle=new Label(),hint=new Label();
  readonly ProgressBar progress=new ProgressBar();
  readonly Stopwatch elapsed=new Stopwatch();
  DateTime started;
  readonly System.Windows.Forms.Timer ticker=new System.Windows.Forms.Timer{Interval=1000};
  readonly Label[] phases=new Label[4];
  int error=0;
  bool working=false,done=false;
  string selectedFile=null;
  string lastError=null;
  static Font Face(float size,bool bold=false){return new Font("Microsoft YaHei UI",size,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel);}
  static T Add<T>(Control parent,T c,int l,int t,int w,int h,string text) where T:Control {
    c.SetBounds(l,t,w,h);c.Text=text;parent.Controls.Add(c);return c;
  }
  static Label Caption(Control p,int x,int y,int w,int h,string text,int size=14,bool bold=false,Label label=null){
    var c=label??new Label(); c.AutoSize=false;c.UseMnemonic=false;c.Font=Face(size,bold); c.ForeColor=bold?TextColor:Hint;
    c.TextAlign=ContentAlignment.MiddleLeft;return Add(p,c,x,y,w,h,text);
  }
  static void Btn(Control p,Button b,int x,int y,int w,int h,string text,bool solid=false){
    b.FlatStyle=FlatStyle.Flat;b.FlatAppearance.BorderSize=solid?0:1;
    b.FlatAppearance.BorderColor=Color.FromArgb(193,206,225);b.Cursor=Cursors.Hand;b.Font=Face(15,true);
    b.ForeColor=solid?Color.White:Blue;b.BackColor=solid?Blue:Color.White;
    Add(p,b,x,y,w,h,text);
  }
  static void Option(Control p, CheckBox box,int x,int y,int w,string s){
    box.Font=Face(14);box.AutoSize=false;box.ForeColor=TextColor;Add(p,box,x,y,w,30,s);
  }
  static Panel Box(Control p,TextBox b,int x,int y,int width){
    var edge=Add(p,new Panel(),x,y,width,40,"");
    edge.BackColor=Color.FromArgb(188,203,222);
    var bg=Add(edge,new Panel(),1,1,width-2,38,"");bg.BackColor=Color.White;
    b.Font=Face(16);b.BorderStyle=BorderStyle.None;
    Add(bg,b,10,7,width-24,28,"");
    b.GotFocus+=delegate{edge.BackColor=Blue;};b.LostFocus+=delegate{edge.BackColor=Color.FromArgb(188,203,222);};
    bg.Click+=delegate{b.Focus();};return edge;
  }
  Setup(bool test) {
    SuspendLayout();
    Text="Claude-in-Docker   ·   CǐD";Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
    BackColor=Color.White;Font=Face(15);StartPosition=FormStartPosition.CenterScreen;
    FormBorderStyle=FormBorderStyle.FixedSingle;MaximizeBox=false;ClientSize=new Size(704,565);
    AutoScaleMode=AutoScaleMode.None;
    var logo=Add(this,new PictureBox(),33,25,52,52,"");
    if(File.Exists(FileAt(@"assets\cid-256.png")))logo.Image=Image.FromFile(FileAt(@"assets\cid-256.png"));
    logo.SizeMode=PictureBoxSizeMode.Zoom;
    Caption(this,99,21,460,32,"Claude-in-Docker",23,true);
    Caption(this,100,54,450,22,"CǐD    /    Windows 本机安装",13);
    var link=new LinkLabel();link.LinkColor=Blue;link.LinkBehavior=LinkBehavior.HoverUnderline;
    link.TextAlign=ContentAlignment.MiddleRight;link.LinkClicked+=delegate{Open(FileAt(@"windows\README.md"));};
    Add(this,link,529,33,140,30,"安装帮助");
    var bar=Add(this,new Panel(),0,95,704,1,"");bar.BackColor=Color.FromArgb(223,230,238);
    Caption(this,34,111,640,34,"配置专用节点",22,true,heading);
    Caption(this,35,147,640,27,"第 1 步，共 2 步。下一步可选择公网转发。",14,false,sub);
    Add(this,entry,34,184,636,282,"");
    Caption(entry,0,0,445,27,"节点链接或单节点 JSON",15,true);
    Box(entry,node,1,34,507);node.UseSystemPasswordChar=true;node.MaxLength=8192;
    node.ShortcutsEnabled=true;
    Btn(entry,file,519,34,116,40,"选择 JSON");
    file.Click+=delegate{
      using(var d=new OpenFileDialog{Filter="sing-box 或文本文件|*.json;*.txt|所有文件|*.*",CheckFileExists=true,RestoreDirectory=true}){
        if(d.ShowDialog()!=DialogResult.OK)return;
        if(new FileInfo(d.FileName).Length>524288){Warn("文件过大，请使用单节点文件。");return;}
        selectedFile=d.FileName;node.Clear();node.ClearUndo();node.ReadOnly=true;node.UseSystemPasswordChar=false;
        node.Text="已选择本机文件，点击此处改用链接";file.Text="重新选择";
      }
    };
    node.Click+=delegate{if(selectedFile!=null){selectedFile=null;node.Clear();node.UseSystemPasswordChar=true;node.ReadOnly=false;file.Text="选择 JSON";}};
    Caption(entry,0,82,635,23,"宿主机用 socks5://127.0.0.1:端口，出口随 Windows 代理变化。",13);
    Caption(entry,0,117,253,26,"节点公网 IPv4",15,true);
    Box(entry,pin,1,149,228);pin.MaxLength=15;
    Option(entry,resolve,251,143,379,"自动解析一次并固定地址");
    Caption(entry,268,172,364,29,"通过 Windows 网络向 Cloudflare 查询节点域名",13);
    resolve.CheckedChanged+=delegate{pin.Enabled=!resolve.Checked;};
    Option(entry,mirror,0,213,240,"使用中科大 Debian 镜像");
    Option(entry,quad,254,213,206,"备用 DNS 用 Quad9");
    Option(entry,cpu,464,213,167,"仅使用 CPU");
    Caption(entry,0,248,636,30,"默认尝试 NVIDIA 硬件编码，失败后切回 CPU。不会更改 Windows 系统代理。",13);
    Add(this,tracker,34,186,636,280,"");tracker.BackColor=Color.FromArgb(245,248,253);
    Caption(tracker,20,10,592,36,"准备组件",17,true,stepTitle);
    Add(tracker,progress,22,57,592,8,"");progress.Maximum=8;
    string[] labels={"环境与节点","下载并校验","构建镜像","启动与验证"};
    for(int i=0;i<4;i++)phases[i]=Caption(tracker,20+150*i,74,142,28,labels[i],14,true);
    Caption(tracker,20,112,592,66,"",14,false,detail);
    Caption(tracker,20,186,592,74,"",14,false,hint);
    tracker.Visible=false;
    Add(this,access,34,184,636,282,"");
    access.Visible=false;
    Option(access,remote,0,0,610,"配置公网转发（可选）");
    Caption(access,0,48,628,26,"默认仅本机访问。稍后也可在桌面设置中配置。",14);
    Caption(access,0,91,320,27,"访问域名",15,true);
    Caption(access,360,91,262,27,"中转 VPS 公网 IPv4",15,true);
    Box(access,domain,1,125,336);Box(access,address,360,125,266);
    domain.MaxLength=253;address.MaxLength=15;
    domain.Enabled=address.Enabled=false;
    remote.CheckedChanged+=delegate{domain.Enabled=address.Enabled=remote.Checked;};
    Caption(access,0,188,630,32,"同 IP 时，节点请避开 80、443、14443、17444 端口。",14);
    Caption(access,0,232,110,32,"桌面时区",15,true);
    zone.DropDownStyle=ComboBoxStyle.DropDownList;zone.Font=Face(15);
    Add(access,zone,112,235,515,34,"");
    zone.Items.AddRange(File.ReadAllLines(FileAt(@"windows\zones.txt")));
    zone.SelectedIndex=0;zone.AccessibleName="桌面时区";
    var footer=Add(this,new Panel(),0,480,704,85,"");footer.BackColor=Color.FromArgb(247,249,252);
    Btn(footer,action,504,20,166,44,"下一步",true);
    Btn(footer,aux,34,20,176,44,"Docker 安装说明");
    aux.Click+=delegate{
      if(access.Visible){AccessStep(false);return;}
      if(done)Close();
      else if(error==40)Open("https://developer.microsoft.com/microsoft-edge/webview2/");
      else if(error==50)Open(FileAt(@"local\logs"));
      else Open("https://docs.docker.com/desktop/setup/install/windows-install/");
    };
    action.Click+=async delegate{
       if(done){Open(FileAt(@"dist\windows\CǐD.exe"));Close();return;}
       if(!working&&entry.Visible&&!installed){AccessStep(true);return;}
       if(!working)await BeginSetup();
    };
    ticker.Tick+=delegate{ShowElapsed();};
    FormClosing+=delegate(object s,FormClosingEventArgs e){if(working){e.Cancel=true;WindowState=FormWindowState.Minimized;}};
    FormClosed+=delegate{ticker.Dispose();};
    if(installed&&!test)Existing();
    AcceptButton=action;
    using(Graphics g=CreateGraphics()){
       var wa=Screen.FromControl(this).WorkingArea;
       float k=Math.Min(g.DpiX/96f,Math.Min((wa.Width-36)/704f,(wa.Height-64)/565f));
       if(Math.Abs(k-1f)>.01f){Scale(new SizeF(k,k));ScaleFonts(this,k);}
    }
    ResumeLayout(true);
  }
  void ScaleFonts(Control c,float scale){
    foreach(Control button in c.Controls){
        var old=button.Font;
        button.Font=new Font(old.FontFamily,old.Size*scale,old.Style,old.Unit);
        ScaleFonts(button,scale);
    }
  }
  void AccessStep(bool next){
    entry.Visible=!next;access.Visible=next;
    heading.Text=next?"访问方式与时区":"配置专用节点";
    sub.Text=next?"第 2 步，共 2 步":"第 1 步，共 2 步";
    aux.Text=next?"上一步":"Docker 安装说明";
    action.Text=next?"开始安装":"下一步";
  }
  void Existing(){
    heading.Text=pending?"继续上次安装":"打开本机控制台";
    sub.Text="保留现有节点、工作区和登录资料。";
    entry.Visible=false;tracker.Visible=true;
    stepTitle.Text=pending?"配置已保存，可以接着安装":"已找到本机 CǐD";
    detail.Text=pending?"检查网络和剩余空间，确认后继续。":"在控制台查看容器状态、确认密钥环设置并选择是否进入桌面。";
    hint.Text="当前目录\r\n"+Root;
    done=!pending&&File.Exists(FileAt(@"dist\windows\CǐD.exe"));
    action.Text=pending?"继续安装":done?"打开控制台":"修复客户端";
    if(done)aux.Text="关闭向导";
  }
  static void Open(string path,string args=""){
    try{Process.Start(new ProcessStartInfo(path,args){UseShellExecute=true});}
    catch{MessageBox.Show("无法打开该项目，请检查文件或默认应用。","CǐD");}
  }
  void Warn(string msg){MessageBox.Show(this,msg,"CǐD",MessageBoxButtons.OK,MessageBoxIcon.Information);}
  void ShowElapsed(){
    if(!working || progress.Value==8)return;
    string text="已用时 "+elapsed.Elapsed.ToString(@"hh\:mm\:ss");
    try{
      if(progress.Value<=4){
        DateTime newest=started.AddSeconds(-1);
        long size=0;
        foreach(var dir in new[]{@"desktop\cache",@"desktop\out",@"local\tools"}){
          string path=FileAt(dir);if(!Directory.Exists(path))continue;
          foreach(var f in new DirectoryInfo(path).EnumerateFiles()){
            if(!f.Name.EndsWith(".partial") && f.Name!="go.zip" && f.Name!="PowerShell-7.7.1.zip")continue;
            if((f.Attributes&FileAttributes.ReparsePoint)!=0 || f.CreationTimeUtc<newest)continue;
            if(f.Name=="go.zip" && File.Exists(FileAt(@"local\tools\go\bin\go.exe")))continue;
            newest=f.CreationTimeUtc;
            // Directory enumeration can report zero bytes for an open download.
            using(var stream=f.Open(FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete))size=stream.Length;
          }
        }
        if(size>0)text+="    ·    当前文件已下载 "+(size/1048576d).ToString("0.0")+" MiB";
      }
    }catch(IOException){}catch(UnauthorizedAccessException){}
    hint.Text=text+"\r\n无需输入 Claude 账号或密码，可以最小化此窗口。";
  }
  void Progress(int n,string msg){
    entry.Visible=false;tracker.Visible=true;
    // Suppress the native animation that can lag behind a completed step.
    int step=Math.Max(0,Math.Min(8,n));
    if(progress.Value<step){
      if(step==8)progress.Maximum=9;
      progress.Value=step+1;
    }
    progress.Value=step;
    if(progress.Maximum!=8)progress.Maximum=8;
    heading.Text=n==8?"安装完成":"正在准备桌面";
    sub.Text=n==8?"可以从 Windows 桌面快捷方式打开 CǐD。":"首次构建需要下载软件包，可以最小化窗口，完成前请勿关闭 Docker。";
    stepTitle.Text=(n>=1 && n<=7?n+" / 8    ":"")+msg;
    for(int j=0;j<4;j++)phases[j].ForeColor=n>j*2?Blue:Hint;
    detail.Text=n==8?"工作文件保存在 /workspace。按 Ctrl+C / Ctrl+V 传输文字、截图和小文件。\r\n大文件请使用左侧栏。中文输入模式可在画面设置中切换。":"安装目录\r\n"+Root;
    hint.Text=n==8?"先在控制台确认密钥环和登录凭据，再打开桌面。":"安装期间无须提供 Claude 账号或登录密码。";
    ShowElapsed();
  }
  void Finish(int code){
    ticker.Stop();elapsed.Stop();
    working=false;action.Enabled=true;aux.Enabled=true;UseWaitCursor=false;error=code;
    if(code==0){done=true;Progress(8,"本机桌面已就绪");action.Text="打开控制台";aux.Text="关闭向导";return;}
    heading.Text="安装尚未完成";sub.Text="请按提示调整后重试。不会自动关闭其他项目。";
    action.Text="重试";aux.Text=code==40?"WebView2 官网":code==50?"查看构建日志":"Docker 安装说明";
    if(code==20 && !installed){
       tracker.Visible=false;AccessStep(false);
       Warn(lastError??"请检查节点信息和固定地址。");
    }else{
       stepTitle.Text="需要检查安装环境";
       detail.Text=lastError??"准备失败。请检查网络、文件权限和可用空间。";
       hint.Text="错误代码 "+code+"   ·   不要向他人提供节点、密码或 local 文件夹。";
    }
  }
  void Receive(string line){
    if(line.StartsWith("CID:") || line.StartsWith("ERROR:")){
      int sep=line.IndexOf('|'),n;
      if(sep<0||!int.TryParse(line.Substring(line.IndexOf(':')+1,sep-line.IndexOf(':')-1),out n))return;
      if(line.StartsWith("ERROR:"))lastError=line.Substring(sep+1);
      else Progress(n,line.Substring(sep+1));
    }else if(line.StartsWith("INFO|"))detail.Text=line.Substring(5);
  }
  async Task BeginSetup(){
    string raw="";
    if(!installed&&!File.Exists(FileAt(@"local\secrets\node.json"))){
      try{raw=selectedFile!=null?File.ReadAllText(selectedFile):node.Text.Trim();}
      catch{Warn("无法读取所选文件。");return;}
      if(raw.Length<12 ||raw.Length>524288){Warn("请粘贴节点或选择单节点文件。");return;}
      if(!resolve.Checked && pin.Text!="" && !Regex.IsMatch(pin.Text,@"^\d{1,3}(\.\d{1,3}){3}$")){Warn("请填写节点的公网 IPv4。");return;}
    }
    string args=(resolve.Checked?" -Resolve":pin.Text.Length>0?" -NodeIP "+pin.Text:"")+
       (cpu.Checked?" -Cpu":"")+(mirror.Checked?" -Mirror ustc":"")+(quad.Checked?" -BackupDNS Quad9":"");
    if(!installed){
      string tz=zone.SelectedItem as string;
      if(tz==null||!Regex.IsMatch(tz,@"\A[A-Za-z0-9_+/-]+\z")){Warn("请选择桌面时区。");return;}
      args+=" -TimeZone "+tz;
    }
    if(remote.Checked&&!installed){
      string d=domain.Text.Trim().ToLowerInvariant(),a=address.Text.Trim();
      if(!Regex.IsMatch(d,@"\A[a-z0-9][a-z0-9.-]*\.[a-z]{2,63}\z")||!Regex.IsMatch(a,@"\A[0-9]{1,3}(\.[0-9]{1,3}){3}\z")){
        Warn("请检查域名和 IPv4 地址。");return;
      }
      args+=" -RelayDomain "+d+" -RelayIP "+a;
    }
    access.Visible=false;
    working=true;action.Enabled=false;aux.Enabled=false;lastError=null;UseWaitCursor=true;
    action.Text="正在准备…";
    started=DateTime.UtcNow;elapsed.Restart();ticker.Start();Progress(0,"准备 PowerShell 运行环境");
    try{
       int code=await Task.Run(()=>Run(args,raw));
       raw=null;node.Clear();node.ClearUndo();
       if(code==20 && selectedFile!=null)node.Text="已选择本机文件，点击此处改用链接";
       Finish(code);
    }catch(Exception){Finish(90);}
  }
  static void PrepareLocal(){
     if(!Directory.Exists(Local)){
        var rules=new DirectorySecurity();rules.SetAccessRuleProtection(true,false);
        foreach(var id in new[]{WindowsIdentity.GetCurrent().User,new SecurityIdentifier("S-1-5-18"),new SecurityIdentifier("S-1-5-32-544")}){
           rules.AddAccessRule(new FileSystemAccessRule(id,FileSystemRights.FullControl,InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
        }
        Directory.CreateDirectory(Local,rules);
     }
     if((File.GetAttributes(Local)&FileAttributes.ReparsePoint)!=0)throw new IOException();
  }
  static string Pwsh(){
    string shell=FileAt(@"local\tools\shell\pwsh.exe");
    if(Directory.Exists(Local))PrepareLocal();
    if(File.Exists(shell)){
      foreach(var p in new[]{FileAt(@"local\tools"),Path.GetDirectoryName(shell),shell}){
        if((File.GetAttributes(p)&FileAttributes.ReparsePoint)!=0)throw new IOException();
      }
      return shell;
    }
    string system=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),@"PowerShell\7\pwsh.exe");
    if(File.Exists(system)&&FileVersionInfo.GetVersionInfo(system).FileMinorPart>=4)return system;
    PrepareLocal();
    const string digest="8f4c3878c8da9a5a599c23294fd585ab3c4269a4ec140cf18b7904cdca132a48";
    string zip=FileAt(@"local\tools\PowerShell-7.7.1.zip");
    Directory.CreateDirectory(Path.GetDirectoryName(zip));
    if((File.GetAttributes(Path.GetDirectoryName(zip))&FileAttributes.ReparsePoint)!=0)throw new IOException();
    try{
      ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
      using(var wc=new WebClient()){
        wc.Headers.Add("User-Agent","Claude-in-Docker-Setup");
        wc.DownloadFile("https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/PowerShell-7.7.1-win-x64.zip",zip);
      }
      using(var f=File.OpenRead(zip))using(var sha=SHA256.Create()){
        string actual=BitConverter.ToString(sha.ComputeHash(f)).Replace("-","").ToLowerInvariant();
        if(actual!=digest)throw new InvalidDataException();
      }
      string stage=FileAt(@"local\tools\pwsh-"+Guid.NewGuid().ToString("N"));
      ZipFile.ExtractToDirectory(zip,stage);Directory.Move(stage,Path.GetDirectoryName(shell));
    }finally{if(File.Exists(zip))File.Delete(zip);}
    return shell;
  }
  int Run(string args,string raw){
      string exe=Pwsh();
      string script=FileAt(@"windows\Setup.ps1");
      var psi=new ProcessStartInfo(exe,"-NoLogo -NoProfile -NonInteractive -File \""+script+"\" -Wizard"+args);
      psi.UseShellExecute=false;psi.CreateNoWindow=true;psi.WorkingDirectory=Root;
      psi.RedirectStandardInput=true;psi.RedirectStandardOutput=true;psi.RedirectStandardError=true;
      psi.StandardOutputEncoding=Encoding.UTF8;
      using(var p=new Process{StartInfo=psi}){
        p.ErrorDataReceived+=delegate{};p.Start();p.BeginErrorReadLine();
        p.StandardInput.WriteLine(Convert.ToBase64String(Encoding.UTF8.GetBytes(raw)));p.StandardInput.Close();
        string line;
        while((line=p.StandardOutput.ReadLine())!=null){
          var copy=line;Invoke((Action)(()=>Receive(copy)));
        }
        p.WaitForExit();return p.ExitCode;
      }
  }
  [STAThread] static int Main(string[] args){
    Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
    bool test=args.Length==1 && args[0]=="--preview";
    if(args.Length==1&&args[0]=="--prepare-shell"){try{Pwsh();return 0;}catch{return 2;}}
    bool first;
    using(var m=new Mutex(true,@"Local\ClaudeInDocker.Setup."+test,out first)){
      if(!first)return 2;
      using(var w=new Setup(test)){
        if(test){
          Directory.CreateDirectory(FileAt(@"local\qa"));
          w.ShowInTaskbar=false;w.Opacity=0;w.Show();Application.DoEvents();
          foreach(var view in new[]{"setup","access","progress","ready"}){
            if(view=="access")w.AccessStep(true);else w.access.Visible=false;
            if(view=="progress"){w.working=true;w.action.Text="正在准备…";w.action.Enabled=w.aux.Enabled=false;w.started=DateTime.UtcNow;w.elapsed.Start();w.Progress(4,"构建桌面输入、认证和 Windows 组件");}
            if(view=="ready")w.Finish(0);
            w.Refresh();Application.DoEvents();
            using(var img=new Bitmap(w.Width,w.Height)){
              w.DrawToBitmap(img,new Rectangle(0,0,w.Width,w.Height));
              img.Save(FileAt(@"local\qa\"+view+".png"),System.Drawing.Imaging.ImageFormat.Png);
            }
          }
          return 0;
        }
        Application.Run(w);return 0;
      }
    }
  }
}
}
