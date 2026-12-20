#requires -Version 7.4
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$root/windows/ReleaseFiles.ps1"
Push-Location $root
try{
    foreach($name in 'local/secrets/node.json','assets/test.key','docs/.env','docs/node.pin','remote/vps/frps.toml','windows/a.dpapi','assets/../LICENSE','docs/x/./a.md','windows/.ssh/file','desktop/cache/x.deb','remote/relay-backend','docs/totp-qr.png','windows/foo.exe','desktop/out/cid-gate','docs/nul:stream'){
        if(Test-CidPublicPath $name){throw "Sensitive path accepted: $name"}
    }
    foreach($value in ('ghp_'+'x'*32),('-----BEGIN '+'PRIVATE KEY-----'),('socks5://'+'user:password@invalid'),('trojan://'+'fixture@invalid'),('vless://'+[guid]::NewGuid().ToString()+'@invalid'),('sk-ant-'+'x'*32),'fake-private-marker'){
        foreach($enc in [Text.Encoding]::UTF8,[Text.Encoding]::Unicode){
            $blocked=$false
            try{Assert-CidPublicBytes 'fixture.exe' ($enc.GetBytes($value)) @('fake-private-marker')}catch{$blocked=$true}
            if(!$blocked){throw 'Expected content refusal'}
        }
    }
    $markers=@(Get-CidPrivateMarkers $root)
    $paths=@(Get-CidPublicFiles $root -WorkingTree)
    foreach($name in $paths){Assert-CidPublicBytes $name ([IO.File]::ReadAllBytes((Join-Path $root $name))) $markers}
    "PASS source allowlist, synthetic leak rejection, $($paths.Count) files reviewed"
}finally{Pop-Location}
