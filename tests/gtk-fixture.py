"""GTK3 test window. Must only run in a clean, disposable test container."""
from pathlib import Path
import ctypes as c, time, json, os, subprocess as sp, sys, select
if not Path("/tmp/cid-synthetic-only").is_file():raise SystemExit(2)
if os.environ.get("DISPLAY")!=":0":raise SystemExit(3)
gtk=c.CDLL('libgtk-3.so.0')
gdk=c.CDLL('libgdk-3.so.0')
g=c.CDLL('libgobject-2.0.so.0')
V=c.c_void_p
S=c.c_char_p
I=c.c_int
D=c.c_double
def func(lib,name,restype,*args):
    f=getattr(lib,name);f.argtypes=list(args);f.restype=restype;return f
func(gtk,'gtk_init',None,V,V)(None,None)
win=func(gtk,'gtk_window_new',V,I)(0)
func(gtk,'gtk_window_set_title',None,V,S)(win,b'Input Lab')
func(gtk,'gtk_window_set_default_size',None,V,I,I)(win,905,465)
field=func(gtk,'gtk_text_view_new',V)()
buf=func(gtk,'gtk_text_view_get_buffer',V,V)(field)
func(gtk,'gtk_container_add',None,V,V)(win,field)
events=[]
callback=c.CFUNCTYPE(I,V,V,V)
def mouse(w,event,ctx):
    tx=D();ty=D()
    func(gdk,'gdk_event_get_root_coords',I,V,V,V)(event,c.byref(tx),c.byref(ty))
    b=c.c_uint()
    func(gdk,'gdk_event_get_button',I,V,V)(event,c.byref(b))
    events.append([int(ctx),round(tx.value),round(ty.value),b.value])
    return 0
hook=callback(mouse)
for k,name in enumerate((b'button-press-event',b'button-release-event',b'motion-notify-event',b'scroll-event'),1):
    func(g,'g_signal_connect_data',c.c_ulong,V,S,V,V,V,I)(field,name,hook,k,None,0)
func(gtk,'gtk_widget_show_all',None,V)(win)
func(gtk,'gtk_widget_grab_focus',None,V)(field)
pump=func(gtk,'gtk_main_iteration_do',I,I)
ready=func(gtk,'gtk_events_pending',I)
def text():
    a=c.create_string_buffer(144)
    b=c.create_string_buffer(144)
    func(gtk,'gtk_text_buffer_get_bounds',None,V,V,V)(buf,a,b)
    ptr=func(gtk,'gtk_text_buffer_get_text',V,V,V,V,I)(buf,a,b,1)
    value=c.string_at(ptr).decode('utf-8');func(g,'g_free',None,V)(ptr)
    return value
def command(*args,timeout=3):
    p=sp.run(args,stdout=sp.PIPE,stderr=sp.DEVNULL,timeout=timeout)
    return p.stdout.decode('utf-8',errors='replace').strip()
def out(info):
    print(json.dumps(info),flush=True)
out("ready")
while True:
    while ready():pump(0)
    if not select.select([sys.stdin],[],[],.004)[0]:continue
    data=sys.stdin.readline()
    if not data:break
    tag=data.strip()
    if tag=='focus':
        func(gtk,'gtk_window_present',None,V)(win)
        func(gtk,'gtk_widget_grab_focus',None,V)(field)
        out(True)
    elif tag=='state':
        out([command('xdotool','getdisplaygeometry'),command('xdotool','getmouselocation','--shell'),command('xfconf-query','-c','xsettings','-p','/Xft/DPI'),command('xrdb','-query'),command('fcitx5-remote','-n')])
    elif tag=='ime':
        command('fcitx5-remote','-s','pinyin');command('fcitx5-remote','-o');out(command('fcitx5-remote','-n'))
    elif tag=='plain':
        command('fcitx5-remote','-c');out(True)
    elif tag=='text':out(text())
    elif tag=='clear':
        func(gtk,'gtk_text_buffer_set_text',None,V,S,I)(buf,b'',0)
        events.clear()
        out(True)
    elif tag=='location':
        x=I();y=I()
        window=func(gtk,'gtk_widget_get_window',V,V)(field)
        func(gdk,'gdk_window_get_origin',I,V,V,V)(window,c.byref(x),c.byref(y))
        out([x.value,y.value])
    elif tag=='events':out(events[-100:])
    elif tag=='getclip':out(command('xclip','-selection','clipboard','-out'))
    elif tag=='newclip':
        sp.run(['xclip','-selection','clipboard','-in'],input='Linux 回传中文，v2!'.encode(),stdout=sp.DEVNULL,stderr=sp.DEVNULL,timeout=3)
        out(True)
    elif tag=='end':break
    else:raise SystemExit(5)
