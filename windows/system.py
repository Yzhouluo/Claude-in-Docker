#!/usr/bin/python3
"""Desktop state helper, only invoked inside disposable Docker containers.

Archives consist of a gzip stream of a bounded JSON manifest followed by changed
regular files in lexical order. Never extract these paths on the Windows host.
"""
import base64
import fcntl
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import struct
import subprocess as sp
import sys
import tempfile

RUN = Path('/run')
BASE = RUN / 'baseline.gz'
STATE = RUN / 'state.json'
MAX_HEADER = 256 * 1024 * 1024
EXCLUDE = (
    '/proc', '/sys', '/dev', '/run', '/tmp', '/home/cid', '/workspace',
    '/.dockerenv', '/.dockerinit', '/usr/sbin/docker-init', '/etc/machine-id',
    '/etc/resolv.conf', '/etc/hosts', '/etc/hostname', '/etc/ld.so.cache',
    '/usr/lib/wsl', '/usr/local/nvidia', '/usr/bin/nvidia-smi',
    '/var/tmp', '/var/cache', '/var/lib/apt/lists', '/var/log',
    '/var/lib/apt/periodic', '/var/lib/dpkg/lock', '/var/lib/dpkg/lock-frontend',
    '/var/lib/dpkg/triggers/Lock', '/var/lib/sudo', '/var/lib/systemd/random-seed',
)
GPU = re.compile(r'^/usr/lib/x86_64-linux-gnu/lib(?:cuda(?:debugger)?|nvcuvid|dxcore|nvidia-[a-zA-Z0-9_-]+)\.so(?:\..*)?$')
SENSITIVE = (
    '/etc/apt', '/etc/sudoers', '/etc/sudoers.d', '/etc/pam.d', '/etc/security',
    '/etc/shadow', '/etc/passwd', '/etc/group', '/etc/gshadow', '/etc/subuid', '/etc/subgid',
    '/etc/ld.so.preload', '/etc/ld.so.conf', '/etc/ld.so.conf.d', '/etc/ssh',
    '/etc/profile', '/etc/bash.bashrc', '/etc/profile.d', '/etc/environment',
    '/etc/systemd', '/etc/init.d', '/etc/xdg/autostart', '/etc/crontab',
    '/etc/ssl', '/etc/ca-certificates', '/usr/local/share/ca-certificates',
    '/etc/network', '/etc/cid', '/usr/share/cid', '/opt/cid',
    '/usr/local/bin/hostrun', '/usr/local/bin/claude', '/usr/local/bin/claude-desktop',
    '/usr/local/bin/zenity', '/root/.ssh', '/root/.bashrc', '/root/.profile',
)
CRITICAL = {'apt','dpkg','base-files','base-passwd','bash','coreutils','sudo','libc6',
            'python3','selkies','google-chrome-stable','claude-desktop','xfce4','thunar',
            'iputils-ping','passwd','tar','diffutils','libcap2-bin','gnome-keyring'}
VALID_PKG = re.compile(r'[a-z0-9][a-z0-9+.-]*(?::[a-z0-9][a-z0-9-]*)?')
VALID_VER = re.compile(r'[0-9a-zA-Z.+:~_-]+')
ENV = dict(PATH='/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
           HOME='/root', LANG='C.UTF-8', LC_ALL='C.UTF-8', DEBIAN_FRONTEND='noninteractive')

class Refusal(Exception):
    pass


def require(ok, msg):
    if not ok:
        raise Refusal(msg)


def under(p, roots):
    return any(p == a or p.startswith(a + '/') for a in roots)


def excluded(p):
    return under(p, EXCLUDE) or bool(GPU.fullmatch(p))


def safe(p):
    require(isinstance(p, str) and p.startswith('/') and p != '/' and len(p) < 4096
            and all(s not in ('', '.', '..') for s in p[1:].split('/'))
            and '\0' not in p and not excluded(p), 'invalid system archive path')
    return p


def run(argv, timeout=120):
    result = sp.run(argv, cwd='/', stdin=sp.DEVNULL, stdout=sp.PIPE, stderr=sp.PIPE,
                    env=ENV, timeout=timeout, text=True, errors='replace')
    if result.returncode:
        name = os.path.basename(argv[0])
        pkgs = [v for v in argv[2:] if VALID_PKG.fullmatch(v)][:5] if name == 'apt-get' else []
        raise Refusal(name + ' failed (' + str(result.returncode) + ') ' + ', '.join(pkgs))
    return result.stdout


