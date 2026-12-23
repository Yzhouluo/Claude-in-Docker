using System;
using System.Drawing;
using System.Collections.Generic;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace ClaudeInDocker {
  public partial class DesktopWindow {
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern uint GetDpiForWindow(IntPtr hwnd);
    static int MonitorDpi(Form form){
      return Math.Max(96,(int)GetDpiForWindow(form.Handle));
    }
    static Rectangle InsideWorkArea(Rectangle box,Rectangle work){
      box.Width=Math.Min(box.Width,work.Width);
      box.Height=Math.Min(box.Height,work.Height);
      box.X=Math.Max(work.Left,Math.Min(box.X,work.Right-box.Width));
      box.Y=Math.Max(work.Top,Math.Min(box.Y,work.Bottom-box.Height));
      return box;
    }
    // Measure once in 96-DPI units. Always derive the next layout from that
    // baseline, never from the last monitor's rounded pixel coordinates.
    sealed class ConsoleForm:Form {
      sealed class Item {
        public Control control;
        public Rectangle bounds;
        public Padding padding;
        public Font font;
      }
      readonly List<Item> items=new List<Item>();
      readonly Dictionary<Tuple<Font,int>,Font> fonts=new Dictionary<Tuple<Font,int>,Font>();
      Size design;
      bool pending,arranging;
      Rectangle lastWork;
      int lastDpi;
      internal void RefreshDisplay(){ApplyDisplay(false);}
      internal void Conceal(){OnDeactivate(EventArgs.Empty);}
      internal bool CanLeave(){
        var args=new FormClosingEventArgs(CloseReason.UserClosing,false);
        base.OnFormClosing(args);
        return !args.Cancel;
      }
      void Remember(Control parent){
        foreach(Control c in parent.Controls){
          items.Add(new Item{control=c,bounds=c.Bounds,padding=c.Padding,
            font=c.Font==parent.Font?null:c.Font});
          if(!(c is EntryFrame))Remember(c);
        }
      }
      Font ScaledFont(Font original,int dpi){
        Font font;var key=Tuple.Create(original,dpi);
        if(!fonts.TryGetValue(key,out font)){
          font=new Font(original.FontFamily,original.SizeInPoints*dpi/72f,original.Style,GraphicsUnit.Pixel);
          fonts.Add(key,font);
        }
        return font;
      }
      protected override void OnLoad(EventArgs e){
        design=ClientSize;
        items.Add(new Item{control=this,font=Font});
        Remember(this);
        ApplyDisplay(true);
        base.OnLoad(e);
      }
      void ApplyDisplay(bool first){
        if(arranging||IsDisposed||!IsHandleCreated||design.IsEmpty||WindowState==FormWindowState.Minimized)return;
        int dpi=previewPercent==0?MonitorDpi(this):(int)Math.Round(previewPercent*.96);
        var work=Screen.FromControl(this).WorkingArea;
        if(previewPercent>0)work=new Rectangle(work.Location,previewPercent==150?new Size(1366,728):
          previewPercent==200?new Size(1920,1010):new Size(2560,1380));
        if(!first&&work==lastWork&&dpi==lastDpi)return;
        Reflow(dpi,work,first);
      }
      void Reflow(int dpi,Rectangle work,bool first){
        arranging=true;SuspendLayout();
        try{
          MaximumSize=Size.Empty;
          AutoScrollPosition=Point.Empty;AutoScroll=false;AutoScrollMinSize=Size.Empty;
          int frameW=Width-ClientSize.Width,frameH=Height-ClientSize.Height;
          float scale=dpi/96f;
          int margin=(int)(8*scale);
          int availH=Math.Max(1,work.Height-frameH-2*margin);
          int availW=Math.Max(1,work.Width-frameW-2*margin);
          float sy=Math.Max(.90f*scale,Math.Min(scale,(float)availH/design.Height));
          bool scroll=design.Height*sy>availH+1;
          int gutter=scroll?Math.Max(SystemInformation.VerticalScrollBarWidth,(int)Math.Ceiling(18*scale)):0;
          float sx=Math.Max(.93f*scale,Math.Min(scale,(float)(availW-gutter)/design.Width));
          Func<int,int> x=n=>(int)Math.Round(n*sx),y=n=>(int)Math.Round(n*sy);
          Size canvas=new Size(x(design.Width),y(design.Height));
          Size target=new Size(Math.Min(availW,canvas.Width+gutter)+frameW,Math.Min(availH,canvas.Height)+frameH);
          Rectangle area=new Rectangle(first?new Point(work.Left+(work.Width-target.Width)/2,
            work.Top+(work.Height-target.Height)/2):Location,target);
          if(TopLevel){
            Bounds=InsideWorkArea(area,work);
            MaximumSize=target;
          }else Size=canvas;
          foreach(var item in items){
            Control c=item.control;
            if(c.IsDisposed)continue;
            if(item.font!=null)c.Font=ScaledFont(item.font,dpi);
            if(c==this||c.Dock!=DockStyle.None||c.AutoSize&&c is Label)continue;
            var r=item.bounds;
            var p=item.padding;
            if(p!=Padding.Empty)c.Padding=new Padding(x(p.Left),y(p.Top),x(p.Right),y(p.Bottom));
            c.Bounds=Rectangle.FromLTRB(x(r.Left),y(r.Top),x(r.Right),y(r.Bottom));
            if(c is EntryFrame)c.PerformLayout();
          }
          if(TopLevel){AutoScroll=true;AutoScrollMinSize=canvas;}
          lastDpi=dpi;lastWork=work;
        }finally{ResumeLayout(true);arranging=false;}
        Invalidate(true);
      }
      // Exercise one live control tree across work-area and DPI changes.
      internal void VerifyDisplay(string page){
        if(previewPercent!=175)return;
        Rectangle original=lastWork;int originalDpi=lastDpi;
        var tests=new[]{new Rectangle(0,0,1366,718),new Rectangle(0,0,1920,1010),new Rectangle(0,0,3840,2070),original};
        int[] dpis={144,192,216,originalDpi};
        for(int i=0;i<tests.Length;i++){
          Reflow(dpis[i],tests[i],false);
          if(!tests[i].Contains(Bounds))Environment.ExitCode=27;
          if(AutoScrollMinSize.Height>ClientSize.Height+1&&!VerticalScroll.Visible)Environment.ExitCode=28;
          AuditLayout(this,page+"-move"+i);
        }
      }
      protected override void WndProc(ref Message m){
        bool dpiChange=m.Msg==0x02E0;
        bool display=dpiChange||m.Msg==0x007E||m.Msg==0x001A||m.Msg==0x0232||m.Msg==0x0005;
        if(dpiChange){
          lastDpi=0;
          MaximumSize=Size.Empty;
        }
        base.WndProc(ref m);
        if(display&&!pending&&!arranging&&IsHandleCreated&&!design.IsEmpty&&!IsDisposed){
          pending=true;
          BeginInvoke((Action)delegate{pending=false;ApplyDisplay(false);});
        }
      }
      protected override void Dispose(bool disposing){
        base.Dispose(disposing);
        if(disposing){
          foreach(var font in fonts.Values)font.Dispose();
          fonts.Clear();
        }
      }
    }
    static readonly Color Paper=Color.FromArgb(244,247,251), Green=Color.FromArgb(10,115,84);
    static readonly Color Border=Color.FromArgb(194,208,225), Caution=Color.FromArgb(153,80,10);
    static GraphicsPath Rounded(RectangleF r,float d){
      var path=new GraphicsPath();
      path.AddArc(r.Left,r.Top,d,d,180,90);
      path.AddArc(r.Right-d,r.Top,d,d,270,90);
      path.AddArc(r.Right-d,r.Bottom-d,d,d,0,90);
      path.AddArc(r.Left,r.Bottom-d,d,d,90,90);
      path.CloseFigure();return path;
    }
    // Keep native button keyboard, focus and accessibility semantics.
    sealed class ConsoleButton:Button {
      bool hot,pressed;
      protected override void OnMouseEnter(EventArgs e){base.OnMouseEnter(e);hot=true;Invalidate();}
      protected override void OnMouseLeave(EventArgs e){base.OnMouseLeave(e);hot=false;Invalidate();}
      protected override void OnMouseDown(MouseEventArgs e){base.OnMouseDown(e);pressed=true;Invalidate();}
      protected override void OnMouseCaptureChanged(EventArgs e){base.OnMouseCaptureChanged(e);pressed=false;Invalidate();}
      protected override void OnPaint(PaintEventArgs e){
        if(SystemInformation.HighContrast||Width<12||Height<12){base.OnPaint(e);return;}
        var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;
        g.Clear(Parent.BackColor);
        var fill=!Enabled?Color.FromArgb(236,241,247):!hot?BackColor:pressed?FlatAppearance.MouseDownBackColor:FlatAppearance.MouseOverBackColor;
        var edge=!Enabled?Color.FromArgb(218,227,237):hot?Accent:FlatAppearance.BorderColor;
        float unit=Math.Max(1,g.DpiX/96);
        using(var shape=Rounded(new RectangleF(unit,unit,Width-2*unit,Height-2*unit),12*unit))
        using(var brush=new SolidBrush(fill))
        using(var pen=new Pen(edge,unit)){
          g.FillPath(brush,shape);g.DrawPath(pen,shape);
        }
        TextRenderer.DrawText(g,Text,Font,ClientRectangle,Enabled?ForeColor:Color.FromArgb(109,125,145),
          TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine|TextFormatFlags.EndEllipsis);
        if(Focused&&ShowFocusCues)ControlPaint.DrawFocusRectangle(g,Rectangle.Inflate(ClientRectangle,-6,-6),ForeColor,fill);
      }
    }
    static Panel Card(Control parent,int x,int y,int w,int h){
      var result=new Panel{Left=x,Top=y,Width=w,Height=h,BackColor=Color.White};
      result.Paint+=delegate(object sender,PaintEventArgs e){
        var g=e.Graphics;float unit=Math.Max(1,g.DpiX/96);
        g.SmoothingMode=SmoothingMode.AntiAlias;g.Clear(parent.BackColor);
        using(var path=Rounded(new RectangleF(unit,unit,result.Width-2*unit,result.Height-2*unit),18*unit))
        using(var pen=new Pen(Color.FromArgb(225,232,242),unit)){
          g.FillPath(Brushes.White,path);g.DrawPath(pen,path);
        }
      };
      parent.Controls.Add(result);return result;
    }
    // Single-line EDIT and COMBOBOX choose their own pixel heights. Lay them
    // out inside a scaled frame AFTER WinForms has scaled its child controls.
    sealed class EntryFrame:Panel {
      readonly Control child;
      public EntryFrame(Control input){
        child=input;BackColor=Color.White;Controls.Add(input);
        input.GotFocus+=delegate{Invalidate();};input.LostFocus+=delegate{Invalidate();};
        input.EnabledChanged+=delegate{input.BackColor=input.Enabled?Color.White:Paper;Invalidate();};
        input.FontChanged+=delegate{PerformLayout();};
        MouseDown+=delegate{input.Focus();};
        DoubleBuffered=true;
      }
      protected override void OnLayout(LayoutEventArgs e){
        base.OnLayout(e);if(child==null||Height<10)return;
        int pad=Math.Max(4,Height/4);
        var picker=child as ComboBox;
        if(picker!=null){
          pad=Math.Max(3,Height/8);
          int line=Math.Max(picker.Font.Height+2,Height*2/3);
          if(picker.ItemHeight!=line)picker.ItemHeight=line;
          picker.DropDownWidth=Math.Max(Width,child.Font.Height*31);
        }
        child.SetBounds(pad,Math.Max(0,(Height-child.Height)/2),Math.Max(1,Width-2*pad),child.Height);
      }
      protected override void OnPaint(PaintEventArgs e){
        var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;
        float u=Math.Max(1,g.DpiX/96);
        using(var path=Rounded(new RectangleF(u,u,Width-2*u,Height-2*u),10*u))
        using(var pen=new Pen(ContainsFocus?Accent:Enabled?Border:Color.FromArgb(217,226,238),ContainsFocus?2*u:u))
        using(var brush=new SolidBrush(child.BackColor)){
          g.FillPath(brush,path);g.DrawPath(pen,path);
        }
      }
    }
    static T Frame<T>(Control parent,T input,string title,int x,int y,int width) where T:Control{
      input.AccessibleName=title;input.ForeColor=Ink;
      parent.Controls.Add(new EntryFrame(input){Left=x,Top=y,Width=width,Height=38});
      return input;
    }
    static TextBox Entry(Control parent,string title,int x,int y,int w,int max){
      return Frame(parent,new TextBox{BorderStyle=BorderStyle.None,MaxLength=max},title,x,y,w);
    }
    static ComboBox Picker(Control parent,string title,int x,int y,int w){
      var picker=new ComboBox{DropDownStyle=ComboBoxStyle.DropDownList,FlatStyle=FlatStyle.Flat,
        MaxDropDownItems=7,DrawMode=DrawMode.OwnerDrawFixed};
      picker.DrawItem+=delegate(object sender,DrawItemEventArgs e){
        e.DrawBackground();
        if(e.Index>=0&&e.Index<picker.Items.Count){
          TextRenderer.DrawText(e.Graphics,picker.Items[e.Index].ToString(),picker.Font,e.Bounds,
            picker.Enabled?e.ForeColor:Quiet,TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine|TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis);
        }
        e.DrawFocusRectangle();
      };
      return Frame(parent,picker,title,x,y,w);
    }
  }
}
