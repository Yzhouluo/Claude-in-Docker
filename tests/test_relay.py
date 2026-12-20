"""Synthetic, offline relay tests. Never read operator secrets or open a port."""
import importlib.util
import json
import os
from pathlib import Path
import secrets
import shutil
import tarfile
import tempfile
import unittest

HERE = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("relay_init", HERE/"remote/initialize.py")
relay = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(relay)
HOST = "desktop-2.relay.company.net"
ADDRESS = "9.9.9.9"


class RelayTest(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory()
        self.addCleanup(self.work.cleanup)
        relay.base = root = Path(self.work.name)
        relay.out = root/"local/relay"
        relay.credentials = root/"local/secrets"
        relay.win = relay.out/"windows"
        relay.vps = relay.out/"vps"
        relay.credentials.mkdir(parents=True)
        shutil.copytree(HERE/"remote/vps", root/"remote/vps")
        (relay.credentials/"node.pin").write_text("1.1.1.1\n443\n")
        (relay.credentials/"node.json").write_text(json.dumps({
            "dns": {"rules": [{"action":"predefined", "rcode":"NXDOMAIN", "domain_suffix":[HOST]}]},
            "route": {"rules": [{"action":"reject", "domain":[HOST]}]},
        }))
        (relay.credentials/"relay-backend").write_text(secrets.token_hex(32))
        self.env = root/".env"
        self.cfg = f"CID_RELAY_HOST={HOST}\nCID_RELAY_ADDRESS={ADDRESS}\n"
        self.env.write_text(self.cfg)
        for key in ("CID_RELAY_HOST","CID_RELAY_ADDRESS"):
            previous=os.environ.pop(key,None)
            if previous is not None:
                self.addCleanup(os.environ.__setitem__,key,previous)

    def test_config(self):
        self.assertEqual(relay.settings(relay.base),(HOST,ADDRESS))
        for config in ("", self.cfg+self.cfg, self.cfg.replace(HOST,"foo.example.org"),
                       self.cfg.replace(HOST,"not_ok.test"), self.cfg.replace(HOST,HOST+";false"),
                       self.cfg.replace(ADDRESS,"127.0.0.1"), self.cfg.replace(ADDRESS,"10.1.1.1"),
                       self.cfg.replace(ADDRESS,"198.51.100.1"), self.cfg.replace(ADDRESS,"::1")):
            self.env.write_text(config)
            with self.assertRaises(ValueError):
                relay.settings(relay.base)
        relay.verify_node(HOST,ADDRESS)
        for args in [(HOST,"1.1.1.1"),("different.company.net",ADDRESS)]:
            with self.assertRaises(ValueError):
                relay.verify_node(*args)
        for args in [("x;exit","public_tcp","nftables.service"),
                     ("filter","x\ny","nftables.service"),("filter","ports","../a.service")]:
            with self.assertRaises(ValueError):
                list(relay.render(HOST,ADDRESS,*args))

    def test_bundle(self):
        relay.provision(HOST,ADDRESS)
        with self.assertRaises(FileExistsError):
            relay.provision(HOST,ADDRESS)
        (relay.base/"remote/vps/extra.file").write_text("never package this")
        def templates():
            return list(relay.render(HOST,ADDRESS,"test_filter","our_ports","firewall.service"))
        with self.assertRaises(ValueError):
            relay.package("changed.company.net",ADDRESS,templates())
        relay.package(HOST,ADDRESS,templates())
        forbidden=[(relay.credentials/name).read_bytes().strip() for name in
                   ("remote-password","totp-secret","relay-backend","recovery-codes")]
        forbidden.append((relay.win/"tunnel.key").read_bytes())
        with tarfile.open(relay.out/"cid-server.tar.gz") as bundle:
            expected=set(relay.SERVER_FILES+relay.TEMPLATES)
            self.assertEqual(len(bundle.getnames()),len(expected))
            self.assertEqual(set(bundle.getnames()),expected)
            for item in bundle:
                self.assertTrue(item.isfile() and item.mode & 0o077 == 0)
                self.assertEqual(item.uname,"")
                data=bundle.extractfile(item).read()
                self.assertFalse(any(s in data for s in forbidden))
                self.assertNotIn(b"@@CID_",data)
            self.assertIn(HOST.encode(),bundle.extractfile("cid.caddy").read())
            self.assertIn(ADDRESS.encode(),bundle.extractfile("stage.sh").read())
            self.assertIn(b"test_filter our_ports",bundle.extractfile("cid-web-port.service").read())


if __name__=="__main__":
    unittest.main()
