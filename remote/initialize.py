"""Initialize a personal FRP transport and independent two-factor login.
Run on Windows inside the ACL-protected repository. Outputs never go into Git.
"""
from datetime import datetime, timedelta, timezone
import argparse, base64, hashlib, io, ipaddress, json, os, re, secrets, shutil, tarfile, tempfile
from pathlib import Path
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID, ExtendedKeyUsageOID

base=Path(__file__).resolve().parents[1]
out=base/"local"/"relay"
win=out/"windows"
vps=out/"vps"
credentials=base/"local"/"secrets"

def settings(root):
    values = {}
    for row in (root/".env").read_text(encoding="utf-8-sig").splitlines():
        if not re.match(r"\s*(?:export\s+)?CID_RELAY_(HOST|ADDRESS)\b",row,re.I):
            continue
        m = re.fullmatch(r"CID_RELAY_(HOST|ADDRESS)=([a-z0-9.-]*)",row)
        if not m or m[1] in values:
            raise ValueError("Invalid or duplicate .env relay key")
        values[m[1]]=m[2]
    for key,value in values.items():
        if os.getenv("CID_RELAY_"+key,value)!=value:
            raise ValueError("Relay environment override conflicts with .env")
    domain=values.get("HOST","")
    if (len(domain)>253 or not re.fullmatch(r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}",domain)
            or re.search(r"(^|\.)(localhost|local|internal|invalid|test|onion|example|example\.(com|net|org))$",domain)):
        raise ValueError("Set a valid public CID_RELAY_HOST in .env")
    try:
        addr=ipaddress.IPv4Address(values.get("ADDRESS",""))
    except ValueError:
        raise ValueError("Set CID_RELAY_ADDRESS in .env") from None
    if (not addr.is_global or addr.is_multicast or addr.is_reserved
            or str(addr).startswith(("192.0.0.","192.88.99."))):
        raise ValueError("Public IPv4 required")
    return domain,str(addr)

def verify_node(domain,addr):
    ip, port = (credentials/"node.pin").read_text(encoding="ascii").splitlines()[:2]
    if ip == addr and int(port) in (80, 443, 14443, 17444):
        raise ValueError("Node port conflicts with relay")
    config=json.loads((credentials/"node.json").read_text(encoding="utf-8-sig"))
    if not (any(r.get("action")=="predefined" and r.get("rcode")=="NXDOMAIN" and
                domain in r.get("domain_suffix",[]) for r in config["dns"]["rules"])
            and any(r.get("action")=="reject" and domain in r.get("domain",[])
                    for r in config["route"]["rules"])):
        raise ValueError("Update the node configuration for the chosen relay before provisioning")

now=datetime.now(timezone.utc)
def write(path, s):
    if path.exists():raise FileExistsError(path)
    path.write_bytes(s if isinstance(s,bytes) else (s+"\n").encode("ascii"))
def identity(label, authority=None, role=None):
    key=ec.generate_private_key(ec.SECP256R1())
    subject=x509.Name([x509.NameAttribute(NameOID.COMMON_NAME,label)])
    builder=(x509.CertificateBuilder().subject_name(subject)
             .issuer_name(subject if not authority else authority[0].subject)
             .public_key(key.public_key()).serial_number(x509.random_serial_number())
             .not_valid_before(now-timedelta(days=2)).not_valid_after(now+timedelta(days=730))
             .add_extension(x509.BasicConstraints(ca=not authority,path_length=None if authority else 0),critical=True)
             .add_extension(x509.KeyUsage(True,False,False,False,False,not authority,not authority,False,False),critical=True))
    if role:
        builder=builder.add_extension(x509.ExtendedKeyUsage([role]),critical=False)
        builder=builder.add_extension(x509.SubjectAlternativeName([x509.DNSName(label)]),critical=False)
    return builder.sign(authority[1] if authority else key,hashes.SHA256()),key

