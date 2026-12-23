using System;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;
using System.Text.RegularExpressions;
using System.Windows.Forms;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    void RelayPage(bool preview){
      var f=new ConsoleForm();
      StyleDialog(f,"公网转发",616,496);
      LabelAt(f,"公网转发",24,12,280,39,16,Ink,true);
      var state=LabelAt(f,"正在读取…",25,56,560,32,10,Accent);
      var panel=Card(f,24,101,568,160);
      LabelAt(panel,"访问域名",16,12,125,36,10,Ink);
      LabelAt(panel,"VPS 公网 IPv4",16,63,135,36,10,Ink);
      var domain=new TextBox{Left=158,Top=16,Width=380,MaxLength=253,AccessibleName="访问域名"};
      var ip=new TextBox{Left=158,Top=67,Width=380,MaxLength=15,AccessibleName="VPS 公网 IPv4"};
      panel.Controls.Add(domain);panel.Controls.Add(ip);
      LabelAt(panel,"同 IP 时，节点请避开 80、443、14443、17444 端口。",16,110,530,36,9,Quiet);
      var note=LabelAt(f,"",25,271,562,72,9,Quiet);
      var confirm=new CheckBox{Text="已保存工作，允许启动或重建桌面",Left=26,Top=345,Width=560,Height=35};
      f.Controls.Add(confirm);
      var back=ActionAt(f,"返回",24,413,90);
      var help=ActionAt(f,"配对指南",124,413,125);
      var save=ActionAt(f,"保存配置",259,413,139);
      var toggle=ActionAt(f,"开启转发",408,413,184,true);
      back.Click+=delegate{if(host!=null)host.Back();else f.Close();};
      help.Click+=delegate{Process.Start(new ProcessStartInfo("https://github.com/Yzhouluo/Claude-in-Docker/blob/main/remote/README.md"){UseShellExecute=true});};
      bool on=false,paired=false,busy=false,loaded=false;
      Action sync=delegate{
        back.Enabled=!busy;
        domain.ReadOnly=ip.ReadOnly=!loaded||paired||busy;
        save.Enabled=loaded&&!paired&&!busy&&confirm.Checked;
        toggle.Enabled=loaded&&paired&&!busy&&(on||confirm.Checked);
        toggle.Text=on?"关闭转发":"开启转发";
        confirm.Visible=!on;confirm.Enabled=!busy;
      };
      confirm.CheckedChanged+=delegate{sync();};
      Func<string,Task> run=async delegate(string op){
        if(busy)return;
        busy=true;sync();state.Text="正在处理…";
        bool failed=false;
        try{
          if(op!="status"&&!preview)try{
            if(op.StartsWith("save "))await InvokeControl(op,@"windows\Forward.ps1");
            else await InvokeControl("remote "+op,"cid.ps1");
          }catch{failed=true;}
          var a=preview?new[]{"new","",""}:await InvokeControl("status",@"windows\Forward.ps1");
          if(f.IsDisposed)return;
          if(a.Length!=3)throw new IOException();
          loaded=true;on=a[0]=="on";paired=a[0]!="new";
          if(!failed){domain.Text=a[1];ip.Text=a[2];}
          state.Text=on?"转发已开启":paired?"转发已关闭":"尚未配对";
          note.Text=failed?"操作未完成。请检查地址、桌面状态和管理员授权。":
            on?"关闭后远程连接会断开，本机仍可使用。":
            paired?"开启后，远程登录需要密码和动态验证码。更换域名需重新配对。":
            "先停止桌面，再保存配置。保存会启动桌面。按指南完成 VPS 配对和服务安装后即可开启转发。";
        }catch{loaded=false;state.Text="读取失败，请检查中转配置。";}
        finally{if(!f.IsDisposed){busy=false;confirm.Checked=false;sync();}}
      };
      save.Click+=async delegate{
        var d=domain.Text.Trim().ToLowerInvariant();var a=ip.Text.Trim();
        if(!Regex.IsMatch(d,@"\A[a-z0-9][a-z0-9.-]*\.[a-z]{2,63}\z")||
           !Regex.IsMatch(a,@"\A\d{1,3}(\.\d{1,3}){3}\z")){note.Text="请填写域名和 IPv4 地址。";return;}
        await run("save "+d+" "+a);
      };
      toggle.Click+=async delegate{await run(on?"disable":"enable");};
      f.FormClosing+=delegate(object sender,FormClosingEventArgs args){if(busy&&args.CloseReason==CloseReason.UserClosing)args.Cancel=true;};
      sync();f.Shown+=async delegate{await run("status");};Present(f,true);
    }
  }
}
