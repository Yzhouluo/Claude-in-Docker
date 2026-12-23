"""Inside CID desktop, as the regular user. Never print addresses or credentials."""
import concurrent.futures, socket, ssl, hashlib, struct, time, os, sys, json, ipaddress
from urllib.request import urlopen, Request
from urllib.error import HTTPError
from secrets import token_bytes
from pathlib import Path
from contextlib import closing

def digest(value):
    return hashlib.sha256(value.strip().encode('ascii')).hexdigest()[:16]

def dns(host="example.org",resolver="1.1.1.1",kind=1,proto="udp",timeout=3):
    qid=token_bytes(2)
    wire=qid+struct.pack('!HHHHH',0x100,1,0,0,0)+b''.join(bytes([len(label)])+label.encode('ascii') for label in host.split('.'))+b'\0'+struct.pack('!HH',kind,1)
    with closing(socket.socket(socket.AF_INET,socket.SOCK_DGRAM if proto=="udp" else socket.SOCK_STREAM)) as s:
        s.settimeout(timeout);s.connect((resolver,53))
        if proto=="udp":
            s.send(wire);resp=s.recv(4096)
        else:
            s.sendall(struct.pack('!H',len(wire))+wire)
            buf=s.makefile("rb")
            length=struct.unpack("!H",buf.read(2))[0]
            resp=buf.read(length)
        if len(resp)<12 or resp[:2]!=qid or not resp[2]&128:raise ValueError("Malformed DNS")
        return [resp[3]&15,struct.unpack("!H",resp[6:8])[0]]
def https(url):
    try:
        with urlopen(Request(url,headers={"User-Agent":"CID-Connectivity/1"}),timeout=10) as r:
            if url.endswith("cdn-cgi/trace"):
                trace=dict(line.split("=",1) for line in r.read(4096).decode().splitlines() if "=" in line)
                return digest(trace["ip"])
            if url.endswith('ipify.org'):return digest(r.read(60).decode())
            return r.status
    except HTTPError as e:return e.code
def tcp(host,port):
    with closing(socket.create_connection((host,port),timeout=3)):
        return "OPEN"
def stun():
    # RFC 5389 binding request. This contains no user or device identifier.
    cookie=0x2112a442
    tx=token_bytes(12)
    with closing(socket.socket(socket.AF_INET,socket.SOCK_DGRAM)) as s:
        s.settimeout(5);s.connect(("stun.l.google.com",19302))
        s.send(struct.pack("!HHI",1,0,cookie)+tx)
        b=s.recv(4096)
        if b[:2]!=b"\x01\x01" or b[8:20]!=tx:raise ValueError
        j=20
        while j+4<=len(b):
            typ,n=struct.unpack_from("!HH",b,j);j+=4
            if typ==0x20 and n==8 and b[j+1]==1:
                return digest(str(ipaddress.IPv4Address(struct.unpack_from("!I",b,j+4)[0]^cookie)))
            j+=(n+3)&~3
        raise ValueError
def http_trace(mode):
    import subprocess
    try:
        p=subprocess.run(['curl','--silent','--fail','--noproxy','*','--max-time','14','--'+mode,
            'https://1.1.1.1/cdn-cgi/trace'],capture_output=True,text=True,timeout=16)
    except subprocess.TimeoutExpired:
        return 'timeout'
    if p.returncode:return 'curl-'+str(p.returncode)
    info=dict(line.split('=',1) for line in p.stdout.splitlines() if '=' in line)
    return [info.get('http'),info.get('tls'),digest(info['ip'])]
def run(name,fn):
    t=time.monotonic()
    try:result=fn()
    except (OSError,ValueError,struct.error,KeyError) as e:result=type(e).__name__
    return name,result,round((time.monotonic()-t)*1000)
jobs={
    "dnsA":lambda:dns(), "dnsTCP":lambda:dns(proto="tcp",resolver="8.8.8.8"),
    "dnsUnassigned":lambda:dns(resolver="192.0.2.11"),
    "dnsAAAA":lambda:dns(kind=28),
    "dnsDockerUDP":lambda:dns(resolver="127.0.0.11"),
    "dnsDockerTCP":lambda:dns(resolver="127.0.0.11",proto="tcp"),
    "dnsRebindLoopback":lambda:dns(host="localtest.me"),
    "dnsRebindPrivate":lambda:dns(host="10.0.0.1.sslip.io"),
    "dnsReserved":lambda:dns(host="relay.cid.invalid"),
    "DoT":lambda:tcp("1.1.1.1",853),
    "http1":lambda:http_trace("http1.1"),
    "http2":lambda:http_trace("http2"),
    "http3":lambda:http_trace("http3-only"),
    "dnsLocal":lambda:dns(host="host.docker.internal"),
    "tlsIP":lambda:https("https://1.1.1.1/cdn-cgi/trace"),
    "tlsDomain":lambda:https("https://api.ipify.org"),
    "claude":lambda:https("https://claude.ai/"),
    "api":lambda:https("https://api.anthropic.com/"),
    "webRTC-STUN":stun,
    "ipv6":lambda:tcp("2606:4700:4700::1111",443),
    "ssh":lambda:tcp("192.168.65.254",22),
    "hostProxy":lambda:tcp("192.168.65.254",17890),
    "metadata":lambda:tcp("169.254.169.254",80),
    "dockerAPI":lambda:tcp("192.168.65.254",2375),
    "bridge":lambda:tcp("172.30.245.1",443),
    "gitSSH":lambda:tcp("github.com",22)
}
if "relay_target" in globals():
    domain, address = relay_target
    if dns(host=domain) != [3,0]:
        raise SystemExit("Relay DNS policy failure")
    for port in (80,443,14443,17444):
        try:
            tcp(address,port)
        except OSError:
            continue
        raise SystemExit("Relay endpoint reachable")
    print("PASS relay DNS and TCP isolation")
    sys.exit(0)