def busy():
    for file in ('/var/lib/dpkg/lock-frontend', '/var/lib/dpkg/lock',
                 '/var/lib/apt/lists/lock', '/var/cache/apt/archives/lock'):
        try:
            with open(file, 'r+b') as f:
                fcntl.lockf(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except FileNotFoundError:
            continue
        except OSError:
            raise Refusal('APT or dpkg is active. Finish installation first.')
    require(not run(['dpkg', '--audit']).strip(), 'dpkg needs attention. Run sudo dpkg --audit first.')


def packages():
    out = run(['dpkg-query', '-W', '-f=${binary:Package}\t${Version}\t${db:Status-Abbrev}\\n'])
    installed, residual = {}, []
    for row in out.splitlines():
        name, version, status = row.split('\t')
        require(VALID_PKG.fullmatch(name), 'invalid package name')
        if status[1] == 'i':
            require(VALID_VER.fullmatch(version) and status[2] == ' ', 'invalid dpkg state for ' + name)
            installed[name] = version
        elif status[1] == 'c':
            residual.append(name)
        else:
            require(status[1] == 'n', 'incomplete dpkg state for ' + name)
    manual = set(run(['apt-mark', 'showmanual']).split())
    held = set(run(['apt-mark', 'showhold']).split())
    def names(values):
        return sorted(n for n in installed if n in values or n.split(':')[0] in values)
    return dict(installed=installed, manual=names(manual), hold=names(held), residual=sorted(residual),
                arch=run(['dpkg', '--print-architecture']).strip(),
                release=Path('/etc/debian_version').read_text().split('.')[0].strip(),
                foreign=sorted(run(['dpkg','--print-foreign-architectures']).split()))


def encode(data):
    return base64.b64encode(data).decode('ascii')


def decode(s):
    return base64.b64decode(s, validate=True)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def attributes(p):
    return {k:encode(os.getxattr(p,k,follow_symlinks=False))
            for k in sorted(os.listxattr(p,follow_symlinks=False))
            if not k.startswith(('trusted.overlay.', 'user.overlay.'))}


def node(p, st=None, links=None):
    if st is None:
        try:
            st = os.lstat(p)
        except (FileNotFoundError, NotADirectoryError):
            return None
    value = dict(m=stat.S_IMODE(st.st_mode),u=st.st_uid,g=st.st_gid)
    attrs = attributes(p)
    if attrs:
        value['x'] = attrs
    if stat.S_ISREG(st.st_mode):
        if links is not None and st.st_nlink > 1:
            key = (st.st_dev,st.st_ino)
            if key in links:
                return dict(value,k='h',target=links[key])
            links[key] = p
        with open(p,'rb') as f:
            return dict(value,k='f',size=st.st_size,sha=hashlib.file_digest(f,'sha256').hexdigest())
    if stat.S_ISDIR(st.st_mode):
        return dict(value,k='d')
    if stat.S_ISLNK(st.st_mode):
        return dict(value,k='l',target=os.readlink(p))
    if stat.S_ISFIFO(st.st_mode):
        return dict(value,k='p')
    if stat.S_ISSOCK(st.st_mode):
        return None
    raise Refusal('unsupported filesystem node ' + p)


def scan():
    data, links = {}, {}
    def walk(directory):
        with os.scandir(directory) as entries:
            for ent in sorted(entries,key=lambda e:e.name):
                path = ent.path
                if excluded(path):
                    continue
                value = node(path,ent.stat(follow_symlinks=False),links)
                if value is None:
                    continue
                data[path] = value
                if value['k'] == 'd':
                    walk(path)
    walk('/')
    return data


def readtext(p, meta):
    if not meta or meta['k']!='f' or meta['size'] > 131072 or not under(p,('/etc','/opt','/usr/local')):
        return None
    data = Path(p).read_bytes()
    if b'\x00' in data:
        return None
    try:
        data.decode('utf-8')
    except UnicodeError:
        return None
    return encode(data)


def write_header(f, header):
    data = json.dumps(header,sort_keys=True,separators=(',',':')).encode('ascii')
    require(len(data)<=MAX_HEADER,'too many archive entries')
    f.write(struct.pack('<I',len(data)))
    f.write(data)


def read_header(f):
    length = struct.unpack('<I',f.read(4))[0]
    require(0 < length <= MAX_HEADER,'invalid header length')
    return json.loads(f.read(length))


def catalog():
    ps = packages()
    nodes = scan()
    text = {p:v for p,meta in nodes.items() if (v:=readtext(p,meta)) is not None}
    with gzip.GzipFile(fileobj=sys.stdout.buffer,mode='wb',compresslevel=2,mtime=0) as f:
        write_header(f,dict(version=1,packages=ps,nodes=nodes,text=text))


def snapshot():
    with gzip.open(BASE,'rb') as f:
        base = read_header(f)
    old, current = base['nodes'], scan()
    ps = packages()
    changed = {p:v for p,v in current.items() if old.get(p)!=v}
    removed = sorted(old.keys()-current.keys())
    entries = set(changed).union(removed)
    before = {p:old[p] for p in entries if p in old}
    original = {p:base['text'][p] for p in entries if p in base['text']}
    h = dict(version=1,base=base['packages'],user=ps,before=before,
             changed=changed,removed=removed,text=original)
    h['mtimes'] = {p:os.lstat(p).st_mtime_ns for p in changed}
    h['owners'] = ownership(entries)
    h["modified"]=package_edits(h["owners"],changed)
    STATE.write_text(json.dumps(summary(h)))
    with gzip.GzipFile(fileobj=sys.stdout.buffer,mode='wb',compresslevel=2,mtime=0) as f:
        write_header(f,h)
        for p,meta in sorted(changed.items()):
            if meta['k']!='f':
                continue
            with open(p,'rb') as src:
                while buf:=src.read(1024*1024):
                    f.write(buf)


def ownership(entries):
    owners = {}
    for file in sorted(Path('/var/lib/dpkg/info').glob('*.list')):
        name = file.stem
        if not VALID_PKG.fullmatch(name):
            continue
        for path in file.read_text(errors='surrogateescape').splitlines():
            if path in entries:
                owners[path]=[name,None]
    for row in run(['dpkg-query','-W','-f=${Conffiles}\\n']).splitlines():
        match = re.fullmatch(r' (/.+) ([a-f0-9]{32})(?: obsolete)?',row)
        if match and match[1] in owners:
            owners[match[1]][1]=match[2]
    return owners


def summary(h):
    a,b = h['base']['installed'],h['user']['installed']
    added = sorted(b.keys()-a.keys())
    removed = sorted(a.keys()-b.keys())
    upgraded = sorted(p for p in a.keys()&b.keys() if a[p]!=b[p])
    paths = sorted(set(h['changed']).union(h['removed']))
    return dict(added=added,removed=removed,upgraded=upgraded,held=h['user']['hold'],
                changes=len(paths),config=sum(p.startswith('/etc/') for p in paths),
                bytes=sum(v.get('size',0) for v in h['changed'].values()))


def parents(p, missing=False):
    # Reject *any* ancestor link, including links added by earlier entries.
    for d in reversed(Path(safe(p)).parents):
        try:
            item = d.lstat()
        except FileNotFoundError:
            if missing:
                return False
            raise Refusal('missing parent of ' + p)
        require(stat.S_ISDIR(item.st_mode),'unsafe parent of ' + p)
    return True


def remove(p):
    if not parents(p, True):
        return
    try:
        st = os.lstat(p)
    except FileNotFoundError:
        return
    if stat.S_ISDIR(st.st_mode):
        os.rmdir(p)   # never recursively remove an unexpected file in a new base
    else:
        os.unlink(p)


def set_meta(p, v, ns):
    os.chown(p,v['u'],v['g'],follow_symlinks=False)
    if v['k']!='l':
        os.chmod(p,v['m'])
    want = v.get('x',{})
    for attr in attributes(p).keys()-want.keys():
        os.removexattr(p,attr,follow_symlinks=False)
    for attr,val in want.items():
        require(attr.startswith('user.') or attr in ('system.posix_acl_access','system.posix_acl_default'),
                'unsupported privileged attribute ' + p)
        os.setxattr(p,attr,decode(val),follow_symlinks=False)
    os.utime(p,ns=(ns,ns),follow_symlinks=False)


def read_body(f, meta, out=None):
    checksum=hashlib.sha256()
    remain=meta['size']
    require(isinstance(remain,int) and remain>=0,'invalid file length')
    while remain:
        buf=f.read(min(1024*1024,remain))
        require(buf,'incomplete file body')
        checksum.update(buf)
        if out is not None:
            out.write(buf)
        remain-=len(buf)
    require(checksum.hexdigest()==meta['sha'],'file content verification failed')


def install(h, f, selection, removals, merge):
    changed = h['changed']
    dirs,links,expected = [],[],{}
    for p in sorted(removals,key=lambda s:s.count('/'),reverse=True):
        remove(p)
    for p,meta in sorted(changed.items()):
        if p not in selection:
            if meta['k']=='f':
                read_body(f,meta)
            continue
        parents(p)
        v = meta.copy()
        existing = node(p)
        if existing and existing['k']==v['k']=='d':
            dirs.append(p)
        else:
            if v['k']=='f':
                if p in merge:
                    import io
                    buf=io.BytesIO()
                    read_body(f,v,buf)
                    content=merge_text(p,buf.getvalue(),decode(h['text'][p]),Path(p).read_bytes())
                    v.update(size=len(content),sha=digest(content))
                    # Keep the upstream mode if it was not explicitly changed.
                    for key in ('m','u','g','x'):
                        if v.get(key)==h['before'][p].get(key) and key in existing:
                            v[key]=existing[key]
                with tempfile.NamedTemporaryFile(dir=os.path.dirname(p),delete=False) as dest:
                    if p in merge:
                        dest.write(content)
                    else:
                        read_body(f,v,dest)
                if existing and existing['k']=='d':
                    remove(p)
                os.replace(dest.name,p)
            else:
                if existing:
                    remove(p)
                if v['k']=='d':
                    os.mkdir(p,0o700)
                    dirs.append(p)
                elif v['k']=='l':
                    os.symlink(v['target'],p)
                elif v['k']=='p':
                    os.mkfifo(p)
                elif v['k']=='h':
                    links.append(p)
                else:
                    raise Refusal('unknown filesystem object')
            if v['k'] not in ('d','h'):
                set_meta(p,v,h['mtimes'][p])
        expected[p]=v
    require(not f.read(1),'trailing system archive data')
    for p in links:
        target=safe(changed[p]['target'])
        parents(target)
        require(stat.S_ISREG(os.lstat(target).st_mode),'hard link target changed '+p)
        os.link(target,p,follow_symlinks=False)
    for p in reversed(dirs):
        set_meta(p,changed[p],h['mtimes'][p])
    for p,meta in expected.items():
        if meta['k']=='h':
            require(os.path.samefile(p,meta['target']),'hard link mismatch '+p)
        else:
            require(node(p)==meta,'restored file mismatch '+p)
    for p in removals:
        if parents(p,True):
            require(not os.path.lexists(p),'deleted file returned '+p)


def restore(action):
    with gzip.GzipFile(fileobj=sys.stdin.buffer,mode='rb') as f:
        h=read_header(f)
        require(h['version']==1,'system format unsupported')
        for p in list(h['changed'])+h['removed']:
            safe(p)
        current=packages()
        if action=='exact':
            require(current==h['base'],'original release mismatch')
            selection=set(h['changed'])
            removals=set(h['removed'])
            merge=set()
        else:
            changed_pkgs=migrate_packages(h,current)
            selection,removals,merge=migrate_files(h,changed_pkgs)
        install(h,f,selection,removals,merge)
    if action=='exact':
        require(packages()==h['user'],'restored dpkg state mismatch')
    if any(p.startswith(('/usr/lib/','/usr/local/lib/','/etc/ld.so.conf')) for p in selection|removals):
        run(['ldconfig','-X'])
    busy()
    print(json.dumps(dict(mode=action,files=len(selection),deleted=len(removals),merged=len(merge))))



def at_least(got, wanted):
    return sp.run(['dpkg','--compare-versions',got,'ge',wanted],env=ENV).returncode==0


def migrate_packages(h, release):
    base, user = h['base'], h['user']
    for key in ('arch','release','foreign'):
        require(base[key]==user[key]==release[key], 'Debian architecture or major version changed')
    a,b,c=(s['installed'] for s in (base,user,release))
    for packageset in (a,b,c):
        for name,version in packageset.items():
            require(VALID_PKG.fullmatch(name) and VALID_VER.fullmatch(version),'invalid package entry')
    changed={p for p in a.keys()|b.keys() if a.get(p)!=b.get(p)}
    marked=set(user['manual'])-set(base['manual'])
    # Reproduce explicit additions, including direct dependencies the user upgraded.
    # Newer versions from trusted release sources are accepted unless held.
    add=[]
    drop=[]
    for name in sorted(changed|marked|set(user['hold'])):
        require(VALID_PKG.fullmatch(name),'invalid package name')
        if name in b:
            hold=name in user['hold']
            if name in c and at_least(c[name],b[name]):
                require(not hold or c[name]==b[name], 'version hold conflicts with release: '+name)
                continue
            require(name.split(':')[0] not in CRITICAL or name not in a,
                    'managed package requires a newer release: '+name)
            add.append(name+('='+b[name] if hold else ''))
        elif name in c:
            require(name.split(':')[0] not in CRITICAL,'required component removed: '+name)
            drop.append(name)
    if add or drop:
        opts=['apt-get','-o','Acquire::Retries=2','-o','Acquire::https::Timeout=20',
              '-o','APT::Update::Error-Mode=any','-o','Dpkg::Options::=--force-confold']
        if add:
            run(opts+['update'],timeout=500)
        order=['install','--no-install-recommends']+add+[p+'-' for p in drop]
        try:
            plan=run(opts+['-s']+order)
        except Refusal:
            raise Refusal('no trusted APT solution, check unavailable/local packages: '+', '.join((add+drop)[:6]))
        unexpected=[s.split()[1] for s in plan.splitlines() if s.startswith(('Remv ','Purg '))
                    and s.split()[1] not in drop]
        require(not unexpected,'unplanned removals: '+', '.join(unexpected[:6]))
        run(opts+['-y']+order,timeout=1800)
    installed=packages()
    purge=sorted((set(base['residual'])|set(drop)) & set(installed['residual']) - set(user['residual']))
    if purge:
        require(all(VALID_PKG.fullmatch(n) for n in purge),'invalid purge set')
        run(['dpkg','--purge']+purge)
    d=installed['installed']
    for name in changed|marked|set(user['hold']):
        if name in b:
            require(name in d and at_least(d[name],b[name]),'package missing or too old: '+name)
            require(name not in user['hold'] or d[name]==b[name],'held package changed: '+name)
        else:
            require(name not in d,'removed package still present: '+name)
    for field,positive,negative in (('manual','manual','auto'),('hold','hold','unhold')):
        initial,chosen,now=(set(s[field]) for s in (base,user,installed))
        apply_to=(initial^chosen | (b.keys()-a.keys())) & d.keys()
        if field=='hold':
            apply_to |= chosen
        for flag,targets in ((positive,apply_to&chosen-now),(negative,apply_to&now-chosen)):
            if targets:
                run(['apt-mark',flag]+sorted(targets))
        require(set(packages()[field])&apply_to==chosen&apply_to, 'could not restore apt-mark '+field)
    return changed


def merge_text(p, mine, original, upstream):
    if mine==upstream or mine==original:
        return upstream
    if upstream==original:
        return mine
    require(max(len(mine),len(original),len(upstream))<=131072 and
            not any(b'\0' in x for x in (mine,original,upstream)), 'binary conflict: '+p)
    with tempfile.TemporaryDirectory(dir='/run') as folder:
        files=[]
        for name,data in (('mine',mine),('base',original),('upstream',upstream)):
            file=Path(folder)/name
            file.write_bytes(data)
            files.append(str(file))
        proc=sp.run(['diff3','-m']+files,stdin=sp.DEVNULL,stdout=sp.PIPE,stderr=sp.PIPE,env=ENV)
        require(proc.returncode==0,'three-way configuration conflict: '+p)
        return proc.stdout


def protected(p,meta):
    return (under(p,SENSITIVE) or p.startswith(('/etc/cron.', '/usr/local/bin/cid-', '/etc/sudoers.',
             '/etc/pam.', '/etc/ld.so.', '/etc/passwd-', '/etc/shadow-', '/etc/gshadow-', '/etc/group-'))
            or bool(meta and (meta['m']&0o6000 or 'security.capability' in meta.get('x',{}))))


def migrate_files(h, changed_packages):
    selected, removed, merge = set(),set(),set()
    conflicts=[]
    regenerated=('/var/lib/dpkg','/var/lib/apt/extended_states','/var/lib/apt/extended_states.old',
                 '/var/lib/man-db','/var/lib/ucf','/var/lib/systemd/deb-systemd-helper-enabled',
                 '/var/lib/debconf','/var/lib/sgml-base','/var/lib/xml-core','/var/lib/texmf',
                 '/var/lib/misc/aptitude','/var/lib/python','/var/lib/update-notifier')
    def refuse(path):
        if len(conflicts)<5:
            conflicts.append(path)
    entries=set(h['changed'])|set(h['removed'])
    for p in sorted(entries):
        before=h['before'].get(p)
        mine=h['changed'].get(p)
        if under(p,regenerated):
            continue
        if not parents(p,True):
            now=None
        else:
            now=node(p)
        if mine==now:
            continue
        if protected(p,mine or before):
            refuse(p)
            continue
        owner,conffile=h['owners'].get(p,(None,None))
        package_file=owner and owner in changed_packages
        if package_file and not conffile and not under(p,('/etc','/usr/local')):
            # Files delivered by the package manager must come from the target package.
            # A local replacement is detected using dpkg's installed file index at capture time.
            if p in h.get('modified',[]):
                refuse(p)
            elif now is None and owner in h['user']['hold']:
                refuse(p)
            continue
        if not mine and owner and owner in h['user']['installed'] and not conffile and not p.startswith('/etc/'):
            refuse(p)
            continue
        if not mine and changed_packages and now is None:
            continue
        if changed_packages and ('/__pycache__/' in p or p.endswith(('/icon-theme.cache','/mime.cache','/gschemas.compiled'))
                or under(p,('/usr/share/man/index.db','/usr/share/mime','/usr/share/applications/mimeinfo.cache'))):
            continue
        if mine and conffile and now and mine['k']=='f' and now['k']=='f' and package_file:
            # Debian's conffile index identifies the installed default of newly added packages.
            if hashlib.md5(Path(p).read_bytes(),usedforsecurity=False).hexdigest()==conffile:
                selected.add(p)
                continue
            if p not in h.get('modified',[]):
                continue
        if not under(p,('/etc','/usr/local','/opt','/root','/srv','/usr/share/fonts','/usr/share/icons',
                         '/usr/share/themes','/usr/share/applications','/var/local','/usr/share/backgrounds')):
            refuse(p)
            continue
        if now==before:
            (selected if mine else removed).add(p)
        elif before and mine and now and before['k']==mine['k']==now['k']=='f' and p in h['text']:
            if any(mine.get(k)!=before.get(k) and now.get(k)!=before.get(k) and mine.get(k)!=now.get(k)
                   for k in ('m','u','g','x')):
                refuse(p)
            else:
                selected.add(p)
                merge.add(p)
        else:
            refuse(p)
    require(not conflicts,'configuration review required: '+', '.join(conflicts))
    return selected,removed,merge


def package_edits(owners, changed):
    # Compare changed package files with the checksum supplied by dpkg, not with an old release.
    edited=[]
    hashes={}
    for p,(pkg,conf) in owners.items():
        if p not in changed or changed[p]['k']!='f':
            continue
        if pkg not in hashes:
            file=Path('/var/lib/dpkg/info')/(pkg+'.md5sums')
            hashes[pkg]={}
            if file.is_file():
                for row in file.read_text(errors='surrogateescape').splitlines():
                    if row[32:34]=='  ':
                        hashes[pkg]['/'+row[34:]]=row[:32]
        known=conf or hashes[pkg].get(p)
        if known:
            with open(p,'rb') as f:
                checksum=hashlib.file_digest(f,lambda:hashlib.md5(usedforsecurity=False)).hexdigest()
            if checksum!=known:
                edited.append(p)
    return sorted(edited)


def main():
    os.umask(0o077)
    action = sys.argv[1]
    if action == 'catalog':
        catalog()
    elif action == 'snapshot':
        snapshot()
    elif action == 'busy':
        busy()
    elif action in ('exact','upgrade','preview'):
        restore(action)
    else:
        raise Refusal('unsupported action')


if __name__=='__main__':
    try:
        main()
    except (Refusal, OSError, ValueError, EOFError, sp.SubprocessError, struct.error) as e:
        reason = str(e) if isinstance(e,Refusal) else type(e).__name__ + ' ' + str(getattr(e,'errno',''))
        print('CID: ' + re.sub(r'[\x00-\x1f\x7f]','?',reason)[:335],file=sys.stderr)
        sys.exit(2)
