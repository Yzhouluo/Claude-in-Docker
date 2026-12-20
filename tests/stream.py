"""Probe an isolated, synthetic display only. No browser or genuine user data.
Measures unique encoder packet IDs at a disposable receiver, never browser FPS.
"""
import base64, collections, ctypes as C, os, socket, struct, json, sys, time, threading, subprocess, uuid, statistics
from pathlib import Path

if not Path('/tmp/cid-synthetic-only').exists():raise SystemExit('Synthetic container required')
os.environ.update(DISPLAY=':0',XAUTHORITY='/tmp/cid-session/Xauthority',XDG_RUNTIME_DIR='/tmp/cid-session',DBUS_SESSION_BUS_ADDRESS='unix:path=/tmp/cid-session/bus')
sockpath='/tmp/cid-runtime/selkies.sock'
def pattern(stop):
    x=C.CDLL('libX11.so.6')
    def func(name,result,*arg):
        f=getattr(x,name);f.argtypes=list(arg);f.restype=result;return f
    vp=C.c_void_p;ui=C.c_uint;ul=C.c_ulong;si=C.c_int
    d=func('XOpenDisplay',vp,C.c_char_p)(None)
    assert d
    root=func('XDefaultRootWindow',ul,vp)(d)
    w=func('XCreateSimpleWindow',ul,vp,ul,si,si,ui,ui,ui,ul,ul)(d,root,8,50,1024,562,0,0,0x141a22)
    func('XMapWindow',si,vp,ul)(d,w)
    gc=func('XCreateGC',vp,vp,ul,ul,vp)(d,w,0,None)
    fill=func('XFillRectangle',si,vp,ul,vp,si,si,ui,ui)
    color=func('XSetForeground',si,vp,vp,ul)
    text=func('XDrawString',si,vp,ul,vp,si,si,C.c_char_p,si)
    flush=func('XFlush',si,vp)
    start=time.perf_counter();n=0
    while not stop.is_set():
        n+=1
        color(d,gc,0x151925);fill(d,w,gc,0,0,1024,562)
        color(d,gc,0xfafafa);fill(d,w,gc,512,0,512,562)
        for row in range(27):
            y=20+row*21-(n*2)%21
            for left,shade in [(9,0x71cbff if row%2 else 0xf4a568),(525,0xa83211 if row%2 else 0x113b72)]:
                color(d,gc,shade)
                p=('L%04d  const frame = (%d * 3) + 1; [native pixels] 09AaQq  / C-i-D'%((n//10+row)%10000,row)).encode()
                text(d,w,gc,left,y,p,len(p))
        color(d,gc,0x1880f0);fill(d,w,gc,(n*9)%965,210,55,50)
        flush(d)
        time.sleep(max(0,start+n/115-time.perf_counter()))
    func('XCloseDisplay',si,vp)(d)

def send(s,b,op=1):
    if isinstance(b,str):b=b.encode()
    mask=os.urandom(4);n=len(b)
    head=bytes([0x80|op,128|n]) if n<126 else bytes([0x80|op,254])+struct.pack('!H',n)
    s.sendall(head+mask+bytes(x^mask[i%4] for i,x in enumerate(b)))
def take(s,n):
    b=bytearray()
    while len(b)<n:
        part=s.recv(n-len(b))
        if not part:raise EOFError()
        b.extend(part)
    return b
def recv(s):
    h,n=take(s,2)
    assert not n&128
    if n==126:n=int.from_bytes(take(s,2),'big')
    elif n==127:n=int.from_bytes(take(s,8),'big')
    assert n<32*1024*1024
    payload=take(s,n)
    if h&15==9:send(s,payload,10)
    if h&15==8:raise EOFError('stream closed')
    return h&15,payload

def connect(width,height,fps,cpu):
    s=socket.socket(socket.AF_UNIX);s.connect(sockpath);s.settimeout(5)
    k=base64.b64encode(os.urandom(16)).decode()
    s.sendall(('GET /api/websockets HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Key: '+k+'\r\nSec-WebSocket-Version: 13\r\nOrigin: http://localhost\r\n\r\n').encode())
    b=b''
    while not b.endswith(b'\r\n\r\n'):b+=take(s,1)
    assert b' 101 ' in b
    data=dict(initialClientWidth=width,initialClientHeight=height,displayId="primary",tabId=uuid.uuid4().hex,displayScale=1.0,useCssScaling=False,scaling_dpi=120,framerate=fps,manual_resolution=False,video_crf=14,rate_control_mode="crf",use_cpu=cpu,video_fullcolor=True,encoder="h264enc",audio_enabled=False,video_bitrate=80000)
    send(s,'SETTINGS,'+json.dumps(data,separators=(',',':')))
    return s

def measure(s,w,h,seconds,slow=False):
    send(s,'r,%dx%d,primary'%(w,h))
    start=time.monotonic();warm=1.1;seen=set();stamps=[];size=0;lastid=None
    kinds=collections.Counter()
    while time.monotonic()-start < seconds+warm:
        op,b=recv(s);elapsed=time.monotonic()-start
        if op!=2 or len(b)<4:continue
        kinds[b[0]]+=1
        if b[0] not in (3,4):continue
        frame=int.from_bytes(b[2:4],'big')
        if frame!=lastid:
            lastid=frame
            if slow:time.sleep(.025)
            send(s,'CLIENT_FRAME_ACK %d 0 %.1f'%(frame,time.time()*1000))
        if elapsed<warm:continue
        if frame not in seen:seen.add(frame);stamps.append(elapsed)
        size+=len(b)
    gaps=sorted(1000*(t2-t1) for t1,t2 in zip(stamps,stamps[1:]))
    current=subprocess.check_output(['xrandr','--current'],text=True).splitlines()[0].split('current ')[1].split(',')[0]
    print(json.dumps(dict(request=[w,h],X=current,backpressure=slow,count=len(seen),ids_per_sec=round(len(seen)/seconds,1),p95_gap_ms=round(gaps[int(.95*len(gaps))],1) if gaps else None,mbps=round(size*8/1e6/seconds,2),types=dict(kinds))),flush=True)
    assert len(seen)>3

cpu=sys.argv[1]=='cpu'
s=connect(1280,720,30 if cpu else 90,cpu)
stop=threading.Event()
t=threading.Thread(target=pattern,args=(stop,),daemon=True);t.start()
try:
    measure(s,1280,720,2)
    if not cpu:
        for factor in [1.25,1.5,1.75,2]:
            measure(s,int(1280*factor),int(720*factor),2.5)
        measure(s,1920,1080,2.5,True)
        measure(s,1920,1080,3)
    send(s,b'',8);s.close()
    time.sleep(.8)
    s=connect(1600,900,30 if cpu else 90,cpu)
    measure(s,1600,900,2)
finally:
    stop.set();t.join(2);s.close()
