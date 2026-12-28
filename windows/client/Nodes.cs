using System;
using System.IO;
using System.Drawing;
using System.Diagnostics;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    sealed class NodeRow {
      public string id {get;set;} public string name {get;set;} public string kind {get;set;}
      public bool active {get;set;} public int port {get;set;}
      public override string ToString(){return (active?"当前 · ":"")+(name=="原有节点"?"默认节点":name)+"   ·   "+kind+"   ·   "+port;}
    }
    sealed class NodeReply {
      public string error {get;set;} public bool offline {get;set;} public NodeRow[] items {get;set;}
    }
    static Task<NodeReply> NodeRequest(object request){return ManagerRequest<NodeReply>(request,"NodeManager");}
    static async Task<T> ManagerRequest<T>(object request,string manager){
      var json=new JavaScriptSerializer();
      var p=new ProcessStartInfo(Shell(),"-NoProfile -NonInteractive -File \""+Path.Combine(Root,"windows",manager+".ps1")+"\"");
      p.WorkingDirectory=Root;p.UseShellExecute=false;p.CreateNoWindow=true;
      p.RedirectStandardInput=p.RedirectStandardOutput=p.RedirectStandardError=true;
      p.StandardOutputEncoding=p.StandardErrorEncoding=Encoding.UTF8;
      using(var job=Process.Start(p)){
        var output=job.StandardOutput.ReadToEndAsync();var errors=job.StandardError.ReadToEndAsync();
        job.StandardInput.WriteLine(Convert.ToBase64String(Encoding.UTF8.GetBytes(json.Serialize(request))));
        job.StandardInput.Close();
        await Task.WhenAll(output,errors);job.WaitForExit();
        if(job.ExitCode!=0)throw new IOException();
        return json.Deserialize<T>(output.Result);
      }
    }
    static void NodeManager(Form owner,bool preview=false,int initialMode=2){
      var f=new ConsoleForm();{
        StyleDialog(f,"网络代理",620,625);
        LabelAt(f,"网络代理",24,11,214,40,16,Ink,true);
        var state=LabelAt(f,"正在读取…",242,14,354,34,9,Quiet);
        state.TextAlign=ContentAlignment.MiddleRight;
        var saved=Card(f,24,62,572,101);
        var list=Picker(saved,"已保存的节点",16,14,352);
        var use=ActionAt(saved,"切换",378,14,84);
        var remove=ActionAt(saved,"移除",472,14,84);
        remove.ForeColor=Color.Firebrick;
        var warning=LabelAt(saved,"",18,58,537,30,9,Quiet);
        var zoneBox=Card(f,24,175,572,52);
        LabelAt(zoneBox,"桌面时区",16,7,90,37,10,Ink,true);
        var zone=Frame(zoneBox,new ZonePicker{FlatStyle=FlatStyle.Flat,DropDownWidth=550},"搜索城市或地区",110,7,292);
        var applyZone=ActionAt(zoneBox,"应用并启动",412,7,144);
        string currentZone=null;
        var catalog=Path.Combine(Root,@"windows\zones.txt");
        bool zoneSupport=File.Exists(catalog)&&File.Exists(Path.Combine(Root,@"windows\TimeZone.ps1"));
        if(!zoneSupport){
          zone.Visible=applyZone.Visible=false;
          LabelAt(zoneBox,"请完整升级 CǐD 后设置时区。",110,7,438,37,9,Quiet);
        }
        var card=Card(f,24,234,572,278);
        LabelAt(card,"添加节点",16,9,165,30,11,Ink,true);
        var note=LabelAt(card,"",183,9,371,30,8.8f,Quiet);
        note.TextAlign=ContentAlignment.MiddleRight;
        LabelAt(card,"代理类型",17,44,262,22,9,Quiet);
        LabelAt(card,"节点名称",298,44,256,22,9,Quiet);
        var mode=Picker(card,"代理类型",16,70,268);
        mode.Items.AddRange(new[]{"Windows 代理 · SOCKS5","独立代理 · SOCKS5","自动识别 · 链接或 JSON"});
        var alias=Entry(card,"节点名称",296,70,260,24);
        var title=LabelAt(card,"节点链接",17,115,538,23,9,Quiet);
        var input=Entry(card,"节点链接",16,143,434,32768);
        var paste=ActionAt(card,"粘贴",462,143,94);
        var ipLabel=LabelAt(card,"固定 IPv4",17,189,539,23,9,Quiet);
        var ip=Entry(card,"固定 IPv4",16,218,242,15);
        var resolve=new CheckBox{Left=274,Top=218,Width=282,Height=38,Cursor=Cursors.Hand,ForeColor=Ink,Text="自动解析域名并固定 IP"};
        card.Controls.Add(resolve);
        var message=LabelAt(f,"",26,516,568,43,9,Quiet);
        var cancel=ActionAt(f,"返回概览",24,564,110);
        var reload=ActionAt(f,"重新读取",146,564,112);
        var add=ActionAt(f,"保存并使用",422,564,174,true);
        Action pasteNode=delegate{
          try{
            string value=Clipboard.GetText().Trim();
            if(value.Length==0||value.Length>input.MaxLength||Encoding.UTF8.GetByteCount(value)>38000){message.Text="请复制一个节点，内容过长时请只保留出站配置。";return;}
            if(value.StartsWith("{"))value=value.Replace("\r"," ").Replace("\n"," ");
            if(value.Contains("\n")||value.Contains("\r")){message.Text="请一次粘贴一个节点。";return;}
            input.Text=value;input.ClearUndo();message.Text="";input.Focus();
          }catch{message.Text="剪贴板暂不可用，请稍后重试。";}
        };
        paste.Click+=delegate{pasteNode();};
        input.KeyDown+=(sender,e)=>{if(e.Control&&e.KeyCode==Keys.V){e.SuppressKeyPress=true;pasteNode();}};
        bool writing=false,busy=false,offline=false,loaded=false;
        Action render=delegate{
          var row=list.SelectedItem as NodeRow;
          bool change=!busy&&offline&&loaded;
          zone.Enabled=change&&currentZone!=null;
          applyZone.Enabled=zone.Enabled&&zone.ZoneId!=null&&zone.ZoneId!=currentZone;
          list.Enabled=!busy&&loaded;use.Enabled=remove.Enabled=change&&row!=null&&!row.active;
          add.Enabled=card.Enabled=change;cancel.Enabled=reload.Enabled=!busy;
          reload.Visible=!loaded||!offline;
          warning.Text=row==null?"":row.kind=="Windows SOCKS5"?"出口跟随 Windows 代理规则，可能直连。":
            row.kind=="专用 SOCKS5"?"独立出口。SOCKS5 不加密，请使用可信网络。":"独立出口，不受 Windows 代理切换影响。";
          warning.ForeColor=row!=null&&row.kind.Contains("SOCKS")?Caution:Quiet;
          if(row!=null&&!row.active&&!row.kind.Contains("SOCKS"))warning.Text="点击「切换」，下次启动时生效。";
        };
        Action hint=delegate{
          ipLabel.Text=mode.SelectedIndex==0?"只连接本机的 SOCKS5 端口。请先开启代理。":
            resolve.Checked?"保存时向 Cloudflare 加密查询一次，仅发送节点域名。":"固定 IPv4　链接已含 IP 时可留空";
        };
        mode.SelectedIndexChanged+=delegate{
          bool host=mode.SelectedIndex==0,socks=mode.SelectedIndex==1;
          input.Clear();input.ClearUndo();ip.Clear();resolve.Checked=false;
          input.UseSystemPasswordChar=!host;
          input.AccessibleName=host?"本机端口":"节点链接";
          ip.Parent.Visible=resolve.Visible=!host;
          title.Text=host?"本机端口　例如 10808":socks?"节点链接　socks5:// 或 socks://":"节点链接或 sing-box 单节点 JSON";
          note.Text=host?"出口跟随 Windows，可能直连":socks?"仅支持 TCP，账号和密码未经加密":"SS、VMess、VLESS、Trojan、SOCKS5";
          note.ForeColor=host||socks?Caution:Quiet;
          hint();
        };
        resolve.CheckedChanged+=delegate{ip.Enabled=!resolve.Checked;hint();};
        // Change dynamic captions only after the nested panels have scaled.
        f.ResumeLayout(true);
        mode.SelectedIndex=initialMode;
        list.DropDownWidth=Math.Max(list.Width,TextRenderer.MeasureText(new string('宽',24)+" · Shadowsocks · 65535",list.Font).Width+40);
        zone.TextChanged+=delegate{render();};
        list.SelectedIndexChanged+=delegate{render();};
        Func<object,string,bool,Task> update=async (request,success,adding)=>{
          if(busy)return;
          writing=request!=null;busy=true;render();state.Text=request==null?"正在读取…":"正在保存…";message.Text="";message.ForeColor=Quiet;
          try{
            if(request!=null){
              var result=await NodeRequest(request);
              if(result.error!=null){message.Text=result.error;message.ForeColor=Color.Firebrick;}
              else{
                message.Text=success;message.ForeColor=Green;
                if(adding){
                  alias.Clear();input.Clear();input.ClearUndo();ip.Clear();resolve.Checked=false;
                }
              }
            }
            var data=await NodeRequest(new {action="list"});
            if(f.IsDisposed)return;
            if(data.items==null)throw new IOException();
            offline=data.offline;loaded=true;
            try{
              currentZone=zoneSupport?(await InvokeControl("get",@"windows\TimeZone.ps1"))[0]:null;
              if(f.IsDisposed)return;
              zone.ZoneId=currentZone;
              if(zone.SelectedIndex<0)zone.AccessibleDescription=currentZone;
            }catch{currentZone=null;}
            list.Items.Clear();
            foreach(var item in data.items){list.Items.Add(item);if(item.active)list.SelectedItem=item;}
          }catch{
            if(f.IsDisposed)return;
            loaded=offline=false;list.Items.Clear();
            message.Text="无法确认节点状态。请检查 Docker Desktop 后重新读取。";message.ForeColor=Color.Firebrick;
          }finally{
            writing=busy=false;
            if(!f.IsDisposed){
              state.Text=!loaded?"暂时不可用":offline?"桌面已停止 · 可编辑":"只读 · 停止桌面后可编辑";
              state.ForeColor=offline?Green:Caution;
              if(message.Text=="")message.Text=offline?"节点由 Windows 账户加密保存。更改将在下次启动时生效。":"请在「桌面」停止桌面，再更改节点或时区。";
              render();
            }
          }
        };
        applyZone.Click+=async delegate{
          string tz=zone.ZoneId;
          if(preview||busy||!offline||tz==null||!System.Text.RegularExpressions.Regex.IsMatch(tz,@"\A[A-Za-z0-9_+/-]+\z"))return;
          writing=busy=true;render();message.ForeColor=Quiet;
          message.Text="正在应用时区并启动桌面，保存系统配置可能需要几分钟。";
          bool ok=false;
          try{await InvokeControl("apply "+tz,@"windows\TimeZone.ps1");ok=true;}
          catch{}
          if(f.IsDisposed)return;
          writing=busy=false;await update(null,null,false);
          if(f.IsDisposed)return;
          message.ForeColor=ok?Green:Color.Firebrick;
          message.Text=ok?"时区已更新，桌面已启动。":"时区未能应用。请检查容器状态和可用磁盘空间。";
        };
        Action<Control,string> invalid=(field,text)=>{message.Text=text;message.ForeColor=Color.Firebrick;field.Focus();};
        add.Click+=async delegate{
          bool host=mode.SelectedIndex==0;
          int port;string link=input.Text.Trim();
          if(String.IsNullOrWhiteSpace(alias.Text)){invalid(alias,"请输入节点名称。");return;}
          if(host&&(!int.TryParse(link,out port)||port<1024||port>65535)){invalid(input,"请输入 1024 至 65535 之间的端口。");return;}
          if(!host&&link.Length==0){invalid(input,"请粘贴节点链接。");return;}
          if(preview)return;
          await update(new {action="add",label=alias.Text.Trim(),mode=host?"host":mode.SelectedIndex==1?"socks":"link",
            uri=host?"socks5://127.0.0.1:"+link:link,ip=resolve.Checked?"":ip.Text,resolve=resolve.Checked},"已添加并选用。启动桌面后生效。",true);
        };
        use.Click+=async delegate{if(!preview)await update(new {action="use",id=((NodeRow)list.SelectedItem).id},"已切换节点。启动桌面后生效。",false);};
        remove.Click+=async delegate{
          var row=(NodeRow)list.SelectedItem;
          if(!preview&&await Ask("移除节点","确定移除「"+row.name+"」？移除后需要重新添加。"))
            await update(new {action="delete",id=row.id},"已移除节点。",false);
        };
        reload.Click+=async delegate{if(!preview)await update(null,null,false);};
        cancel.Click+=delegate{host.Back();};f.CancelButton=cancel;
        f.FormClosing+=delegate(object s,FormClosingEventArgs e){if(writing&&e.CloseReason==CloseReason.UserClosing)e.Cancel=true;};
        if(preview){
          currentZone="Etc/UTC";zone.ZoneId=currentZone;
          loaded=true;offline=initialMode!=1;
          list.Items.Add(new NodeRow{active=true,name="默认节点",kind="VLESS Reality",port=8443});
          list.Items.Add(new NodeRow{name="办公室",kind="专用 SOCKS5",port=1080});
          list.SelectedIndex=0;
          state.Text=offline?"桌面已停止 · 可编辑":"只读 · 停止桌面后可编辑";
          state.ForeColor=offline?Green:Caution;
          message.Text=offline?"节点由 Windows 账户加密保存。更改将在下次启动时生效。":"请在「桌面」停止桌面，再更改节点或时区。";
          if(initialMode==0){alias.Text="本机代理";input.Text="10808";}
          if(initialMode==2){input.Text="example-only";ip.Text="192.0.2.1";}
          f.Shown+=delegate{
            if(offline!=add.Enabled||use.Enabled||remove.Enabled||ip.Parent.Visible!=(initialMode!=0))
              Environment.ExitCode=22;
            list.SelectedIndex=1;
            if(use.Enabled!=offline||remove.Enabled!=offline)Environment.ExitCode=23;
            list.SelectedIndex=0;
            if(initialMode==2){
              add.PerformClick();
              if(message.Text!="请输入节点名称。")Environment.ExitCode=24;
              resolve.Checked=true;
              if(ip.Enabled)Environment.ExitCode=25;
              resolve.Checked=false;
              message.Text="节点由 Windows 账户加密保存。更改将在下次启动时生效。";
              message.ForeColor=Quiet;
            }
          };
          PreviewDialog(f,"nodes-"+initialMode);
        }else f.Shown+=async delegate{await update(null,null,false);};
        render();Present(f);
      }
    }
  }
}
