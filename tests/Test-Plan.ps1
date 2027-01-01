#requires -Version 7
$ErrorActionPreference='Stop'
function Assert-Contract([bool]$Condition,[string]$Description) {
 if(!$Condition){throw "Contract violation: $Description"}
 "PASS  $Description"
}
$oldPath=$env:Path
$root=Split-Path $PSScriptRoot
Push-Location $root
try{
 . ./windows/Tools.ps1
 $dir="$env:LOCALAPPDATA\Programs\DockerDesktop\resources\bin"
 if(Test-Path "$dir\docker.exe"){$env:Path="$dir;$env:Path"}
 & {
    $root=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
    $file=Join-Path $root 'local/admin.enabled'
    [IO.Directory]::CreateDirectory((Split-Path $file))|Out-Null
    try{
      Assert-Contract (!(Test-CidSudoMode 'hostrun')) 'SSH without sudo by default'
      [IO.File]::WriteAllText($file,'cid-sudo-v1')
      Assert-Contract ((Test-CidSudoMode 'local') -and !(Test-CidSudoMode 'hostrun')) 'existing sudo grant unchanged'
      [IO.File]::WriteAllText($file,'cid-sudo-ssh-v1')
      Assert-Contract ((Test-CidSudoMode 'hostrun') -and !(Test-CidSudoMode 'combined')) 'explicit local SSH sudo only'
    }finally{
      [IO.File]::Delete($file)
      [IO.Directory]::Delete((Split-Path $file))
      [IO.Directory]::Delete($root)
    }
 }
 foreach($mode in 'local','remote','hostrun','combined'){
   $args2=Get-CidStack $mode ($mode -eq 'local')
   $cfg=docker @args2 config --format json | ConvertFrom-Json -AsHashtable
   if($LASTEXITCODE){throw "Compose invalid for $mode"}
   $desk=$cfg.services.desktop
   $net=$cfg.services.net
   Assert-Contract ((($cfg.services.Keys|Sort-Object)-join ',') -eq 'desktop,net' -and $cfg.name -eq 'claude-in-docker' -and $desk.network_mode -eq 'service:net' -and !$desk.networks -and $desk.depends_on.net.condition -eq 'service_healthy') "$mode / two CID services, one network namespace, healthy dependency"
   Assert-Contract ($net.ports.Count -eq 1 -and $net.ports[0].host_ip -eq '127.0.0.1' -and $net.ports[0].published -eq [string](Get-CidLocalPort) -and $desk.environment.CID_LOCAL_PORT -eq [string](Get-CidLocalPort) -and $net.ports[0].target -eq 3000 -and !$desk.ports) "$mode / loopback only"
   $admin=Test-CidSudoMode $mode
   if($admin){Assert-CidAdminCaps $desk.cap_add}
   Assert-Contract ($net.read_only -and $net.cap_add.Count -eq 1 -and $net.cap_add -contains 'NET_ADMIN' -and $net.devices.Count -eq 1 -and $net.devices[0].source -eq '/dev/net/tun' -and ($admin -or !$desk.cap_add) -and !$desk.devices -and $desk.user -eq '1000:1000') "$mode / desktop policy and isolated TUN"
   Assert-Contract ([long]$desk.mem_limit -eq 8GB -and [long]$net.mem_limit -eq 1GB -and [long]$desk.shm_size -eq 2GB) "$mode / desktop 8 GiB, network 1 GiB, shared memory 2 GiB"
   foreach($svc in $desk,$net){
      if($svc.privileged -or $svc.cap_drop -notcontains 'ALL' -or ((!$admin -or $svc -eq $net) -and $svc.security_opt -notcontains 'no-new-privileges:true') -or $svc.pull_policy -ne 'never'){throw "$mode / unexpected privilege or pull policy"}
      foreach($vol in $svc.volumes){
        if($vol.type -eq 'volume' -and $vol.source -in 'home','workspace'){continue}
        if($vol.type -eq 'bind' -and $vol.target -eq '/etc/resolv.conf' -and $vol.read_only){continue}
        if($svc -eq $desk -and $vol.type -eq 'bind' -and $vol.target -eq '/etc/machine-id' -and $vol.read_only){continue}
        if($mode -in 'hostrun','combined' -and $vol.target -eq '/workspace/code' -and ($vol.source -replace '\\','/') -eq 'C:/CIDWork/code'){continue}
        throw "$mode / unexpected mount $($vol.target)"
      }
   }
   $expected=if($mode -eq 'combined'){'local_verify,relay_verify,worker_hosts,worker_key'}elseif($mode -in 'hostrun','combined'){'local_verify,worker_hosts,worker_key'}elseif($mode -eq 'remote'){'local_verify,relay_verify'}else{'local_verify'}
   $split=($desk.secrets.source | Sort-Object) -join ','
   if($expected -ne $split -or (($net.secrets.source|Sort-Object) -join ',') -ne 'node_config,node_endpoint'){throw "$mode / unexpected credentials"}
   Assert-Contract (($net.environment.CID_HOSTRUN -eq '1') -eq ($mode -in 'hostrun','combined') -and (($desk.environment.CID_RELAY_SAFE -eq '1') -eq ($mode -in 'remote','combined')) -and (($desk.environment.CID_SSH_RELAY -eq '1') -eq ($mode -eq 'combined'))) "$mode / explicit access mode"
   $e=$desk.environment
   if($e.HOME -ne '/home/cid' -or $e.USER -ne 'cid' -or $e.LOGNAME -ne 'cid' -or $desk.volumes.target -notcontains '/home/cid'){throw "$mode / incorrect user or home mount"}
   if($e.SELKIES_ENABLE_SHARING -ne 'false|locked' -or $e.SELKIES_COMMAND_ENABLED -ne 'false|locked' -or $e.SELKIES_ENABLE_CLIPBOARD -ne 'true' -or $e.SELKIES_CLIPBOARD_SEAMLESS -ne 'false|locked' -or $e.SELKIES_ENABLE_BINARY_CLIPBOARD -ne 'false|locked' -or $e.SELKIES_FILE_MANAGER_PATH -ne '/workspace/Transfer'){throw "$mode / unexpected Selkies permissions"}
   if(!$cfg.volumes.home.external -or !$cfg.volumes.workspace.external -or $cfg.volumes.home.name -notmatch '^cid_home_(v1|[a-f0-9]{12})$' -or $cfg.volumes.workspace.name -notmatch '^cid_workspace_(v1|[a-f0-9]{12})$'){throw 'Persistent volume contract'}
 }
 $inRepo=(Test-Path -LiteralPath "$root/.git") -and (Get-Command git.exe -ErrorAction SilentlyContinue)
 if($inRepo){
   $ignored=@(git check-ignore --no-index local/secrets/node.json local/secrets/desktop-password .env private.key desktop/cache/chrome.deb local/relay/windows/tunnel.key dist/windows/CǐD.exe local/system/active.dpapi local/system/bases/abc/image.bin local/system/points/test/system.bin)
   Assert-Contract ($ignored.Count -eq 10) 'No secrets or private binaries in Git'
 }else{
   $patterns=Get-Content .gitignore
   foreach($line in '/local/','.env','desktop/cache/','desktop/out/','dist/'){if($line -notin $patterns){throw 'Missing private path exclusion'}}
 }
 foreach($required in 'compose.system.yaml','windows/Vault.cs','windows/Vault.ps1','windows/State.ps1','windows/Points.ps1','windows/Transitions.ps1','windows/system.py','windows/client/Backups.cs','windows/client/ClipboardBridge.cs','remote/gateway/clipboard.js','remote/gateway/clipboard_linux.go','desktop/root/usr/local/bin/cid-clipboard','desktop/root/usr/local/bin/cid-start','desktop/root/usr/local/bin/cid-xfce','desktop/root/usr/local/bin/cid-quick','desktop/root/usr/local/bin/hostrun','desktop/root/usr/local/bin/cid-session-setup','desktop/root/usr/local/bin/cid-display','desktop/root/usr/share/backgrounds/cid/lake.png','desktop/root/usr/share/backgrounds/cid/moon.png','desktop/root/usr/share/cid/desktop/google-chrome.desktop','desktop/root/usr/local/bin/cid-fit','desktop/root/etc/xdg/autostart/cid-fit.desktop','desktop/root/usr/share/cid/theme/build.py','desktop/root/usr/share/cid/theme/quick.css','desktop/root/usr/share/cid/theme/shell.css','desktop/root/usr/share/icons/hicolor/scalable/apps/cid-code.svg','remote/vps/cid-https.socket'){
    if(!(Test-Path -LiteralPath $required)){throw "Missing $required"}
    if($inRepo){
       git check-ignore -q --no-index $required
       if($LASTEXITCODE -ne 1){throw "Check ignore rules for $required"}
    }
 }
 # A non-match (1) is the expected status of the last git check-ignore.
 $global:LASTEXITCODE=0
 'PASS  Required entry points included'
 $packages=Get-Content -LiteralPath desktop/packages.list
 foreach($pkg in 'librsvg2-common','orchis-gtk-theme','papirus-icon-theme','python3-gi','gir1.2-gtk-3.0','zenity'){
   if($pkg -notin $packages){throw "Missing desktop requirement $pkg"}
 }
 'PASS  Native theme, launcher and SVG loader package inventory'
 foreach($file in 'Setup.cmd','windows/Setup.ps1','windows/installer/Setup.cs','desktop/root/usr/local/bin/cid-stop-browsers','desktop/root/usr/local/bin/zenity','desktop/input/commit.cpp','remote/gateway/input.js'){
    if(!(Test-Path -LiteralPath $file -PathType Leaf)){throw "Missing runtime source $file"}
 }
 'PASS  Setup, native browser prompts and IME sources present'
 $icon=(Get-FileHash assets/cid-256.png).Hash
 Assert-Contract ($icon -eq (Get-FileHash remote/gateway/icon.png).Hash -and $icon -eq (Get-FileHash desktop/root/usr/share/icons/hicolor/256x256/apps/cid.png).Hash) 'Same icon in desktop and gateway'
 foreach($f in (Get-ChildItem windows,tests -File -Filter '*.ps1' -Recurse)+(Get-Item cid.ps1)){
   $errs=$null; $tokens=$null
   [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName,[ref]$tokens,[ref]$errs)
   if($errs){throw "Invalid $($f.Name) $($errs[0].Message)"}
 }
 'PASS  PowerShell syntax'
}finally{$env:Path=$oldPath;Pop-Location}
