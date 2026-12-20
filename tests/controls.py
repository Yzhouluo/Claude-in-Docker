"""Check real Xfwm frame metrics, Pango ink and XTest controls on the lab only."""
import re,subprocess as sp,time
from pathlib import Path
if not Path("/tmp/cid-synthetic-only").is_file() or Path.home()!=Path('/home/cid'):
    raise SystemExit("Synthetic desktop required")
import gi
gi.require_version("Gtk","3.0")
from gi.repository import Gtk,Pango
def result(*args):
    return sp.check_output([str(v) for v in args],timeout=8,text=True).strip()
def wm(*args):
    if args[0] not in ("-lx","-lxG"):return result("wmctrl",*args)
    # The EWMH list can briefly contain the just-destroyed XID on close.
    for attempt in range(5):
        p=sp.run(["wmctrl",*args],text=True,capture_output=True,timeout=5)
        if not p.returncode:return p.stdout.strip()
        if "BadWindow" not in p.stderr or attempt==4:raise RuntimeError(p.stderr)
        time.sleep(.08)
def x(*args):return result('xdotool',*args)
def query(c,p):return result('xfconf-query','-c',c,'-p',p)
def windows():
    return [l.split() for l in wm('-lxG').splitlines() if 'cid-quick.Cid-quick' in l]
def wait(predicate,label):
    for _ in range(65):
        if predicate():return
        time.sleep(.08)
    raise AssertionError(label)
def props(*args):
    return result('xprop','-id',win,*args)
def click(x0,y):
    x('mousemove',x0,y,'sleep','.12','click','1')
    time.sleep(.3)
def metrics():
    title=query("xfwm4","/general/title_font")
    widget=Gtk.Label()
    def measure(label,font):
        layout=widget.create_pango_layout(label)
        layout.set_font_description(Pango.FontDescription(font))
        ink,logical=layout.get_pixel_extents()
        return ink.width,ink.height,logical.height
    w,h,lh=measure("CǐD · 快捷操作",title)
    assert h+12<56 and lh<=56,(h,lh)
    theme=query("xsettings","/Net/ThemeName")
    assert theme in ("CǐD-Light","CǐD-Dark")
    sheet=(Path("/usr/share/themes")/theme/"gtk-3.0/gtk.css").read_text()
    proportion=float(re.search(r"-XfdesktopIconView-cell-text-width-proportion: ([.0-9]+)",sheet)[1])
    grid=float(query("xfce4-desktop","/desktop-icons/icon-size"))*proportion
    samples=["Claude","Claude Code","Chrome","CǐD","File System","Home","Transfer","Trash","文件交换","文件系统"]
    names=[measure(s,"Sans Medium 9")[0] for s in samples]
    assert max(names)+8<=grid,(max(names),grid)
    print("PASS Pango title",w,h,lh,"label max",max(names),"cell",round(grid),flush=True)
