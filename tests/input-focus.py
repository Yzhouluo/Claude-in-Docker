"""Authenticated, disposable-only focus test. No real secrets or user profiles."""
import http.client
import json
import subprocess as sp
import sys
import time
import uuid
import access as a

if sys.argv[1:] != ["lab"] or a.mode != "lab":
    raise SystemExit("Lab only")
box = "cid-ux-lab"
def docker(*args):
    return sp.check_output(["docker", *args], text=True, timeout=10).strip()
if docker("inspect","--format",'{{index .Config.Labels "cid.test"}}',box) != "ux":
    raise SystemExit("Disposable desktop required")
docker("exec", box, "test", "-f", "/tmp/cid-synthetic-only")
env = ["DISPLAY=:0", "XAUTHORITY=/tmp/cid-session/Xauthority", "DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus",
       "XDG_RUNTIME_DIR=/tmp/cid-session", "GTK_IM_MODULE=fcitx", "XMODIFIERS=@im=fcitx"]
fixture = r'''
import gi,sys
gi.require_version("Gtk","3.0")
from gi.repository import Gtk
win=Gtk.Window(title="CID Synthetic Focus")
box=Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
win.add(box)
ordinary=Gtk.Entry()
password=Gtk.Entry()
password.set_visibility(False)
password.set_input_purpose(Gtk.InputPurpose.PASSWORD)
for entry in (ordinary,password):box.pack_start(entry,False,False,4)
win.show_all()
win.present()
def focus(widget):
    widget.grab_focus()
    for _ in range(50):
        while Gtk.events_pending():Gtk.main_iteration_do(False)
        import time;time.sleep(.004)
focus(ordinary)
print("ready",flush=True)
for cmd in sys.stdin:
    if cmd.strip()=="end":break
    focus(password if cmd.strip()=="password" else ordinary)
    print(len(password.get_text()),flush=True)
win.destroy()
'''
status,c,body=a.call("/cid/auth",{"password":a.read("desktop-password"), "replace":"yes"})
assert status==200
cookie=c.split(";")[0]
proof=json.loads(body)["bind"]
def send(data,want):
    conn=http.client.HTTPConnection("127.0.0.1",13301,timeout=4)
    try:
        conn.request("POST","/api/cid-input",data.encode(),{"Origin":a.origin,"Cookie":cookie,
               "X-Cid-Bind":proof,"Content-Type":"text/plain; charset=utf-8"})
        response=conn.getresponse()
        assert response.status==want,(response.status,want)
        return response.read().decode()
    finally:conn.close()
sock=p=None
try:
    send("?",409)
    status,sock=a.ws(cookie,proof)
    assert status==101
    p=sp.Popen(["docker","exec","-i",*sum((["-e",e] for e in env),[]),box,"python3","-c",fixture],
               stdin=sp.PIPE,stdout=sp.PIPE,text=True,encoding="utf-8")
    assert p.stdout.readline().strip()=="ready"
    time.sleep(.35)
    token=send("?",200)
    assert len(token)==32
    send(token+"\n界面测试",204)
    send(token+"\n"+"x"*8193,400)
    for c in ("\0","\t","\r","\x1b","\u2028","\u2029"):
        send(token+"\n"+c,400)
    p.stdin.write("password\n");p.stdin.flush()
    assert p.stdout.readline().strip()=="0"
    send("?",409)
    send(token+"\nsynthetic",409)
    p.stdin.write("ordinary\n");p.stdin.flush()
    assert p.stdout.readline().strip()=="0"
    assert len(send("?",200))==32
    print("PASS requires a WebSocket, denies control and oversized text, GTK password input blocked, focus restored")
finally:
    if p:
        if p.poll() is None:
            p.stdin.write("end\n");p.stdin.flush()
        p.wait(timeout=6)
    a.call("/cid/logout",{},cookie,proof)
    if sock:sock.close()
