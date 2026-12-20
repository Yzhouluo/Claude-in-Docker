"""Offline migration. /old is read-only. The new home is a fresh CID volume.
No network, personal filenames, profile contents or secret values are logged.
"""
from pathlib import Path
import hashlib, os, pwd, re, stat, sys, tempfile

old=Path('/old')
new=Path('/home/cid')
def require(condition,msg):
    if not condition:raise ValueError(msg)
def move_reference(value):
    return re.sub(rb'/home/desktop(?=/|$|["\'\s<])',b'/home/cid',value)
def allowed(p):
    return (p.startswith('.config/xfce4/') and p.endswith(('.xml','.rc','.desktop')) or
        p.startswith('.local/state/selkies/quarantine/settings/xfce4/xfconf/xfce-perchannel-xml/') and p.endswith('.xml') or
        p.startswith('.config/Thunar/') and p.endswith(('.xml','.rc')) or
        p.startswith('.cache/sessions/xfce4-session-') or
        p in ('.config/gtk-3.0/bookmarks','.config/gtk-4.0/bookmarks','.config/user-dirs.dirs',
            '.local/share/recently-used.xbel','.gtk-bookmarks'))
def same(a,b):
    if a.stat().st_size!=b.stat().st_size:return False
    with a.open('rb') as left,b.open('rb') as right:
        while True:
            chunk=left.read(1<<20)
            if chunk!=right.read(1<<20):return False
            if not chunk:return True
def migrate():
    require(os.getuid()==1000 and os.getgid()==1000 and pwd.getpwuid(1000).pw_name=='cid','unexpected account')
    require(old.is_mount() or '/old ' in Path('/proc/self/mountinfo').read_text(),'missing source mount')
    require('/home/cid ' in Path('/proc/self/mountinfo').read_text(),'missing destination mount')
    require(os.statvfs(old).f_flag & os.ST_RDONLY,'source must be read-only')
    require(not old.samefile(new),'volumes must be distinct')
    require((new.stat().st_uid,new.stat().st_gid)==(1000,1000),'unexpected new owner')
    count={"files":0,"dirs":0,"links":0,"paths_updated":0,"sockets_skipped":0}
    def fail(_):raise ValueError("directory traversal failed")
    for root,dirs,files in os.walk(old,followlinks=False,onerror=fail):
        for entry in dirs+files:
            src=Path(root)/entry
            rel=src.relative_to(old)
            dst=new/rel
            info=src.lstat()
            if stat.S_ISSOCK(info.st_mode):
                count['sockets_skipped']+=1
                continue
            # All regular files are compared before an approved configuration
            # may be rewritten. Never traverse a link in any parent directory.
            require(dst.parent.resolve()==dst.parent,'linked parent in destination')
            current=dst.lstat()
            require(stat.S_IFMT(info.st_mode)==stat.S_IFMT(current.st_mode),'different file type')
            require((current.st_uid,current.st_gid)==(1000,1000),'file ownership mismatch')
            if stat.S_ISLNK(info.st_mode):
                count['links']+=1
                ref=os.readlink(src)
                require(os.readlink(dst)==ref,'different link')
                if ref=='/home/desktop' or ref.startswith('/home/desktop/'):
                    nxt=dst.with_name('.cid-link-'+os.urandom(10).hex())
                    os.symlink('/home/cid'+ref[len('/home/desktop'):],nxt)
                    os.replace(nxt,dst)
                    count['paths_updated']+=1
                continue
            if stat.S_ISDIR(info.st_mode):
                count['dirs']+=1
            elif stat.S_ISREG(info.st_mode):
                require(same(src,dst),'file content mismatch')
                count['files']+=1
                if allowed(rel.as_posix()) and current.st_size<8<<20:
                    data=dst.read_bytes()
                    out=move_reference(data)
                    if out!=data and b'\0' not in data:
                        with tempfile.NamedTemporaryFile(dir=dst.parent,delete=False) as t:t.write(out)
                        os.replace(t.name,dst)
                        require(dst.read_bytes()==out,'configuration copy mismatch')
                        count['paths_updated']+=1
            else:raise ValueError('unexpected special file')
            # The desktop has no need for setuid or setgid.
            os.chmod(dst,stat.S_IMODE(info.st_mode)&0o777)
            os.utime(dst,ns=(info.st_atime_ns,info.st_mtime_ns))
    os.chmod(new,old.stat().st_mode&0o777)
    print('Verified independent copy',count)
try:migrate()
except Exception as exc:
    print('Migration aborted:',str(exc) if isinstance(exc,ValueError) else type(exc).__name__,file=sys.stderr)
    sys.exit(1)
