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
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hwnd,int msg,IntPtr w,IntPtr l);
    const int ConnectMessage=0x8000+109;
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
      var l=new Label{Text=text,Left=x,Top=y,Width=w,Height=h,AutoEllipsis=true,TextAlign=ContentAlignment.MiddleLeft,
        Font=new Font("Microsoft YaHei UI",pt,bold?FontStyle.Bold:FontStyle.Regular),ForeColor=color};
      f.Controls.Add(l);return l;
    }
    static Button ActionAt(Control f,string text,int x,int y,int w,bool primary=false){
      var b=new Button{Text=text,Left=x,Top=y,Width=w,Height=38,
        BackColor=primary?Color.FromArgb(24,94,197):Color.White,
        ForeColor=primary?Color.White:Color.FromArgb(25,53,88),FlatStyle=FlatStyle.Flat,Cursor=Cursors.Hand};
      b.FlatAppearance.BorderColor=primary?b.BackColor:Color.FromArgb(202,215,229);
      b.FlatAppearance.MouseOverBackColor=primary?Color.FromArgb(15,78,169):Color.FromArgb(232,242,255);
      b.FlatAppearance.MouseDownBackColor=primary?Color.FromArgb(11,66,142):Color.FromArgb(217,233,255);
      f.Controls.Add(b);return b;
    }
    static async Task<string[]> InvokeControl(string op){
      var p=new ProcessStartInfo(Shell(),"-NoProfile -NonInteractive -NoLogo -File \""+Path.Combine(Root,@"windows\Console.ps1")+"\" -Action "+op);
      p.WorkingDirectory=Root;p.UseShellExecute=false;p.CreateNoWindow=true;
      p.RedirectStandardOutput=p.RedirectStandardError=true;
      p.StandardOutputEncoding=p.StandardErrorEncoding=Encoding.UTF8;
      using(var job=Process.Start(p)){
        var output=job.StandardOutput.ReadToEndAsync();var errors=job.StandardError.ReadToEndAsync();
        await Task.WhenAll(output,errors);job.WaitForExit();
        var lines=output.Result.Split(new[]{'\r','\n'},StringSplitOptions.RemoveEmptyEntries);
        if(job.ExitCode!=0||lines.Length!=4)throw new InvalidOperationException();
        return lines;
      }
    }
    void Dashboard(bool standalone,bool preview=false){
      using(var f=new Form())
      using(var timer=new Timer{Interval=30000}){
        f.SuspendLayout();
        f.Text="CǐD · 本机控制台";f.Icon=Icon;
        f.Font=new Font("Microsoft YaHei UI",9.5f);
        f.AutoScaleDimensions=new SizeF(96,96);f.AutoScaleMode=AutoScaleMode.Dpi;
        f.BackColor=Color.FromArgb(244,247,251);f.StartPosition=FormStartPosition.CenterScreen;
        f.FormBorderStyle=FormBorderStyle.FixedDialog;f.MaximizeBox=false;f.MinimizeBox=standalone;
        f.ClientSize=new Size(616,500);f.AutoScroll=true;
        var ink=Color.FromArgb(24,45,73);var muted=Color.FromArgb(75,96,119);
        var blue=Color.FromArgb(25,92,185);
        var logo=new PictureBox{Image=Icon.ToBitmap(),Left=24,Top=20,Width=44,Height=44,SizeMode=PictureBoxSizeMode.Zoom};
        f.Controls.Add(logo);
        LabelAt(f,"Claude-in-Docker",80,14,340,31,15,ink,true);
        var mode=LabelAt(f,"本机控制台",81,44,325,23,9,muted);
        var connect=ActionAt(f,"连接桌面",448,24,144,true);
        var card=new Panel{Left=24,Top=86,Width=568,Height=190,BackColor=Color.White};
        f.Controls.Add(card);
        var values=new Label[4];var names=new[]{"桌面容器","网络容器","登录密钥环","Windows 数据盘"};
        for(int i=0;i<4;i++){
          if(i>0)card.Controls.Add(new Panel{Left=18,Top=5+i*39,Height=1,Width=532,BackColor=Color.FromArgb(234,239,246)});
          LabelAt(card,names[i],18,9+i*39,148,32,9.5f,muted);
          values[i]=LabelAt(card,"正在读取…",170,9+i*39,387,32,10,ink,true);
        }
        var diskNote=LabelAt(card,"",170,153,389,29,8.6f,muted);
        var start=ActionAt(f,"启动",24,295,132);
        var stop=ActionAt(f,"停止",169,295,132);
        var restart=ActionAt(f,"重启",314,295,132);
        var refresh=ActionAt(f,"刷新状态",459,295,133);
        var creds=ActionAt(f,"密码与验证器",24,349,132);
        var ring=ActionAt(f,"密钥环设置",169,349,132);
        var tools=ActionAt(f,"检查与更新",314,349,132);
        var history=ActionAt(f,"系统与备份",459,349,133);
        stop.ForeColor=Color.FromArgb(157,54,46);
        var info=LabelAt(f,"正在读取本机容器状态…",24,400,568,46,9,blue);
        LabelAt(f,"停止或重启会关闭桌面应用并断开远程连接。关闭控制台将保留容器运行。",24,450,573,35,8.5f,muted);
        bool working=false,ready=false;
        Func<string,Task> run=async op=>{
          if(working)return;
          working=true;
          var buttons=new[]{start,stop,restart,refresh,connect,ring,tools,history};
          foreach(var b in buttons)b.Enabled=false;
          int level;values[3].Text=ReadSpace(out level);
          values[3].ForeColor=level==0?ink:Color.Firebrick;
          diskNote.Text=level==2?"空间紧张，请立即清理数据盘":level==1?"可用不足 40 GiB，请及时腾出空间":"低于 40 GiB 提醒，低于 15 GiB 再次提醒";
          if(op!="status")info.Text="正在执行，请稍候…";
          try{
            var lines=await InvokeControl(op);
            if(f.IsDisposed)return;
            for(int i=0;i<3;i++){
              values[i].Text=lines[i];
              values[i].ForeColor=lines[i].Contains("正常")||lines[i].Contains("已解锁")?Color.FromArgb(13,115,91):ink;
            }
            mode.Text="本机控制台    /    "+lines[3];
            ready=lines[0].Contains("正常")&&lines[1].Contains("正常");
            info.Text=op=="disable"?"已取消自动解锁。现有会话保持解锁，重启后可在凭据窗口查看恢复密码。":
              ready?"桌面已就绪。左侧栏可切换全屏。F11 切换全屏，Ctrl + Alt + Home 打开控制台。":"连接时会自动启动桌面。仅查看状态不会启动容器。";
            if(op=="stop"&&!standalone)Fail("桌面已停止。重新连接时会自动启动。");
          }catch{
            if(f.IsDisposed)return;
            for(int i=0;i<3;i++){values[i].Text="状态不可用";values[i].ForeColor=muted;}
            mode.Text="本机控制台";
            info.Text=op=="enable"?"无法托管。请检查是否已有手动密钥环。已保留原数据。":"请检查 Docker Desktop 和桌面状态，或运行 cid.cmd doctor。";
          }finally{
            working=false;
            if(!f.IsDisposed)foreach(var b in buttons)b.Enabled=true;
          }
        };
        start.Click+=async delegate{await run("start");};
        stop.Click+=async delegate{if(Confirm(f,"停止桌面和网络容器"))await run("stop");};
        restart.Click+=async delegate{if(Confirm(f,"重启桌面和网络容器"))await run("restart");};
        refresh.Click+=async delegate{await run("status");};
        creds.Click+=delegate{AccessCard();};
        tools.Click+=delegate{Maintenance();};
        history.Click+=async delegate{
          if(Backups(f)){
            if(standalone)Process.Start(new ProcessStartInfo(Application.ExecutablePath,"--connect"){UseShellExecute=false});
            else{f.Tag=true;f.Close();return;}
          }
          await run("status");
        };
        ring.Click+=async delegate{
          bool auto=File.Exists(Path.Combine(Root,"local",FolderName,"keyring.auto"));
          string msg=auto?"关闭自动解锁？加密文件会保留。请先通过“密码与验证器”妥善保存密钥环恢复密码。当前会话仍会保持解锁。":
            "允许启动桌面并用当前 Windows 用户加密托管独立密钥？仅在本机启动或连接时自动解锁。已解锁的凭据可供同一 Linux 用户下的程序使用。不会重置已有的手动密钥环。";
          if(MessageBox.Show(f,msg,"登录密钥环",MessageBoxButtons.YesNo,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)==DialogResult.Yes)
            await run(auto?"disable":"enable");
        };
        connect.Click+=delegate{
          if(standalone)Process.Start(new ProcessStartInfo(Application.ExecutablePath,"--connect"){UseShellExecute=false});
          else{f.Tag=true;f.Close();}
        };
        timer.Tick+=async delegate{if(!working&&Form.ActiveForm==f)await run("status");};
        f.FormClosing+=delegate(object s,FormClosingEventArgs e){if(working&&e.CloseReason==CloseReason.UserClosing)e.Cancel=true;};
        f.Shown+=async delegate{
          FitToScreen(f);
          await run("status");
          if(preview){
            {
              // Draw only the status surface. Never render credentials.
              using(var all=new Bitmap(f.Width,f.Height)){
                f.DrawToBitmap(all,new Rectangle(Point.Empty,f.Size));
                all.Save(Path.Combine(Root,@"local\qa\console.png"),System.Drawing.Imaging.ImageFormat.Png);
              }
            }
            f.Close();
          }else timer.Start();
        };
        f.ResumeLayout(true);
        if(preview){f.ShowInTaskbar=false;f.Opacity=0;}
        if(standalone)f.ShowDialog();else f.ShowDialog(this);
        if(!standalone && f.Tag!=null)BeginInvoke((Action)(async delegate{await Connect();}));
      }
    }
    static bool Confirm(Form f,string title){
      return MessageBox.Show(f,"这会关闭桌面应用并中断远程连接。已保存工作并确认"+title+"吗？","CǐD",MessageBoxButtons.YesNo,
        MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2)==DialogResult.Yes;
    }
  }
}
