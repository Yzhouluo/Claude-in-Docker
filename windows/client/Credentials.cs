using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Windows.Forms;
using System.Runtime.InteropServices;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    static readonly Color Ink=Color.FromArgb(24,45,73), Quiet=Color.FromArgb(77,97,123), Accent=Color.FromArgb(24,94,197);
    static void StyleDialog(Form f,string title,int width,int height){
      f.SuspendLayout();
      f.Text="CǐD · "+title;
      f.Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
      f.Font=new Font("Microsoft YaHei UI",9.5f);
      f.AutoScaleDimensions=new SizeF(96,96);
      f.AutoScaleMode=AutoScaleMode.Dpi;
      f.BackColor=Color.FromArgb(242,246,252);
      f.StartPosition=FormStartPosition.CenterScreen;
      f.FormBorderStyle=FormBorderStyle.Sizable;f.MinimizeBox=false;
      f.AutoScroll=true;
      f.ClientSize=new Size(width,height);
    }
    static void FitToScreen(Form f){
      var work=Screen.FromControl(f).WorkingArea;
      if(f.Width>work.Width || f.Height>work.Height){
        f.Size=new Size(Math.Min(f.Width,work.Width),Math.Min(f.Height,work.Height));
        f.Location=new Point(work.Left+(work.Width-f.Width)/2,work.Top+(work.Height-f.Height)/2);
      }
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
      using(var form=new Form()){
        StyleDialog(form,"密码与验证器",662,467);
        LabelAt(form,"密码与验证器",24,12,420,39,16,Ink,true);
        LabelAt(form,"点击复制即可使用。失去焦点时，已显示的内容会自动隐藏。",25,51,610,28,9.5f,Quiet);
        var status=LabelAt(form,"请将密钥环恢复密码另存到可信的密码管理器。",25,414,614,37,9,Quiet);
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
          var card=new Panel{Left=24,Top=95+83*i,Height=74,Width=614,BackColor=Color.White};form.Controls.Add(card);
          LabelAt(card,titles[i],16,10,139,27,10,Ink,true);
          LabelAt(card,notes[i],16,37,140,24,8.5f,Quiet);
          var field=new TextBox{Left=159,Top=15,Width=272,Height=47,Multiline=true,ReadOnly=true,BorderStyle=BorderStyle.None,
            BackColor=Color.White,ForeColor=Ink,Font=new Font("Consolas",9.5f),WordWrap=true,TabStop=false,ShortcutsEnabled=false};
          card.Controls.Add(field);
          var mask=LabelAt(card,available?"••••  ••••  ••••  ••••":"未配置",158,10,271,54,10,Quiet);
          var reveal=ActionAt(card,"显示",441,18,72);
          var copy=ActionAt(card,"复制",523,18,74,true);
          copy.Enabled=reveal.Enabled=available;
          Action reset=delegate{field.Clear();field.Visible=false;mask.Visible=true;reveal.Text="显示";};
          reset();hide.Add(reset);
          reveal.Click+=delegate{
            if(field.Visible){reset();return;}
            try{field.Text=read();mask.Visible=false;field.Visible=true;reveal.Text="隐藏";}
            catch{reset();status.Text="当前用户无法读取这项凭据。";}
          };
          copy.Click+=delegate{
            try{var text=read();if(preview){
              if((string)PrivateText(text).GetData(DataFormats.UnicodeText)!=text)throw new InvalidDataException();
            }else CopyPrivate(text);
            status.Text="已复制"+titles[k]+"密码。窗口保持打开时，30 秒后清除未被替换的内容。";
            status.ForeColor=Accent;}
            catch{status.Text="复制失败，请确认当前账户与剪贴板状态。";}
          };
        }
        var qr=ActionAt(form,"绑定验证器",24,359,190);
        var codes=ActionAt(form,"一次性恢复码",226,359,194);
        var done=ActionAt(form,"完成",476,359,162,true);
        qr.Enabled=remote&&!preview&&File.Exists(Path.Combine(dir,"totp-qr.png"));
        codes.Enabled=remote&&!preview&&File.Exists(Path.Combine(dir,"recovery-codes"));
        qr.Click+=delegate{SecondFactor(form,dir,true);};
        codes.Click+=delegate{SecondFactor(form,dir,false);};
        done.Click+=delegate{form.Close();};form.CancelButton=done;
        form.Deactivate+=delegate{foreach(var reset in hide)reset();};
        form.Shown+=delegate{FitToScreen(form);};
        form.ResumeLayout(true);
        if(preview)PreviewDialog(form,"credentials");
        form.ShowDialog();
      }
    }
    static void SecondFactor(Form owner,string dir,bool qr){
      using(var f=new Form()){
        StyleDialog(f,qr?"绑定验证器":"一次性恢复码",446,442);
        LabelAt(f,qr?"用验证器扫码绑定":"一次性恢复码",22,14,403,35,14,Ink,true);
        LabelAt(f,"请勿截图或转发。此窗口失去焦点时会关闭。",24,52,404,28,9,Quiet);
        if(qr){
          using(var source=Image.FromFile(Path.Combine(dir,"totp-qr.png")))
            f.Controls.Add(new PictureBox{Left=73,Top=90,Width=300,Height=300,Image=new Bitmap(source),SizeMode=PictureBoxSizeMode.Zoom});
        }else{
          var box=new TextBox{Left=24,Top=89,Width=398,Height=286,ReadOnly=true,Multiline=true,ScrollBars=ScrollBars.Vertical,
            BackColor=Color.White,Font=new Font("Consolas",11),ShortcutsEnabled=false,Lines=File.ReadAllLines(Path.Combine(dir,"recovery-codes"))};
          f.Controls.Add(box);box.Select(0,0);
          var copy=ActionAt(f,"复制恢复码",24,388,398,true);
          copy.Click+=delegate{try{CopyPrivate(box.Text);copy.Text="已复制";}catch{copy.Text="复制失败，点击重试";}};
        }
        f.Shown+=delegate{FitToScreen(f);};
        f.Deactivate+=delegate{if(!f.IsDisposed && f.IsHandleCreated)f.BeginInvoke((Action)(()=>{if(!f.IsDisposed)f.Close();}));};
        f.ResumeLayout(true);f.ShowDialog(owner);
      }
    }
    static void PreviewDialog(Form f,string name){
      f.ShowInTaskbar=false;f.Opacity=0;
      f.Shown+=delegate{
        string dir=Path.Combine(Root,"local","qa");
        Directory.CreateDirectory(dir);
        Action<string> snap=delegate(string suffix){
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
