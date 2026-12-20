#requires -Version 7
param([ValidateSet('all','desktop','chrome','cli','selkies','nodejs')][string]$Only='all',
      [string]$Proxy=$env:CID_FETCH_PROXY,[switch]$OfflineIndex)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$PSScriptRoot/Build-Tools.ps1"
$cache=Join-Path $root 'desktop/cache'
[IO.Directory]::CreateDirectory($cache) | Out-Null
function Get-CidAsset([string]$Url,[string]$Path,[string]$Expected='') {
    if($Expected -and (Test-Path -LiteralPath $Path) -and (Get-FileHash -LiteralPath $Path).Hash -eq $Expected){return}
    $opts=@()
    if ($Proxy) {
        $uri=[uri]$Proxy
        if(!$uri.IsLoopback -or $uri.UserInfo -or $uri.Scheme -notin @('http','socks5h')){throw 'Use an unauthenticated loopback build proxy only'}
        $opts=@('--proxy',$Proxy)
    }
    if($Url -notmatch '^https://'){throw 'HTTPS required'}
    curl.exe @opts --connect-timeout 15 --max-time 1200 --retry 3 --retry-all-errors --retry-delay 3 --proto '=https' --proto-redir '=https' -fsSL -o "$Path.partial" $Url
    if($LASTEXITCODE){throw "Download failed for $Path"}
    if($Expected -and ((Get-FileHash -LiteralPath "$Path.partial").Hash -ne $Expected)){throw "SHA256 mismatch for $Path"}
    Move-Item -LiteralPath "$Path.partial" -Destination $Path -Force
}
function Get-CidDeb([string]$App,[string]$Name,[string]$Base,[string]$Key,[string]$KeyURL,[string]$Fpr){
    if(!$OfflineIndex){
        Get-CidAsset $KeyURL "$Key.asc"
        if($App -eq 'desktop'){
            Get-CidAsset "$Base/dists/stable/Release" 'Release'
            Get-CidAsset "$Base/dists/stable/Release.gpg" 'Release.gpg'
        }else{Get-CidAsset "$Base/dists/stable/InRelease" "$App.rel"}
    }
    # Only extract packages after gpgv validates the pinned publisher key.
    $result=Invoke-CidToolbox @('--mount',"type=bind,src=$cache,dst=/packages,readonly") @('sh','-ec','cd /packages; mkdir -m 700 /tmp/gnupg; gpg --batch --dearmor -o /tmp/key.gpg "$1.asc"; if [ "$2" = desktop ]; then gpgv --status-fd 1 --keyring /tmp/key.gpg Release.gpg Release; else gpgv --status-fd 1 --keyring /tmp/key.gpg "$2.rel"; fi','sh',$Key,$App)
    if($LASTEXITCODE -ne 0 -or !($result -match "^\[GNUPG:\] VALIDSIG .*$Fpr( |$)")){throw "Untrusted $App release signature"}
    $release=if ($App -eq 'desktop'){Get-Content -Raw Release}else{Get-Content -Raw "$App.rel"}
    if($release -match '(?m)^Valid-Until: (.*)$' -and [DateTimeOffset]::Parse($Matches[1].Trim().Replace(' UTC',' +0000')) -le [DateTimeOffset]::UtcNow){throw "Expired signed $App release"}
    $hash=[regex]::Match($release,'(?m)^\s*([0-9a-f]{64})\s+\d+\s+main/binary-amd64/Packages\s*$').Groups[1].Value
    if(!$hash){throw 'No SHA256 in signed release'}
    Get-CidAsset "$Base/dists/stable/main/binary-amd64/Packages" "$App.packages" $hash
    $rows=foreach($block in ((Get-Content "$App.packages" -Raw) -split '\r?\n\r?\n')){
        $fields=@{}
        foreach($line in ($block -split '\r?\n')){if($line -match '^([A-Za-z0-9-]+): (.+)$'){$fields[$Matches[1]]=$Matches[2].Trim()}}
        if($fields.Package -eq $Name -and $fields.Architecture -eq 'amd64'){
            if($fields.Filename -notmatch '^pool/[\w./+~-]+\.deb$' -or $fields.Filename.Contains('..') -or $fields.SHA256 -notmatch '^[0-9a-f]{64}$'){throw 'Invalid package metadata'}
            [pscustomobject]$fields
        }
    }
    $row=$rows|Sort-Object { [version]($_.Version.Split('-')[0]) } -Descending | Select-Object -First 1
    if(!$row){throw "Missing $Name for amd64"}
    "Fetching $Name $($row.Version)"
    Get-CidAsset "$Base/$($row.Filename)" "$App.deb" $row.SHA256
    $row.Version | Set-Content "$App.version" -Encoding ascii
    "Verified $Name"
}
Push-Location $cache
try {
    if($Only -in @('all','nodejs') -or !(Test-Path -LiteralPath "$root/desktop/out/node.tar.xz")){
        [IO.Directory]::CreateDirectory("$root/desktop/out")|Out-Null
        Get-CidAsset 'https://nodejs.org/dist/v26.15.1/node-v26.15.1-linux-x64.tar.xz' "$root/desktop/out/node.tar.xz" '382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae'
    }
    if($Only -in @('all','selkies')){
        Get-CidAsset 'https://github.com/selkies-project/selkies/releases/download/2.3.1/selkies-2.3.1-amd64.deb' 'selkies.deb' '65573350b25c88141990a675d4208a0eabf11582328346b351929600388cca0d'
    }
    if($Only -in @('all','chrome')){
        Get-CidDeb chrome google-chrome-stable 'https://dl.google.com/linux/chrome/deb' google 'https://dl.google.com/linux/linux_signing_key.pub' EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796
    }
    if($Only -in @('all','desktop')){
        Get-CidDeb desktop claude-desktop 'https://downloads.claude.ai/claude-desktop/apt/stable' claude 'https://downloads.claude.ai/claude-desktop/key.asc' 31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE
    }
    if($Only -in @('all','cli')){
        $base='https://downloads.claude.ai/claude-code-releases'
        if(!$OfflineIndex){Get-CidAsset "$base/stable" 'cli.version'}
        $version=(Get-Content -Raw 'cli.version').Trim()
        if($version -notmatch '^\d+\.\d+\.\d+$'){throw 'Bad version'}
        if(!$OfflineIndex){Get-CidAsset "$base/$version/manifest.json" 'manifest.json'}
        $manifest=Get-Content -Raw manifest.json | ConvertFrom-Json
        $expected=$manifest.platforms.'linux-x64'.checksum
        if($version -ne $manifest.version -or $expected -notmatch '^[a-f0-9]{64}$'){throw 'Bad Claude Code manifest'}
        "Fetching Claude Code $version"
        Get-CidAsset "$base/$version/linux-x64/claude" 'claude' $expected
        "Verified Claude Code"
    }
} finally { Pop-Location }