def controls():
    global win
    if windows():raise ValueError('Close the synthetic launcher before running the test')
    proc=sp.Popen(["cid-quick"],stdin=sp.DEVNULL)
    try:
        wait(lambda:len(windows())==1,"Window startup")
        time.sleep(.45)
        win=windows()[0][0]
        ext=tuple(map(int,re.findall(r"\d+",props("_NET_FRAME_EXTENTS").split("=")[1])))
        assert ext==(5,5,56,5),ext
        geometry=windows()[0]
        width,height=map(int,geometry[4:6])
        a,b=185,115
        wm("-i","-r",win,"-e",f"0,{a},{b},-1,-1")
        time.sleep(.4)
        close=a+width+10-41
        def state():return props("_NET_WM_STATE")
        # Click off-centre, not just on the glyph.
        click(close-112-14,b+16)
        assert "_HIDDEN" in state(),state()
        x("windowactivate",win);time.sleep(.3)
        assert "_HIDDEN" not in state()
        click(close-56+14,b+41)
        assert "_MAXIMIZED_VERT" in state() and "_MAXIMIZED_HORZ" in state(),state()
        sw=int(x("getdisplaygeometry").split()[0])
        click(sw-41-56,int(query("xfce4-panel","/panels/panel-1/size"))+29)
        assert "_MAXIMIZED" not in state(),state()
        before=tuple(map(int,windows()[0][2:4]))
        x("mousemove",a+160,b+31,"mousedown","1","sleep",".12","mousemove_relative","8","4","sleep",".11","mousemove_relative","12","8","sleep",".11","mousemove_relative","54","30","sleep",".2","mouseup","1")
        time.sleep(.4)
        after=tuple(map(int,windows()[0][2:4]))
        delta=tuple(y-x for x,y in zip(before,after))
        assert delta==(74,42),(before,after,delta)
        click(close+delta[0]+14,b+delta[1]+13)
        wait(lambda:not windows(),"Close button")
        print("PASS",ext,"minimize, maximize, restore, drag",delta,"and close",flush=True)
    finally:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=6)
def resize(w,h):
    mode="1920x1080" if (w,h)==(1920,1080) else f"lab-{w}x{h}"
    if mode not in result("xrandr"):
        result("xrandr","--newmode",mode,"148.5",w,w+24,w+48,w+160,h,h+3,h+8,h+28)
        result("xrandr","--addmode","screen",mode)
    result("xrandr","--output","screen","--mode",mode,"--dpi",query("xsettings","/Xft/DPI"))
    time.sleep(1.2)
    assert x("getdisplaygeometry")==f"{w} {h}"
def bounds(wid):
    extents=result("xprop","-id",wid,"_NET_FRAME_EXTENTS")
    left,right,top,bottom=map(int,re.findall(r"\d+",extents.split("=")[1]))
    info=result("xwininfo","-id",wid)
    def get(field):return int(re.search(r"^\s*"+field+r":\s+(-?\d+)",info,re.M)[1])
    x0,y0=get("Absolute upper-left X")-left,get("Absolute upper-left Y")-top
    return x0,y0,get("Width")+left+right,get("Height")+top+bottom
def fits(wid,margin=0):
    x0,y0,b,a=bounds(wid)
    left,top,width,height=map(int,re.search(r"WA:\s+(\d+),(\d+)\s+(\d+)x(\d+)",wm("-d")).groups())
    assert x0>=left and y0>=top+margin and x0+b<=left+width and y0+a<=top+height-margin,(wid,x0,y0,b,a,left,top,width,height)
    return (x0,y0,b,a)
def app_window(name):
    return next((l.split()[0] for l in wm("-lx").splitlines() if l.split()[2].lower()==name),None)
def maximized(wid):
    state=result("xprop","-id",wid,"_NET_WM_STATE")
    return "_MAXIMIZED_VERT" in state and "_MAXIMIZED_HORZ" in state
