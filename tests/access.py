"""End-to-end authorization check for this instance, without reading desktop data.
Live tests refuse to take over an existing user session.
"""
from pathlib import Path
import base64, datetime, email.utils, hashlib, hmac, http.client, os, secrets, socket, ssl, struct, sys, time
import json, urllib.parse

base=Path(__file__).resolve().parents[1]/"local"/"secrets"
def read(name):
    return (base/name).read_text(encoding="ascii").strip()
mode=sys.argv[1] if len(sys.argv)>1 else "local"
assert mode in ("lab","local","preview","public","relay-lab")
lab_settings=None
if mode in ("lab","relay-lab"):
    base=base.parent/"qa"
remote=mode in ("public","preview","relay-lab")
if mode=="relay-lab":
    lab_settings=json.load(sys.stdin)
    assert 1024<int(lab_settings["port"])<=65535
    host="127.0.0.1"
    authority=f'{host}:{lab_settings["port"]}'
    target=(host,lab_settings["port"])
else:
    host="127.0.0.1"
    if remote:
        import re
        configured=(base.parents[1]/".env").read_text(encoding="utf-8")
        hosts=re.findall(r"^CID_RELAY_HOST=([a-z0-9.-]+)$",configured,re.M)
        if len(hosts)!=1 or not re.fullmatch(r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}",hosts[0]):
            raise SystemExit("Configure the relay before testing it")
        host=hosts[0]
    port=13300
    if mode=="local":
        import re
        cfg=(base.parent.parent/".env").read_text(encoding="utf-8-sig")
        lines=[s for s in cfg.splitlines() if re.match(r"(?i)^\s*(export\s+)?CID_LOCAL_PORT\b",s)]
        if lines:
            if len(lines)!=1 or not re.fullmatch(r"CID_LOCAL_PORT=(13300|[23][0-9]{4}|4[0-8][0-9]{3})",lines[0]):
                raise SystemExit("Invalid local port")
            port=int(lines[0].split("=")[1])
    authority=host+(":14443" if remote else ":13301" if mode=="lab" else f":{port}")
    target={"lab":("127.0.0.1",13301),"local":("127.0.0.1",port),"preview":("127.0.0.1",13443),"public":(host,14443)}[mode]
origin=("https://" if remote else "http://")+authority
def connect():
    s=socket.create_connection(target,timeout=12)
    if remote:
        ctx=ssl.create_default_context(cadata=lab_settings["cert"]) if lab_settings else ssl.create_default_context()
        s=ctx.wrap_socket(s,server_hostname=host)
    return s

def call(path,post=None,cookie=None,proof=None,source=origin,spoof=False,clip=False):
    h={"Host":authority,"Origin":source,"Connection":"close"}
    if cookie:h["Cookie"]=cookie
    if proof:h["X-Cid-Bind"]=proof
    if spoof:h.update({"Authorization":"Bearer example","X-Forwarded-User":"cid","X-Forwarded-For":"127.0.0.1"})
    payload=b""
    if post is not None:
        payload=json.dumps(post).encode() if clip else urllib.parse.urlencode(post).encode()
        h["Content-Type"]="application/vnd.cid.clip+json" if clip else "application/x-www-form-urlencoded"
        h["Content-Length"]=str(len(payload))
    with connect() as s:
        prefix=("POST" if post is not None else "GET")+" "+path+" HTTP/1.1\r\n"
        s.sendall((prefix+"".join(k+": "+v+"\r\n" for k,v in h.items())+"\r\n").encode()+payload)
        r=http.client.HTTPResponse(s);r.begin()
        body=b""
        if path=="/cid/auth" or clip:
            body=r.read(1024*1024 if clip and os.environ.get("CID_CLIP_PROBE")=="synthetic-only" else 1024)
        elif path=="/cid-sidebar.js" and os.environ.get("CID_TEST_CLIP"):
            body=r.read(512*1024)
        return r.status,r.getheader("Set-Cookie",""),body

def clock():
    # Compare two independent authenticated HTTPS dates without sending credentials.
    vals=[]
    for domain,path in (("www.cloudflare.com","/cdn-cgi/trace"),("www.microsoft.com","/"),("acme-v02.api.letsencrypt.org","/directory")):
        try:
            c=http.client.HTTPSConnection(domain,timeout=8)
            c.request("HEAD",path,headers={"Cache-Control":"no-cache"})
            dt=email.utils.parsedate_to_datetime(c.getresponse().getheader("Date")).timestamp()
            c.close()
            for x,stamp in vals:
                if abs(dt-(x+time.monotonic()-stamp))<6:return dt
            vals.append((dt,time.monotonic()))
        except Exception:continue
    raise RuntimeError("No trusted date pair")
def otp():
    step=int(clock())//30
    digest=hmac.new(base64.b32decode(read("totp-secret")),struct.pack(">Q",step),hashlib.sha1).digest()
    offset=digest[-1]&15
    return "%06d"%((int.from_bytes(digest[offset:offset+4],"big") & 0x7fffffff)%1000000)
