#requires -Version 7
param([ValidateSet('cpu','gpu','both')][string]$Mode='both',[string]$Image='claude-in-docker/desktop:local')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
[IO.Directory]::CreateDirectory("$root/local/logs")|Out-Null
$token=Join-Path $root ('local/logs/synthetic-'+[guid]::NewGuid().ToString('N')+'.sha256')
try{
[IO.File]::WriteAllText($token,[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant())
foreach($test in 'cpu','gpu'){
 if($test -ne $Mode -and $Mode -ne 'both'){continue}
 $name='cid-stream-test-'+[guid]::NewGuid().ToString('N').Substring(0,10)
 $opt=@('-e','SELKIES_USE_CPU=true')
 if($test -eq 'gpu'){$opt=@('--gpus','1','-e','NVIDIA_DRIVER_CAPABILITIES=compute,video,utility','-e','SELKIES_USE_CPU=false')}
 try{
  docker run --name $name --detach --network none --user 1000:1000 --cap-drop ALL --security-opt no-new-privileges --security-opt "seccomp=$root\desktop\seccomp\chromium.json" --init --shm-size 1g --cpus 4 --memory 3g --mount "type=bind,source=$token,target=/run/secrets/local_verify,readonly" -e HOME=/home/cid -e USER=cid -e LANG=en_US.UTF-8 -e SELKIES_MODE=websockets -e SELKIES_ENABLE_BASIC_AUTH=false -e SELKIES_ENABLE_SHARING=false -e SELKIES_COMMAND_ENABLED=false -e SELKIES_ENABLE_CLIPBOARD=false -e SELKIES_FILE_TRANSFERS=none -e SELKIES_FRAMERATE=90,15-120 -e SELKIES_RATE_CONTROL_MODE=crf,cbr -e SELKIES_ENCODER=h264enc,jpeg -e SELKIES_VIDEO_FULLCOLOR=true -e SELKIES_VIDEO_CRF=14,10-32 -e SELKIES_VIDEO_BITRATE=80000,1000-250000 -e SELKIES_CONGESTION_CONTROL=true @opt $Image | Out-Null
  if($LASTEXITCODE){throw 'Isolated session startup'}
  for($i=0;$i -lt 18;$i++){
    docker exec $name /usr/local/bin/cid-web-ready 2>$null
    if(!$LASTEXITCODE){break}
    Start-Sleep -Seconds 1
  }
  docker exec $name touch /tmp/cid-synthetic-only
  Get-Content -Raw "$root\tests\stream.py" | docker exec -i $name python3 - $test 2>&1 |Tee-Object -FilePath "$root\local\logs\stream-$test.txt"
  $e=$LASTEXITCODE
  $details=docker logs $name 2>&1 | Select-String 'Encoder:|Stream settings active|\[pixelflux\]|Capture started|^(ERROR|FATAL)' | ForEach-Object {$_.Line.Substring(0,[Math]::Min(165,$_.Line.Length))}
  $details |Set-Content "$root\local\logs\encoder-$test.txt"
  $details|Select-Object -Last 5
  if($e){throw "$test test failed"}
  if($test -eq 'gpu' -and !($details -match 'Encoder: NVENC')){throw 'GPU selection unverified'}
  if($test -eq 'cpu' -and !($details -match 'Encoder: .*264')){throw 'CPU selection unverified'}
 }finally{
  if($name -match '^cid-stream-test-[a-f0-9]{10}$'){docker rm -f $name 2>$null |Out-Null}
 }
}
}finally{[IO.File]::Delete($token)}
