using System;
using System.Drawing;
using System.Windows.Forms;
using System.Threading.Tasks;
using System.Collections.Generic;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    // Each desktop session has a single console STA. Child forms are borderless
    // page surfaces. Only the offline layout tests run them standalone.
    [ThreadStatic] static ConsoleHost host;
    void Unified(string route){
      using(var window=new ConsoleHost(this,route)){
        host=window;
        try{Application.Run(window);}finally{host=null;}
      }
    }
    static void Present(ConsoleForm page,bool detail=false){
      if(host==null){using(page)page.ShowDialog();return;}
      host.Mount(page,detail);
    }
    static Task<bool> Ask(string title,string text){
      return host==null?Task.FromResult(false):host.Question(title,text);
    }

    sealed class ConsoleHost:Form {
      readonly DesktopWindow controller;
      readonly Panel rail=new Panel{BackColor=Color.White,AutoScroll=true};
      readonly Panel viewport=new Panel{BackColor=Paper,AutoScroll=true};
      static readonly string[][] navigation={
        new[]{"home","桌面","\uE7F4"},new[]{"ssh","SSH 宿主机","\uE756"},
        new[]{"nodes","网络代理","\uE774"},new[]{"credentials","密码与验证器","\uE72E"},
        new[]{"maintenance","系统维护","\uE895"},new[]{"backups","更新与备份","\uE8B7"}
      };
      readonly string[] routes=Array.ConvertAll(navigation,row=>row[0]);
      readonly List<Button> tabs=new List<Button>();
      readonly Label brand=new Label{Text="CǐD",ForeColor=Ink,TextAlign=ContentAlignment.MiddleLeft};
      readonly Label group=new Label{Text="工作环境",ForeColor=Quiet,TextAlign=ContentAlignment.MiddleLeft};
      readonly Label manage=new Label{Text="管理",ForeColor=Quiet,TextAlign=ContentAlignment.MiddleLeft};
      readonly Label hint=new Label{Text="Claude-in-Docker",ForeColor=Quiet,TextAlign=ContentAlignment.MiddleLeft};
      readonly PictureBox logo=new PictureBox{SizeMode=PictureBoxSizeMode.Zoom};
      Font caption,normal,bold,small,glyph;
      ConsoleForm current,previous;
      TaskCompletionSource<bool> pending;
      int dpi;
      string selected;
      bool placing;
      internal string Route {get{return selected;}}
      public ConsoleHost(DesktopWindow owner,string route){
        controller=owner;Text="CǐD · 本机控制台";Icon=owner.Icon;
        AutoScaleMode=AutoScaleMode.None;BackColor=Border;StartPosition=FormStartPosition.CenterScreen;
        KeyPreview=true;DoubleBuffered=true;
        logo.Image=Icon.ToBitmap();
        Controls.AddRange(new Control[]{rail,viewport});
        rail.Controls.AddRange(new Control[]{logo,brand,group,manage,hint});
        for(int i=0;i<routes.Length;i++){
          int k=i;
          var b=new Button{Text=navigation[i][1],FlatStyle=FlatStyle.Flat,Cursor=Cursors.Hand,
            TextAlign=ContentAlignment.MiddleLeft,TabIndex=i,UseVisualStyleBackColor=false};
          b.FlatAppearance.BorderSize=0;
          b.FlatAppearance.MouseOverBackColor=Color.FromArgb(235,243,255);
          b.FlatAppearance.MouseDownBackColor=Color.FromArgb(216,232,255);
          b.Paint+=(s,e)=>{
            var box=new Rectangle(X(8),0,X(26),b.Height);
            TextRenderer.DrawText(e.Graphics,navigation[k][2],glyph,box,b.ForeColor,
              TextFormatFlags.VerticalCenter|TextFormatFlags.HorizontalCenter|TextFormatFlags.NoPadding);
            if(selected==routes[k])e.Graphics.FillRectangle(SystemBrushes.Highlight,0,X(10),X(3),b.Height-X(20));
          };
          b.Click+=delegate{Navigate(routes[k]);};
          tabs.Add(b);rail.Controls.Add(b);
        }
        Tag=(Action<string>)Navigate;
        Shown+=delegate{
          if(owner.session!=null){Navigate(route??"home");owner.session.ConsoleReady(this);}
          else BeginInvoke((Action)VerifyPages);
        };
        Deactivate+=delegate{
          if(current!=null)current.Conceal();
          if(previous!=null&&selected=="credentials")Back();
        };
        FormClosing+=delegate(object s,FormClosingEventArgs e){
          if(!Ready()){e.Cancel=true;return;}
          if(owner.session!=null&&e.CloseReason==CloseReason.UserClosing)owner.session.ReturnFocus(this);
        };
      }
      // Exercise the real host with synthetic models only. Never read or render secrets.
      async void VerifyPages(){
        try{
          foreach(var route in routes){
            Navigate(route);
            await Task.Delay(45);
            if(current==null||current.TopLevel||current.Parent!=viewport||viewport.Controls.Count!=1||
              current.IsDisposed||!current.Visible||selected!=route)throw new InvalidOperationException(route);
            AuditLayout(current,"host-"+route);
            if(route=="home"){
              using(var bitmap=new Bitmap(ClientSize.Width,ClientSize.Height)){
                using(var railImage=new Bitmap(rail.Width,rail.Height))
                using(var panelImage=new Bitmap(viewport.Width,viewport.Height))
                using(var g=Graphics.FromImage(bitmap)){
                  rail.DrawToBitmap(railImage,rail.ClientRectangle);
                  viewport.DrawToBitmap(panelImage,viewport.ClientRectangle);
                  g.Clear(Border);g.DrawImageUnscaled(railImage,0,0);g.DrawImageUnscaled(panelImage,viewport.Left,0);
                }
                bitmap.Save(System.IO.Path.Combine(Root,@"local\qa\console-host.png"),System.Drawing.Imaging.ImageFormat.Png);
              }
              var original=current;
              controller.RelayPage(true);
              if(previous!=original)throw new InvalidOperationException("relay");
              AuditLayout(current,"host-forward");
              Back();
              var decision=Question("操作确认","请确认。");
              if(previous!=original||decision.IsCompleted)throw new InvalidOperationException("confirm");
              Back();
              if(await decision||current!=original)throw new InvalidOperationException("cancel");
            }
            if(route=="ssh"){
              var original=current;
              ProjectManager(true);await Task.Delay(125);
              if(previous!=original)throw new InvalidOperationException("projects");
              AuditLayout(current,"host-projects");
              using(var shot=new Bitmap(ClientSize.Width,ClientSize.Height)){
                DrawToBitmap(shot,ClientRectangle);
                shot.Save(System.IO.Path.Combine(Root,@"local\qa\console-projects.png"),System.Drawing.Imaging.ImageFormat.Png);
              }
              Back();
              JumpManager(true);await Task.Delay(125);
              if(previous!=original)throw new InvalidOperationException("jump hosts");
              AuditLayout(current,"host-jumps");
              using(var shot=new Bitmap(ClientSize.Width,ClientSize.Height)){
                DrawToBitmap(shot,ClientRectangle);
                shot.Save(System.IO.Path.Combine(Root,@"local\qa\console-jumps.png"),System.Drawing.Imaging.ImageFormat.Png);
              }
              Back();
            }
            if(route=="credentials"){
              var original=current;
              SecondFactor(null,null,true,true);
              if(current.TopLevel||previous!=original)throw new InvalidOperationException("factor");
              Back();
            }
            if(route=="backups"){
              var original=current;
              controller.ClientUpdate(true);
              AuditLayout(current,"host-client-update");
              Back();
              HistoryDetail(null,new Snapshot{valid=true,time="12:34"},true);
              if(current.TopLevel||previous!=original)throw new InvalidOperationException("detail");
              Back();
            }
          }
        }catch(Exception e){
          System.IO.File.AppendAllText(System.IO.Path.Combine(Root,@"local\qa\layout.log"),"Navigation "+selected+" "+e.GetType().Name+"\r\n");
          Environment.ExitCode=27;
        }finally{Close();}
      }
      bool Ready(){
        if(current==null||current.CanLeave())return true;
        hint.Text="请等待操作完成";hint.ForeColor=Caution;return false;
      }
      protected override bool ProcessCmdKey(ref Message msg,Keys key){
        if(key==Keys.Escape&&previous!=null){if(Ready())Back();return true;}
        return base.ProcessCmdKey(ref msg,key);
      }
      protected override void OnLoad(EventArgs e){
        dpi=MonitorDpi(this);
        var work=Screen.FromControl(this).WorkingArea;
        ClientSize=new Size(X(904),X(606));
        Bounds=InsideWorkArea(new Rectangle(work.X+(work.Width-Width)/2,work.Y+(work.Height-Height)/2,Width,Height),work);
        LayoutShell(true);base.OnLoad(e);
      }
      int X(int n){return (int)Math.Round(n*dpi/96.0);}
      Font Face(float size,bool strong=false){
        return new Font("Microsoft YaHei UI",size*dpi/72f,strong?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel);
      }
      void StyleRail(){
        for(int i=0;i<tabs.Count;i++){
          bool on=routes[i]==selected;
          var b=tabs[i];b.Font=on?bold:normal;b.ForeColor=on?Accent:Ink;
          b.BackColor=on?Color.FromArgb(226,239,255):Color.White;
          b.AccessibleDescription=on?"当前页面":"切换页面";b.Invalidate();
        }
      }
      void ReleaseFonts(){
        foreach(var f in new[]{normal,bold,caption,small,glyph})if(f!=null)f.Dispose();
      }
      void LayoutShell(bool initialize=false){
        if(placing||dpi==0||IsDisposed||WindowState==FormWindowState.Minimized)return;
        placing=true;
        try{
          int next=MonitorDpi(this);
          if(initialize||next!=dpi){
            dpi=next;ReleaseFonts();
            caption=Face(17,true);normal=Face(10);bold=Face(10,true);small=Face(8.7f);
            glyph=new Font("Segoe MDL2 Assets",X(17),FontStyle.Regular,GraphicsUnit.Pixel);
            brand.Font=caption;hint.Font=group.Font=manage.Font=small;StyleRail();
            var work=Screen.FromControl(this).WorkingArea;
            MinimumSize=new Size(Math.Min(work.Width,X(670)),Math.Min(work.Height,X(410)));
          }
          int width=X(182);
          rail.SetBounds(0,0,width,ClientSize.Height);
          viewport.SetBounds(width+1,0,Math.Max(1,ClientSize.Width-width-1),ClientSize.Height);
          rail.AutoScrollPosition=Point.Empty;
          logo.SetBounds(X(21),X(20),X(36),X(36));brand.SetBounds(X(66),X(17),X(88),X(42));
          group.SetBounds(X(21),X(79),X(125),X(24));manage.SetBounds(X(21),X(265),X(125),X(24));
          for(int i=0;i<tabs.Count;i++){
            tabs[i].Padding=new Padding(X(37),0,0,0);
            tabs[i].SetBounds(X(9),X(108+i*48+(i>=3?42:0)),X(161),X(43));
          }
          hint.SetBounds(X(19),Math.Max(X(470),rail.Height-X(50)),X(144),X(32));
          if(current!=null){
            current.RefreshDisplay();
            int x=Math.Max(0,(viewport.ClientSize.Width-current.Width)/2);
            int y=Math.Max(0,Math.Min(X(18),(viewport.ClientSize.Height-current.Height)/2));
            var offset=viewport.AutoScrollPosition;
            current.Location=new Point(x+offset.X,y+offset.Y);
          }
        }finally{placing=false;}
      }
      protected override void OnResize(EventArgs e){base.OnResize(e);LayoutShell();}
      protected override void WndProc(ref Message m){
        base.WndProc(ref m);
        if(m.Msg==0x02E0&&IsHandleCreated&&!IsDisposed)BeginInvoke((Action)(()=>LayoutShell(true)));
      }
      internal void Navigate(string route){Navigate(route,false);}
      internal void Navigate(string route,bool checkUpdates){
        if(!Array.Exists(routes,v=>v==route)||!Ready())return;
        if(previous!=null)Back();
        if(route==selected)return;
        selected=route;StyleRail();hint.Text="Claude-in-Docker";hint.ForeColor=Quiet;
        bool demo=controller.session==null;
        switch(route){
          case "ssh":controller.HostAccess(demo);break;
          case "nodes":NodeManager(this,demo);break;
          case "credentials":AccessCard(demo);break;
          case "backups":controller.Backups(this,demo);break;
          case "maintenance":controller.Maintenance(demo,false,checkUpdates);break;
          default:controller.Dashboard(true,demo,demo);break;
        }
      }
      internal void Mount(ConsoleForm page,bool detail){
        if(detail){
          previous=current;previous.Conceal();previous.Hide();
        }else if(current!=null){current.Conceal();current.Dispose();}
        viewport.AutoScrollPosition=Point.Empty;
        current=page;
        page.TopLevel=false;page.FormBorderStyle=FormBorderStyle.None;
        page.StartPosition=FormStartPosition.Manual;page.Location=Point.Empty;
        page.ShowInTaskbar=false;page.BackColor=Paper;
        viewport.Controls.Add(page);page.Show();LayoutShell();page.BringToFront();
        page.SelectNextControl(null,true,true,true,true);
      }
      internal void Back(bool accepted=false){
        if(previous==null){Navigate("home");return;}
        var old=current;current=previous;previous=null;
        old.Dispose();viewport.AutoScrollPosition=Point.Empty;current.Show();LayoutShell();
        var task=pending;pending=null;
        if(task!=null)task.SetResult(accepted);
      }
      internal Task<bool> Question(string title,string message){
        if(previous!=null)return Task.FromResult(false);
        var page=new ConsoleForm();
        StyleDialog(page,title,590,334);
        LabelAt(page,title,24,17,540,42,16,Ink,true);
        var card=Card(page,24,74,542,160);
        LabelAt(card,message,18,8,506,144,10,Ink);
        var cancel=ActionAt(page,"取消",24,257,142);
        var apply=ActionAt(page,"确认并继续",392,257,174,true);
        cancel.Click+=delegate{Back();};apply.Click+=delegate{Back(true);};
        page.ResumeLayout(true);
        pending=new TaskCompletionSource<bool>();
        Mount(page,true);cancel.Focus();
        return pending.Task;
      }
      protected override void Dispose(bool disposing){
        dpi=0;
        if(disposing&&logo.Image!=null){logo.Image.Dispose();logo.Image=null;}
        base.Dispose(disposing);if(disposing)ReleaseFonts();
      }
    }
  }
}
