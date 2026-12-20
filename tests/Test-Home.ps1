#requires -Version 7
# Synthetic fixtures only. This test requires the previous release and a cid candidate.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
. ./windows/Tools.ps1
. ./windows/Volumes.ps1
. ./windows/Migrate-Home.ps1
$disposable=@()
try{
 Find-CidDocker
 $production=Get-CidVolumes
 $prior=New-CidVolumes
 $disposable+=@($prior.Values)
 $before=Get-CidImageAccount
 $oldHome="/home/$before"
 $seed='set -eu; cd "$1"; d=.local/state/selkies/quarantine/settings/xfce4/xfconf/xfce-perchannel-xml; mkdir -p "$d" .config/xfce4 Desktop .config/google-chrome/Default; printf "%s\n" "/home/desktop/Desktop" >.config/xfce4/example.xml; echo "/home/desktop" >"$d/xfce4-panel.xml"; printf "%s\n" "/home/desktop/project" >Desktop/中文文档; echo "/home/desktop/ignore" >.config/google-chrome/Default/Preferences; chmod 0600 Desktop/中文文档; ln -s /home/desktop/Desktop/中文文档 link; echo "lab" >/workspace/check'
 docker run --pull never --rm --network none --user 1000:1000 --read-only --cap-drop ALL --security-opt no-new-privileges --mount "type=volume,src=$($prior.home),dst=$oldHome" --mount "type=volume,src=$($prior.workspace),dst=/workspace" --entrypoint sh claude-in-docker/desktop:local -ec $seed sh $oldHome
 if($LASTEXITCODE){throw 'Fixture creation'}
 $stamp=Backup-CidData $prior
 $next=Copy-CidLoginHome $stamp $prior
 $disposable+=$next.home
 if($next.workspace -ne $prior.workspace -or $next.home -eq $prior.home){throw 'Must only switch the home volume'}
 $check='set -eu; test "$(id -un)" = cid;test "$(id -gn)" = cid;test "$(id -u):$(id -g)" = 1000:1000; test "$(getent passwd 1000|cut -d: -f6)" = /home/cid; test "$(cat /home/cid/.config/xfce4/example.xml)" = /home/cid/Desktop;test "$(cat /home/cid/.local/state/selkies/quarantine/settings/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml)" = /home/cid;test "$(cat /old/.config/xfce4/example.xml)" = /home/desktop/Desktop; test "$(cat /home/cid/.config/google-chrome/Default/Preferences)" = /home/desktop/ignore;test "$(stat -c %a /home/cid/Desktop/中文文档)" = 600; test "$(cat /home/cid/link)" = /home/desktop/project;test "$(cat /workspace/check)" = lab;test ! -e /home/desktop'
 docker run --pull never --rm --network none --user 1000:1000 --read-only --cap-drop ALL --security-opt no-new-privileges --mount "type=volume,src=$($prior.home),dst=/old,readonly" --mount "type=volume,src=$($next.home),dst=/home/cid,readonly" --mount "type=volume,src=$($next.workspace),dst=/workspace,readonly" --entrypoint sh claude-in-docker/desktop:candidate -ec $check
 if($LASTEXITCODE){throw 'Migration integrity'}
 [IO.Directory]::CreateDirectory((Join-Path $root local/qa))|Out-Null
 Move-Item -LiteralPath "$root\local\backups\$stamp" -Destination "$root\local\qa\migration-$stamp"
 'PASS uid/gid, Xfce reference, unmodified browser/UTF-8 documents, link, mode, workspace and original'
}finally{
 foreach($vol in $disposable){
  if($vol -match '^cid_(home|workspace)_[0-9a-f]{12}$' -and $vol -notin $production.Values){
   Assert-CidVolume $vol
   docker volume rm $vol|Out-Null
  }
 }
 Pop-Location
}
