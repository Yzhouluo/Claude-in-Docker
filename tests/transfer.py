"""Exercise the same HTTP flow as the Selkies side panel.
Do not run against a real account in use. New sign-in takes over the controller.
Only reads bytes under a fresh, random, synthetic file name, never a home listing.
"""
import secrets, urllib.parse as u, http.client, hashlib, json, sys, re, time
import access as a

def request(method, path, data=None, more=None, proof=True, origin=True, limit=128<<20):
    headers={"Host":a.authority,"Cookie":cookie,"Connection":"close"}
    if proof:headers["X-Cid-Bind"]=bind
    if origin:headers["Origin"]=a.origin
    if data is not None:headers["Content-Length"]=str(len(data))
    if more:headers.update(more)
    with a.connect() as sock:
        sock.settimeout(90)
        sock.sendall((f"{method} {path} HTTP/1.1\r\n"+"".join(k+": "+v+"\r\n" for k,v in headers.items())+"\r\n").encode("ascii"))
        if data:sock.sendall(data)
        res=http.client.HTTPResponse(sock)
        res.begin()
        body=res.read(limit+1)
        assert len(body)<=limit
        return res.status,body,res.headers

def download(path):
    code,key,_=request('POST','/cid/download?to='+u.quote(path,safe=''),b'')
    assert code==200 and re.fullmatch(rb'[A-Za-z0-9_-]{43}',key),code
    url=path+('&' if '?' in path else '?')+'cid_dl='+key.decode('ascii')
    result=request('GET',url,proof=False,origin=False)
    assert request('GET',url,proof=False,origin=False)[0]==403
    return result

def upload(rel,data,extra=None):
    h={'Content-Type':'application/octet-stream','X-Upload-Path':u.quote(rel,safe='')}
    h.update(extra or {})
    return request('POST','/api/upload',data,h)

expected=None
def test():
    global expected
    path=u.quote(filename)
    assert request('POST','/api/upload',b'',proof=False)[0]==403
    assert upload('../invalid.txt',b'')[0]==400
    print('Missing proof and invalid path refused',flush=True)
    n=0
    size=(65 if a.mode=='lab' else 2)*(1<<20)+17
    tid=secrets.token_hex(16)
    sha=hashlib.sha256()
    while n<size:
        block=secrets.token_bytes(min(size-n,64<<20))
        sha.update(block)
        chunk={}
        if size>64<<20:
            chunk={'X-Upload-Offset':str(n),'X-Upload-Total':str(size),'X-Upload-Id':tid}
            if n+len(block)==size:chunk['X-Upload-Final']='1'
        status,_,_=upload(filename,block,chunk)
        assert 200<=status<300,('upload',status,n)
        n+=len(block)
        print('Uploaded',n,'of',size,'bytes',flush=True)
    expected=sha.hexdigest()
    assert request('GET','/api/files/'+path,proof=False,origin=False)[0]==403
    status,body,h=download('/api/files/'+path)
    assert status==200 and len(body)==size and hashlib.sha256(body).digest()==sha.digest(),('download',status,len(body))
    assert h['Content-Type']=='application/octet-stream' and h['Content-Disposition'].startswith('attachment')
    print(a.mode,'Chinese filename, digest match, attachment, one-time token, replay denial OK')
    if a.mode=='lab':
        status,body,h=request('GET','/api/file-manager/browse?path=')
        assert status==200 and filename in body.decode('utf8'),('browse',status)
        print('Folder listing OK')
        folder='sub'+secrets.token_hex(5)
        assert 200<=upload(folder+'/文本.txt',b'file transfer')[0]<300
        from zipfile import ZipFile
        from io import BytesIO
        status,body,h=download('/api/file-manager/zip?path='+folder)
        assert status==200
        z=ZipFile(BytesIO(body))
        assert len(z.namelist())==1 and z.read(z.namelist()[0])==b'file transfer'
        print('Folder archive and Unicode file OK')
        # Negative fixture, generated in the isolated lab only.
        assert download('/api/files/outside-link')[0] in (400,403,404)
        print('Symlink outside the exchange directory denied')

if __name__=="__main__":
    filename='cid-check-'+secrets.token_hex(10)+' 中文.bin'
    fields={"password":a.read("remote-password" if a.remote else "desktop-password"),"replace":"yes" if a.mode=="lab" else "no"}
    if a.remote:fields['otp']=a.otp()
    code,header,body=a.call("/cid/auth",fields)
    assert code==200,("auth",code)
    cookie=header.split(';')[0]
    bind=json.loads(body)['bind']
    try:
        test()
    finally:
        assert a.call("/cid/logout",{},cookie,bind)[0]==204
        if a.mode!='lab':
            # Only remove our regular test file if its basename and digest match.
            import subprocess
            cleanup='import pathlib,sys,re,hashlib; p=pathlib.Path("/workspace/Transfer")/sys.argv[1]; assert re.fullmatch(r"cid-check-[a-f0-9]{20} 中文[.]bin",p.name) and p.parent.resolve()==p.parent and not p.is_symlink() and p.is_file() and p.stat().st_size==2097169 and hashlib.sha256(p.read_bytes()).hexdigest()==sys.argv[2];p.unlink()'
            if expected:
                subprocess.run(['docker','exec','claude-in-docker-desktop-1','python3','-c',cleanup,filename,expected],check=True)
