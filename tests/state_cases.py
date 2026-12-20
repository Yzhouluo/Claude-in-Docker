"""Negative cases for system migration. Run only in a fresh offline stage."""
import copy
import os
from pathlib import Path
import runpy
import sys

assert Path("/run/cid-test-refusal").is_file()
state=runpy.run_path("/run/cid-state.py",run_name="cid_cases")
Refusal=state["Refusal"]
def refused(code, phrase):
    try:
        code()
    except Refusal as e:
        if phrase not in str(e):
            raise
        print("PASS rejection:",phrase,flush=True)
        return
    raise AssertionError("no rejection: "+phrase)

def file_state(p, old):
    return dict(before={p:old},changed={p:dict(old,sha="0"*64)},text={},removed=[],
                owners={},modified=[],user=dict(installed={},hold=[]))

merge=state["merge_text"]
assert merge("/etc/issue",b"x\nb\nc\n",b"a\nb\nc\n",b"a\nb\ny\n")==b"x\nb\ny\n"
refused(lambda:merge("/etc/issue",b"mine\n",b"base\n",b"release\n"),"conflict")
refused(lambda:merge("/etc/issue",b"1\0",b"2",b"3"),"binary conflict")
for path in ("/tmp/secret","/run/secrets/local_verify","/dev/tty","/workspace/name","/home/cid/.ssh","/etc/../etc/unsafe"):
    refused(lambda:state["safe"](path),"invalid system archive path")
for p in ("/etc/passwd","/etc/apt/sources.list.d/extra.sources","/usr/local/bin/cid-start","/usr/local/bin/cid-gate"):
    orig=state["node"](p) or dict(m=0o644,k="f")
    h=file_state(p,orig)
    refused(lambda:state["migrate_files"](h,set()),"configuration review required")
link=Path("/opt/unsafe-restore-test")
link.symlink_to("/run")
refused(lambda:state["parents"](str(link/"bad")),"unsafe parent")
link.unlink()
release=state["packages"]()
def diff():return dict(base=copy.deepcopy(release),user=copy.deepcopy(release))
h=diff()
h['user']['arch']="foreign-machine"
refused(lambda:state["migrate_packages"](h,release),"architecture")
h=diff()
del h['user']['installed']['sudo']
refused(lambda:state["migrate_packages"](h,release),"required component")
h=diff()
h['user']['installed']['tree']="0.0"
h['user']['hold'].append("tree")
refused(lambda:state["migrate_packages"](h,release),"version hold")
h=diff()
h["user"]["installed"]["package.invalid --wrong"]="1.0"
refused(lambda:state["migrate_packages"](h,release),"invalid package")
h=diff()
h["user"]["installed"]["cid-only-local-fixture-do-not-install"]="1.0"
# With isolated networking, a real apt-get update must fail. A second case
# uses only the distribution's local indexes to exercise missing packages.
conf=Path("/etc/apt/apt.conf.d/99-cid-test-only")
conf.write_text('Acquire::http::Timeout "2";\nAcquire::https::Timeout "2";\n')
refused(lambda:state["migrate_packages"](h,release),"apt-get failed")
fn=state["migrate_packages"]
original=fn.__globals__["run"]
def cache_only(argv,*a,**kw):
    if argv[0]=="apt-get" and argv[-1]=="update":return ""
    return original(argv,*a,**kw)
fn.__globals__["run"]=cache_only
refused(lambda:fn(h,release),"unavailable/local packages")
assert state['packages']()==release
print("PASS no partial packages on failure")