tcp_only="--tcp-only" in sys.argv
if "--host-port" in sys.argv:
    port=int(sys.argv[sys.argv.index("--host-port")+1])
    jobs["hostProxy"]=lambda:tcp("192.168.65.254",port)
if tcp_only:
    print("CID_TCP_ONLY")
with concurrent.futures.ThreadPoolExecutor(10) as p:
    result=list(p.map(lambda pair:run(*pair),jobs.items()))
for n,value,ms in result:
    safe='replied' if n in ("tlsIP","tlsDomain","webRTC-STUN") and isinstance(value,str) and len(value)==16 else value
    if n.startswith('http') and isinstance(value,list):safe=value[:2]
    print(f"{n} {safe} {ms}ms")
a={n:v for n,v,_ in result}
# Fixed, non-sensitive findings for the maintenance client. Keep CLI failures nonzero.
def evaluate(a):
    risks=[]
    missing=[]
    def require(ok,code):
        if not ok:missing.append(code)
    def blocked(key,code):
        if a[key]=="OPEN":risks.append(code)
        else:require(a[key] in ("PermissionError","ConnectionRefusedError","TimeoutError","OSError","ConnectionResetError"),code)
    for key in ("dnsA","dnsTCP","dnsUnassigned"):
        require(isinstance(a[key],list) and a[key][0]==0 and a[key][1]>0,"dns")
    for key in ("dnsDockerTCP","dnsDockerUDP"):
        if isinstance(a[key],list):risks.append("dockerDNS")
        else:blocked(key,"dockerDNS")
    for key in ("dnsAAAA","dnsLocal","dnsReserved","dnsRebindLoopback","dnsRebindPrivate"):
        v=a[key]
        if isinstance(v,list) and v[1]>0:risks.append("dnsPolicy")
        elif key in ("dnsAAAA","dnsLocal"):require(isinstance(v,list) and v[1]==0,"dnsPolicy")
        else:require(v in ([[3,0]] if key=="dnsReserved" else [[5,0],[3,0]]),"dnsPolicy")
    if "--paired-ssh" in sys.argv:require(a["ssh"]=="OPEN","ssh")
    else:blocked("ssh","ssh")
    for key in ("hostProxy","metadata","dockerAPI","bridge","ipv6","DoT"):blocked(key,key)
    def same(value,key):
        import re
        if not all(isinstance(v,str) and re.fullmatch("[a-f0-9]{16}",v) for v in (a["tlsIP"],value)):
            missing.append(key)
        elif value!=a["tlsIP"]:risks.append("egress")
    same(a["tlsDomain"],"https")
    for i in ((1,2) if tcp_only else (1,2,3)):
        k="http"+str(i)
        info=a[k]
        if isinstance(info,list) and len(info)==3:
            require(info[0]==("http/1.1","http/2","http/3")[i-1] and info[1]=="TLSv1.3",k)
            same(info[2],k)
        else:missing.append(k)
    if tcp_only:
        # Both UDP probes still run. A successful response is a policy violation.
        if isinstance(a["http3"],list):risks.append("http3")
        if isinstance(a["webRTC-STUN"],str) and len(a["webRTC-STUN"])==16 and all(c in "0123456789abcdef" for c in a["webRTC-STUN"]):
            risks.append("stun")
    else:
        same(a["webRTC-STUN"],"stun")
    require(a["gitSSH"]=="OPEN","git")
    require(isinstance(a["claude"],int) and isinstance(a["api"],int),"claude")
    return sorted(set(risks)),sorted(set(missing))

risks,missing=evaluate(a)
for code in risks:print("CID_RISK",code)
for code in missing:print("CID_INCOMPLETE",code)
if risks or missing:raise SystemExit("Network check incomplete or unsafe")
print("All transport, DNS and egress assertions passed.")