def ws(cookie="",proof="",source=origin):
    raw=connect()
    k=base64.b64encode(secrets.token_bytes(16)).decode()
    request=("GET /api/websockets HTTP/1.1\r\nHost: "+authority+"\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nOrigin: "+source+"\r\nCookie: "+cookie+"\r\nSec-WebSocket-Key: "+k+"\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: cid-v1, cid."+proof+"\r\n\r\n")
    raw.sendall(request.encode())
    data=b""
    while not data.endswith(b"\r\n\r\n") and len(data)<8192:
        ch=raw.recv(1)
        if not ch:break
        data+=ch
    if b" 101 " in data:
        expected=base64.b64encode(hashlib.sha1((k+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest())
        assert expected in data and b"sec-websocket-protocol: cid-v1" in data.lower()
    return int(data.split(b" ")[1]),raw
def expect(code,want):
    if code!=want:raise RuntimeError("expected %s, got %s"%(want,code))

if __name__=="__main__":
    for path in ("/","/assets/test.js","/cid-sidebar.js","/api/cid-desktop","/cid/frontend.js","/api/session","/api/websockets"):
        expect(call(path,spoof=True)[0],401)
    expect(call("/cid/auth",{"password":"wrong"})[0],401)
    expect(call("/cid/auth",{},source="https://example.org")[0],403)
    status,s=ws();s.close();expect(status,401)
    print(mode,"anonymous, spoofed headers, wrong password and cross-origin login denied",flush=True)
    fields={"password":lab_settings["password"] if lab_settings else read("remote-password" if remote else "desktop-password"),"replace":"yes" if mode=="lab" else "no"}
    if remote:
        expect(call("/cid/auth",fields)[0],401)
        fields["otp"]=lab_settings["otp"] if lab_settings else otp()
    status,set_cookie,body=call("/cid/auth",fields)
    if status==409:
        raise SystemExit("Another session is still active. It was not replaced.")
    expect(status,200)
    cookie=set_cookie.split(";")[0]
    assert "HttpOnly" in set_cookie and "SameSite=Strict" in set_cookie and ("Secure" in set_cookie)==remote
    proof=json.loads(body)["bind"]
    try:
        if remote:expect(call("/cid/auth",fields)[0],401)
        expect(call("/",cookie=cookie)[0],200)
        expect(call("/cid/frontend.js",cookie=cookie)[0],200)
        code,_,sidebar=call("/cid-sidebar.js",cookie=cookie)
        expect(code,200)
        if os.environ.get("CID_TEST_CLIP"):
            assert b"window.cid.clipboard=" in sidebar and b"cid-clipboard" in sidebar
            print(mode,"served clipboard client and sidebar control",flush=True)
        for b,o in ((proof,"https://example.org"),("missing",origin)):
            status,s=ws(cookie,b,o);s.close();expect(status,403)
        if os.environ.get("CID_TEST_CLIP"):
            # No clipboard read, selection change or keypress. The first part is
            # accepted only with an active session. A non-message terminates it.
            clip_path="/api/cid-desktop"
            msg=dict(op="put",id=secrets.token_hex(16),index=0,part="{",last=False)
            expect(call(clip_path,msg,clip=True)[0],401)
            expect(call(clip_path,msg,cookie,"wrong",clip=True)[0],403)
            expect(call(clip_path,msg,cookie,proof,source="https://example.org",clip=True)[0],403)
            expect(call(clip_path,msg,cookie,proof,clip=True)[0],409)
        status,stream=ws(cookie,proof);expect(status,101)
        if os.environ.get("CID_TEST_CLIP"):
            msg["part"]+=' "kind":"test-only","padding":"'+"a"*365000
            response,_,out=call(clip_path,msg,cookie,proof,clip=True)
            expect(response,200);assert json.loads(out)=={"kind":"ok"}
            msg.update(index=1,part='"}',last=True)
            response,_,out=call(clip_path,msg,cookie,proof,clip=True)
            expect(response,200);assert json.loads(out)=={"error":"invalid"}
            print(mode,"clipboard proof, active connection, 365KB relay and inert protocol refusal passed",flush=True)
        if os.environ.get("CID_CLIP_PROBE")=="synthetic-only":
            from clipboard_probe import check_gesture
            check_gesture(call,cookie,proof,"lab" if lab_settings else mode)
        expect(call("/api/cid-desktop",{"x":"invalid"},cookie,proof)[0],400)
        print("authorized, origin-bound WS upgraded; replay and wrong proof denied",flush=True)
    finally:expect(call("/cid/logout",{},cookie,proof)[0],204)
    expect(call("/",cookie=cookie)[0],401)
    stream.settimeout(5)
    remaining=1<<20
    while remaining>0:
        try:data=stream.recv(4096)
        except (ConnectionResetError,ssl.SSLEOFError):break
        if not data:break
        remaining-=len(data)
    stream.close()
    assert remaining>0
    print("logout immediately invalidated the HTTP session and disconnected the open WebSocket")
