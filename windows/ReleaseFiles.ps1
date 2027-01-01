#requires -Version 7.4
# Use the same allowlist for rebuilding, pre-commit review and publishing.
function Test-CidPublicPath([string]$Name){
    if(!$Name -or $Name -cnotmatch '^(assets/|desktop/|net/|tests/|windows/|remote/|docs/|\.gitattributes$|\.gitignore$|\.env\.example$|\.dockerignore$|Setup\.cmd$|cid\.(cmd|ps1)$|compose([.a-z-]+)?\.yaml$|LICENSE$|README\.md$|REFERENCES\.md$|SECURITY\.md$|CHANGELOG\.md$|CONTRIBUTING\.md$)'){return $false}
    if($Name -match '(^|/)(\.{1,2}|\.git|secrets|\.ssh|\.cache|dist|out|cache|instances|backups|\.venv|__pycache__|target|node_modules)(/|$)|[.](exe|dll|key|pfx|pem|tar|zip|log|bak|deb|crt|p12|part|token|so|gz|bin|dpapi|pyc|keystore|der|ovpn|dmp|partial|tgz|toml|7z|vhdx)$|[:\\\x00-\x1f]|//|[. ]($|/)'){return $false}
    if($Name -match '(^|/)local/' -and !$Name.StartsWith('desktop/root/usr/local/',[StringComparison]::Ordinal)){return $false}
    if($Name -cne '.env.example' -and $Name -match '(^|/)(\.env([.-].*)?|node\.(json|pin)|remote-password|desktop-password|machine-id|totp-(secret|qr\.png)|recovery-codes|relay-backend|authorized_keys|known_hosts|id_(rsa|ed25519))$'){return $false}
    return $true
}
function Get-CidPublicFiles([string]$Root,[switch]$WorkingTree){
    $Root=[IO.Path]::GetFullPath($Root)
    if((git rev-parse --show-toplevel).Replace('/','\') -cne $Root){throw 'Use the independent repository root'}
    if($WorkingTree){
        $paths=[string[]]@(git -c core.quotepath=false ls-files --cached --others --exclude-standard)
    }else{
        $commit=git rev-parse --verify HEAD
        if($LASTEXITCODE -or !$commit){throw 'Commit reviewed files before publishing'}
        $dirty=git status --porcelain --untracked-files=all
        if($LASTEXITCODE -or $dirty){throw 'Publishing requires a clean working tree and index'}
        $paths=[string[]]@(git -c core.quotepath=false ls-tree -r --name-only $commit)
    }
    if($LASTEXITCODE -or !$paths.Count){throw 'Source inventory unavailable'}
    $seen=@{}
    [Array]::Sort($paths,[StringComparer]::Ordinal)
    foreach($name in $paths){
        if(!(Test-CidPublicPath $name) -or $seen.ContainsKey($name)){throw 'Unexpected or duplicate release path'}
        $seen[$name]=$true
        $info=Get-Item -LiteralPath (Join-Path $Root $name) -Force
        if($info.PSIsContainer -or $info.Length -gt 24MB){throw 'Unexpected directory or large file'}
        for($p=$info.FullName;$p -cne $Root;$p=Split-Path $p){
            if(!$p -or (Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Linked source refused'}
        }
        $name
    }
}
function Get-CidPrivateMarkers([string]$Root){
    $envFile=Join-Path $Root '.env'
    if(Test-Path -LiteralPath $envFile){
        foreach($line in [IO.File]::ReadAllLines($envFile)){
            if($line -cmatch '^CID_(RELAY_HOST|RELAY_ADDRESS|HOSTNAME|HOME_VOL|WORK_VOL)=(.+)$' -and $Matches[2] -notmatch '_v1$'){$Matches[2]}
        }
    }
    $secrets=Join-Path $Root 'local/secrets'
    foreach($name in 'desktop-password','remote-password','totp-secret','recovery-codes','relay-backend','machine-id','local.sha256','backend.sha256','node.pin'){
        $file=Join-Path $secrets $name
        if([IO.File]::Exists($file)){[IO.File]::ReadAllLines($file)|Where-Object {$_.Length -ge 7 -and $_ -ne 'host.docker.internal'}}
    }
    $jumps=Join-Path $Root 'local/hostrun/jumps.json'
    if([IO.File]::Exists($jumps)){
        foreach($hostEntry in ([IO.File]::ReadAllText($jumps)|ConvertFrom-Json).items){
            foreach($value in $hostEntry.id,$hostEntry.ip,$hostEntry.key){
                if($value -and $value.Length -ge 7){$value}
            }
        }
    }
    $file=Join-Path $secrets 'node.json'
    if([IO.File]::Exists($file)){
        $endpoint=([IO.File]::ReadAllText($file)|ConvertFrom-Json).outbounds[0]
        foreach($field in $endpoint.username,$endpoint.password,$endpoint.uuid,$endpoint.tls.reality.public_key,$endpoint.tls.reality.short_id){
            if($field -and $field.Length -ge 8 -and $field -ne 'host.docker.internal'){$field}
        }
    }
}
function Assert-CidPublicBytes([string]$Name,[byte[]]$Data,[string[]]$Markers){
    # Include binary metadata and UTF-16 strings from the Windows launcher.
    $binary=$Name -match '\.(png|ico|exe)$'
    $text=if($binary){[Text.Encoding]::ASCII.GetString($Data)}else{[Text.UTF8Encoding]::new($false,$true).GetString($Data)}
    if(!$binary -and $text.Contains([char]0)){throw "Unexpected binary content in $Name"}
    $search=if($binary){$text.Replace([string][char]0,'')}else{$text}
    foreach($value in $Markers){
        if($value.Length -ge 7 -and ($search.Contains($value,[StringComparison]::OrdinalIgnoreCase) -or $text.Contains($value,[StringComparison]::OrdinalIgnoreCase))){throw "Private deployment marker found in $Name"}
    }
    if($search -match '-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----|(?:ss|vmess)://[a-zA-Z0-9+/_=-]{24,}|(?:vless|trojan|ss|vmess|socks5?)://[^/\s''"<>@]+@|otpauth://totp/[^\s?]+\?secret=[A-Z2-7]{16,}|(?:gh[pousr]_|github_pat_|sk-ant-)[a-zA-Z0-9_-]{18,}|ssh-(?:ed25519|rsa) [a-zA-Z0-9+/]{36,}|S-1-5-21-\d{7,}-\d{7,}|[a-z]:\\Users\\[^$\\\s]+\\'){throw "Secret or local identity in $Name"}
    if($Name -ceq '.env.example' -and ($text -notmatch '(?m)^CID_RELAY_HOST=\r?$' -or $text -notmatch '(?m)^CID_RELAY_ADDRESS=\r?$' -or $text -match '(?m)^CID_RELAY_(HOST|ADDRESS)=\S')){throw 'Relay defaults must be empty'}
}
