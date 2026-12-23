using System;
using System.IO;
using System.Diagnostics;
using System.Drawing;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using System.Threading.Tasks;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    sealed class Snapshot {
      public string id {get;set;}
      public string time {get;set;}
      public string reason {get;set;}
      public bool valid {get;set;}
      public bool pinned {get;set;}
      public bool verified {get;set;}
      public double gib {get;set;}
      public int config {get;set;}
      public int added {get;set;}
      public int removed {get;set;}
      public string[] installedNames {get;set;}
      public string[] removedNames {get;set;}
      public string[] updatedNames {get;set;}
      public string[] heldNames {get;set;}
      public override string ToString(){
        string label;
        switch(reason){
          case "manual":label="手动备份";break;
          case "apply":label="应用更新前";break;
          case "preview":label="迁移预览前";break;
          case "rebuild":label="重建前";break;
          case "restore":case "restore-all":label="恢复前";break;
          case "reconfigure":label="调整配置前";break;
          default:label="待检查";break;
        }
        return time+"     "+label+"     "+(!valid?"文件不完整":verified?"已验证":"待验证")+(pinned?"     已固定":"");
      }
    }
    sealed class SnapshotState {
      public bool pending {get;set;}
      public bool desktop {get;set;}
      public bool running {get;set;}
      public double gib {get;set;}
      public bool? unprotected {get;set;}
      public int filesSinceRebuild {get;set;}
      public int packageChanges {get;set;}
      public Snapshot[] points {get;set;}
    }
    static async Task<string> RunSystem(string verb,Snapshot selected,Action<string> progress=null){
      if(!Regex.IsMatch(verb,@"\A(status|backup|preview|rebuild|recover|pin|unpin|verify|restore|restore-all)\z"))throw new InvalidDataException();
      string variable="";
      if(selected!=null){
        if(!Regex.IsMatch(selected.id,@"\A[0-9]{8}-[0-9]{6}-[a-f0-9]{6}\z"))throw new InvalidDataException();
        variable=" "+selected.id;
      }
      var launch=new ProcessStartInfo(Shell(),"-NoProfile -NonInteractive -NoLogo -File \""+Path.Combine(Root,"cid.ps1")+"\" system "+verb+variable);
      launch.WorkingDirectory=Root;launch.UseShellExecute=false;launch.CreateNoWindow=true;
      launch.RedirectStandardOutput=launch.RedirectStandardError=true;
      launch.StandardOutputEncoding=launch.StandardErrorEncoding=Encoding.UTF8;
      using(var job=Process.Start(launch)){
        var output=new StringBuilder();var error=job.StandardError.ReadToEndAsync();
        string line;
        while((line=await job.StandardOutput.ReadLineAsync())!=null){
          output.AppendLine(line);
          if(progress==null)continue;
          if(line.StartsWith("Checking the offline"))progress("正在核对基础镜像和可用空间…");
          if(line.StartsWith("Saving protected"))progress("正在保存系统配置、主目录和工作区…");
          if(line.StartsWith("Testing an independent"))progress("正在隔离副本中验证恢复点…");
          if(line.StartsWith("Migrating packages"))progress("正在迁移软件和配置…");
          if(line.StartsWith("Activating verified"))progress("正在启动桌面并验证隔离策略…");
        }
        await error;job.WaitForExit();
        if(job.ExitCode!=0){
          string log=output.ToString()+"\n"+error.Result;
          string note="操作未完成。请刷新备份列表后重试。";
          if(log.Contains("Insufficient disk"))note="空间不足。请在 Windows 和 Docker 数据盘上腾出空间。";
          else if(log.Contains("dpkg is busy"))note="Debian 正在安装软件。请等待安装结束后再试。";
          else if(log.Contains("switch refused")||log.Contains("Switch refused"))note="新版本未通过检查，已恢复原环境。";
          else if(log.Contains("recover"))note="操作中断。请先选择“继续恢复”。";
          else if(log.Contains("conflict")||log.Contains("Conflict")||log.Contains("configuration review")){
            var path=Regex.Match(log,@"(?:configuration review required|conflict):\s*(/[a-zA-Z0-9./_+@-]{1,100})");
            note="配置冲突，未切换。"+(path.Success?"请检查 "+path.Groups[1].Value:"请核对系统配置。");
          }else if(log.Contains("unavailable/local packages")||log.Contains("no trusted APT"))note="当前软件源无法提供所需版本，已保留原环境。请核对本地 deb 和版本锁定。";
          else if(log.Contains("apt-get failed"))note="无法从受信任的软件源恢复安装。请检查专用节点和软件源，原环境已保留。";
          else if(log.Contains("candidate"))note="请先在「系统维护」中准备更新。";
          else if(log.Contains("archive")||log.Contains("authentication tag"))note="备份未通过检查，请选择其他恢复点。";
          else if(log.Contains("operation.lock"))note="其他操作正在进行，请稍后重试。";
          throw new InvalidOperationException(note);
        }
        return output.ToString().Trim();
      }
    }
    static string CountOrUnknown(int value){return value<0?"待检查":value.ToString("N0")+" 项";}
    static void HistoryDetail(Form owner,Snapshot point,bool preview=false){
      if(point==null||!point.valid)return;
      var f=new ConsoleForm();{
        StyleDialog(f,"软件变更",550,432);
        var back=ActionAt(f,"返回",425,15,98);
        back.Click+=delegate{host.Back();};
        LabelAt(f,"软件变更",24,13,355,40,16,Ink,true);
        LabelAt(f,point.time+"    与当时的 Debian 基础镜像对比",25,56,500,28,9.2f,Quiet);
        var box=new Panel{Left=24,Top=98,Width=502,Height=262,BackColor=Color.White,Padding=new Padding(14)};
        var text=new TextBox{Dock=DockStyle.Fill,BorderStyle=BorderStyle.None,ReadOnly=true,Multiline=true,ScrollBars=ScrollBars.Vertical,
          WordWrap=true,BackColor=Color.White,ForeColor=Ink,Font=new Font("Microsoft YaHei UI",10f)};
        var lines=new StringBuilder();
        Action<string,string[]> add=delegate(string title,string[] names){
          lines.AppendLine(title+"    "+(names==null?0:names.Length));
          lines.AppendLine(names==null||names.Length==0?"无":String.Join("、",names));
          lines.AppendLine();
        };
        add("新增",point.installedNames);add("移除",point.removedNames);add("版本变化",point.updatedNames);add("已锁定",point.heldNames);
        text.Text=lines.ToString();text.Select(0,0);box.Controls.Add(text);f.Controls.Add(box);
        LabelAt(f,"包含随软件安装的依赖项。配置变更 "+point.config+" 项。",25,372,495,37,9,Quiet);
        f.Shown+=delegate{text.SelectionStart=0;text.ScrollToCaret();};
        f.ResumeLayout(true);
        if(preview)PreviewDialog(f,"packages");
        Present(f,true);
      }
    }
    bool Backups(Form owner,bool preview=false,bool livePreview=false){
      var f=new ConsoleForm();{
        StyleDialog(f,"更新与备份",700,554);
        LabelAt(f,"更新与备份",24,13,191,38,16,Ink,true);
        LabelAt(f,"软件、配置和个人文件由当前 Windows 账户加密备份。",25,54,523,26,9.2f,Quiet);
        var client=ActionAt(f,"客户端更新",226,15,145);
        client.Click+=delegate{ClientUpdate(preview);};
        var apps=ActionAt(f,"桌面应用更新",381,15,166);
        apps.Click+=delegate{if(host!=null)host.Navigate("maintenance",true);};
        var refresh=ActionAt(f,"刷新",557,15,119);
        var metrics=new Label[3];
        for(int i=0;i<3;i++){
          var panel=Card(f,24+221*i,91,210,80);
          LabelAt(panel,new[]{"软件变更","系统文件变更（估算）","备份总占用"}[i],14,7,185,23,8.8f,Quiet);
          metrics[i]=LabelAt(panel,"正在读取…",14,31,185,37,12,Ink,true);
        }
        var save=ActionAt(f,"创建备份",24,185,210,true);
        var test=ActionAt(f,"试运行新版",245,185,210);
        var rebuild=ActionAt(f,"重建桌面",466,185,210);
        var repair=ActionAt(f,"继续恢复",24,185,652,true);
        var box=Card(f,24,240,652,137);
        var heading=LabelAt(box,"恢复点",16,9,455,28,10.5f,Ink,true);
        var details=ActionAt(box,"软件变更",498,8,137);
        details.Height=32;
        var choose=Picker(box,"选择恢复点",16,47,619);
        var detail=LabelAt(box,"正在读取恢复点…",16,91,620,34,9,Quiet);
        var verify=ActionAt(f,"校验备份",24,389,133);
        var pin=ActionAt(f,"固定",168,389,112);
        var restore=ActionAt(f,"只恢复系统",291,389,171);
        var all=ActionAt(f,"恢复系统和数据",473,389,203);
        all.ForeColor=Color.FromArgb(151,60,35);
        var info=LabelAt(f,"正在检查容器和恢复点…",25,440,650,51,9,Accent);
        LabelAt(f,"自动保留最近两个已验证的恢复点。手动备份默认固定。",25,500,652,33,8.7f,Quiet);
        SnapshotState state=null;bool working=false,mutating=false,connect=false,unavailable=false;
        Func<Snapshot> pick=()=>choose.SelectedItem as Snapshot;
        Action enable=delegate{
          bool idle=!working && state!=null && !state.pending;
          Snapshot point=pick();bool chosen=idle && point!=null && point.valid;
          apps.Enabled=client.Enabled=!mutating;
          refresh.Enabled=!working;
          repair.Visible=state!=null&&state.pending;
          repair.Enabled=!working&&state!=null&&state.pending;
          save.Visible=test.Visible=rebuild.Visible=state==null||!state.pending;
          save.Enabled=test.Enabled=rebuild.Enabled=idle&&state.desktop;
          choose.Enabled=idle&&choose.Items.Count>0;
          details.Enabled=verify.Enabled=pin.Enabled=restore.Enabled=all.Enabled=chosen;
          pin.Text=point!=null&&point.pinned?"取消固定":"固定";
          if(state==null){
            heading.Text=unavailable?"恢复点  ·  暂不可用":"恢复点  ·  读取中";
            detail.Text=unavailable?"未能读取本机数据。请检查 Docker Desktop 后刷新。":"正在读取备份…";
            foreach(var metric in metrics)metric.Text=unavailable?"暂不可用":"正在读取…";
          }
          else if(point==null)detail.Text="还没有恢复点。点击「创建备份」开始。";
          else if(!point.valid)detail.Text="这个恢复点不完整。请选择其他版本。";
          else detail.Text=String.Format("新增 {0} 项　·　移除 {1} 项　·　配置变更 {2} 项　·　{3:N2} GiB",point.added,point.removed,point.config,point.gib);
        };
        Action<SnapshotState,string> paint=(next,preferred)=>{
          state=next;
          metrics[0].Text=!next.running&&next.packageChanges<0?"启动后可查看":CountOrUnknown(next.packageChanges);
          metrics[1].Text=CountOrUnknown(next.filesSinceRebuild);
          metrics[2].Text=next.gib.ToString("N2")+" GiB";
          choose.Items.Clear();int index=0;
          foreach(var pt in next.points){
            if(pt.id==preferred)index=choose.Items.Count;
            choose.Items.Add(pt);
          }
          if(choose.Items.Count>0)choose.SelectedIndex=index;
          heading.Text="恢复点（"+choose.Items.Count+"）";
          enable();
        };
        choose.SelectedIndexChanged+=delegate{enable();};
        Func<string,Task> run=async verb=>{
          if(working)return;
          bool selected=verb=="pin"||verb=="unpin"||verb=="verify"||verb=="restore"||verb=="restore-all";
          bool interrupts=verb=="backup"||verb=="preview"||verb=="rebuild"||verb=="recover"||verb.StartsWith("restore");
          var pt=pick();
          if(selected&&pt==null)return;
          if(interrupts){
            string message=verb=="restore-all"?"恢复 "+pt.time+" 的系统、主目录和工作区。当前文件会被切换到历史版本。":
              verb=="restore"?"恢复 "+pt.time+" 的系统和软件。继续使用当前主目录和工作区。":
              verb=="rebuild"?"从当前系统的离线备份重建桌面，保留已安装的程序和配置。":
              verb=="recover"?"检查上次中断的位置，完成恢复或回退到原版本。":
              verb=="preview"?"将备份桌面，在副本上试用新版，再返回原版本。":
                "创建一份固定的系统和数据备份，验证后恢复原先的运行状态。";
            if(!await Ask("更新与备份",message+"\n\n这会关闭桌面应用，并中断远程连接。已保存工作并继续吗？"))return;
          }
          working=true;mutating=verb!="status";unavailable=false;enable();
          info.Text=verb=="status"?"正在读取本机数据…":interrupts||verb=="verify"?"正在验证，请保持 Docker Desktop 运行。":"正在更新固定状态…";
          string note=null;bool failed=false;
          try{
            if(verb!="status"){
              await RunSystem(verb,selected?pt:null,stage=>info.Text=stage);
              if(interrupts)connect=true;
              note=verb=="preview"?"新版验证通过，当前桌面未变。":
                verb=="backup"?"备份已验证并固定。":verb=="verify"?"备份校验和试启动均已通过。":
                verb=="pin"?"此恢复点会一直保留。":verb=="unpin"?"已取消固定。":
                "操作完成，已核对桌面和网络策略。";
            }
          }catch(Exception e){
            failed=true;note=e is InvalidOperationException?e.Message:"无法执行操作，请检查安装环境。";
          }
          try{
            if(verb!="status")info.Text="正在刷新恢复点和桌面状态…";
            var actual=new JavaScriptSerializer().Deserialize<SnapshotState>(await RunSystem("status",null));
            if(f.IsDisposed)return;
            paint(actual,!interrupts&&pt!=null?pt.id:null);
            if(actual.pending){failed=true;note="上次更新中断。请先选择“继续恢复”。";}
            if(!actual.running)connect=false;
            if(connect&&session!=null){session.DesktopChanged(false);connect=false;}
            if(note==null)note=!actual.desktop?"桌面缺失，请先选择恢复点。":
              !actual.running?"桌面未运行。仍可备份、校验和恢复。":
              actual.unprotected==true?"有未备份的系统改动，建议创建备份。":
              actual.unprotected==false?"系统没有新改动。个人文件仍需单独创建备份。":
              "备份时会核对实际文件改动。";
          }catch{
            if(f.IsDisposed)return;
            failed=true;state=null;unavailable=true;choose.Items.Clear();
            note=(note==null?"":note+" ")+"暂时无法核对状态，请检查 Docker 后刷新。";
          }
          finally{working=false;if(!f.IsDisposed)enable();}
          info.ForeColor=failed?Color.Firebrick:Accent;info.Text=note;
        };
        refresh.Click+=async delegate{await run("status");};
        save.Click+=async delegate{await run("backup");};
        repair.Click+=async delegate{await run("recover");};
        rebuild.Click+=async delegate{await run("rebuild");};
        test.Click+=async delegate{await run("preview");};
        details.Click+=delegate{HistoryDetail(f,pick());};
        verify.Click+=async delegate{await run("verify");};
        pin.Click+=async delegate{await run(pick().pinned?"unpin":"pin");};
        restore.Click+=async delegate{await run("restore");};
        all.Click+=async delegate{await run("restore-all");};
        f.ResumeLayout(true);
        enable();
        f.FormClosing+=delegate(object sender,FormClosingEventArgs e){if(working&&mutating&&e.CloseReason==CloseReason.UserClosing)e.Cancel=true;};
        if(preview){
          paint(new SnapshotState{desktop=true,running=true,filesSinceRebuild=12,packageChanges=3,gib=2.08,
            points=new[]{new Snapshot{id="20261220-093700-123abc",time="2026-12-20 17:37",reason="manual",valid=true,pinned=true,verified=true,gib=0.18,config=3,added=2,removed=1}}},null);
          info.Text="创建备份时会核对文件改动。";
          if(host==null)HistoryDetail(null,pick(),true);
          PreviewDialog(f,"backups");
        }else{
          if(livePreview){f.Opacity=0;f.ShowInTaskbar=false;}
          f.Shown+=async delegate{
            if(livePreview){
              using(var b=new Bitmap(f.Width,f.Height)){
                f.DrawToBitmap(b,new Rectangle(Point.Empty,f.Size));b.Save(Path.Combine(Root,@"local\qa\backups-loading.png"),System.Drawing.Imaging.ImageFormat.Png);
              }
            }
            await run("status");
            if(livePreview){
              AuditLayout(f,"backups-live");
              using(var b=new Bitmap(f.Width,f.Height)){
                f.DrawToBitmap(b,new Rectangle(Point.Empty,f.Size));b.Save(Path.Combine(Root,@"local\qa\backups-live.png"),System.Drawing.Imaging.ImageFormat.Png);
              }
              if(state==null)Environment.ExitCode=8;
              f.Close();
            }
          };
        }
        Present(f);
        return connect;
      }
    }
  }
}
