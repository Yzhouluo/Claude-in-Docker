"""Explicit opt-in session check for the CǐD gateway and the real X11 target.
This creates a short-lived GTK window on an otherwise idle test desktop.
The remote browser protocol transports synthetic data only. Never log responses.
"""
import base64
import hashlib
import json
import os
from pathlib import Path
import queue
import re
import secrets
import subprocess
import threading


def check_gesture(call, cookie, proof, mode):
    if os.environ.get("CID_CLIP_PROBE")!="synthetic-only" or mode not in ("lab","public","local"):
        raise RuntimeError("This fixture requires the explicit synthetic clipboard option")
    container="cid-ux-lab" if mode=="lab" else "claude-in-docker-desktop-1"
    ctx=["docker","--context","desktop-linux"]
    if mode!="lab":
        label=subprocess.check_output(ctx+["inspect","--format",'{{index .Config.Labels "com.docker.compose.project"}} {{index .Config.Labels "com.docker.compose.service"}} {{.State.Health.Status}}',container],text=True).strip()
        if label!="claude-in-docker desktop healthy":
            raise RuntimeError("Unexpected desktop")
    script=Path(__file__).with_name("clipboard_probe_gtk.py").read_text(encoding="utf-8")
    # stdin is a tiny focus/lifetime protocol. No user-selected data is read by
    # the host test process, and the only file sent into the service is synthetic.
    cmd=ctx+["exec","-i","-u","cid","-e","CID_CLIPBOARD_PROBE=synthetic-only","-e","DISPLAY=:0",
        "-e","XAUTHORITY=/tmp/cid-session/Xauthority","-e","XDG_RUNTIME_DIR=/tmp/cid-session",
        "-e","DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/cid-session/bus",container,
        "/usr/bin/python3","-I","-B","-u","-c",script]
    proc=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,encoding="utf-8")
    events=queue.Queue()
    def read_events():
        for line in proc.stdout:
            events.put(line.strip())
        events.put("closed")
    threading.Thread(target=read_events,daemon=True).start()
    def wait(want):
        if events.get(timeout=12)!=want:
            raise RuntimeError("Synthetic target lost focus or returned an unexpected receipt: "+want)
    def send(obj):
        proc.stdin.write("focus\n")
        proc.stdin.flush()
        wait("focused")
        status,_,data=call("/api/cid-desktop",obj,cookie,proof,clip=True)
        if status!=200:
            raise RuntimeError("Transfer response "+str(status))
        return json.loads(data)
    try:
        wait("ready")
        for n,kind in enumerate(("text","png","files")):
            shift=kind=="png"
            msg=send(dict(op="copy",shift=shift))
            wait("verified-"+str(2*n))
            if msg.get("kind")!=kind:
                actual=msg.get("kind")
                if actual not in ("text","png","files","none","ok","download"):actual="unknown"
                raise RuntimeError(f"Expected {kind}, received {actual}")
            if kind=="text":
                sample="CǐD 中文测试 🖼\nline two"
                assert msg["text"]==sample
                reply={"kind":"text","text":sample}
            elif kind=="png":
                pic=base64.b64decode(msg["data"],validate=True)
                assert pic.startswith(b"\x89PNG\r\n\x1a\n") and len(pic)<65536
                assert int.from_bytes(pic[16:20],"big")==320 and int.from_bytes(pic[20:24],"big")==146
                reply={"kind":"png","data":msg["data"]}
            else:
                data=b"test clip 0123456\n"*19510
                assert len(msg["files"])==1 and msg["files"][0]["name"]=="样品.txt"
                raw=base64.b64decode(msg["files"][0]["data"],validate=True)
                assert hashlib.sha256(raw).digest()==hashlib.sha256(data).digest()
                reply={"kind":"files","files":[dict(name="样品.txt",data=base64.b64encode(data).decode())]}
            payload=json.dumps(reply,separators=(",",":"))
            token=secrets.token_hex(16)
            chunks=[payload[i:i+365000] for i in range(0,len(payload),365000)]
            for i,part in enumerate(chunks):
                ack=send(dict(op="put",id=token,index=i,part=part,last=(i+1==len(chunks)),shift=shift))
                if i+1==len(chunks) and not re.fullmatch(r"[0-9a-f]{32}",ack.pop("ticket","")):
                    raise RuntimeError("Missing paste ticket for "+kind)
                if ack!={"kind":"ok"}:
                    raise RuntimeError("Test paste refused for "+kind)
            wait("verified-"+str(2*n+1))
            print("PASS",mode,"authenticated X11 round trip",kind,"parts",len(chunks),flush=True)
    finally:
        proc.stdin.close()
        if proc.wait(timeout=12):
            raise RuntimeError("Desktop test target did not exit normally")
