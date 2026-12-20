"""Smoke test for a disposable UID 1000 container. No account or data volumes."""
import concurrent.futures as cf, http.server, json, os, pathlib, shutil
import socket, ssl, subprocess as sp, sys, tempfile, threading, time, urllib.request
from pathlib import Path

assert os.environ.get("CID_SYNTHETIC")=="1" and os.getuid()==1000
assert not Path("/run/secrets/desktop_password").exists()
assert not Path("/run/secrets/worker_key").exists()
assert not Path("/run/secrets/node_config").exists()
assert not Path("/var/run/docker.sock").exists()
assert not os.access("/etc",os.W_OK) and not os.access("/usr/local/bin",os.W_OK)
assert shutil.which("sudo") and shutil.which("ping")
assert sp.run(["sudo","-n","true"],capture_output=True).returncode!=0  # strict profile
assert not any(k.lower().endswith("_proxy") for k in os.environ)
assert not any(line.split()[4] in ("/home/cid","/workspace") for line in open("/proc/self/mountinfo"))
st=dict(s.split(":",1) for s in open("/proc/self/status") if ":" in s)
assert int(st["CapEff"],16)==0 and int(st['NoNewPrivs'])==1
print("PASS UID, NNP, capabilities, system write and mount boundaries",flush=True)
def cmd(*args, stdin=None, timeout=35, **kw):
    p=sp.run(args,input=stdin,timeout=timeout,text=True,capture_output=True,**kw)
    if p.returncode:
        # Do not log network identifiers, shell environment or credentials.
        detail=next((s for s in ("certificate","timed out","resolve","permission denied","HTTP/2","404","403","reset","not found") if s.lower() in (p.stderr+p.stdout).lower()),"")
        raise RuntimeError(str(args[0])+" "+str(p.returncode)+" "+detail)
    return p.stdout.strip()
def network(item):
    label,url=item
    start=time.monotonic()
    try:
        result=cmd("curl","--noproxy","*","--proto","=https","--connect-timeout","6","--max-time","16","-sS",
                   "-o","/dev/null","-w","%{http_code} %{ssl_verify_result} %{http_version}",url)
        code,cert,proto=result.split()
        return label, int(code), cert=="0", proto, round((time.monotonic()-start)*1000)
    except Exception as e:return label,0,False,type(e).__name__,0

class Local(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200);self.end_headers();self.wfile.write(b"cid-ok")
    def log_message(self,*args): pass

with tempfile.TemporaryDirectory(dir="/workspace",prefix="cid-check-") as tmp:
    os.chdir(tmp)
    Path("中文.txt").write_text("开始\n",encoding="utf8")
    cmd("bash","-ec","printf '完成\\n' >> 中文.txt; rg -q 完成 中文.txt; git init -q; git add 中文.txt; git diff --cached --check")
    assert Path("中文.txt").read_text()=="开始\n完成\n"
    assert cmd("bash","-c","test -w ~ && touch ~/.cid-test && rm ~/.cid-test; echo ok")=="ok"
    print("PASS bash + UTF-8 edit + Git staging + home",flush=True)
    with http.server.HTTPServer(("127.0.0.1",0),Local) as httpd:
        t=threading.Thread(target=httpd.handle_request,daemon=True);t.start()
        assert cmd("curl","--noproxy","*","-fsS","http://localhost:%d/"%httpd.server_port)=="cid-ok"
        t.join(3)
    print("PASS local development HTTP server",flush=True)
    print("PASS",cmd("claude","--version"),"Chrome",cmd("google-chrome-stable","--version"),flush=True)
    auth=sp.run(["claude","auth","status","--json"],timeout=20,capture_output=True,text=True)
    assert json.loads(auth.stdout)["loggedIn"]==False
    print("PASS Claude CLI authentication status confirms empty lab profile (expected)",flush=True)
    Path("hello.cpp").write_text('#include<iostream>\nint main(){std::cout << "42";}')
    cmd("make","hello")
    assert cmd("./hello")=="42"
    print("PASS make + C++ build + execute",flush=True)
    assert cmd("node","-p","6*7")=="42"
    prefix=cmd("npm","config","get","prefix")
    assert prefix=="/home/cid/.local",prefix
    print("PASS",cmd("node","--version"),"npm",cmd("npm","--version"),"user prefix",flush=True)
    cmd("python3","-m","venv",".venv")
    print("PASS Python virtual environment",flush=True)
    targets={"control":"https://example.org/","claude-web":"https://claude.ai/","claude-login":"https://claude.ai/login",
        "auth":"https://platform.claude.com/","models-anonymous":"https://api.anthropic.com/v1/models",
        "downloads":"https://downloads.claude.ai/claude-code-releases/stable",
        "github":"https://github.com/","pypi":"https://pypi.org/simple/packaging/","npm":"https://registry.npmjs.org/is-number/latest"}
    with cf.ThreadPoolExecutor(max_workers=4) as p:
        results=list(p.map(network,targets.items()))
    for label,code,cert,proto,elapsed in results:
        print("HTTPS",label,code,"verified",cert,"HTTP",proto,elapsed,"ms",flush=True)
    def python_pkg():
        Path("requirements.txt").write_text("packaging==25.0 --hash=sha256:29572ef2b1f17581046b3a2227d5c611fb25ec70ca1ba8554b24b0e69331a484\n")
        cmd(".venv/bin/pip","install","--disable-pip-version-check","--timeout","10","--retries","1","--only-binary=:all:","--require-hashes","-r","requirements.txt",timeout=40)
        assert cmd(".venv/bin/python","-c","import packaging;print(packaging.__version__)")=="25.0"
    def node_pkg():
        cmd("npm","install","--no-audit","--no-fund","--ignore-scripts","--fetch-retries=1","--fetch-timeout=12000","is-number@7.0.0",timeout=45)
        assert Path("node_modules/is-number/package.json").is_file()
    def git_fetch():
        assert cmd("git","ls-remote","https://github.com/selkies-project/selkies.git","HEAD").endswith("HEAD")
    failures=[]
    for fn in (python_pkg,node_pkg,git_fetch):
        try:fn();print("PASS",fn.__name__,flush=True)
        except Exception as e:print("FAIL",fn.__name__,str(e)[:110],flush=True);failures.append(fn.__name__)
    failures+=[name for name,code,cert,_,_ in results if not cert or code<200]
    assert not failures,failures
print("PASS workbench, TLS and developer dependencies")