def dock(w,h):
    panels=[l.split() for l in wm("-lxG").splitlines() if "xfce4-panel.Xfce4-panel" in l]
    strips=[tuple(map(int,p[2:6])) for p in panels if p[5]=="3"]
    for x0,y0,width,height in strips:
        assert (y0+height==h and abs(2*x0+width-w)<=2),("incorrect dock reveal strip",strips,w,h)
    if strips:
        x("mousemove",w//2,h-1)
        def visible():
            panels=[l.split() for l in wm("-lxG").splitlines() if "xfce4-panel.Xfce4-panel" in l]
            return any(int(p[5])>30 and int(p[3])>h-100 and int(p[3])<h-25 for p in panels)
        wait(visible,"Bottom edge reveals dock")
        x("mousemove",w-40,170)
        time.sleep(.85)
        print("PASS bottom dock hover",w,h,strips,flush=True)
    return bool(strips)
def responsive():
    if windows():raise ValueError("Synthetic launcher already running")
    proc=sp.Popen(["cid-quick"],stdin=sp.DEVNULL)
    try:
        wait(lambda:len(windows())==1,"Launcher")
        time.sleep(.5)
        win=windows()[0][0]
        revealed=False
        for w,h in ((1366,768),(1280,720),(1366,768),(1920,1080)):
            x("mousemove",1180,145)
            resize(w,h)
            if h<900:revealed=dock(w,h) or revealed
            print("PASS live resize",w,h,"outer frame",fits(win,8),flush=True)
        assert revealed,"No small-screen auto-hidden dock to verify"
        # Use the native GTK controls at the centre of each segment.
        for setting,index,dpi in (("dark",1,"192"),("standard",2,"168"),("larger",3,"192"),("light",0,"192")):
            a,b,width,height=fits(win)
            x0=a+round(width*(.187,.375,.625,.825)[index])
            y0=b+round(height*.72)
            click(x0,y0)
            if index in (0,1):
                wait(lambda:query("xsettings","/Net/ThemeName")=="CǐD-"+setting.title(),setting)
            else:wait(lambda:query("xsettings","/Xft/DPI")==dpi,setting)
            time.sleep(1.25)
            print("PASS click",setting,"outer frame",fits(win,8),flush=True)
    finally:
        if proc.poll() is None:proc.terminate();proc.wait(5)
def small_tools():
    th="thunar.thunar"
    term="xfce4-terminal.xfce4-terminal"
    if app_window(th) or app_window(term):raise ValueError("Close earlier synthetic apps")
    previous=sp.run(["xfconf-query","-c","thunar","-p","/last-window-maximized"],text=True,capture_output=True)
    terminal=None
    try:
        if previous.returncode==0:result("xfconf-query","-c","thunar","-p","/last-window-maximized","-s","false")
        result("cid-transfer")
        wait(lambda:app_window(th),"Transfer")
        time.sleep(.8)
        assert not maximized(app_window(th))
        print("PASS large file manager",fits(app_window(th)),flush=True)
        resize(1280,720)
        wait(lambda:maximized(app_window(th)),"Auto fit file manager")
        print("PASS adapt existing file manager",fits(app_window(th)),flush=True)
        wm("-ic",app_window(th))
        wait(lambda:not app_window(th),"Close file manager")
        terminal=sp.Popen(["xfce4-terminal","--disable-server","--working-directory=/workspace"],stdin=sp.DEVNULL)
        wait(lambda:app_window(term) and maximized(app_window(term)),"Auto fit new terminal")
        time.sleep(.45)
        print("PASS adapt new terminal",fits(app_window(term)),flush=True)
        wm("-ic",app_window(term))
        wait(lambda:not app_window(term),"Close terminal")
        for w,h in ((1280,720),(1366,768)):
            resize(w,h)
            for mode in ("standard","larger"):
                result("cid-display",mode)
                time.sleep(.5)
                s=result("cid-quick","--check")
                assert "Missing icons [] clipped []" in s
                print("PASS small screen",w,h,mode,s.splitlines()[0],flush=True)
    finally:
        for name in (th,term):
            if app_window(name):wm("-ic",app_window(name))
        if terminal and terminal.poll() is None:terminal.wait(5)
        time.sleep(.5)
        args=["xfconf-query","-c","thunar","-p","/last-window-maximized"]
        if previous.returncode:result(*args,"-r")
        else:result(*args,"-s",previous.stdout.strip())
        result("cid-display","larger")
        resize(1920,1080)
    data=(Path.home()/".config/xfce4/desktop/icons.screen0.yaml").read_text()
    cells=re.findall(r"row: (\d+)\n      col: (\d+)",data)
    assert len(cells)==8 and set(cells)=={(str(i),str(j)) for i in range(4) for j in range(2)},cells
    print("PASS four rows and two columns after 720p and 768p")

metrics()
controls()
responsive()
small_tools()
