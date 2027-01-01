using System;
using System.Drawing;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    sealed class JumpHost {
      public string id {get;set;}
      public string ip {get;set;}
      public string user {get;set;}
      public int port {get;set;}
      public bool enabled {get;set;}
      public string Command {get{return "ssh "+(port==22?"":"-p "+port+" ")+user+"@"+ip;}}
      public override string ToString(){return (enabled?"已授权":"已暂停")+"     "+ip+"  ·  "+port+"     "+user;}
    }
    sealed class JumpReply {
      public string error {get;set;}
      public int revision {get;set;}
      public JumpHost[] items {get;set;}
    }
    static void JumpManager(bool preview){
      var f=new ConsoleForm();
      StyleDialog(f,"授权主机",644,552);
      LabelAt(f,"授权主机",24,10,154,40,16,Ink,true);
      var count=LabelAt(f,"",184,12,155,34,9,Quiet);
      var refresh=ActionAt(f,"刷新",366,12,116);
      var add=ActionAt(f,"添加主机",496,12,124,true);
      var card=Card(f,24,64,596,152);
      var list=Picker(card,"已保存的主机",16,12,564);
      var cmd=LabelAt(card,"",16,56,560,34,10,Ink,true);
      cmd.AutoEllipsis=true;
      var copy=ActionAt(card,"复制命令",16,100,176);
      var test=ActionAt(card,"测试连接",208,100,176);
      var pause=ActionAt(card,"暂停授权",400,100,180);
      var settings=Card(f,24,228,596,148);
      LabelAt(settings,"IPv4 地址",16,10,195,26,9,Quiet);
      LabelAt(settings,"端口",234,10,95,26,9,Quiet);
      LabelAt(settings,"默认用户名",345,10,235,26,9,Quiet);
      var ip=Entry(settings,"目标 IPv4 地址",16,40,205,15);
      var port=Entry(settings,"SSH 端口",234,40,96,5);
      var user=Entry(settings,"登录用户名",345,40,235,64);
      LabelAt(settings,"授权范围为地址和端口。用户名用于生成命令，登录时仍需验证身份。",16,83,566,56,9,Quiet);
      var status=LabelAt(f,"",26,381,590,90,9.5f,Quiet);
      var back=ActionAt(f,"返回",24,490,104);
      var remove=ActionAt(f,"移除授权",304,490,140);remove.ForeColor=Color.Firebrick;
      var save=ActionAt(f,"保存更改",458,490,162,true);
      bool busy=false,adding=false;
      JumpReply data=null;
      JumpHost current=null;
      string pending=null;
      Action<string,bool> say=(s,w)=>{status.Text=s;status.ForeColor=w?Color.Firebrick:Quiet;};
      Action sync=delegate{
        bool normal=!busy&&pending==null;
        bool selected=current!=null&&!adding;
        refresh.Enabled=normal&&!adding;
        add.Enabled=normal&&!adding&&data!=null;
        card.Enabled=normal&&selected;
        settings.Enabled=normal&&(adding||selected);
        pause.Text=selected&&!current.enabled?"恢复授权":"暂停授权";
        test.Enabled=selected&&current.enabled;
        copy.Enabled=test.Enabled;
        remove.Enabled=normal&&selected;
        back.Enabled=!busy;
        save.Enabled=!busy&&(selected||adding);
        save.Text=pending!=null?"确认"+(pending=="remove"?"移除":pending=="pause"?"暂停":pending=="resume"?"恢复":"保存"):adding?"保存授权":"保存更改";
        back.Text=adding||pending!=null?"取消":"返回";
      };
      Action fill=delegate{
        current=adding?null:list.SelectedItem as JumpHost;
        ip.Text=current==null?"":current.ip;user.Text=current==null?"":current.user;
        port.Text=current==null?"22":current.port.ToString();
        cmd.Text=adding?"填写下方连接信息":current==null?"尚未授权主机":current.Command;
        say(adding?"请先在 Windows 终端连接目标并核对主机公钥。仅保存主机记录，不保存密码。":
          "在 Debian 运行 ssh host-windows，然后在 PowerShell 粘贴上方命令。更改授权会断开工作账户的所有会话。",false);
        sync();
      };
      Func<string,Task> run=async delegate(string op){
        busy=true;pending=null;sync();
        say(op=="list"?"正在读取…":op=="check"?"正在核对主机身份…":"请确认 Windows 管理员提示。",false);
        try{
          string id=current==null?null:current.id;
          var req=new{op,id,revision=data==null?0:data.revision,ip=ip.Text.Trim(),port=port.Text.Trim(),user=user.Text.Trim()};
          var result=preview?new JumpReply{items=new[]{new JumpHost{id="sample",ip="192.0.2.10",port=22,user="developer",enabled=true}}}:
             await ManagerRequest<JumpReply>(req,"JumpManager");
          if(f.IsDisposed)return;
          if(result.error!=null){say(result.error,true);return;}
          data=result;adding=false;
          count.Text=data.items.Count(i=>i.enabled)+" 台已授权";
          list.Items.Clear();
          foreach(var row in data.items)list.Items.Add(row);
          if(data.items.Length>0)list.SelectedIndex=op=="add"?data.items.Length-1:Math.Max(0,Array.FindIndex(data.items,i=>i.id==id));
          fill();
          if(op=="check")say("已核对主机公钥，目标 SSH 服务可达。未尝试密码登录。",false);
          else if(op!="list")say("授权已更新。请重新连接 Windows。",false);
        }catch{if(!f.IsDisposed)say("未能读取授权信息，请检查安装目录并刷新。",true);}
        finally{if(!f.IsDisposed){busy=false;sync();}}
      };
      Action<string> arm=delegate(string op){
        pending=op;sync();back.Focus();
        say("这会断开工作账户的所有 SSH 会话和任务。请保存工作后确认。",true);
      };
      list.SelectedIndexChanged+=delegate{if(!busy)fill();};
      refresh.Click+=async delegate{await run("list");};
      add.Click+=delegate{adding=true;fill();ip.Focus();};
      test.Click+=async delegate{await run("check");};
      copy.Click+=delegate{try{Clipboard.SetText(current.Command);say("已复制。请在 Windows SSH 会话中粘贴。",false);}catch{say("剪贴板正忙，请重试。",true);}};
      pause.Click+=delegate{arm(current.enabled?"pause":"resume");};
      remove.Click+=delegate{arm("remove");};
      save.Click+=async delegate{
        if(pending!=null){await run(pending);return;}
        int n;System.Net.IPAddress addr;
        if(!System.Net.IPAddress.TryParse(ip.Text.Trim(),out addr)||addr.GetAddressBytes().Length!=4||addr.ToString()!=ip.Text.Trim()||
           !int.TryParse(port.Text,out n)||n<1||n>65535||!System.Text.RegularExpressions.Regex.IsMatch(user.Text.Trim(),@"^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$")){
          say("请填写有效的 IPv4 地址、端口和用户名。",true);return;
        }
        arm(adding?"add":"edit");
      };
      back.Click+=delegate{
        if(pending!=null){pending=null;sync();say("已取消，授权未更改。",false);return;}
        if(adding){adding=false;fill();return;}
        host.Back();
      };
      f.FormClosing+=delegate(object sender,FormClosingEventArgs e){if(busy&&e.CloseReason==CloseReason.UserClosing)e.Cancel=true;};
      sync();f.Shown+=async delegate{await run("list");};Present(f,true);
    }
  }
}
