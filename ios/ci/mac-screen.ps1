# Shows the screen of Codemagic's Mac (the "Try ReThink on an iPhone simulator (VNC)" build) in RealVNC
# Connect (or the older RealVNC Viewer), with everything sent through an encrypted SSH connection.
#
# Apple's screen sharing only encrypts the login for viewers other than Apple's own, so the screen and
# your clicks and keys would otherwise cross the internet unencrypted. Here RealVNC connects to a port on
# this PC that only this PC can reach (127.0.0.1); SSH carries it, encrypted, to the Mac's screen sharing.
# Nothing else on your network or the internet can use that port, and it closes when RealVNC
# disconnects.
#
# Give it the SSH line from the build page ("Explore build machine via SSH or VNC client"), in quotes:
#   powershell -ExecutionPolicy Bypass -File ios\ci\mac-screen.ps1 -Access "curl https://api.codemagic.io/...ssh_access_script.sh | bash"
# It reads the Mac's address and the build's own key from Codemagic's script without running it, keeps the
# key readable only by you, and deletes it when RealVNC disconnects. Then log in to the Mac with the VNC
# password shown on the same page.
param(
    # The SSH line from the build page, or just its https://api.codemagic.io/... address.
    [string] $Access = "",
    # Or give the details yourself:
    [string] $HostName = "",
    [int] $Port = 0,
    [string] $User = "builder",
    [string] $KeyFile = "",
    [int] $RemoteVncPort = 5900,
    # Only show what would run.
    [switch] $DryRun
)
$ErrorActionPreference = "Stop"

# Windows' own SSH client and curl (other copies on PATH may differ).
$ssh = Join-Path $env:WINDIR "System32\OpenSSH\ssh.exe"
$curl = Join-Path $env:WINDIR "System32\curl.exe"
if (-not (Test-Path $ssh)) { throw "Windows' SSH client isn't installed ($ssh)." }

# RealVNC Connect 8 (rvncconnect.exe) replaced RealVNC Viewer (vncviewer.exe); either will do.
$viewer = $null
foreach ($name in @("rvncconnect.exe", "vncviewer.exe")) {
    foreach ($dir in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($dir -and (Test-Path (Join-Path $dir "RealVNC"))) {
            $found = Get-ChildItem (Join-Path $dir "RealVNC") -Recurse -Filter $name -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { $viewer = $found.FullName; break }
        }
    }
    if ($viewer) { break }
}
if (-not $viewer -and -not $DryRun) { throw "RealVNC Connect isn't installed." }

# Codemagic's SSH details: only ever read from Codemagic's own address, never run.
$buildKey = $null
if ($Access) {
    $url = [regex]::Match($Access, 'https://api\.codemagic\.io/[^\s|"''<>]+').Value
    if (-not $url) { throw "That isn't the SSH line from a Codemagic build page." }
    $script = (& $curl -sS --fail --max-time 30 --proto =https $url) -join "`n"
    if ($LASTEXITCODE -ne 0 -or -not $script) { throw "Couldn't read the SSH details from Codemagic: is the build still running?" }
    $buildKey = [regex]::Match($script, '-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]+?-----END [A-Z ]*PRIVATE KEY-----').Value
    $target = [regex]::Match($script, '-p\s+(\d+)\s+([A-Za-z0-9_.-]+)@([A-Za-z0-9.-]+)')
    if (-not $buildKey -or -not $target.Success) { throw "Codemagic's SSH details weren't in the form expected." }
    $Port = [int]$target.Groups[1].Value
    $User = $target.Groups[2].Value
    $HostName = $target.Groups[3].Value
}
if (-not $HostName -or -not $Port) { throw "Give -Access (the SSH line from the build page), or -HostName and -Port." }

# A free port on this PC, reachable only from this PC.
$busy = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | ForEach-Object { $_.Port }
$local = 5901..5999 | Where-Object { $busy -notcontains $_ } | Select-Object -First 1
if (-not $local) { throw "No free port between 5901 and 5999." }

# Each build is a new Mac with a new identity, so its key is remembered for this session only.
$id = [guid]::NewGuid().ToString("N")
$knownHosts = Join-Path $env:TEMP "rethink-mac-known_hosts-$id"
if ($buildKey) { $KeyFile = Join-Path $env:TEMP "rethink-mac-key-$id" }

