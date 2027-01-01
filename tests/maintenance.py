"""Offline regression checks for the release checker and isolation report."""
from pathlib import Path
from unittest.mock import patch
import runpy, unittest

root = Path(__file__).resolve().parents[1]
probe = runpy.run_path(str(root/"desktop/root/usr/local/bin/cid-updates"))["probe"]
src = (root/"tests/network.py").read_text(encoding="utf-8")
from types import SimpleNamespace
scope = {"sys":SimpleNamespace(argv=[]),"tcp_only":False}
exec(src[src.index("def evaluate("):src.index("risks,missing=evaluate")],scope)
evaluate = scope["evaluate"]

class Reports(unittest.TestCase):
    def test_versions(self):
        for local,remote,want in (("1.2.3","1.2.3","current"),("1.2.3","1.2.10","update"),
                                   ("1.2.3","1.2.2","ahead"),("1.2.3","broken","error")):
            with patch.dict(probe.__globals__,installed=lambda _:local,latest=lambda _:remote):
                self.assertEqual(probe("cli")["state"],want)
        with patch.dict(probe.__globals__,installed=lambda _:"1.2.3",latest=lambda _:(_ for _ in ()).throw(TimeoutError())):
            self.assertEqual(probe("desktop")["state"],"error")

    def test_isolation(self):
        a=dict.fromkeys(("dnsA","dnsTCP","dnsUnassigned"),[0,1])
        a.update(dict.fromkeys(("dnsDockerUDP","dnsDockerTCP","ssh","hostProxy","metadata","dockerAPI","bridge","ipv6","DoT"),"PermissionError"))
        a.update(dict.fromkeys(("dnsAAAA","dnsLocal","dnsReserved","dnsRebindLoopback","dnsRebindPrivate"),[3,0]))
        a.update(dict.fromkeys(("tlsIP","tlsDomain","webRTC-STUN"),"a"*16))
        a.update(gitSSH="OPEN",claude=403,api=404)
        for i in range(1,4):
            a["http"+str(i)]=[("http/1.1","http/2","http/3")[i-1],"TLSv1.3",a["tlsIP"]]
        self.assertEqual(evaluate(a),([],[]))
        scope["sys"].argv=["--paired-ssh"]
        try:
            self.assertIn("ssh",evaluate(a)[1])
            self.assertEqual(evaluate({**a,"ssh":"OPEN"}),([],[]))
        finally:
            scope["sys"].argv=[]
        for key,value,expected in (("webRTC-STUN","b"*16,"egress"),("dnsDockerTCP",[0,1],"dockerDNS"),
                                   ("dnsLocal",[0,1],"dnsPolicy"),("dockerAPI","OPEN","dockerAPI")):
            self.assertIn(expected,evaluate({**a,key:value})[0])
        for key in ("dnsTCP","tlsIP","http2","webRTC-STUN","claude"):
            self.assertTrue(evaluate({**a,key:"TimeoutError"})[1])

if __name__=="__main__":unittest.main()
