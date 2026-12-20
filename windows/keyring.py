"""Only invoked by the local Windows launcher, as cid, over docker exec stdin."""
from pathlib import Path
from gi.repository import Gio,GLib
import subprocess as sp, time, sys, re

bus=Gio.bus_get_sync(Gio.BusType.SESSION,None)
root='/org/freedesktop/secrets'
login=root+'/collection/login'
session=root+'/collection/session'
directory=Path('/home/cid/.local/share/keyrings')
def call(path,iface,method,signature,*args):
    return bus.call_sync('org.freedesktop.secrets',path,iface,method,GLib.Variant(signature,args),
        None,Gio.DBusCallFlags.NONE,1800,None).unpack()[0]
def get(path,key):
    interface='Service' if path==root else 'Collection'
    return call(path,'org.freedesktop.DBus.Properties','Get','(ss)','org.freedesktop.Secret.'+interface,key)
def state():
    collections=get(root,'Collections')
    default=call(root,'org.freedesktop.Secret.Service','ReadAlias','(s)','default')
    if default not in ('/',login) or any(x not in (login,session) for x in collections):return 'custom'
    if login in collections and not get(login,'Locked') and default==login:return 'open'
    # Replacing the daemon must not discard temporary application secrets.
    if session in collections and get(session,'Items'):return 'busy'
    if login in collections:return 'locked'
    if directory.is_symlink() or (directory.exists() and any(directory.iterdir())):return 'custom'
    return 'empty'
def main():
    current=state()
    if sys.argv[1]=='status' or current=='open':return current
    if current not in ('locked','empty') or sys.argv[1]!=current:return 'changed'
    data=sys.stdin.buffer.read(65)
    if not re.fullmatch(b'[0-9a-f]{64}',data):return 'invalid'
    sp.run(['/usr/bin/gnome-keyring-daemon','--replace','--unlock','--components=secrets'],
           input=data,timeout=6,check=True,stdout=sp.DEVNULL,stderr=sp.DEVNULL)
    for _ in range(30):
        time.sleep(.1)
        try:
            if state()=='open':return 'open'
        except GLib.Error:pass
    return 'failed'
print(main())
