"""Run as cid inside desktop after pairing. Creates only a temporary test subtree."""
import os
import socket
import subprocess
import tempfile
from pathlib import Path


def run(script, expected=0, stdin=None):
    p = subprocess.run(["hostrun", script], input=stdin, capture_output=True,
                       text=True, timeout=35)
    assert p.returncode == expected, (p.returncode, p.stdout, p.stderr)
    return p.stdout.strip()


root = Path("/workspace/code")
with tempfile.TemporaryDirectory(prefix="cid 测试 ' ", dir=root) as tmp:
    os.chdir(tmp)
    info = run("--check")
    print(info, flush=True)
    assert info.splitlines()[0].lower().endswith(r"\cid_hostrun")
    assert info.endswith("C:\\CIDWork\\code\\" + Path(tmp).name)
    assert run("([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)") == "False"
    print("PASS identity, non-admin, mapped cwd", flush=True)
    Path("input.txt").write_text("你好 21", encoding="utf-8")
    result = run("-", stdin="""
$text = [IO.File]::ReadAllText((Join-Path $PWD 'input.txt'))
$answer = 2 * [int]($text.Split(' ')[1])
[IO.File]::WriteAllText((Join-Path $PWD 'output.txt'), "$text -> $answer")
"完成 $answer"
""")
    assert result == "完成 42", repr(result)
    assert Path("output.txt").read_text(encoding="utf-8") == "你好 21 -> 42"
    print("PASS UTF-8, stdin and 2-way file writes", flush=True)
    run("cmd.exe /c exit 19", 19)
    run("throw 'expected failure'", 1)
    deployed = os.environ["CID_TEST_ROOT"].replace("'", "''")
    assert run(f"Test-Path -LiteralPath '{deployed}\\compose.yaml' -ErrorAction SilentlyContinue") == "False"
    print("PASS exit codes and deployment repository ACL", flush=True)
    status = run("""
$s = New-Object Net.Sockets.TcpClient
try { $s.Connect('1.1.1.1',443); 'unexpected connection' }
catch { $_.Exception.GetBaseException().NativeErrorCode }
finally { $s.Dispose() }
""")
    assert status == "10013", status
    print("PASS Windows outbound denied (WSAEACCES)", flush=True)
    os.chdir(root)

with socket.create_connection(("192.168.65.254", 22), timeout=4) as conn:
    assert conn.recv(128).startswith(b"SSH-2.0-OpenSSH_for_Windows")
for port in (17890, 3000):
    try:
        conn = socket.create_connection(("192.168.65.254", port), timeout=2)
    except OSError:
        continue
    conn.close()
    raise AssertionError(f"unexpected direct host access to {port}")
print("PASS host SSH reachable and host proxy/desktop ports blocked")