def provision(domain,addr):
    if not (credentials/"relay-backend").exists():raise FileNotFoundError("Initialize Claude-in-Docker first")
    if any((credentials/name).exists() for name in ("remote-password","totp-secret","recovery-codes")):
        raise FileExistsError("An enrollment already exists")
    for folder in (vps,win):
        folder.mkdir(parents=True,exist_ok=True)
        if any(not (folder==win and p.name in ("frpc.exe","cid-relay.exe") and p.is_file()) for p in folder.iterdir()):
            raise FileExistsError("Existing relay configuration")
    # The CA signing keys live in memory only. A rotation provisions both ends.
    for path,other,name,role in ((vps,win,"tunnel.cid.invalid",ExtendedKeyUsageOID.SERVER_AUTH),(win,vps,"client.cid.invalid",ExtendedKeyUsageOID.CLIENT_AUTH)):
        ca=identity("CID private CA for "+name)
        cert,key=identity(name,ca,role)
        write(path/"tunnel.pem",cert.public_bytes(serialization.Encoding.PEM))
        write(path/"tunnel.key",key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()))
        write(other/"peer-ca.pem",ca[0].public_bytes(serialization.Encoding.PEM))
    write(win/"relay.host",domain)
    token=secrets.token_hex(40)
    write(vps/"frps.toml",f'''bindAddr = "0.0.0.0"
bindPort = 17444
proxyBindAddr = "127.0.0.1"
allowPorts = [{{single=17443}}, {{single=17480}}]
maxPortsPerClient = 2
auth.method = "token"
auth.token = "{token}"
auth.additionalScopes = ["HeartBeats","NewWorkConns"]
transport.tls.force = true
transport.tls.certFile = "/etc/cid-relay/tunnel.pem"
transport.tls.keyFile = "/etc/cid-relay/tunnel.key"
transport.tls.trustedCaFile = "/etc/cid-relay/peer-ca.pem"
log.level = "warn"''')
    write(win/"frpc.toml",f'''serverAddr = "{addr}"
serverPort = 17444
loginFailExit = false
auth.method = "token"
auth.token = "{token}"
auth.additionalScopes = ["HeartBeats","NewWorkConns"]
transport.tls.enable = true
transport.tls.serverName = "tunnel.cid.invalid"
transport.tls.certFile = "tunnel.pem"
transport.tls.keyFile = "tunnel.key"
transport.tls.trustedCaFile = "peer-ca.pem"
log.level = "warn"
[[proxies]]
name = "cid-tls"
type = "tcp"
localIP = "127.0.0.1"
localPort = 13443
remotePort = 17443
[[proxies]]
name = "cid-http01"
type = "tcp"
localIP = "127.0.0.1"
localPort = 13480
remotePort = 17480''')
    secret=base64.b32encode(secrets.token_bytes(20)).decode()
    password=secrets.token_urlsafe(24)
    recovery=[secrets.token_hex(10) for _ in range(10)]
    write(credentials/"remote-password",password)
    write(credentials/"totp-secret",secret)
    write(credentials/"recovery-codes","\n".join(recovery))
    write(win/"totp-secret",secret)
    write(win/"password.sha256",hashlib.sha256(password.encode()).hexdigest())
    write(win/"recovery.sha256","\n".join(hashlib.sha256(s.encode()).hexdigest() for s in recovery))
    shutil.copy(credentials/"relay-backend",win/"relay-backend")
    print("Generated separate client, server, and MFA credentials.")
TEMPLATES=("stage.sh","install.sh","challenge.sh","publish.sh","cid.caddy",
           "cid-https.socket","cid-https.service","cid-frp.service",
           "cid-control-port.service","cid-web-port.service")
SERVER_FILES=("frps.toml","tunnel.pem","tunnel.key","peer-ca.pem")

def render(domain,addr,table,ports,service):
    if not all(re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_]{0,47}",x) for x in (table,ports)):
        raise ValueError("Invalid nft table or set identifier")
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,47}\.service",service):
        raise ValueError("Invalid firewall service name")
    values={"@@CID_HOST@@":domain, "@@CID_IPV4@@":addr, "@@CID_TABLE@@":table,
            "@@CID_SET@@":ports,"@@CID_FIREWALL@@":service}
    for name in TEMPLATES:
        path=base/"remote"/"vps"/name
        if not path.is_file() or path.is_symlink():
            raise ValueError("Unexpected template")
        text=path.read_text(encoding="ascii")
        for key,value in values.items():
            text=text.replace(key,value)
        if "@@" in text:
            raise ValueError("Unresolved server template")
        yield name,text.encode("ascii")

def package(domain,addr,templates):
    if ((win/"relay.host").read_text(encoding="ascii").strip()!=domain or
        (win/"frpc.toml").read_text(encoding="ascii").splitlines()[0]!=f'serverAddr = "{addr}"'):
        raise ValueError("Enrollment does not match .env")
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        tmpfile=Path(tmp)/"cid-server.tar.gz"
        with tarfile.open(tmpfile,"w:gz") as archive:
            for name in SERVER_FILES:
                path=vps/name
                if not path.is_file() or path.is_symlink():
                    raise ValueError("Expected a private server file")
                templates.append((name,path.read_bytes()))
            for name,data in templates:
                item=tarfile.TarInfo(name)
                item.mode=0o700 if name.endswith(".sh") else 0o600
                item.size=len(data)
                archive.addfile(item,io.BytesIO(data))
        os.replace(tmpfile,out/tmpfile.name)
    print("Created server-only bundle. It contains private keys; never publish it.")

def main():
    parser=argparse.ArgumentParser(description="Provision an optional, private CǐD relay")
    parser.add_argument("action",choices=("check","init","pack"))
    parser.add_argument("--nft-table",default="filter")
    parser.add_argument("--nft-set",default="public_tcp")
    parser.add_argument("--firewall-service",default="nftables.service")
    args=parser.parse_args()
    domain,addr=settings(base)
    verify_node(domain,addr)
    templates=list(render(domain,addr,args.nft_table,args.nft_set,args.firewall_service))
    if args.action=="check":
        print("PASS relay settings, node policy and VPS template syntax fields")
    elif args.action=="init":
        provision(domain,addr)
    else:
        package(domain,addr,templates)

if __name__=="__main__":
    main()
