using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Windows.Forms;
using System.Runtime.InteropServices;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    static readonly Color Ink=Color.FromArgb(24,45,73), Quiet=Color.FromArgb(77,97,123), Accent=Color.FromArgb(24,94,197);
    // Test-only dimensions emulate other scale factors without changing Windows.
    static int previewPercent;
    static int PreviewConsole(bool matrix){
      string dir=Path.Combine(Root,"local","qa");
      Directory.CreateDirectory(dir);
      File.WriteAllText(Path.Combine(dir,"layout.log"),"");
      foreach(int scale in matrix?new[]{100,125,150,175,200,0}:new[]{0}){
        previewPercent=scale;
        AccessCard(true);
        if(matrix){SecondFactor(null,null,true,true);SecondFactor(null,null,false,true);}
        for(int i=0;i<3;i++)NodeManager(null,true,i);
        using(var w=new DesktopWindow()){
          w.Maintenance(true);w.Backups(null,true);
          if(matrix)w.Dashboard(true,true,true);
        }
      }
      if(matrix){
        using(var owner=new DesktopWindow())
        using(var shell=new ConsoleHost(owner,null){ShowInTaskbar=false,Opacity=0}){
          host=shell;
          try{shell.ShowDialog();}finally{host=null;}
        }
      }
      return Environment.ExitCode;
    }
    static void StyleDialog(Form f,string title,int width,int height){
      f.SuspendLayout();
      f.Text="CǐD · "+title;
      f.Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
      f.AutoScaleMode=AutoScaleMode.None;
      f.Font=new Font("Microsoft YaHei UI",9.5f);
      f.BackColor=Color.FromArgb(242,246,252);
      f.StartPosition=FormStartPosition.CenterScreen;
      f.FormBorderStyle=FormBorderStyle.Sizable;f.MinimizeBox=false;f.MaximizeBox=false;
      f.AutoScroll=false;
      f.ClientSize=new Size(width,height);
    }
    static DataObject PrivateText(string text){
      var data=new DataObject();
      data.SetText(text,TextDataFormat.UnicodeText);
      foreach(string key in new[]{"CanIncludeInClipboardHistory","CanUploadToCloudClipboard","ExcludeClipboardContentFromMonitorProcessing"})
        data.SetData(key,false,new MemoryStream(new byte[4]));
      return data;
    }
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    static void CopyPrivate(string text){
      if(String.IsNullOrWhiteSpace(text))throw new InvalidDataException();
      Clipboard.SetDataObject(PrivateText(text),true,4,50);
      uint revision=GetClipboardSequenceNumber();
      var timer=new Timer{Interval=30000};
      timer.Tick+=delegate{
        timer.Stop();timer.Dispose();
        try{if(revision!=0 && revision==GetClipboardSequenceNumber())Clipboard.Clear();}catch(ExternalException){}
      };
      timer.Start();
    }
    static void AccessCard(bool preview=false){
      string dir=Path.Combine(Root,"local",FolderName);
      bool remote=preview||File.Exists(Path.Combine(dir,"remote-password"));
      var form=new ConsoleForm();{
        StyleDialog(form,"密码与验证器",662,467);
        LabelAt(form,"密码与验证器",24,12,420,39,16,Ink,true);
        LabelAt(form,"切换窗口时，密码会自动隐藏。",25,51,610,28,9.5f,Quiet);
        var status=LabelAt(form,"请单独保管密钥环恢复密码。",25,414,614,37,9,Quiet);
        var hide=new List<Action>();
        string[] titles={"本机桌面","远程桌面","Linux 密钥环"};
        string[] notes={new Uri(Origin).Authority,"密码 + 动态验证码","恢复密码"};
        for(int i=0;i<3;i++){
          int k=i;
          bool available=preview||File.Exists(Path.Combine(dir,new[]{"desktop-password","remote-password","keyring.dpapi"}[i]));
          Func<string> read=delegate{
            if(preview)return new string((char)('a'+k),k==0?48:64);
            return k==2?Recovery():File.ReadAllText(Path.Combine(dir,k==0?"desktop-password":"remote-password")).Trim();
          };
          var card=Card(form,24,95+83*i,614,74);
          LabelAt(card,titles[i],16,10,139,27,10,Ink,true);
          LabelAt(card,notes[i],16,37,140,24,8.5f,Quiet);
          var field=new TextBox{Left=159,Top=15,Width=272,Height=47,Multiline=true,ReadOnly=true,BorderStyle=BorderStyle.None,
            BackColor=Color.White,ForeColor=Ink,Font=new Font("Consolas",9.5f),WordWrap=true,TabStop=false,ShortcutsEnabled=false};
          card.Controls.Add(field);
          var mask=LabelAt(card,available?"••••  ••••  ••••  ••••":"未配置",158,10,271,54,10,Quiet);
          var reveal=ActionAt(card,"显示",441,18,72);
          var copy=ActionAt(card,"复制",523,18,74,true);
          field.AccessibleName=titles[i]+"密码";
          copy.AccessibleName="复制"+titles[i]+"密码";
          reveal.AccessibleName="显示或隐藏"+titles[i]+"密码";
          copy.Enabled=reveal.Enabled=available;
          Action reset=delegate{field.Clear();field.ClearUndo();field.Visible=false;mask.Visible=true;reveal.Text="显示";};
          reset();hide.Add(reset);
          reveal.Click+=delegate{
            if(field.Visible){reset();return;}
            try{foreach(var hideOther in hide)hideOther();field.Text=read();field.Select(0,0);mask.Visible=false;field.Visible=true;reveal.Text="隐藏";}
            catch{reset();status.ForeColor=Color.Firebrick;status.Text="无法读取密码。请确认 Windows 账户。";}
          };
          copy.Click+=delegate{
            try{var text=read();if(preview){
              if((string)PrivateText(text).GetData(DataFormats.UnicodeText)!=text)throw new InvalidDataException();
            }else CopyPrivate(text);
            status.Text="已复制"+titles[k]+"密码。保持控制台打开，30 秒后自动清除本次复制。";
            status.ForeColor=Accent;}
            catch{status.ForeColor=Color.Firebrick;status.Text="复制失败。请检查剪贴板后重试。";}
          };
        }
        var qr=ActionAt(form,"绑定验证器",24,359,190);
        var codes=ActionAt(form,"一次性恢复码",226,359,194);
        var done=ActionAt(form,"返回概览",476,359,162,true);
        qr.Enabled=remote&&!preview&&File.Exists(Path.Combine(dir,"totp-qr.png"));
        codes.Enabled=remote&&!preview&&File.Exists(Path.Combine(dir,"recovery-codes"));
        Action<bool> openFactor=scan=>{
          try{SecondFactor(form,dir,scan);}
          catch{status.ForeColor=Color.Firebrick;status.Text=scan?"无法打开二维码，请检查验证器配置。":"无法读取恢复码，请检查本机配置。";}
        };
        qr.Click+=delegate{openFactor(true);};
        codes.Click+=delegate{openFactor(false);};
        done.Click+=delegate{host.Back();};form.CancelButton=done;
        form.Deactivate+=delegate{foreach(var reset in hide)reset();};
        form.ResumeLayout(true);
        if(preview)PreviewDialog(form,"credentials");
        Present(form);
      }
    }
    static void SecondFactor(Form owner,string dir,bool qr,bool preview=false){
      var f=new ConsoleForm();{
        StyleDialog(f,qr?"绑定验证器":"一次性恢复码",446,442);
        LabelAt(f,qr?"用验证器扫码绑定":"一次性恢复码",22,14,286,35,14,Ink,true);
        LabelAt(f,"请勿转发。切换窗口后会自动关闭。",24,52,404,28,9,Quiet);
        var back=ActionAt(f,"返回",326,13,96);
        back.Click+=delegate{host.Back();};
        if(qr){
          using(var source=preview?new Bitmap(300,300):Image.FromFile(Path.Combine(dir,"totp-qr.png"))){
            var image=new Bitmap(source);
            f.Controls.Add(new PictureBox{Left=73,Top=90,Width=300,Height=300,Image=image,SizeMode=PictureBoxSizeMode.Zoom});
            f.Disposed+=delegate{image.Dispose();};
          }
        }else{
          var box=new TextBox{Left=24,Top=89,Width=398,Height=286,ReadOnly=true,Multiline=true,ScrollBars=ScrollBars.Vertical,
            BackColor=Color.White,Font=new Font("Consolas",11),ShortcutsEnabled=false,Lines=preview?new[]{"example-only"}:File.ReadAllLines(Path.Combine(dir,"recovery-codes"))};
          f.Controls.Add(box);box.Select(0,0);
          var copy=ActionAt(f,"复制恢复码",24,388,398,true);
          copy.Click+=delegate{try{CopyPrivate(box.Text);copy.Text="已复制";}catch{copy.Text="复制失败，点击重试";}};
        }
        f.ResumeLayout(true);
        if(preview)PreviewDialog(f,qr?"qr-layout":"codes-layout");
        Present(f,true);
      }
    }
    // Check actual native control rectangles. Never record text or credentials.
    static void AuditLayout(Control parent,string page){
      foreach(Control c in parent.Controls){
        if(!c.Visible)continue;
        string name=page+"/"+c.GetType().Name+"["+parent.Controls.IndexOf(c)+"]";
        string error="";
        if(!(parent is Form)&&!(parent is Panel&&((Panel)parent).AutoScroll)&&(c.Right>parent.ClientSize.Width+1||c.Bottom>parent.ClientSize.Height+1||c.Top<0||c.Left<0))error="outside";
        if(c is TextBox&&c.Height<c.Font.Height)error="short field";
        if((c is Label&&!c.AutoSize) || c is Button || c is CheckBox){
          int width=c.Width-(c is CheckBox?c.Font.Height+6:0);
          Size wanted=TextRenderer.MeasureText(c.Text,c.Font,new Size(Math.Max(1,width),10000),TextFormatFlags.WordBreak|TextFormatFlags.NoPrefix);
          if(wanted.Height>c.Height+1)error="short text "+wanted;
        }
        foreach(Control other in parent.Controls){
          if(!other.Visible||parent.Controls.IndexOf(other)<=parent.Controls.IndexOf(c))continue;
          var cross=Rectangle.Intersect(c.Bounds,other.Bounds);
          if(cross.Height>1&&cross.Width>1)error+=" overlaps "+other.GetType().Name+" "+other.Bounds;
        }
        if(error.Length>0){
          File.AppendAllText(Path.Combine(Root,"local","qa","layout.log"),previewPercent+"% "+name+" "+c.Bounds+" "+error+Environment.NewLine);
          Environment.ExitCode=21;
        }
        AuditLayout(c,name);
      }
    }
    static void PreviewDialog(Form f,string name){
      if(host!=null)return;
      f.ShowInTaskbar=false;f.Opacity=0;
      f.Shown+=delegate{
        string dir=Path.Combine(Root,"local","qa");
        Directory.CreateDirectory(dir);
        Action<string> snap=delegate(string suffix){
          ((ConsoleForm)f).VerifyDisplay(name+suffix);
          AuditLayout(f,name+suffix);
          if(previewPercent!=0)return;
          using(var b=new Bitmap(f.Width,f.Height)){
            f.DrawToBitmap(b,new Rectangle(Point.Empty,f.Size));
            b.Save(Path.Combine(dir,name+suffix+".png"),System.Drawing.Imaging.ImageFormat.Png);
          }
        };
        snap("");
        if(name=="credentials"){
          foreach(Control panel in f.Controls)if(panel is Panel)
            foreach(Control b in panel.Controls)if(b is Button && (b.Text=="复制"||b.Text=="显示"))((Button)b).PerformClick();
          snap("-test");
        }
        f.Close();
      };
    }
  }
}
