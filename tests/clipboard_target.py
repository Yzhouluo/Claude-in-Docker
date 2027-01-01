#!/usr/bin/python3
"""Synthetic X11 target. Never use a real user profile for this fixture."""
import os
import json
import hashlib
import pathlib
import sys
import gi
from urllib.parse import urlparse,unquote

gi.require_version('Gtk','3.0')
gi.require_version('Gdk','3.0')
from gi.repository import Gdk,Gtk,GdkPixbuf,GLib
root=pathlib.Path('/tmp')
if not (root/'cid-synthetic-only').is_file():
    raise SystemExit('isolated CǐD test container required')
work=pathlib.Path('/workspace/clip-fixtures')
work.mkdir(mode=0o700,exist_ok=True)
(work/'样品.txt').write_bytes(b'CiD fixture 123')
(work/'private.exe').write_bytes(b'blocked')
if not (work/'link.txt').is_symlink():
    (work/'link.txt').symlink_to(work/'样品.txt')
# Prepare fixtures before handling keyboard input. A repeated Ctrl+C must
# never truncate a file that is already being transferred.
for name,size in [('大文件.zip',128*1024**2),('超限.zip',128*1024**2+1)]:
    with (work/name).open('wb') as out:
        out.write(b'fixture')
        out.seek(size-1)
        out.write(b'!')
with (work/'大文件.zip').open('rb') as src:
    (root/'clip-digest').write_text(hashlib.file_digest(src,'sha256').hexdigest())
window=Gtk.Window(title='Clipboard demo')
window.add(Gtk.Label(label='CǐD  /  Clipboard test\n文字  ·  图片  ·  文件'))
window.set_default_size(850,600)
window.connect('destroy',Gtk.main_quit)
cb=Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)

def result(obj):
    path=root/'clip-feedback'
    tmp=path.with_suffix('.tmp')
    tmp.write_text(json.dumps(obj,ensure_ascii=False))
    tmp.replace(path)

def pressed(obj,e):
    key=Gdk.keyval_name(e.keyval).lower()
    if not (e.state&Gdk.ModifierType.CONTROL_MASK and key in ('v','c')):
        return False
    shift=bool(e.state&Gdk.ModifierType.SHIFT_MASK)
    if key=='v':
        if cb.wait_is_uris_available():
            files=[]
            for uri in cb.wait_for_uris():
                path=pathlib.Path(unquote(urlparse(uri).path))
                if path.parent.parent!=root or not path.parent.name.startswith('cid-paste-'):
                    result({'error':'bad file location'})
                    return True
                files.append([path.name,path.stat().st_size,hashlib.sha256(path.read_bytes()).hexdigest()])
            result(dict(kind='files',files=files,shift=shift))
        elif cb.wait_is_image_available():
            pic=cb.wait_for_image()
            result(dict(kind='png',width=pic.get_width(),height=pic.get_height(),rgb=list(pic.get_pixels()[:3]),shift=shift))
        else:
            text=cb.wait_for_text() or ''
            result(dict(kind='text',n=len(text.encode()),digest=hashlib.sha256(text.encode()).hexdigest(),shift=shift))
        return True
    mode=(root/'clip-mode').read_text().strip()
    if mode in ('big','over'):
        import subprocess
        path=work/('大文件.zip' if mode=='big' else '超限.zip')
        subprocess.run(['xclip','-selection','clipboard','-in','-t','text/uri-list'],
                       input=(path.as_uri()+'\r\n').encode(),check=True)
    elif mode=='text':
        cb.set_text('CǐD 你好 🌍\nline 2',-1)
    elif mode=='png':
        pix=GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB,True,8,1024,450)
        pix.fill(0x3669DFFF)
        cb.set_image(pix)
    elif mode=='large':
        cb.set_text('x'*1048577,-1)
    result(dict(kind=mode,shift=shift,op='copy'))
    return True

# Real GTK context menu driven through WebView2 + Selkies, no key injection.
def button_copy(widget,event):
    if event.button!=1:
        return False
    mode=(root/'clip-mode').read_text().strip()
    if not mode.startswith('click-'):
        return False
    def deliver():
        if mode=='click-image':
            pix=GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB,True,8,4,4)
            pix.fill(0x3669DFFF)
            cb.set_image(pix)
        elif mode=='click-file':
            import subprocess
            subprocess.run(['xclip','-selection','clipboard','-in','-t','text/uri-list'],
                           input=((work/'样品.txt').as_uri()+'\r\n').encode(),check=True)
        elif mode=='click-private':
            import subprocess
            subprocess.run(['xclip','-selection','clipboard','-in','-t','x-kde-passwordManagerHint'],
                           input=b'secret',check=True)
        elif mode!='click-noop':
            cb.set_text('https://example.invalid/copy',-1)
        result(dict(op=mode))
        return False
    if mode=='click-later':
        GLib.timeout_add(140,deliver)
    else:
        deliver()
    return True

def popup(widget,event):
    if event.button!=3:
        return False
    mode=(root/'clip-mode').read_text().strip()
    menu=Gtk.Menu()
    item=Gtk.MenuItem(label="Paste" if mode=="paste" else "Copy")
    item.set_size_request(280,110)
    def choose(*_):
        if mode=='pastepng':
            image=cb.wait_for_image()
            result(dict(op='menu',match='rgb-ok' if image and list(image.get_pixels()[:3])==[54,105,223] else 'no'))
            return
        if mode=='paste':
            result(dict(op='menu',kind=mode,match=cb.wait_for_text()=='CiD QA' and 'CiD QA' or 'no'))
            return
        if mode=='text':
            cb.set_text('CǐD 你好 🌍\nline 2',-1)
        elif mode=='png':
            pix=GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB,True,8,1024,450)
            pix.fill(0x3669DFFF)
            cb.set_image(pix)
        elif mode=='files':
            import subprocess
            subprocess.run(['xclip','-selection','clipboard','-in','-t','text/uri-list'],
                           input=((work/'样品.txt').as_uri()+'\r\n').encode(),check=True)
        result(dict(op='menu',kind=mode))
    item.connect('activate',choose)
    menu.append(item)
    menu.show_all()
    window.popup=menu
    menu.popup_at_pointer(event)
    return True
window.add_events(Gdk.EventMask.BUTTON_PRESS_MASK|Gdk.EventMask.BUTTON_RELEASE_MASK)
window.connect('button-release-event',button_copy)
window.connect('button-press-event',popup)
window.connect('key-press-event',pressed)
window.show_all()
window.maximize()
window.present()
Gtk.main()
