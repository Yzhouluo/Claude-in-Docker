#requires -Version 7.4
# Fake inputs and in-memory changes only. Nothing is written to Docker.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. "$root/windows/Node.ps1"
. "$root/windows/Runtime.ps1"
. "$root/windows/Identity.ps1"
. "$root/windows/Transitions.ps1"
function Assert-CidDenied([scriptblock]$Action){
    try{& $Action|Out-Null}catch{return}
    throw 'An invalid fixture was accepted'
}
$scratch=[IO.Directory]::CreateTempSubdirectory('cid-acl-')
try{
    Protect-CidPrivate $scratch.FullName
    Protect-CidPrivate $scratch.FullName
    'PASS initial and repeated owner ACL setup as the current user'
    $file=Join-Path $scratch.FullName '.env'
    try{
        if((Get-CidLocalPort $scratch.FullName) -ne 13300){throw 'Legacy port'}
        $chosen=New-CidLocalPort
        $probe=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$chosen)
        try{
            $probe.Start()
            if(Test-CidFreePort $chosen){throw 'Busy port accepted'}
        }finally{$probe.Stop()}
        [IO.File]::WriteAllText($file,"CID_LOCAL_PORT=$chosen")
        if((Get-CidLocalPort $scratch.FullName) -ne $chosen){throw 'Port not retained'}
        foreach($bad in '3000','49000','0.0.0.0:3000',("21000"+[char]10+"CID_LOCAL_PORT=21001")){
            [IO.File]::WriteAllText($file,"CID_LOCAL_PORT=$bad")
            Assert-CidDenied {Get-CidLocalPort $scratch.FullName}
        }
        'PASS loopback selection, occupied port, persistence, legacy and invalid settings'
    }finally{[IO.File]::Delete($file)}
}finally{
    # Non-recursive, refuses a populated directory.
    $scratch.Delete($false)
}
$id=[Guid]::NewGuid().ToString()
$key='Z'*42+'Q'
$uri="vless://"+$id+"@node.example.org:443?type=tcp&security=reality&flow=xtls-rprx-vision&fp=chrome&pbk=$key&sid=1122&sni=www.example.org&encryption=none"
$base=Read-CidEndpoint $uri
if($base.tls.server_name -cne 'www.example.org' -or $base.server_port -ne 443){throw 'Failed link'}
$escaped=$uri.Replace('vless://','vless\://').Replace('www.example','www\.example')
if((Read-CidEndpoint $escaped).uuid -ne $id){throw 'Escaped link'}
$base.listen='0.0.0.0'
$base.detour='direct'
$base.tls.certificate_path='ignored'
$inputFile=@{inbounds=@(@{type='socks'});outbounds=@($base);route=@{final='direct'}}|ConvertTo-Json -Depth 12
$copy=Read-CidEndpoint $inputFile
if($copy.uuid -ne $id -or $copy.listen -or $copy.detour -or $copy.tls.certificate_path -or $copy.route){throw 'Non-dial fields imported'}
foreach($bad in @($uri.Replace('reality','tls'),$uri.Replace('node.example.org','127.0.0.1'),
                   $uri.Replace('tcp','ws'),$uri.Replace($key,'broken'),($uri+'&type=tcp'),
                   ($uri+'&insecure=1'),$uri.Replace($id,'invalid'),$uri.Replace(':443',':0'),
                   $uri.Replace('node.example.org','192.168.65.254'),$uri.Replace('1122','xx'))){
    Assert-CidDenied {Read-CidEndpoint $bad}
}
$base.tls.insecure=$true
Assert-CidDenied {Read-CidEndpoint ($base|ConvertTo-Json -Depth 12)}
$base.tls.insecure=$false
Assert-CidDenied {Read-CidEndpoint (@{outbounds=@($base,$base)}|ConvertTo-Json -Depth 12)}
foreach($ip in 'localhost','::1','10.0.0.1','100.64.0.2','172.31.255.1','169.254.1.2','192.0.2.1','198.18.1.1','127.1','0.0.0.0','255.255.255.255'){
    if(Test-CidIPv4 $ip){throw 'Private or ambiguous literal accepted'}
}
'PASS node import, field allowlist, ambiguous links, private pins and transport rejection'
$guard=@{Privileged=$false;CapDrop=@('ALL');SecurityOpt=@('no-new-privileges:true')}
$net=[pscustomobject]@{Id='fixture';Config=@{Env=@('CID_HOSTRUN=0')};HostConfig=$guard+@{
    PortBindings=@{'3000/tcp'=@(@{HostIp='127.0.0.1';HostPort=[string](Get-CidLocalPort)})}
    ReadonlyRootfs=$true;CapAdd=@('CAP_NET_ADMIN');NetworkMode='claude-in-docker_egress'
    Devices=@(@{PathOnHost='/dev/net/tun';PathInContainer='/dev/net/tun'})
};Mounts=@()}
$binding="CID_LOCAL_PORT=$(Get-CidLocalPort)"
$desk=[pscustomobject]@{Config=@{Env=@($binding);User='1000:1000'};HostConfig=$guard+@{NetworkMode='container:fixture'};Mounts=@()}
function New-CidFixtureBind([string]$Path){@{Type='bind';RW=$false;Destination=$Path}}
foreach($path in '/etc/resolv.conf','/run/secrets/node_config','/run/secrets/node_endpoint'){$net.Mounts+=New-CidFixtureBind $path}
foreach($path in '/etc/resolv.conf','/run/secrets/local_verify','/etc/machine-id'){$desk.Mounts+=New-CidFixtureBind $path}
$desk.Mounts+=@(@{Type='volume';Destination='/workspace';Name='cid_workspace_v1'},@{Type='volume';Destination='/home/cid';Name='cid_home_v1'})
# Use the same object shape as docker inspect.
$net,$desk=@($net,$desk)|ConvertTo-Json -Depth 12|ConvertFrom-Json
Assert-CidRuntimePolicy $desk $net local
Assert-CidDenied {Assert-CidRuntimePolicy $desk $net remote}
$desk.Config.Env=@($binding,'CID_RELAY_SAFE=1')
$desk.Mounts+=New-CidFixtureBind '/run/secrets/relay_verify'
Assert-CidRuntimePolicy $desk $net remote
foreach($change in @(
    {$d.Config.User='0:0'},{$d.HostConfig.Privileged=$true},{$g.HostConfig.ReadonlyRootfs=$false},
    {$g.HostConfig.PortBindings.'3000/tcp'[0].HostIp='0.0.0.0'},{$g.HostConfig.CapAdd+=@('SYS_ADMIN')},
    {$d.HostConfig.NetworkMode='host'},{$d.Mounts[-1].Destination='/run/secrets/relay_backend'},
    {$d.Config.Env+=@('CID_LOCAL_PORT=3000')},{$g.HostConfig.PortBindings.'3000/tcp'[0].HostPort='3000'},
    {$g.Config.Env=@('CID_HOSTRUN=1')},{$g.Mounts[0].RW=$true},{$d.Mounts+=New-CidFixtureBind '/run/docker.sock'}
)){
    $g,$d=@($net,$desk)|ConvertTo-Json -Depth 12|ConvertFrom-Json
    & $change
    Assert-CidDenied {Assert-CidRuntimePolicy $d $g remote}
}
$net.Config.Env=@('CID_HOSTRUN=1')
$desk.Config.Env=@($binding,'CID_RELAY_SAFE=0')
$desk.Mounts[-1]=New-CidFixtureBind '/run/secrets/worker_key'
$desk.Mounts+=New-CidFixtureBind '/run/secrets/worker_hosts'
$desk.Mounts+=@{Type='bind';RW=$true;Source='C:\CIDWork\code';Destination='/workspace/code'}
Assert-CidRuntimePolicy $desk $net hostrun
Assert-CidDenied {Assert-CidRuntimePolicy $desk $net remote}
$desk.Config.Env=@($binding,'CID_RELAY_SAFE=1')
$desk.Mounts+=New-CidFixtureBind '/run/secrets/relay_verify'
Assert-CidDenied {Assert-CidRuntimePolicy $desk $net combined}
$desk.Config.Env+='CID_SSH_RELAY=1'
Assert-CidRuntimePolicy $desk $net combined
Assert-CidDenied {Assert-CidRuntimePolicy $desk $net remote}
$desk.Config.Env=@($binding,'CID_RELAY_SAFE=0')
$desk.Mounts=$desk.Mounts[0..($desk.Mounts.Count-2)]
$desk.Mounts[-1].Source='C:\Users'
Assert-CidDenied {Assert-CidRuntimePolicy $desk $net hostrun}
'PASS local / remote / hostrun startup guards and unsafe runtime drift'
& {
    # Fake records only. No access to any installed DPAPI state.
    $root=[IO.Path]::Combine([IO.Path]::GetTempPath(),[guid]::NewGuid().ToString('N'))
    $savedFixture=$null
    function Get-CidActiveState {return $savedFixture}
    $cpuDesk=@{Name='/claude-in-docker-desktop-1';HostConfig=@{DeviceRequests=$null}}
    $gpuDesk=@{Name=$cpuDesk.Name;HostConfig=@{DeviceRequests=@(@{Driver='nvidia'})}}
    $netOnly=@{Name='/claude-in-docker-net-1'}
    if(Resolve-CidCpuMode -Stack @()){throw 'Fresh hardware defaults changed'}
    if(!(Resolve-CidCpuMode -Stack @($netOnly))){throw 'Incomplete installation must not gain a GPU'}
    if(!(Resolve-CidCpuMode -Stack @($netOnly,$cpuDesk)) -or (Resolve-CidCpuMode -Stack @($gpuDesk))){throw 'Hardware choice lost'}
    if(!(Resolve-CidCpuMode -Stack @($gpuDesk) -Cpu) -or (Resolve-CidCpuMode -Stack @($cpuDesk) -Gpu)){throw 'Explicit switch ignored'}
    Assert-CidDenied {Resolve-CidCpuMode -Stack @($cpuDesk) -Cpu -Gpu}
    Assert-CidDenied {Resolve-CidCpuMode -Stack @($cpuDesk,$gpuDesk)}
    foreach($savedFixture in @(@{cpu=$true},@{version=1},@{cpu='false'})){
        if(!(Resolve-CidCpuMode -Stack @())){throw 'Uncertain recovery must not enable GPU'}
    }
    $savedFixture=@{cpu=$false}
    if(Resolve-CidCpuMode -Stack @($netOnly)){throw 'Missing desktop lost saved GPU choice'}
    if(!(Resolve-CidCpuMode -Stack @($cpuDesk))){throw 'Current CPU selection overridden'}
}
'PASS preserve CPU/GPU and safe fallback during recovery'
