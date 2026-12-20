#requires -Version 7
[CmdletBinding()]
param([ValidateSet('candidate','local')][string]$Tag='candidate')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
Push-Location $root
$old=$OutputEncoding
try {
 . ./windows/Tools.ps1
 Find-CidDocker
 $OutputEncoding=[Text.UTF8Encoding]::new($false)
 $label=[guid]::NewGuid().ToString('N').Substring(0,12)
 $gate="cid-test-wb-$label"
 $client="cid-test-wc-$label"
 $image="claude-in-docker/desktop:$Tag"
 docker compose -f compose.yaml run -d --no-deps --name $gate --label "cid.test=$label" net|Out-Null
 if($LASTEXITCODE){throw 'Unable to run temporary network'}
 for($i=0;$i -lt 40;$i++){
   if((docker inspect --format '{{.State.Health.Status}}' $gate) -eq 'healthy'){break}
   Start-Sleep 1
 }
 if($i -eq 40){throw 'Temporary network unavailable'}
 $opts=@('run','--rm','--pull','never','--name',$client,'--label',"cid.test=$label",'-i','--network',"container:$gate",
  '--user','1000:1000','--cap-drop','ALL','--security-opt','no-new-privileges','--security-opt',"seccomp=$root\desktop\seccomp\chromium.json",
  '--memory','2g','--cpus','3','-e','CID_SYNTHETIC=1','--entrypoint','python3','--mount',"type=bind,src=$root\net\resolv.conf,target=/etc/resolv.conf,readonly",
  $image,'-B','-u','-')
 Get-Content tests/workbench.py -Raw -Encoding utf8|docker @opts
 if($LASTEXITCODE){throw 'Application or network check failed'}
}finally{
 if($label -match '^[a-f0-9]{12}$'){
    foreach($container in @($client,$gate)){
        $id=docker ps -aq --filter "name=^/$container$" --filter "label=cid.test=$label"
        if($id -match '^[0-9a-f]{12}$'){docker rm -f $id|Out-Null}
    }
 }
 $OutputEncoding=$old
 Pop-Location
}
