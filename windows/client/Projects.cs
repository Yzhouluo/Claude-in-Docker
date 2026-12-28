using System;
using System.IO;
using System.Drawing;
using System.Diagnostics;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    sealed class Project {
      public string id {get;set;}
      public string name {get;set;}
      public string path {get;set;}
      public string mode {get;set;}
      public string note {get;set;}
      public bool enabled {get;set;}
      public override string ToString(){
        return name+(id=="work"?"  ·  默认":"")+"     "+(!enabled?"已暂停":mode=="rw"?"读写":"只读")+"     "+path;
      }
    }
    sealed class Change {
      public string time {get;set;}
      public string op {get;set;}
      public string path {get;set;}
      public string before {get;set;}
      public string mode {get;set;}
      public override string ToString(){
        string caption=op=="pause"?"暂停":op=="resume"?"恢复":op=="add"?"添加":op=="remove"?"移除":op=="init"?"应用策略":"修改";
        return time+"    "+caption+"    "+(path??before)+(mode==null?"":mode=="rw"?"  ·  读写":"  ·  只读");
      }
    }
    sealed class ProjectReply {
      public int revision {get;set;}
      public Project[] items {get;set;}
      public Change[] history {get;set;}
      public string error {get;set;}
      public string @checked {get;set;}
    }
    static void ProjectManager(bool preview){
      var f=new ConsoleForm();
      StyleDialog(f,"项目权限",644,552);
      LabelAt(f,"项目权限",24,10,136,40,16,Ink,true);
      var count=LabelAt(f,"",165,13,182,36,9,Quiet);
      var history=ActionAt(f,"变更记录",366,12,120);
      var add=ActionAt(f,"添加项目",500,12,120,true);
      var card=Card(f,24,62,596,154);
      LabelAt(card,"搜索",16,12,55,38,10,Quiet);
      var search=Entry(card,"按名称、路径或备注查找",74,12,374,80);
      var refresh=ActionAt(card,"刷新",460,12,120);
      var list=Picker(card,"已授权项目",16,58,564);
      var open=ActionAt(card,"打开目录",16,104,131);
      var copy=ActionAt(card,"复制路径",160,104,131);
      var check=ActionAt(card,"检查权限",304,104,131);
      var pause=ActionAt(card,"暂停",448,104,132);
      var fields=Card(f,24,226,596,198);
      LabelAt(fields,"名称",16,10,270,25,9,Quiet);
      LabelAt(fields,"访问权限",392,10,188,25,9,Quiet);
      var name=Entry(fields,"项目名称",16,37,358,36);
      var mode=Picker(fields,"访问权限",392,37,188);
      mode.Items.AddRange(new string[]{"只读","读写"});
      LabelAt(fields,"Windows 文件夹",16,78,310,26,9,Quiet);
      LabelAt(fields,@"例如 D:\Projects\Example",342,78,238,26,9,Quiet);
      var path=Entry(fields,"本地项目完整路径",16,106,452,240);
      var browse=ActionAt(fields,"选择",482,106,98);
      LabelAt(fields,"备注",16,149,56,38,9,Quiet);
      var note=Entry(fields,"备注（可选）",78,149,502,150);
      var changes=Card(f,24,62,596,362);
      var log=new ListBox{Left=14,Top=14,Width=568,Height=334,HorizontalScrollbar=true,IntegralHeight=false,BorderStyle=BorderStyle.None,ForeColor=Ink};
      changes.Controls.Add(log);changes.Visible=false;
      var status=LabelAt(f,"正在读取项目…",26,426,594,58,9.4f,Quiet);
      var back=ActionAt(f,"返回",24,490,100);
      var remove=ActionAt(f,"移除授权",304,490,140);
      remove.ForeColor=Color.Firebrick;
      var save=ActionAt(f,"保存更改",458,490,162,true);
      ProjectReply data=null;Project current=null;
      string pending=null;
      bool adding=false,busy=false,showLog=false;
      Action<string,bool> say=(s,w)=>{status.ForeColor=w?Color.Firebrick:Quiet;status.Text=s;};
      Action sync=delegate{
        bool edit=adding||current!=null;
        bool normal=!busy&&pending==null&&!showLog;
        bool work=!adding&&edit&&current.id=="work";
        history.Enabled=normal&&data!=null&&!adding;
        add.Enabled=history.Enabled;
        card.Enabled=normal&&!adding;
        fields.Enabled=normal&&edit;
        browse.Enabled=!work;path.ReadOnly=work;
        open.Enabled=copy.Enabled=check.Enabled=pause.Enabled=current!=null;
        pause.Text=current!=null&&!current.enabled?"恢复授权":"暂停授权";
        save.Enabled=!busy&&edit&&!showLog;
        remove.Enabled=normal&&!adding&&edit&&!work;
        back.Enabled=!busy;
        save.Text=pending!=null?"确认"+(pending=="remove"?"移除":pending=="pause"?"暂停":pending=="resume"?"恢复":"保存"):adding?"保存授权":"保存更改";
        back.Text=pending!=null||adding?"取消":"返回";
        changes.Visible=showLog;card.Visible=fields.Visible=!showLog;
        if(showLog)changes.BringToFront();
      };
      Action fill=delegate{
        current=adding?null:list.SelectedItem as Project;
        name.Text=current==null?"":current.name;
        note.Text=current==null?"":current.note;
        path.Text=current==null?"":current.path;
        mode.SelectedIndex=current!=null&&current.mode=="rw"?1:0;
        say(adding?"请选择本地磁盘 Projects 下的一级目录。新项目默认只读。":
          current==null?"未找到项目。":current.id=="work"?"默认目录映射到 /workspace/code。调整访问权限前，请先停止桌面。":
          "通过 SSH、SFTP 或 SCP 使用完整路径。其他项目不会挂载到 Debian。",false);
        sync();
      };
      Action<string> populate=delegate(string id){
        if(data==null)return;
        list.Items.Clear();int select=0;
        foreach(var row in data.items){
          if((row.name+" "+row.path+" "+row.note).IndexOf(search.Text.Trim(),StringComparison.OrdinalIgnoreCase)<0)continue;
          if(row.id==id)select=list.Items.Count;
          list.Items.Add(row);
        }
        if(list.Items.Count>0)list.SelectedIndex=select;
        fill();
      };
      Func<string,Task> run=async delegate(string op){
        busy=true;pending=null;sync();
        say(op=="list"?"正在读取项目…":op=="check"?"正在验证 SSH 账户权限…":"请确认管理员提示，等待权限生效。",false);
        try{
          string id=current==null?null:current.id;
          var req=new{op,id,revision=data==null?0:data.revision,name=name.Text.Trim(),path=path.Text.Trim(),note=note.Text.Trim(),mode=mode.SelectedIndex==1?"rw":"ro"};
          var result=preview?new ProjectReply{items=new[]{new Project{id="work",path=@"C:\CIDWork\code",name="code",mode="rw",enabled=true}},history=new Change[0]}:
              await ManagerRequest<ProjectReply>(req,"ProjectManager");
          if(f.IsDisposed)return;
          if(result.error!=null){say(result.error,true);return;}
          data=result;
          count.Text=data.items.Count(item=>item.enabled)+" 个已授权";
          adding=false;
          if(op=="add"){search.Clear();id=data.items.Last().id;}
          populate(id);
          if(op=="check")say("已通过 SSH 核验目录权限  ·  "+(data.@checked=="rw"?"读写":data.@checked=="ro"?"只读":"已阻止"),false);
          else if(op!="list")say(op=="remove"?"已移除授权，文件保留在原位置。":"已更新权限。请重新连接 SSH。",false);
        }catch{say("暂时无法读取权限，请刷新后重试。",true);}
        finally{busy=false;if(!f.IsDisposed)sync();}
      };
      Action<string> arm=delegate(string action){
        pending=action;sync();
        string tip=action=="remove"?"仅移除授权，文件会保留。":action=="pause"?"暂停后，工作账户将无法访问此目录。":
          action=="resume"?"将恢复上次保存的权限。":mode.SelectedIndex==1?"允许读取、修改和删除目录中的文件。":"允许读取目录内容。";
        if(current!=null&&current.id=="work"&&(action!="edit"||(mode.SelectedIndex==1)!=(current.mode=="rw")))tip+="桌面将重新启动。";
        say(tip+" 此操作会结束 SSH 会话和后台任务。",true);back.Focus();
      };
      list.SelectedIndexChanged+=delegate{if(list.SelectedItem!=null)fill();};
      search.TextChanged+=delegate{populate(null);};
      add.Click+=delegate{adding=true;fill();name.Focus();};
      refresh.Click+=async delegate{await run("list");};
      check.Click+=async delegate{await run("check");};
      remove.Click+=delegate{arm("remove");};
      pause.Click+=delegate{arm(current.enabled?"pause":"resume");};
      browse.Click+=delegate{
        using(var picker=new FolderBrowserDialog{ShowNewFolderButton=false,Description="选择 Projects 下的项目目录",SelectedPath=@"C:\Projects"}){
          if(picker.ShowDialog(host)==DialogResult.OK){
            path.Text=picker.SelectedPath;if(name.Text.Length==0)name.Text=Path.GetFileName(path.Text);
          }
        }
      };
      copy.Click+=delegate{try{Clipboard.SetText(current.path);say("已复制 Windows 路径。",false);}catch{say("剪贴板正忙。",true);}};
      open.Click+=delegate{try{if(!Directory.Exists(current.path))throw new IOException();Process.Start(new ProcessStartInfo(current.path){UseShellExecute=true});}catch{say("请检查目录是否存在。",true);}};
      save.Click+=async delegate{
        if(pending!=null){await run(pending);return;}
        if(current!=null&&name.Text.Trim()==current.name&&path.Text.Trim()==current.path&&note.Text.Trim()==current.note&&
          (mode.SelectedIndex==1)==(current.mode=="rw")){say("没有需要保存的更改。",false);return;}
        if(name.Text.Trim()==""||path.Text.Trim()==""){say("请填写名称和项目路径。",true);return;}
        arm(adding?"add":"edit");
      };
      history.Click+=delegate{
        log.Items.Clear();foreach(var item in data.history)log.Items.Add(item);
        showLog=true;sync();say(log.Items.Count==0?"暂无变更。":"最近 100 条授权变更 · Windows 本机时间",false);
      };
      back.Click+=delegate{
        if(showLog){showLog=false;fill();return;}
        if(pending!=null){pending=null;sync();say("已取消。",false);return;}
        if(adding){adding=false;fill();return;}
        host.Back();
      };
      f.FormClosing+=delegate(object sender,FormClosingEventArgs e){if(busy&&e.CloseReason==CloseReason.UserClosing)e.Cancel=true;};
      sync();f.Shown+=async delegate{await run("list");};Present(f,true);
    }
  }
}
