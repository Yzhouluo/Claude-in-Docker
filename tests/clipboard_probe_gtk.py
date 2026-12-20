"""Synthetic CǐD target. The opt-in test only accepts its own deterministic payloads."""
import os,sys,subprocess,tempfile,pathlib,urllib.parse
import gi
gi.require_version('Gtk','3.0')
gi.require_version('Gdk','3.0')
from gi.repository import Gtk,Gdk,GdkPixbuf,GLib
assert os.environ.get('CID_CLIPBOARD_PROBE')=='synthetic-only' and os.getuid()==1000
temp=tempfile.TemporaryDirectory(prefix='cid-transfer-test-',dir='/workspace')
item=pathlib.Path(temp.name)/'样品.txt'
payload=b'test clip 0123456\n'*19510
item.write_bytes(payload)
sample='CǐD 中文测试 🖼\nline two'
picdata=(54,105,223)
win=Gtk.Window(title='CǐD · 剪贴板自检')
win.add(Gtk.Label(label='CǐD   /   正在核对测试文字、图片与小文件'))
win.set_default_size(620,160)
win.connect('destroy',Gtk.main_quit)
clip=Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)
step=0
proc=None
def out(data):
    print(data,flush=True)
def key(win,ev):
    global proc,step
    tag=Gdk.keyval_name(ev.keyval).lower()
    if not win.is_active() or not (ev.state&Gdk.ModifierType.CONTROL_MASK and tag in ('c','v')):
        return False
    try:
        assert step<6 and tag==('c' if step%2==0 else 'v')
        if step==0:
            clip.set_text(sample,-1)
        elif step==1:
            assert clip.wait_for_text()==sample
        elif step==2:
            pic=GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB,True,8,320,146)
            pic.fill(0x3669DFFF)
            clip.set_image(pic)
        elif step==3:
            pic=clip.wait_for_image()
            assert pic and (pic.get_width(),pic.get_height())==(320,146)
            assert tuple(pic.get_pixels()[:3])==picdata
        elif step==4:
            proc=subprocess.Popen(['xclip','-selection','clipboard','-in','-t','text/uri-list','-quiet'],stdin=subprocess.PIPE,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
            proc.stdin.write((item.as_uri()+'\r\n').encode())
            proc.stdin.close()
        elif step==5:
            uris=clip.wait_for_uris()
            assert len(uris)==1
            uri=urllib.parse.urlparse(uris[0])
            f=pathlib.Path(urllib.parse.unquote(uri.path))
            assert f.name==item.name and f.parent.name.startswith('cid-paste-') and f.parent.parent==pathlib.Path('/tmp')
            assert not f.is_symlink() and f.stat().st_size==len(payload) and f.read_bytes()==payload
        out('verified-'+str(step))
        step+=1
    except Exception:
        out('failure')
        Gtk.main_quit()
    return True
def watch(fd,flags):
    if flags & GLib.IO_HUP or sys.stdin.readline().strip()!='focus':
        Gtk.main_quit()
        return False
    out('focused' if win.is_active() else 'other')
    return True
def ready():
    if not win.is_active():
        return True
    out('ready')
    return False
GLib.io_add_watch(sys.stdin,GLib.IO_IN|GLib.IO_HUP,watch)
GLib.timeout_add(180,ready)
GLib.timeout_add_seconds(100,Gtk.main_quit)
win.connect('key-press-event',key)
win.show_all()
win.present()
try:
    Gtk.main()
finally:
    if proc and proc.poll() is None:
        proc.terminate()
        proc.wait(timeout=5)
    if step==6:
        clip.set_text('',-1)
    temp.cleanup()
