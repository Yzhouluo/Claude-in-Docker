using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    sealed class AppVersion {
      public string key {get;set;}
      public string current {get;set;}
      public string latest {get;set;}
      public string state {get;set;}
    }
    sealed class Report {
      public readonly string title,body;
      public readonly int level;
      public readonly bool update;
      public Report(string title,string body,int level=0,bool update=false){
        this.title=title;this.body=body;this.level=level;this.update=update;
      }
    }
    static Report Versions(string json){
      var rows=new JavaScriptSerializer().Deserialize<AppVersion[]>(json);
      string[] keys={"desktop","cli","chrome"},names={"Claude Desktop","Claude Code","Chrome"};
      if(rows==null||rows.Length!=3)throw new InvalidDataException();
      var lines=new List<string>();int updates=0,errors=0,ahead=0;
      for(int i=0;i<rows.Length;i++){
        var row=rows[i];
        if(row.key!=keys[i])throw new InvalidDataException();
        const string number=@"\A\d+(\.\d+){2,3}(-\d+)?\z";
        bool have=Regex.IsMatch(row.current??"",number);
        string line=names[i]+"    "+(have?row.current:"未读取到版本");
        if(!have||!Regex.IsMatch(row.latest??"",number)||row.state=="error"){
          errors++;line+="    ·    未完成检查";
        }else if(row.state=="update"&&row.current!=row.latest){
          updates++;line+="    →    "+row.latest;
        }else if(row.state=="ahead"){
          ahead++;line+="    ·    高于稳定版 "+row.latest;
        }else if(row.state=="current"&&row.current==row.latest)line+="    ·    已是最新版本";
        else throw new InvalidDataException();
        lines.Add(line);
      }
      string tip=errors>0?"请检查网络和软件源后重试。":
        ahead>0?"当前版本较新。为避免降级，已暂停批量更新。":
        updates>0?"更新会自动备份并重启桌面，请先保存工作。":
        "无需安装更新。";
      return new Report(errors>0?"部分应用未能检查":ahead>0?"请核对版本差异":updates>0?"发现 "+updates+" 项更新":"桌面应用已是最新版本",
        String.Join("\r\n\r\n",lines.ToArray())+"\r\n\r\n"+tip,errors+ahead>0?1:updates>0?3:0,updates>0&&errors+ahead==0);
    }

    static readonly Dictionary<string,string> Findings=new Dictionary<string,string>{
      {"dockerDNS","Docker 内部 DNS"},{"dns","DNS 解析与转发"},{"dnsPolicy","私网、重绑定与保留域名过滤"},
      {"egress","不同协议的出口地址不一致"},{"bridge","Docker 网桥"},{"ssh","宿主机 SSH"},
      {"hostProxy","宿主机代理"},{"metadata","云元数据服务"},{"dockerAPI","Docker API"},
      {"ipv6","IPv6 直连"},{"DoT","外部加密 DNS 直连"},{"https","HTTPS 出口"},
      {"http1","HTTP/1.1"},{"http2","HTTP/2"},{"http3","HTTP/3"},{"stun","WebRTC / STUN 出口"},
      {"git","GitHub SSH 连通性"},{"claude","Claude 服务连通性"}
    };
    static Report NetworkReport(bool success,string log){
      var risks=new List<string>();var missing=new List<string>();
      foreach(Match m in Regex.Matches(log,@"(?m)^CID_(RISK|INCOMPLETE) ([a-zA-Z0-9]+)\r?$")){
        string issue;
        if(!Findings.TryGetValue(m.Groups[2].Value,out issue))issue="未知检查项";
        if(m.Groups[1].Value=="RISK")risks.Add(issue);else missing.Add(issue);
      }
      if(log.Contains("Local gate response: 200"))risks.Add("本机桌面允许匿名访问");
      if(log.Contains("Relay endpoint reachable")||log.Contains("Missing relay firewall element")||
         log.Contains("Relay DNS policy failure")||log.Contains("Relay isolation missing"))risks.Add("公网中转隔离异常");
      if(risks.Count>0)return new Report("发现网络隔离风险",
        "风险项    "+String.Join("、",risks.ToArray())+"\r\n\r\n请暂停敏感操作。检查代理和防火墙后再试。"+
        (missing.Count>0?"\r\n\r\n未完成    "+String.Join("、",missing.ToArray()):""),2);
      if(missing.Count>0)return new Report("部分项目未完成",
        "未通过    "+String.Join("、",missing.ToArray())+"\r\n\r\n请检查代理和 DNS 后重试。",1);
      bool relay=log.Contains("PASS relay DNS and TCP isolation");
      bool local=log.Contains("SKIP relay-only checks (local installation)")&&!log.Contains("Mode: remote");
      if(!success||!log.Contains("All transport, DNS and egress assertions passed.")||(!relay&&!local))
        return Problem(log,true);
      string service="";
      foreach(string key in new[]{"claude","api"}){
        var m=Regex.Match(log,@"(?m)^"+key+@" (\d{3}) \d+ms\r?$");
        if(!m.Success)return Problem("",true);
        service+=(key=="claude"?"Claude 网页    ":"　·　Claude API    ")+"HTTP "+m.Groups[1].Value;
      }
      return new Report("网络隔离检查通过",
        "已拦截    宿主机、Docker API、云元数据和私网 DNS\r\n\r\n出口一致    HTTPS、HTTP/1.1、HTTP/2"+
        (log.Contains("CID_TCP_ONLY")?"\r\nSOCKS5 仅 TCP，HTTP/3 与 STUN 未收到应答":"、HTTP/3、WebRTC")+
        (log.Contains("CID_HOST_SOCKS")?"\r\n出口跟随 Windows 代理":"")+"\r\n\r\n"+
        (relay?"公网中转    DNS 和端口隔离通过":"公网中转    未配置，已跳过专用检查")+"\r\n\r\n"+
        service+"\r\n"+(service.Contains("403")?"访问被拒绝（403）。请在浏览器中确认访问权限。":"仅测连通性，未验证登录或模型调用。"));
    }
    static Report Problem(string log,bool network=false){
      string tip=network?"请先启动桌面，再检查代理节点。":"请检查 Docker Desktop 和代理节点后重试。";
      if(log.Contains("operation.lock"))tip="另一项维护操作正在运行。请等待它结束后重试。";
      else if(log.Contains("Start the desktop")||log.Contains("unhealthy")||log.Contains("not running"))tip="请先启动桌面，等状态变为「运行中」后重试。";
      else if(log.Contains("SSH revocation"))tip="已开启 Windows 协同。请先关闭 SSH 协同再检查。";
      else if(log.Contains("Insufficient disk"))tip="磁盘空间不足，请清理 Docker 数据盘后重试。";
      else if(log.Contains("dpkg is busy"))tip="Debian 正在安装其他软件。请等待安装结束后重试。";
      else if(log.Contains("configuration review required")||log.Contains("three-way configuration conflict")||log.Contains("binary conflict:")){
        bool ssh=log.Contains("/etc/cid/ssh_config")||log.Contains("/etc/ssh/ssh_config.d/10-cid.conf");
        tip=ssh?"SSH 配置与新版冲突。请核对配置内容和文件权限，再重试更新。":"系统配置与新版冲突。请在「更新与备份」预览迁移，核对本机改动。";
      }
      else if(log.Contains("no trusted APT solution")||log.Contains("apt-get failed"))tip="无法迁移已安装的软件。请检查 Debian 软件源和软件包依赖。";
      else if(log.Contains("Unexpected SSH configuration permissions"))tip="新版镜像的 SSH 配置权限不正确。请重新准备更新。";
      else if(log.Contains("recover"))tip="上次切换中断。请打开「更新与备份」继续恢复。";
      else if(log.Contains("Switch refused"))tip="新版未通过检查，已恢复原环境。";
      else if(Regex.IsMatch(log,@"(?i)Expired signed \w+ release"))tip="软件源签名已过期。请核对系统时间，稍后重试。";
      else if(Regex.IsMatch(log,@"(?i)Untrusted \w+ release signature|BAD signature|NO_PUBKEY|EXPKEYSIG|BADSIG|signatures were invalid"))tip="软件源签名未通过验证，已停止安装。请检查发布者密钥。";
      else if(Regex.IsMatch(log,@"(?i)SHA256 mismatch|No SHA256 in signed release|checksum mismatch|hash sum mismatch|Bad Claude Code manifest"))tip="下载文件或清单未通过校验，已停止安装。请重新下载。";
      else if(log.Contains("Download failed"))tip="下载失败，请检查网络和构建代理后重试。";
      else if(log.Contains("versions")||log.Contains("Version check"))tip="未能核对稳定版或软件源已变化。请重新检查更新。";
      else if(log.Contains("build failed"))tip="新版桌面准备失败，请检查网络和磁盘空间。";
      else if(log.Contains("candidate"))tip="尚未准备更新，请先在「更多操作」中选择应用。";
      else if(log.Contains("Relay")||log.Contains("relay"))tip="中转配置或隔离检查未通过。请核对中转设置并重试。";
      return new Report(network?"网络检查未完成":"操作未完成",tip,1);
    }
    void Maintenance(bool preview=false,bool verify=false,bool checkUpdates=false){
      var f=new ConsoleForm();
      var timer=new Timer{Interval=500};
      var extra=new ContextMenuStrip();
      f.Disposed+=delegate{timer.Dispose();extra.Dispose();};
      {
        StyleDialog(f,"系统维护",654,476);
        LabelAt(f,"系统维护",24,13,368,39,16,Ink,true);
        var timestamp=LabelAt(f,"",417,19,212,28,9,Quiet);
        timestamp.TextAlign=ContentAlignment.MiddleRight;
        var versions=ActionAt(f,"检查桌面应用更新",24,71,199);
        var network=ActionAt(f,"检查网络隔离",235,71,200);
        var more=ActionAt(f,"更多操作  ▾",447,71,182);
        var result=Card(f,24,125,606,270);
        var bar=new Panel{Left=18,Top=18,Width=4,Height=26};result.Controls.Add(bar);
        var heading=LabelAt(result,"",32,10,557,41,13,Ink,true);
        var reportArea=new Panel{Left=19,Top=63,Width=568,Height=189,AutoScroll=true,AccessibleName="检查详情"};
        result.Controls.Add(reportArea);
        var body=new Label{AutoSize=true,UseMnemonic=false,ForeColor=Ink,BackColor=Color.White};
        reportArea.Controls.Add(body);
        reportArea.SizeChanged+=delegate{
          body.MaximumSize=new Size(Math.Max(1,reportArea.Width-SystemInformation.VerticalScrollBarWidth-2),0);
        };
        var note=LabelAt(f,"检查不会安装软件或关闭桌面。",24,407,424,49,9,Quiet);
        var update=ActionAt(f,"更新桌面应用",462,411,167,true);
        f.ResumeLayout(true);
        Action<Report> show=delegate(Report r){
          heading.Text=r.title;
          bar.BackColor=heading.ForeColor=new[]{Color.FromArgb(13,116,83),Color.FromArgb(151,87,5),
              Color.FromArgb(184,42,44),Color.FromArgb(24,94,197)}[r.level];
          reportArea.AutoScrollPosition=Point.Empty;
          body.Text=r.body;update.Visible=r.update;
        };
        show(new Report("选择检查项目","桌面应用更新\r\n查看 Claude Desktop、Claude Code 和 Chrome 的新版本。\r\n\r\n网络隔离\r\n检查网络出口、域名解析和公网中转。",3));
        bool running=false;
        Action<int> select=delegate(int index){
          var controls=new[]{versions,network,more};
          int active=index==0||index==2?0:index==1?1:2;
          for(int i=0;i<controls.Length;i++){
            var btn=controls[i];
            btn.Enabled=!running||active==i;
            if(btn.Enabled)StyleAction(btn,active==i);
            btn.Cursor=running?Cursors.WaitCursor:Cursors.Hand;
          }
        };
        var elapsed=new Stopwatch();
        timer.Tick+=delegate{timestamp.Text="进行中   "+(int)elapsed.Elapsed.TotalSeconds+" 秒";};
        string[] commands={"apps versions","check","apps refresh","apps upgrade desktop","apps upgrade cli","apps upgrade chrome","apps upgrade all","apps apply"};
        Func<int,Task> execute=async delegate(int index){
          if(running)return;
          bool apply=index==2||index==7;
          if(apply&&!await Ask("安装更新",(index==2?"下载并验证更新后，将备份并重启桌面。":"将备份桌面并安装已准备的更新。")+
            "\n这会关闭桌面应用并中断远程连接。已保存工作并继续吗？"))return;
          note.Text=apply?"请保持 Docker Desktop 运行，等待切换完成。":"检查和准备不会关闭桌面。";
          running=true;select(index);
          timestamp.Text="正在开始…";elapsed.Restart();timer.Start();
          show(new Report(index==0?"正在检查稳定版…":index==1?"正在检查网络隔离…":index==2?"正在复核版本…":apply?"正在备份并切换…":"正在准备更新…",
            index==1?"正在核对代理出口和中转设置。":index==0?"正在比较已安装版本和最新稳定版。":"请保持 Docker Desktop 运行，准备更新需要几分钟。",3));
          try{
            var p=new ProcessStartInfo(Shell(),"-NoProfile -NoLogo -NonInteractive -File \""+Path.Combine(Root,"cid.ps1")+"\" "+commands[index]);
            p.WorkingDirectory=Root;p.UseShellExecute=false;p.CreateNoWindow=true;
            p.RedirectStandardOutput=p.RedirectStandardError=true;
            p.StandardOutputEncoding=p.StandardErrorEncoding=Encoding.UTF8;
            using(var job=Process.Start(p)){
              var err=job.StandardError.ReadToEndAsync();
              var output=new StringBuilder();
              string line;
              while((line=await job.StandardOutput.ReadLineAsync())!=null){
                output.AppendLine(line);
                if(line=="CID_STAGE download")heading.Text="正在下载并验证更新…";
                if(line=="CID_STAGE build")heading.Text="正在构建并测试桌面…";
                if(line=="CID_STAGE switch")heading.Text="正在备份、迁移并重启桌面…";
                if(index==1&&line.StartsWith("PASS  local"))heading.Text="正在核对网络配置…";
                if(index==1&&line.StartsWith("Verified persistent"))heading.Text="正在验证 DNS 和代理出口…";
                if(index==1&&line.StartsWith("All transport"))heading.Text="正在检查中转隔离…";
              }
              string log=output.ToString()+"\n"+await err;
              job.WaitForExit();
              if(index==1)show(NetworkReport(job.ExitCode==0,log));
              else if(job.ExitCode!=0)show(Problem(log));
              else if(index==0)show(Versions(output.ToString()));
              else if(index==2&&log.Contains("CID_ALREADY_CURRENT"))show(new Report("桌面应用已是最新版本","已重新核对，无需安装或重启。"));
              else if(apply){
                if(index==2&&!log.Contains("CID_UPDATED"))throw new InvalidDataException();
                show(new Report("桌面应用已更新","桌面已重启，正在恢复连接。"));f.Tag=true;if(session!=null)session.DesktopChanged(false);
              }else show(new Report("更新已准备好","请先保存工作，再选择「更多操作 → 安装已准备的更新」。"));
            }
          }catch{show(Problem("",index==1));}
          finally{
            timer.Stop();timestamp.Text=DateTime.Now.ToString("HH:mm:ss")+"   ·   耗时 "+(int)elapsed.Elapsed.TotalSeconds+" 秒";
            note.Text=f.Tag!=null?"已请求重新连接桌面。":"检查不会安装软件或关闭桌面。";
            running=false;select(index);
          }
        };
        if(checkUpdates&&!preview)f.Shown+=async delegate{await execute(0);};
        versions.Click+=async delegate{await execute(0);};
        network.Click+=async delegate{await execute(1);};
        update.Click+=async delegate{await execute(2);};
        int next=3;
        foreach(string title in new[]{"准备 Claude Desktop 更新","准备 Claude Code 更新","准备 Chrome 更新","准备全部应用更新","安装已准备的更新"}){
          int idx=next++;
          if(idx==7)extra.Items.Add(new ToolStripSeparator());
          extra.Items.Add(title,null,async delegate{await execute(idx);});
        }
        more.Click+=delegate{if(!running)extra.Show(more,0,more.Height);};
        f.FormClosing+=delegate(object sender,FormClosingEventArgs e){
          if(running&&e.CloseReason==CloseReason.UserClosing){
            e.Cancel=true;note.Text="请等本次操作结束后再关闭窗口。";
          }
        };
        if(verify){
          f.ShowInTaskbar=false;f.Opacity=0;
          f.Shown+=async delegate{
            try{
              foreach(int idx in new[]{0,1}){
                await execute(idx);
                using(var image=new Bitmap(f.Width,f.Height)){
                  f.DrawToBitmap(image,new Rectangle(Point.Empty,f.Size));
                  image.Save(Path.Combine(Root,"local","qa",idx==0?"apps-check.png":"net-check.png"),System.Drawing.Imaging.ImageFormat.Png);
                }
                if(heading.ForeColor!=Color.FromArgb(13,116,83)&&!update.Visible)Environment.ExitCode=8+idx;
              }
              if(NetworkReport(false,"CID_RISK dockerAPI\n").level!=2||NetworkReport(false,"CID_INCOMPLETE stun\n").level!=1||
                 NetworkReport(true,"").level==0)Environment.ExitCode=10;
            }finally{f.Close();}
          };
        }
        if(preview){
          var sample=Versions(@"[{""key"":""desktop"",""current"":""19.0.0"",""latest"":""19.0.0"",""state"":""current""},{""key"":""cli"",""current"":""2.1.0"",""latest"":""2.1.1"",""state"":""update""},{""key"":""chrome"",""current"":""159.0.0"",""latest"":""159.0.0"",""state"":""current""}]");
          const string valid="gpgv: Good signature from publisher\nSHA256 verified\n";
          if(!Problem(valid+"CID: configuration review required: /etc/cid/ssh_config").body.Contains("SSH")||
             !Problem(valid+"Download failed").body.Contains("下载失败")||
             !Problem("Untrusted desktop release signature").body.Contains("签名")||
             !Problem("SHA256 mismatch for desktop.deb").body.Contains("校验"))throw new InvalidDataException();
          if(!sample.update||NetworkReport(false,"CID_RISK dockerAPI\n").level!=2||
            NetworkReport(false,"CID_INCOMPLETE stun\n").level!=1||NetworkReport(true,"").level==0)
            throw new InvalidDataException();
          select(0);show(sample);
          f.Shown+=delegate{
            show(new Report("测试",new string('测',1200),2));
            reportArea.PerformLayout();
            if(!reportArea.VerticalScroll.Visible)Environment.ExitCode=26;
            show(sample);
          };
          PreviewDialog(f,"maintenance");
        }
        Present(f);
      }
    }
  }
}
