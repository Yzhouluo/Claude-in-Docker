using System;
using System.Diagnostics;
using System.IO;
using System.Text.RegularExpressions;
using System.Windows.Forms;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    void ClientUpdate(bool preview){
      var f=new ConsoleForm();
      StyleDialog(f,"客户端更新",620,422);
      LabelAt(f,"Windows 客户端更新",24,14,570,42,16,Ink,true);
      var current=typeof(DesktopWindow).Assembly.GetName().Version.ToString(3);
      LabelAt(f,"当前版本   v"+current,25,68,556,32,10,Quiet);
      var state=LabelAt(f,"正在检查 GitHub 正式版…",25,117,561,52,13,Accent,true);
      LabelAt(f,"仅更新 Windows 控制台和桌面窗口。安装时客户端会重启，Debian 容器和应用保持运行。",25,174,567,73,10,Ink);
      var tip=LabelAt(f,"",25,251,566,65,9,Quiet);
      var back=ActionAt(f,"返回",24,345,105);
      var notes=ActionAt(f,"发布说明",210,345,155);
      var action=ActionAt(f,"重新检查",377,345,218,true);
      string offer=null;
      bool running=false;
      back.Click+=delegate{host.Back();};
      notes.Click+=delegate{Process.Start(new ProcessStartInfo("https://github.com/Yzhouluo/Claude-in-Docker/releases/latest"){UseShellExecute=true});};
      const string script=@"windows\ClientUpdate.ps1";
      EventHandler handle=async delegate{
        if(running)return;
        running=true;
        action.Enabled=false;
        back.Enabled=offer==null;
        try{
          if(offer==null){
            state.Text="正在检查 GitHub 正式版…";tip.Text="";
            string next=preview?current:(await InvokeControl("check",script))[0];
            if(f.IsDisposed)return;
            if(!Regex.IsMatch(next,@"^\d+\.\d+\.\d+$"))throw new IOException();
            int cmp=new Version(next).CompareTo(new Version(current));
            state.Text=cmp>0?"发现新版本 v"+next:cmp==0?"客户端已是最新版本":"当前版本高于正式版 v"+next;
            if(cmp>0){
              offer=next;action.Text="更新并重启客户端";
              tip.Text="将从 GitHub 下载、校验并构建新版客户端。";
            }
          }else{
            state.Text="正在下载并验证安装包…";tip.Text="正在准备新版，请保持网络连接。";
            string job=(await InvokeControl("prepare "+offer,script))[0];
            if(!Regex.IsMatch(job,@"^[a-f0-9]{32}$")||session==null)throw new IOException();
            var args="-NoProfile -NonInteractive -File \""+Path.Combine(Root,script)+"\" apply -Version "+offer+" -Job "+job+" -ClientPid "+Process.GetCurrentProcess().Id;
            Process.Start(new ProcessStartInfo(Shell(),args){UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=Root});
            state.Text="正在重启客户端…";
            session.Post(session.Quit);
          }
        }catch{
          if(!f.IsDisposed){
            state.Text=offer==null?"暂时无法检查版本":"更新未完成，已保留当前版本";
            tip.Text="请检查 GitHub 连接，或打开发布说明查看安装方式。";
            offer=null;action.Text="重新检查";
          }
        }finally{running=false;if(!f.IsDisposed)back.Enabled=action.Enabled=true;}
      };
      action.Click+=handle;f.Shown+=handle;
      f.FormClosing+=delegate(object sender,FormClosingEventArgs e){if(running&&offer!=null&&e.CloseReason==CloseReason.UserClosing)e.Cancel=true;};
      Present(f,true);
    }
  }
}
