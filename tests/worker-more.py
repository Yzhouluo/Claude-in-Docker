import os,subprocess,time,uuid
def run(cmd,expected=None,timeout=30):
    r=subprocess.run(cmd,text=True,capture_output=True,timeout=timeout)
    if expected is not None and r.returncode!=expected:
        raise AssertionError((cmd[0],r.returncode,r.stderr[:220]))
    return r
# Never read file contents in either installation.
deployed=os.environ["CID_TEST_ROOT"].replace("'","''")
r=run(['hostrun',fr"""Test-Path -LiteralPath 'C:\Projects\goldcage\compose.yaml' -ErrorAction SilentlyContinue
Test-Path -LiteralPath '{deployed}\local\secrets' -ErrorAction SilentlyContinue
"done" """],0)
assert r.stdout.splitlines()[:2]==['False','False'], r.stdout[:100]
r=run(['hostrun','-C','/tmp','"bad"'])
assert r.returncode!=0
print("PASS blocked project directories and invalid path",flush=True)
r=run(['hostrun',"""Add-Type -TypeDefinition 'public class Probe{public static int Sum(int a,int b){return a+b;}}'
[Probe]::Sum(17,25)"""],0)
assert r.stdout.strip()=='42'
print("PASS Windows C# compile and run",flush=True)
ssh=['ssh','-T','-F','/etc/cid/ssh_config']
assert run(ssh+['-o','UserKnownHostsFile=/dev/null','cid-windows','whoami']).returncode!=0
assert run(['ssh','-T','-F','/dev/null','-o','StrictHostKeyChecking=yes','-o','HostKeyAlias=cid-windows','-o','UserKnownHostsFile=/run/secrets/worker_hosts','-o','BatchMode=yes','-o','IdentitiesOnly=yes','-i','/dev/null','cid_hostrun@192.168.65.254','whoami']).returncode!=0
p=run(ssh+['-o','ClearAllForwardings=no','-o','ExitOnForwardFailure=yes','-R','127.0.0.1:0:127.0.0.1:33333','cid-windows','whoami'])
assert p.returncode!=0 and 'forwarding failed' in p.stderr.lower(),(p.returncode,p.stderr[:200])
print("PASS untrusted host key, absent worker key and SSH forwarding rejected",flush=True)
name='cid-test-'+uuid.uuid4().hex[:9]
run(['hostrun','-d',name,'"worker-active";Start-Sleep -Seconds 90'],0)
try:
    for _ in range(24):
        if 'worker-active' in run(['hostrun','--log',name],0).stdout:break
        time.sleep(.5)
    else:raise AssertionError('Async job did not start')
    assert name in run(['hostrun','--ls'],0).stdout
finally:
    run(['hostrun','--kill',name],0)
p=run(['hostrun','--attach',name],timeout=15)
assert p.returncode!=0
print("PASS background execution, status, output, cancel and attach",flush=True)
