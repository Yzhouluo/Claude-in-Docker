"""Launch the installed desktop application in brand new profiles in the UX lab."""
from pathlib import Path
import os, re, subprocess as sp, tempfile, time
if not Path("/tmp/cid-synthetic-only").is_file() or Path.home()!=Path("/home/cid"):
    raise SystemExit("Synthetic desktop required")

def out(*cmd):
    return sp.check_output(cmd,text=True,timeout=4)
def workarea():
    active=next(l for l in out("wmctrl","-d").splitlines() if "*" in l)
    return tuple(map(int,re.search(r"WA:\s+(\d+),(\d+)\s+(\d+)x(\d+)",active).groups()))
def resize(w,h):
    if (w,h)==(1920,1080):
        out("xrandr","--output","screen","--mode","1920x1080","--dpi","192")
    else:
        mode=f"lab-{w}x{h}"
        if mode not in out("xrandr"):
            out("xrandr","--newmode",mode,"148.5",str(w),str(w+24),str(w+48),str(w+160),str(h),str(h+3),str(h+8),str(h+28))
            out("xrandr","--addmode","screen",mode)
        out("xrandr","--output","screen","--mode",mode,"--dpi","192")
    time.sleep(1.1)
    left,top,width,height=workarea()
    assert width==w and top+height==h
def verify(w,h):
    resize(w,h)
    left,top,width,height=workarea()
    with tempfile.TemporaryDirectory(prefix="cid-app-",ignore_cleanup_errors=True) as directory:
        env=dict(os.environ,HOME=directory,XDG_CONFIG_HOME=directory+"/.config",XDG_CACHE_HOME=directory+"/.cache")
        p=sp.Popen(["/usr/local/bin/claude-desktop","--user-data-dir="+directory+"/profile"],env=env,stdin=sp.DEVNULL,stdout=sp.DEVNULL,stderr=sp.DEVNULL)
        try:
            last=None
            for _ in range(50):
                time.sleep(.26)
                if p.poll() is not None:raise RuntimeError("Unexpected exit from Claude")
                for line in out("wmctrl","-lpxG").splitlines():
                    cols=line.split(maxsplit=8)
                    if len(cols)<8 or cols[2]!=str(p.pid) or cols[7]!="com.anthropic.claude.com.anthropic.Claude":continue
                    last=x,y,b,a=tuple(map(int,cols[3:7]))
                    if x>=left and y>=top and x+b<=left+width and y+a<=top+height and a>300:
                        time.sleep(1)
                        hints=out("xprop","-id",cols[0],"WM_NORMAL_HINTS")
                        minsize=re.search(r"minimum size: (\d+) by (\d+)",hints)
                        active=next(l for l in out("wmctrl","-lpxG").splitlines() if l.startswith(cols[0])).split(maxsplit=8)
                        last=x,y,b,a=tuple(map(int,active[3:7]))
                        assert x>=left and y>=top and x+b<=left+width and y+a<=top+height,(w,h,last)
                        if minsize:
                            assert int(minsize[1])<=width and int(minsize[2])<=height,(w,h,minsize.groups())
                        flags=(Path("/proc")/str(p.pid)/"cmdline").read_bytes().decode().split("\0")
                        assert "--no-sandbox" not in flags
                        print("PASS",w,h,"usable",width,height,"Claude",last,"minimum",minsize.groups() if minsize else "unspecified",flush=True)
                        return
            raise AssertionError((w,h,left,top,width,height,last))
        finally:
            if p.poll() is None:
                p.terminate()
                try:p.wait(6)
                except sp.TimeoutExpired:p.kill();p.wait()
            time.sleep(.4)
try:
    for w,h in ((1920,1080),(1600,900),(1366,768),(2560,1316)):
        verify(w,h)
finally:
    resize(1920,1080)
