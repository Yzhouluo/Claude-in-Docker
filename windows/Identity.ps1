#requires -Version 7
# High-entropy machine credentials stay in the owner-only Windows directory.
function New-CidRandomHex([int]$Size){
    [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes($Size)).ToLowerInvariant()
}
function Write-CidAtomic([string]$Path,[string]$Text){
    $tmp=$Path+'.'+[Guid]::NewGuid().ToString('N')+'.part'
    try {
        [IO.File]::WriteAllText($tmp,$Text,[Text.UTF8Encoding]::new($false))
        [IO.File]::Move($tmp,$Path,$true)
    } finally { if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)} }
}
function Protect-CidPrivate([string]$Path){
    $id=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $dir=[IO.Directory]::CreateDirectory($Path)
    if(($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $dir.FullName -ne [IO.Path]::GetFullPath($Path)){throw 'Private storage cannot be a link'}
    $current=[IO.FileSystemAclExtensions]::GetAccessControl($dir,[Security.AccessControl.AccessControlSections]::Owner)
    $allowed=@($id.Value,'S-1-5-18','S-1-5-32-544')
    if($current.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $allowed){throw 'Private directory belongs to another user'}
    # Only set the DACL. Reapplying an entire security descriptor through
    # Set-Acl can request SeSecurityPrivilege on an already protected folder.
    $rules=[Security.AccessControl.DirectorySecurity]::new()
    $rules.SetAccessRuleProtection($true,$false)
    foreach($sid in $allowed){
        $rules.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
            [Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    }
    [IO.FileSystemAclExtensions]::SetAccessControl($dir,$rules)
    $actual=[IO.FileSystemAclExtensions]::GetAccessControl($dir,[Security.AccessControl.AccessControlSections]::Access)
    $aces=@($actual.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    if(!$actual.AreAccessRulesProtected -or $aces.Count -ne $allowed.Count -or
       (Compare-Object -ReferenceObject $allowed -DifferenceObject @($aces.IdentityReference.Value))){throw 'Private directory ACL mismatch'}
    foreach($ace in $aces){
        if($ace.AccessControlType -ne 'Allow' -or $ace.FileSystemRights -ne 'FullControl' -or $ace.IsInherited -or
           [int]$ace.InheritanceFlags -ne 3 -or [int]$ace.PropagationFlags -ne 0){throw 'Unsafe directory permissions'}
    }
}
function Write-CidVerifier([string]$Source,[string]$Destination){
    $password=[IO.File]::ReadAllText($Source).Trim()
    if($password -cnotmatch '\A[0-9a-f]{48,64}\z'){throw 'Expected generated machine credential, not a human password'}
    $verifier=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::ASCII.GetBytes($password))).ToLowerInvariant()
    if(![IO.File]::Exists($Destination) -or [IO.File]::ReadAllText($Destination) -cne $verifier){Write-CidAtomic $Destination $verifier}
}
function Initialize-CidIdentity{
    $dir=Join-Path $root local/secrets
    Write-CidVerifier "$dir/desktop-password" "$dir/local.sha256"
    Write-CidVerifier "$dir/relay-backend" "$dir/backend.sha256"
    $idFile=Join-Path $dir machine-id
    if(!(Test-Path -LiteralPath $idFile)){
        $id=[guid]::NewGuid().ToString('N')
        Write-CidAtomic $idFile ($id+[char]10)
    }
    $id=[IO.File]::ReadAllText($idFile).Trim()
    if($id -cnotmatch '^[a-f0-9]{32}$' -or $id -eq ('0'*32)){throw 'Invalid private instance ID'}
    # Do not derive the externally visible hostname from the machine ID.
    $cfg=Join-Path $root .env
    if(!(Test-Path -LiteralPath $cfg)){Copy-Item -LiteralPath "$root/.env.example" -Destination $cfg}
    $state=[IO.File]::ReadAllText($cfg)
    if($state -notmatch '(?m)^CID_HOSTNAME='){
        Write-CidAtomic $cfg ($state.TrimEnd()+[char]10+'CID_HOSTNAME=cid-'+(New-CidRandomHex 5)+[char]10)
    }
}
function Test-CidIdentity{
    $path=Join-Path $root local/secrets/machine-id
    $expected=[IO.File]::ReadAllText($path).Trim()
    $actual=docker exec claude-in-docker-desktop-1 cat /etc/machine-id
    if($LASTEXITCODE -or $expected -cne $actual -or $expected -cnotmatch '^[0-9a-f]{32}$'){throw 'Unexpected installation identity'}
    docker exec -u 1000 claude-in-docker-desktop-1 sh -ec 'test ! -e /run/secrets/desktop_password; test ! -e /run/secrets/relay_backend; test ! -e /run/secrets/node_config; test ! -e /run/secrets/node_endpoint; test ! -S /var/run/docker.sock; test -r /run/secrets/local_verify; test ! -w /etc/machine-id; test -S /tmp/cid-runtime/cid-ime.sock; test "$(id -u)" = 1000; if test "$CID_SUDO" = 1; then test "$(sudo -n id -u)" = 0; else grep -q "^NoNewPrivs:.*1" /proc/self/status; fi; grep -q "^CapEff:.*0000000000000000" /proc/self/status'
    if($LASTEXITCODE){throw 'Unexpected desktop boundary or IME service unavailable'}
    'Verified persistent identity, app privileges, private credentials and IME bridge'
}