$sshArgs = @(
    "-N",                                                  # no remote commands: only carry the screen
    "-L", "127.0.0.1:${local}:127.0.0.1:$RemoteVncPort",   # only this PC can use the local end
    "-p", "$Port",
    "-o", "ExitOnForwardFailure=yes",
    "-o", "GatewayPorts=no",
    "-o", "ForwardAgent=no",
    "-o", "ForwardX11=no",
    "-o", "ServerAliveInterval=30",
    "-o", "ServerAliveCountMax=3",
    "-o", "StrictHostKeyChecking=accept-new",
    "-o", "UserKnownHostsFile=`"$knownHosts`""
)
if ($KeyFile) { $sshArgs += @("-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes", "-i", "`"$KeyFile`"") }
$sshArgs += "$User@$HostName"
$viewerArgs = "127.0.0.1::$local"

if ($DryRun) {
    "Would run:"
    "  $ssh $($sshArgs -join ' ')"
    "  $(if ($viewer) { $viewer } else { 'rvncconnect.exe' }) $viewerArgs"
    return
}

$tunnel = $null
try {
    if ($buildKey) {
        # The build's key: an empty file made readable only by you first, then the key written into it.
        New-Item -ItemType File -Path $KeyFile -Force | Out-Null
        $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        & icacls $KeyFile /inheritance:r /grant:r "*${me}:F" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Couldn't make the key file private." }
        [System.IO.File]::WriteAllText($KeyFile, (($buildKey -replace "`r", "") + "`n"))
    }

    Write-Host "Opening the encrypted connection to Codemagic's Mac ($HostName, SSH port $Port)..."
    $tunnel = Start-Process -FilePath $ssh -ArgumentList $sshArgs -NoNewWindow -PassThru
    $null = $tunnel.Handle   # keeps the exit code readable after SSH stops
    $ready = $false
    for ($i = 0; $i -lt 120; $i++) {
        if ($tunnel.HasExited) { throw "SSH stopped (exit code $($tunnel.ExitCode)): check that the build is still running." }
        $listening = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() |
            Where-Object { $_.Port -eq $local -and $_.Address.ToString() -eq "127.0.0.1" }
        if ($listening) { $ready = $true; break }
        Start-Sleep -Milliseconds 500
    }
    if (-not $ready) { throw "The encrypted connection didn't come up within a minute." }

    # Check the Mac's screen sharing answers through it before opening RealVNC.
    $answer = ""
    for ($i = 0; $i -lt 10 -and -not $answer.StartsWith("RFB "); $i++) {
        try {
            $probe = New-Object System.Net.Sockets.TcpClient("127.0.0.1", $local)
            $probe.ReceiveTimeout = 5000
            $buffer = New-Object byte[] 12
            $read = $probe.GetStream().Read($buffer, 0, 12)
            $answer = [System.Text.Encoding]::ASCII.GetString($buffer, 0, $read)
            $probe.Close()
        } catch { Start-Sleep -Seconds 1 }
    }
    if (-not $answer.StartsWith("RFB ")) { throw "The Mac's screen sharing didn't answer through the encrypted connection." }
    Write-Host "Connected to the Mac's screen sharing ($($answer.Trim()))."

    Write-Host "RealVNC will warn that the connection isn't encrypted: that's only its own layer; SSH is"
    Write-Host "encrypting all of it. Log in with the VNC password from the build page."
    Write-Host "RealVNC Connect needs you signed in to your RealVNC account. If it wasn't, sign in, then type"
    Write-Host "this address into its search/connect box:  127.0.0.1::$local"
    Start-Process -FilePath $viewer -ArgumentList $viewerArgs | Out-Null
    # RealVNC Connect hands the connection to its main window and the copy started here exits, so the
    # tunnel follows the connection instead: it waits up to 10 minutes for RealVNC to connect, then stays
    # while RealVNC is connected (and 20 seconds more, for a reconnect).
    $connected = { [bool](Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort $local -State Established -ErrorAction SilentlyContinue) }
    $deadline = (Get-Date).AddMinutes(10)
    while (-not $tunnel.HasExited -and -not (& $connected) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1 }
    if (& $connected) {
        $lastSeen = Get-Date
        while (-not $tunnel.HasExited -and ((Get-Date) - $lastSeen).TotalSeconds -lt 20) {
            if (& $connected) { $lastSeen = Get-Date }
            Start-Sleep -Seconds 1
        }
        Write-Host "RealVNC disconnected$(if ($tunnel.HasExited) { ' (the Mac closed the connection: has the build ended?)' })."
    } elseif ($tunnel.HasExited) {
        Write-Host "SSH stopped (exit code $($tunnel.ExitCode)): has the build ended?"
    } else {
        Write-Host "RealVNC didn't connect within 10 minutes."
    }
}
finally {
    if ($tunnel -and -not $tunnel.HasExited) { Stop-Process -Id $tunnel.Id -Force -ErrorAction SilentlyContinue }
    if ($buildKey) { Remove-Item $KeyFile -Force -ErrorAction SilentlyContinue }
    Remove-Item $knownHosts -Force -ErrorAction SilentlyContinue
    Write-Host "Closed: the port on this PC is gone$(if ($buildKey) { ' and the build''s key is deleted' })."
}
