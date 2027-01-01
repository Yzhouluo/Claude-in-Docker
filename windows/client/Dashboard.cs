using System;
using System.Diagnostics;
using System.IO;
using System.Drawing;
using System.Windows.Forms;
using System.Runtime.InteropServices;
using System.Collections.Generic;
using System.Web.Script.Serialization;
using System.Text;
using System.Threading.Tasks;
using System.Security.Cryptography;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    const int MenuDashboard=0x2160;
    readonly Timer diskTimer=new Timer{Interval=60000};
    int warned;
    internal static int DiskLevel(double gib){return gib<15?2:gib<40?1:0;}
    // Never substitute the project drive, the Linux df value or a VHD maximum.
    static string ReadSpace(out int level) {
      level=0;
      try {
        string dir=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),@"Docker\wsl");
        string settings=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),@"Docker\settings-store.json");
        if(File.Exists(settings)){
          var map=new JavaScriptSerializer().Deserialize<Dictionary<string,object>>(File.ReadAllText(settings));
          object v;
          foreach(string name in new[]{"DataFolder","DiskImageLocation","dataFolder","diskImageLocation"}){
            if(map.TryGetValue(name,out v)&&v is string&&!String.IsNullOrWhiteSpace((string)v)){
              dir=(string)v;break;
            }
          }
        }
        if(!Path.IsPathRooted(dir)||dir.StartsWith(@"\")||dir.Length<3||dir[1]!=':')throw new IOException();
        foreach(string rel in new[]{@"disk\docker_data.vhdx",@"docker_data.vhdx",@"wsl\disk\docker_data.vhdx",@"data\ext4.vhdx",""}){
          var path=Path.GetFullPath(Path.Combine(dir,rel));
          if(!File.Exists(path)||!path.EndsWith(".vhdx",StringComparison.OrdinalIgnoreCase))continue;
          for(var part=path;part!=null;part=Path.GetDirectoryName(part)){
            if((File.GetAttributes(part)&FileAttributes.ReparsePoint)!=0)throw new IOException();
          }
          var drive=new DriveInfo(Path.GetPathRoot(path));
          double gib=drive.AvailableFreeSpace/1073741824.0;
          level=DiskLevel(gib);
          return drive.Name.Substring(0,2)+"   可用 "+gib.ToString("N1")+" GiB    /    "+(drive.TotalSize/1073741824.0).ToString("N1")+" GiB";
        }
      }catch{}
      return "未定位 Docker 数据盘，请检查 Docker Desktop";
    }
    void MonitorDisk(){
      int risk;string info=ReadSpace(out risk);
      Text=TitleText+(risk>0?"    ·    磁盘空间不足":"");
      if(risk>warned){
        warned=risk;
        MessageBox.Show(this,info+"\n请及时腾出磁盘空间。可在文件管理器的容量提示中核对两个磁盘。",risk==2?"CǐD · 剩余不足 15 GiB":"CǐD · 剩余不足 40 GiB",MessageBoxButtons.OK,MessageBoxIcon.Warning);
      }
      warned=risk;
    }
    static string Recovery(){
      string dir=Path.Combine(Root,"local",FolderName);
      string id=File.ReadAllText(Path.Combine(dir,"machine-id")).Trim();
      byte[] key=ProtectedData.Unprotect(Convert.FromBase64String(File.ReadAllText(Path.Combine(dir,"keyring.dpapi"))),
                      Encoding.ASCII.GetBytes("CID-keyring-v1|"+id),DataProtectionScope.CurrentUser);
      try {return Encoding.ASCII.GetString(key);}finally{Array.Clear(key,0,key.Length);}
    }
    static Label LabelAt(Control f,string text,int x,int y,int w,int h,float pt,Color color,bool bold=false){
      var l=new Label{Text=text,Left=x,Top=y,Width=w,Height=h,AutoEllipsis=true,UseMnemonic=false,TextAlign=ContentAlignment.MiddleLeft,
        Font=new Font("Microsoft YaHei UI",pt,bold?FontStyle.Bold:FontStyle.Regular),ForeColor=color};
      f.Controls.Add(l);
      return l;
    }
    // WinForms draws disabled flat buttons with system gray text even on blue.
    // Give each unavailable action a neutral surface and keep active checks legible.
    static void StyleAction(Button b,bool primary){
      b.BackColor=primary?Color.FromArgb(24,94,197):Color.White;
      b.ForeColor=primary?Color.White:Color.FromArgb(25,53,88);
      b.FlatAppearance.BorderColor=primary?b.BackColor:Border;
      b.FlatAppearance.MouseOverBackColor=primary?Color.FromArgb(15,78,169):Color.FromArgb(232,242,255);
      b.FlatAppearance.MouseDownBackColor=primary?Color.FromArgb(11,66,142):Color.FromArgb(217,233,255);
    }
    static Button ActionAt(Control f,string text,int x,int y,int w,bool primary=false){
      var b=new ConsoleButton{Text=text,Left=x,Top=y,Width=w,Height=38,FlatStyle=FlatStyle.Flat,Cursor=Cursors.Hand};
      StyleAction(b,primary);
      f.Controls.Add(b);return b;
    }
    static async Task<string[]> InvokeControl(string op,string file=null){
      var p=new ProcessStartInfo(Shell(),"-NoProfile -NonInteractive -NoLogo -File \""+Path.Combine(Root,file??@"windows\Console.ps1")+"\" "+(file==null?"-Action ":"")+op);
      p.WorkingDirectory=Root;p.UseShellExecute=false;p.CreateNoWindow=true;
      p.RedirectStandardOutput=p.RedirectStandardError=true;
      p.StandardOutputEncoding=p.StandardErrorEncoding=Encoding.UTF8;
      using(var job=Process.Start(p)){
        var output=job.StandardOutput.ReadToEndAsync();var errors=job.StandardError.ReadToEndAsync();
        await Task.WhenAll(output,errors);job.WaitForExit();
        var lines=output.Result.Split(new[]{'\r','\n'},StringSplitOptions.RemoveEmptyEntries);
        if(job.ExitCode==0&&file!=null)return output.Result.Trim().Split('|');
        if(job.ExitCode!=0&&file=="cid.ps1"&&op.StartsWith("hostrun ")){
          string error=errors.Result+" "+output.Result;
          string reason=error.Contains("operation.lock")?"另一项维护操作正在进行，请稍后重试。":
            error.Contains("canceled")||error.Contains("取消")?"未确认管理员授权。":
            error.Contains("relay")||error.Contains("Relay")?"请检查公网转发服务和验证器配置。":
            error.Contains("worker.log")?"Windows 配对失败，请查看 local\\hostrun\\worker.log。":
            error.Contains("SSH key")?"无法生成密钥，请检查 Windows OpenSSH 客户端。":
            error.Contains("Host SSH check")?"桌面无法连接宿主机，已请求撤销授权。":
            error.Contains("Docker")?"请检查 Docker Desktop 和桌面容器状态。":
            "SSH 操作失败，请检查管理员授权和桌面状态。";
          throw new InvalidOperationException(reason);
        }
        if(job.ExitCode!=0||lines.Length!=4)throw new InvalidOperationException();
        return lines;
      }
    }
    void Dashboard(bool standalone,bool preview=false,bool demo=false){
      var f=new ConsoleForm();
      var timer=new Timer{Interval=30000};
      f.Disposed+=delegate{timer.Dispose();};
      {
        StyleDialog(f,"本机控制台",616,536);
        f.MinimizeBox=standalone;
        var ink=Ink;var muted=Quiet;var blue=Accent;
        LabelAt(f,"桌面",24,8,270,37,16,ink,true);
        var mode=LabelAt(f,"本机控制台",25,47,274,24,9,muted);
        var browser=ActionAt(f,"浏览器打开",306,23,138);
        browser.Name="OpenBrowser";
        var connect=ActionAt(f,"连接桌面",454,23,138,true);
        var card=Card(f,24,81,568,192);
        var values=new Label[4];var names=new[]{"虚拟桌面","网络代理","登录密钥环","Windows 数据盘"};
        for(int i=0;i<4;i++){
          if(i>0)card.Controls.Add(new Panel{Left=18,Top=6+i*41,Height=1,Width=532,BackColor=Color.FromArgb(234,239,246)});
          LabelAt(card,names[i],18,11+i*41,120,32,9.5f,muted);
          values[i]=LabelAt(card,"正在读取…",142,11+i*41,i==1||i==2?290:410,32,9.5f,ink,true);
        }
        var nodes=ActionAt(card,"管理节点",444,51,106);
        nodes.Height=33;
        var diskNote=LabelAt(card,"",142,167,406,19,8.6f,muted);
        var start=ActionAt(f,"启动",24,295,132);
        var stop=ActionAt(f,"停止",169,295,132);
        var restart=ActionAt(f,"重启",314,295,132);
        var refresh=ActionAt(f,"刷新状态",459,295,133);
        var ring=ActionAt(card,"解锁设置",444,92,106);
        ring.Height=33;
        stop.ForeColor=Color.FromArgb(157,54,46);
        var info=LabelAt(f,"正在获取桌面状态…",26,474,564,43,9,blue);
        var preferences=Card(f,24,347,568,118);
        var winV=new CheckBox{Text="将文字和图片加入 Win+V 历史",Checked=IncludeHistory,
          Left=16,Top=39,Width=302,Height=32,ForeColor=ink,Cursor=Cursors.Hand};
        preferences.Controls.Add(winV);
        var rightPaste=new CheckBox{Text="右键预载文字和图片（打开即传入）",
          Checked=File.Exists(MenuFlag),Left=16,Top=74,Width=300,Height=33,ForeColor=ink,Cursor=Cursors.Hand,TabIndex=2};
        preferences.Controls.Add(rightPaste);
        var clickCopy=new CheckBox{Text="同步按钮复制的文字",Checked=File.Exists(ClickFlag),
          Left=322,Top=74,Width=234,Height=33,ForeColor=ink,Cursor=Cursors.Hand,TabIndex=3};
        preferences.Controls.Add(clickCopy);
        bool savingClick=false;
        clickCopy.CheckedChanged+=delegate{
          if(preview||savingClick)return;
          try{SaveClipOption(ClickFlag,clickCopy.Checked);}
          catch{savingClick=true;clickCopy.Checked=File.Exists(ClickFlag);savingClick=false;info.Text="无法保存按钮复制设置。";info.ForeColor=Color.Firebrick;}
        };
        bool savingPaste=false;
        rightPaste.CheckedChanged+=delegate{
          if(preview||savingPaste)return;
          try{SaveClipOption(MenuFlag,rightPaste.Checked);}
          catch{savingPaste=true;rightPaste.Checked=File.Exists(MenuFlag);savingPaste=false;info.Text="无法保存右键粘贴设置。";info.ForeColor=Color.Firebrick;}
        };
        var relay=ActionAt(preferences,"公网转发设置",319,38,242);
        relay.Height=34;

        bool savingHistory=false;
        winV.CheckedChanged+=delegate{
          if(preview||savingHistory)return;
          try{SaveClipOption(HistoryFlag,winV.Checked);}
          catch{savingHistory=true;winV.Checked=IncludeHistory;savingHistory=false;info.Text="无法保存 Win+V 设置。";info.ForeColor=Color.Firebrick;}
        };
        var keep=new CheckBox{Name="KeepTray",Text="关闭窗口后驻留系统托盘",Checked=demo||KeepTray,Left=16,Top=7,Width=302,Height=32,
          ForeColor=ink,Cursor=Cursors.Hand,UseVisualStyleBackColor=true,TabIndex=0};
        winV.TabIndex=1;
        preferences.Controls.Add(keep);
        var trayHint=LabelAt(preferences,"",322,2,232,28,8.6f,muted);
        trayHint.TextAlign=ContentAlignment.MiddleRight;
        Action trayText=delegate{trayHint.Text=keep.Checked?"双击托盘图标打开控制台":"关闭所有窗口后退出客户端";};
        bool reverting=false;
        keep.CheckedChanged+=delegate{
          if(reverting||preview)return;
          try{
            SaveTray(keep.Checked);trayText();
            if(session!=null)session.PreferenceChanged();
          }catch{
            reverting=true;keep.Checked=demo||KeepTray;reverting=false;trayText();
            info.Text="无法保存托盘设置。请检查目录的写入权限。";info.ForeColor=Color.Firebrick;
          }
        };
        bool openingBrowser=false,working=false,ready=false,changing=false,known=false,stopped=false;
        Action actions=delegate{
          start.Enabled=!working&&!ready;
          stop.Enabled=restart.Enabled=!working&&known&&!stopped;
          refresh.Enabled=ring.Enabled=relay.Enabled=!working;
          connect.Enabled=!changing;
          browser.Enabled=!working&&(ready||stopped);
          nodes.Enabled=!changing;
        };
        actions();
        Func<string,Task> run=async op=>{
          if(working||f.IsDisposed)return;
          working=true;changing=op!="status";
          actions();
          info.ForeColor=blue;
          int level=0;values[3].Text=demo?"D:    可用 268 GiB    /    512 GiB":ReadSpace(out level);
          values[3].ForeColor=level==0?ink:Color.Firebrick;
          diskNote.Text=level==2?"空间紧张，请立即清理数据盘":level==1?"可用不足 40 GiB，请及时腾出空间":"剩余不足 40 GiB 时提醒";
          if(changing)info.Text=op=="stop"?"正在停止桌面…":op=="restart"?"正在重启桌面…":op=="start"?"正在启动桌面…":"正在更新解锁设置…";
          try{
            var lines=demo?new[]{"运行正常    ·    8 GiB 上限","运行正常  ·  VLESS Reality","手动解锁","仅本机访问"}:await InvokeControl(op);
            if(f.IsDisposed)return;
            for(int i=0;i<3;i++){
              values[i].Text=System.Text.RegularExpressions.Regex.Replace(lines[i],@"\s*·\s*","  ·  ")
                .Replace("运行正常","运行中").Replace("免密 sudo","Linux 管理员免密")
                .Replace("跟随宿主机代理","跟随 Windows").Replace("Windows 托管","自动解锁").Replace("待启动","启动后生效")
                .Replace("正在启动或需检查","尚未就绪");
              values[i].ForeColor=lines[i].Contains("正常")||lines[i].Contains("已解锁")?Color.FromArgb(13,115,91):ink;
            }
            mode.Text=(demo?"127.0.0.1:32618":new Uri(Origin).Authority)+"   /   "+lines[3];
            ready=lines[0].Contains("正常")&&lines[1].Contains("正常");
            known=true;stopped=lines[0].StartsWith("已停止")&&lines[1].StartsWith("已停止");
            info.Text=op=="disable"?"已关闭自动解锁。下次启动时需手动解锁。":
              ready?"F11 全屏　·　Ctrl + Alt + Home 控制台　·　切换窗口会接管连接":
              stopped?"选择客户端或浏览器可自动启动桌面。":"桌面尚未就绪，请稍后刷新。";
            if(!openingBrowser&&session!=null&&(op=="stop"||op=="restart"||op=="start"))session.DesktopChanged(op=="stop");
            connect.Text=ready?"打开桌面":stopped?"启动并打开":"连接桌面";
          }catch{
            if(f.IsDisposed)return;
            for(int i=0;i<3;i++){values[i].Text="状态不可用";values[i].ForeColor=muted;}
            mode.Text=new Uri(Origin).Authority+"   /   状态不可用";
            known=ready=stopped=false;connect.Text="连接桌面";info.ForeColor=Color.Firebrick;
            info.Text=op=="enable"?"无法启用自动解锁。请检查已有的密钥环。":"无法获取状态。请检查 Docker Desktop 后刷新。";
          }finally{
            working=false;changing=false;
            if(!f.IsDisposed)actions();
          }
        };
        nodes.Click+=delegate{if(!preview)host.Navigate("nodes");};
        start.Click+=async delegate{await run("start");};
        stop.Click+=async delegate{if(await Confirm("停止桌面"))await run("stop");};
        restart.Click+=async delegate{if(await Confirm("重启桌面"))await run("restart");};
        refresh.Click+=async delegate{await run("status");};
        ring.Click+=async delegate{
          bool auto=File.Exists(Path.Combine(Root,"local",FolderName,"keyring.auto"));
          string msg=auto?"关闭自动解锁？\n请先在「密码与验证器」保存恢复密码。\n本次会话仍保持解锁。":
            "启动桌面并开启自动解锁？\nWindows 将为当前账户加密保存密钥。\n同一 Linux 用户的应用可访问已解锁的凭据。\n已有的手动密钥环会保留。";
          if(await Ask("登录密钥环",msg))
            await run(auto?"disable":"enable");
        };
        browser.Click+=async delegate{
          if(preview||demo||working)return;
          if(stopped){openingBrowser=true;try{await run("start");}finally{openingBrowser=false;}}
          if(f.IsDisposed||!ready)return;
          changing=working=true;actions();
          try{
            var url=await LocalLogin();
            if(f.IsDisposed)return;
            Process.Start(new ProcessStartInfo(url){UseShellExecute=true});
            if(session!=null)session.Post(session.CloseViewer);
            info.ForeColor=blue;info.Text="已请求默认浏览器打开桌面。原连接会断开。";
          }catch{if(!f.IsDisposed){info.ForeColor=Color.Firebrick;info.Text="打开失败，请检查默认浏览器和桌面状态。";}}
          finally{changing=working=false;if(!f.IsDisposed)actions();}
        };
        connect.Click+=delegate{
          if(session!=null)session.Post(()=>session.ShowDesktop(false));
        };
        timer.Tick+=async delegate{if(!working&&f.Visible&&Form.ActiveForm==host)await run("status");};
        f.FormClosing+=delegate(object s,FormClosingEventArgs e){
          if(changing&&e.CloseReason==CloseReason.UserClosing)e.Cancel=true;
        };
        f.Shown+=async delegate{
          await run("status");
          if(f.IsDisposed||!f.Visible)return;
          if(preview&&host==null){
            {
              // Draw only the status surface. Never render credentials.
              f.VerifyDisplay("console");AuditLayout(f,"console");
              if(previewPercent==0)using(var all=new Bitmap(f.Width,f.Height)){
                f.DrawToBitmap(all,new Rectangle(Point.Empty,f.Size));
                all.Save(Path.Combine(Root,demo?@"local\qa\console-demo.png":@"local\qa\console.png"),System.Drawing.Imaging.ImageFormat.Png);
              }
            }
            f.Close();
          }else timer.Start();
        };
        f.ResumeLayout(true);trayText();
        if(preview&&host==null){f.ShowInTaskbar=false;f.Opacity=0;}
        relay.Click+=delegate{
          if(!f.CanLeave())return;
          EventHandler restore=null;
          restore=async delegate{
            if(!f.Visible||f.IsDisposed)return;
            f.VisibleChanged-=restore;
            if(!preview&&!demo)await run("status");
          };
          f.VisibleChanged+=restore;
          RelayPage(preview||demo);
        };
        Present(f);
      }
    }
    static Task<bool> Confirm(string title){
      return Ask(title,"请先保存工作。桌面将停止，远程连接会断开。");
    }
  }
}
