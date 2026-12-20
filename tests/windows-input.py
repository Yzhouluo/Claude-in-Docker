"""Windows -> real authenticated Selkies WebSocket -> XTest -> isolated GTK.
Requires Test-UX.ps1 start. No reads from the Windows clipboard or user desktop.
"""
from pathlib import Path
import sys, os, subprocess as sp, socket, threading, queue, re, struct, time, base64, uuid, json
import access as a
import http.client, statistics
if sys.argv[1:]!=['lab'] or a.mode!='lab':raise SystemExit('Lab only')
sys.stdout.reconfigure(encoding='utf-8')
box='cid-ux-lab'
def docker(*args):
    return sp.check_output(['docker',*args],timeout=12).decode().strip()
assert docker('inspect','--format','{{index .Config.Labels "cid.test"}}',box)=='ux'
docker('cp',str(Path(__file__).with_name('gtk-fixture.py')),box+':/tmp/fixture.py')
env=['DISPLAY=:0','XAUTHORITY=/tmp/cid-session/Xauthority','DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus','XDG_RUNTIME_DIR=/tmp/cid-session','GTK_IM_MODULE=fcitx','XMODIFIERS=@im=fcitx']
gtk=['docker','exec','-i']+sum((['-e',v] for v in env),[])+[box,'python3','-u','/tmp/fixture.py']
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


lock=threading.Lock()
def post(payload):
    with lock:send(sock,payload)
messages=[]
frames=[]
def reader():
    last=-1
    try:
        while True:
            op,b=recv(sock)
            if op==1:
                messages.append(b.decode('utf8','replace'))
            elif op==2 and len(b)>4 and b[0] in (3,4):
                frame=int.from_bytes(b[2:4],'big')
                if frame!=last:
                    frames.append((frame,time.perf_counter()))
                    post('CLIENT_FRAME_ACK %d 0 %.1f'%(frame,time.time()*1000))
                    last=frame
    except (OSError,EOFError):pass
def query(cmd):
    p.stdin.write(cmd+'\n')
    p.stdin.flush()
    line=p.stdout.readline()
    if not line:raise ValueError("GTK lab process stopped")
    return json.loads(line)
def waitfor(f,seconds=3):
    until=time.monotonic()+seconds
    while time.monotonic()<until:
        if f():return True
        time.sleep(.08)
    return False
def mouse(x,y,mask=0,amount=0):
    post(f'm,{x},{y},{mask},{amount}')
def key(sym):
    post('kd,'+str(sym));time.sleep(.035);post('ku,'+str(sym));time.sleep(.045)
def setup():
    d=dict(initialClientWidth=1920,initialClientHeight=1080,displayId='primary',tabId=uuid.uuid4().hex,
           displayScale=1.0,useCssScaling=False,scaling_dpi=192,framerate=90,manual_resolution=False,
           video_crf=14,rate_control_mode='crf',use_cpu=False,video_fullcolor=True,encoder='h264enc',
           audio_enabled=False,video_bitrate=80000,clipboard_seamless=False)
    post('SETTINGS,'+json.dumps(d,separators=(',',':')))
    threading.Thread(target=reader,daemon=True).start()
    assert waitfor(lambda:len(frames)>0,10),'No video'
latencies=[]
conn=http.client.HTTPConnection("127.0.0.1",13301,timeout=4)
def ime(payload,expected=204):
    start=time.perf_counter()
    conn.request("POST","/api/cid-input",payload.encode(),{"Origin":a.origin,"Cookie":cookie,
                "X-Cid-Bind":proof,"Content-Type":"text/plain; charset=utf-8"})
    r=conn.getresponse();result=r.read().decode()
    assert r.status==expected,("input response",r.status,expected)
    if expected==204:latencies.append(1000*(time.perf_counter()-start))
    return result
def focus():
    token=ime("?",200)
    assert re.fullmatch("[a-f0-9]{32}",token)
    return token
