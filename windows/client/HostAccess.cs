using System;
using System.Drawing;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    void HostAccess(bool preview){
      var f=new ConsoleForm();
      StyleDialog(f,"SSH 宿主机",644,534);
      LabelAt(f,"SSH 宿主机",24,12,300,40,16,Ink,true);
      var state=LabelAt(f,"读取状态…",330,12,290,40,10,Accent);
      var warning=LabelAt(f,"",24,57,596,69,9.5f,Quiet);
      var box=Card(f,24,133,596,216);
      LabelAt(box,"本机直连  ·  复制到 Debian 终端运行",14,6,550,32,10,Ink,true);
      var note=LabelAt(f,"",24,391,598,62,9,Accent);
      string[] cmds={"ssh host-windows","sftp host-windows","hostrun --check","hostrun 'whoami'"};
      for(int i=0;i<cmds.Length;i++){
        string cmd=cmds[i];int top=40+i*42;
        LabelAt(box,cmd,14,top,474,34,9.2f,Ink);
        var copy=ActionAt(box,"复制",494,top,88);copy.Height=34;
        copy.AccessibleName="复制 "+cmd;
        copy.Click+=delegate{try{Clipboard.SetText(cmd);note.Text="已复制。请在 Debian 终端粘贴运行。";}catch{note.Text="剪贴板正忙，请重试。";}};
      }
      LabelAt(f,"更改 SSH 权限会重建桌面，请先保存工作。",25,353,595,36,10,Ink,true);
      bool armed=false;
      var back=ActionAt(f,"返回",24,467,80);
      var projects=ActionAt(f,"项目权限",114,467,114);
      bool installed=preview||System.IO.File.Exists(System.IO.Path.Combine(Root,"windows","ProjectManager.ps1"));
      projects.Click+=delegate{ProjectManager(preview);};
      var jumps=ActionAt(f,"授权主机",238,467,114);
      bool hasJumps=preview||System.IO.File.Exists(System.IO.Path.Combine(Root,"windows","JumpManager.ps1"));
      jumps.Click+=delegate{JumpManager(preview);};
      var check=ActionAt(f,"测试连接",362,467,110);
      var toggle=ActionAt(f,"开启 SSH",482,467,138,true);
      bool busy=false,on=false,ready=false,loaded=false;
      Action sync=delegate{
        toggle.Text=armed?(on?"确认关闭":"确认开启"):(on?"关闭 SSH":"开启 SSH");
        back.Text=armed?"取消":"返回";
        toggle.Enabled=!busy&&loaded&&(on||ready);
        back.Enabled=!busy;
        projects.Enabled=installed&&!busy&&!armed&&loaded;
        jumps.Enabled=hasJumps&&!busy&&!armed&&loaded&&(on||preview);
        check.Enabled=!armed&&!busy&&loaded&&on;
      };
      Func<string,Task> run=async delegate(string op){
        busy=true;sync();note.Text=op=="status"?"正在检查配置…":op=="check"?"正在测试连接…":"请确认 Windows 管理员提示，桌面切换可能需要几分钟。";
        bool failed=false;string reason=null;
        try{
          if(!preview&&op!="status")try{
            if(op=="check")await InvokeControl("check",@"windows\HostAccess.ps1");
            else await InvokeControl("hostrun "+op,"cid.ps1");
          }catch(InvalidOperationException ex){failed=true;reason=ex.Message;}catch{failed=true;}
          var a=preview?new[]{"False","True","True"}:await InvokeControl("status",@"windows\HostAccess.ps1");
          if(f.IsDisposed)return;
          on=bool.Parse(a[0]);bool remote=bool.Parse(a[1]);ready=bool.Parse(a[2]);loaded=true;
          state.Text=(on?"SSH 已授权":"SSH 已关闭")+(remote?"  ·  公网转发已开启":"  ·  仅本机");
          warning.Text="开启后，桌面应用"+(remote?"和通过公网验证的用户":"")+"可用 cid_hostrun 在 Windows 执行命令，访问已授权项目。"+(remote?"公网联用时停用 sudo。":"容器 sudo 需单独授权。");
          note.Text=failed?(op=="check"?"连接失败，请检查桌面和 Windows OpenSSH。" :reason??"操作未完成。请检查管理员授权、桌面状态及工作账户权限。"):
            !ready?"请检查 Windows OpenSSH 及中转密码与验证器配置。":op=="check"?"连接成功，宿主机命令可用。":
            !installed?"请完整升级安装目录和桌面镜像，再使用项目权限。":on?"在「项目权限」管理目录，在「授权主机」设置下一跳。":"开启时需要 Windows 管理员确认。默认共享目录为 /workspace/code。";
          if(!failed&&(op=="pair"||op=="revoke")&&session!=null)session.DesktopChanged(false);
        }catch{loaded=false;note.Text="读取失败，请返回后重试。";}
        finally{if(!f.IsDisposed){busy=false;armed=false;sync();}}
      };
      back.Click+=delegate{if(armed){armed=false;sync();note.Text="已取消，权限未变。";return;}host.Back();};
      check.Click+=async delegate{await run("check");};
      toggle.Click+=async delegate{
        if(!armed){
          armed=true;sync();
          note.Text=on?"关闭后将终止工作账户任务。已保存工作？":"已保存工作并同意授权？公网开放时，远程桌面用户也能在 Windows 执行命令。";
          back.Focus();return;
        }
        armed=false;await run(on?"revoke":"pair");
      };
      f.FormClosing+=delegate(object sender,FormClosingEventArgs e){if(busy&&e.CloseReason==CloseReason.UserClosing)e.Cancel=true;};
      sync();f.Shown+=async delegate{await run("status");};Present(f);
    }
  }
}