def commit(token,text):ime(token+"\n"+text)
def check():
    ok=True
    def log(test,good,value):
        nonlocal ok
        print(test,'PASS' if good else 'FAIL',value,flush=True)
        ok=ok and good
    for w,h in [(1600,900),(2240,1260),(2560,1316),(1920,1080)]:
        post(f'r,{w}x{h},primary')
        assert waitfor(lambda:query('state')[0]==f'{w} {h}',6),'X11 resize'
        time.sleep(.4)
        errors=[]
        for x,y in [(27,88),(w-15,111),(31,h-70),(w-85,h-80),(w//2,h//2)]:
            mouse(x,y)
            time.sleep(.09)
            state=query('state')
            coords=dict(s.split('=') for s in state[1].splitlines())
            errors.append(max(abs(int(coords['X'])-x),abs(int(coords['Y'])-y)))
        log('absolute',max(errors)<=1, [w,h,max(errors),state[2]+' dpi'])
    query('focus');time.sleep(.25);query('clear')
    x0,y0=query('location');x0+=135;y0+=136
    print("GTK client point",x0,y0,flush=True)
    for b in [1,2,4]:
        mouse(x0,y0,b);time.sleep(.065);mouse(x0,y0);time.sleep(.08)
    key(0xff1b)  # Close GTK context menu before dragging.
    mouse(x0,y0,1)
    for x in range(x0+5,x0+75,6):mouse(x,y0+15,1);time.sleep(.009)
    mouse(x0+71,y0+15)
    for b in (8,16):
        mouse(x0+5,y0+15,b,1);time.sleep(.09);mouse(x0+5,y0+15,0,0)
    time.sleep(.2);events=query('events')
    buttons=[v[3] for v in events if v[0]==1]
    log('left/middle/right',all(b in buttons for b in (1,2,3)),buttons)
    log('drag',sum(v[0]==3 for v in events)>=3, sum(v[0]==3 for v in events))
    log('wheel',sum(v[0]==4 for v in events)>=2, sum(v[0]==4 for v in events))
    query('focus');query('plain');query('clear')
    for ch in 'docker':key(ord(ch))
    time.sleep(.15)
    value=query('text');log('keys',value=='docker',repr(value))
    query('clear')
    word='中文输入，测试！CǐD 你好吗？'
    token=focus()
    ime('f'*32+'\n拒绝错误的焦点',409)
    ime(token+'\ninvalid\ncommand',400)
    commit(token,word)
    waitfor(lambda:query('text')==word,2)
    value=query('text');log('IME composition commit',value==word,repr(value))
    query('clear')
    word='原因很明显进不去确定丢字的中文输入。'
    for ch in word:commit(token,ch);time.sleep(.025)
    waitfor(lambda:query('text')==word,3)
    value=query('text');log('consecutive IME',value==word,repr(value))
    query('clear');query('focus');time.sleep(.2)
    engine=query('ime');time.sleep(.4)
    for ch in 'nihao ':key(ord(ch))
    time.sleep(.4)
    value=query('text');log('fcitx5 pinyin',value=='你好',[engine,repr(value)])
    query('plain');query('clear')
    sample='Windows → Linux，文本 CǐD\n第二行 + 123'
    post('cw,'+base64.b64encode(sample.encode()).decode())
    log('manual clipboard in',waitfor(lambda:query('getclip')==sample),len(sample))
    messages.clear()
    query('newclip');time.sleep(.25);post('cr')
    expected=base64.b64encode('Linux 回传中文，v2!'.encode()).decode()
    log('manual clipboard out',waitfor(lambda:any(expected in m for m in messages)),'UTF-8 exchange')
    print('Session received',len(frames),'unique frame IDs',flush=True)
    if not ok:raise SystemExit(1)
def check_terminal():
    # Directly execute an input reader. No interactive shell or command eval.
    opts=sum((['-e',v] for v in env),[])
    def x(*args):
        return docker("exec",*opts,box,*args)
    sample='命令行测试，输入不执行 CǐD 123'
    target=x("mktemp","-d","/tmp/cid-term-XXXXXXXX")
    assert re.fullmatch(r"/tmp/cid-term-[A-Za-z0-9]+",target)
    script="from pathlib import Path; target=Path(" + repr(target) + "); (target/'ready').touch(); (target/'out').write_text(input(), encoding='utf-8')"
    query('focus');query('plain');time.sleep(.25)
    old=focus()
    docker('exec','-d',*opts,box,'xfce4-terminal','--disable-server','--title=CID-Terminal-Fixture',
           '--execute','python3','-c',script)
    assert waitfor(lambda:x("sh","-c",'test ! -e "$1/ready" || echo ready','sh',target)=='ready',6)
    win=next(line.split()[0] for line in x("wmctrl","-l").splitlines() if 'CID-Terminal-Fixture' in line)
    x('wmctrl','-ia',win);time.sleep(.4)
    token=focus()
    assert token!=old
    ime(old+'\n错误的输入框',409)
    commit(token,sample)
    key(65293)
    assert waitfor(lambda:x("sh","-c",'test ! -f "$1/out" || cat "$1/out"','sh',target)==sample,5)
    print('PASS Xfce Terminal, stale GTK focus rejected, commit + Enter',len(sample),flush=True)

def check_chrome():
    # Clean temporary profile, only an empty, local text fixture. No cookies.
    html='<html><meta charset="UTF-8"><title>CID-Text-Fixture</title><body><textarea spellcheck="false" autofocus style="font-size:21px;width:99%;height:85%"></textarea></body></html>'
    script="import pathlib;pathlib.Path('/tmp/cid-sample.html').write_text("+repr(html)+")"
    docker("exec",box,"python3","-c",script)
    profile="/tmp/cid-chrome-"+uuid.uuid4().hex
    dock=['exec','-d']+sum((['-e',v] for v in env),[])+[box,'/usr/bin/google-chrome-stable','--no-first-run','--no-default-browser-check','--disable-background-networking','--password-store=basic','--user-data-dir='+profile,'--app=file:///tmp/cid-sample.html']
    docker(*dock)
    def x(*args):
        return docker('exec',*sum((['-e',v] for v in env),[]),box,*args)
    windows=[]
    for _ in range(14):
        windows=[line.split()[0] for line in x("wmctrl","-l").splitlines() if "CID-Text-Fixture" in line]
        if windows:break
        time.sleep(.4)
    assert len(windows)==1,"Chrome fixture not ready"
    win=windows[0]
    try:
        x('wmctrl','-ia',win);time.sleep(.65)
        query('plain')
        def ctrl(ch):
            post('kd,65507');time.sleep(.04);key(ord(ch));post('ku,65507');time.sleep(.12)
        def verify(msg,sample):
            time.sleep(.7)
            ctrl('a');ctrl('c');time.sleep(.25)
            value=query("getclip")
            print(msg,'PASS' if value==sample else 'FAIL',len(value),'/',len(sample),'codepoints',flush=True)
            if value!=sample:print('Expected and actual synthetic text',repr(sample),repr(value[:len(sample)+3]),flush=True)
            ctrl('a');key(65288)
            time.sleep(.2)
            return value==sample
        for ch in 'cid':key(ord(ch))
        assert verify('Chrome physical keys','cid')
        sample="原因很明显，进不去，确定不会丢字。CǐD 中文输入！"
        token=focus()
        commit(token,sample)
        ok=verify('Chrome native composition',sample)
        for ch in sample:commit(token,ch);time.sleep(.025)
        ok=verify('Chrome consecutive individual commits',sample) and ok
        # Only the synthetic Chrome in the isolated container can be paused.
        sample=('春天的微风带来了花香，大家在图书馆讨论关于开发工具的新想法。'
                '用中文书写一篇短文，看看在窗口繁忙的时候是否可以连续提交。'
                '明天继续学习系统设计并完善测试，希望长句标点数字一起显示。')[:84]
        assert len(sample)==84
        pid=int(x('xdotool','getwindowpid',win))
        assert profile in x('ps','-p',str(pid),'-o','args=')
        pause="""import time,sys,os,signal
pid=int(sys.argv[1])
try:
    for _ in range(21):
        os.kill(pid,signal.SIGSTOP);time.sleep(.04)
        os.kill(pid,signal.SIGCONT);time.sleep(.06)
finally:os.kill(pid,signal.SIGCONT)
"""
        query('newclip')
        before=query('getclip')
        commit(token,sample)
        time.sleep(.25)
        assert before==query('getclip'),'IME overwrote clipboard'
        ok=verify('Chrome single bulk commit',sample) and ok
        n=int(os.getenv("CID_IME_ROUNDS","9"))
        assert 1<=n<=20
        for i in range(n+2):
            if 0<i<=n:
                docker('exec','-d',box,'python3','-c',pause,str(pid))
                time.sleep(.15)
            start=time.monotonic()
            t=focus()
            for ch in sample:commit(t,ch);time.sleep(.018)
            time.sleep(max(0,2.3-(time.monotonic()-start)))
            ok=verify('Chrome '+('idle' if not i else 'recovery' if i>n else 'busy '+str(i)),sample) and ok
        print("Local IME HTTP acknowledgments (ms, not input-to-photon):",len(latencies),
              "p50",round(statistics.median(latencies),2),"p95",round(statistics.quantiles(latencies,n=20)[18],2))
        query('ime');time.sleep(.25)
        for ch in 'nihao ':key(ord(ch))
        time.sleep(.4);query('plain')
        ok=verify('Chrome fcitx5 Pinyin','你好') and ok
        assert ok,'Unexpected Chrome text'
    finally:
        x('wmctrl','-ic',win)

status,cookie,body=a.call('/cid/auth',{'password':a.read('desktop-password'),'replace':'yes'})
assert status==200
cookie=cookie.split(';')[0];proof=json.loads(body)['bind']
status,sock=a.ws(cookie,proof)
assert status==101
sock.settimeout(30)
p=None
try:
    setup()
    p=sp.Popen(gtk,stdin=sp.PIPE,stdout=sp.PIPE,text=True,encoding='utf-8')
    assert json.loads(p.stdout.readline())=='ready'
    time.sleep(.8)
    if not os.getenv("CID_CHROME_ONLY"):
        check()
        check_terminal()
    check_chrome()
finally:
    if p is not None:
        try:
            p.stdin.write('end\n');p.stdin.flush();p.wait(5)
        except Exception:p.kill()
    a.call('/cid/logout',{},cookie,proof)
    sock.close()
