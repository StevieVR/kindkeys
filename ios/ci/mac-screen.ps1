# Shows the screen of Codemagic's Mac (the "Try ReThink on an iPhone simulator (VNC)" build) in RealVNC
# Viewer, with everything sent through an encrypted SSH connection.
#
# Apple's screen sharing only encrypts the login for viewers other than Apple's own, so the screen and
# your clicks and keys would otherwise cross the internet unencrypted. Here RealVNC Viewer connects to a
# port on this PC that only this PC can reach (127.0.0.1); SSH carries it, encrypted, to the Mac's screen
# sharing. Nothing else on your network or the internet can use that port, and it closes when the Viewer
# does.
#
# Use the SSH details on the build page ("Explore build machine via SSH or VNC/RDP client"), e.g.:
#   powershell -ExecutionPolicy Bypass -File ios\ci\mac-screen.ps1 -HostName 192.0.2.10 -Port 16544
# Then log in to the Mac with the VNC username and password shown on the same page.
param(
    [Parameter(Mandatory = $true)] [string] $HostName,
    [Parameter(Mandatory = $true)] [int] $Port,
    [string] $User = "builder",
    # The build's own SSH key, if Codemagic gives one as a file.
    [string] $KeyFile = "",
    [int] $RemoteVncPort = 5900,
    # Only show what would run.
    [switch] $DryRun
)
$ErrorActionPreference = "Stop"

# Windows' own SSH client (other copies on PATH may differ).
$ssh = Join-Path $env:WINDIR "System32\OpenSSH\ssh.exe"
if (-not (Test-Path $ssh)) { throw "Windows' SSH client isn't installed ($ssh)." }

$viewer = $null
foreach ($dir in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
    if ($dir -and (Test-Path (Join-Path $dir "RealVNC"))) {
        $found = Get-ChildItem (Join-Path $dir "RealVNC") -Recurse -Filter "vncviewer.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { $viewer = $found.FullName; break }
    }
}
if (-not $viewer -and -not $DryRun) { throw "RealVNC Viewer isn't installed." }

# A free port on this PC, reachable only from this PC.
$busy = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | ForEach-Object { $_.Port }
$local = 5901..5999 | Where-Object { $busy -notcontains $_ } | Select-Object -First 1
if (-not $local) { throw "No free port between 5901 and 5999." }

# Each build is a new Mac with a new identity, so its key is remembered for this session only.
$knownHosts = Join-Path $env:TEMP ("rethink-mac-known_hosts-" + [guid]::NewGuid().ToString("N"))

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
if ($KeyFile) { $sshArgs += @("-o", "IdentitiesOnly=yes", "-i", "`"$KeyFile`"") }
$sshArgs += "$User@$HostName"
$viewerArgs = "127.0.0.1::$local"

if ($DryRun) {
    "Would run:"
    "  $ssh $($sshArgs -join ' ')"
    "  $(if ($viewer) { $viewer } else { 'vncviewer.exe' }) $viewerArgs"
    return
}

Write-Host "Opening the encrypted connection to Codemagic's Mac ($HostName, SSH port $Port)..."
Write-Host "If SSH asks for a password, it's the one on the build page."
$tunnel = Start-Process -FilePath $ssh -ArgumentList $sshArgs -NoNewWindow -PassThru
try {
    $ready = $false
    for ($i = 0; $i -lt 120; $i++) {
        if ($tunnel.HasExited) { throw "SSH stopped (exit code $($tunnel.ExitCode)): check the host, port and that the build is still running." }
        $listening = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() |
            Where-Object { $_.Port -eq $local -and $_.Address.ToString() -eq "127.0.0.1" }
        if ($listening) { $ready = $true; break }
        Start-Sleep -Milliseconds 500
    }
    if (-not $ready) { throw "The encrypted connection didn't come up within a minute." }
    Write-Host "Connected. RealVNC Viewer will warn that the connection isn't encrypted: that's only its own"
    Write-Host "layer; SSH is encrypting all of it. Log in with the VNC username and password from the build page."
    $view = Start-Process -FilePath $viewer -ArgumentList $viewerArgs -PassThru
    $view.WaitForExit()
}
finally {
    if (-not $tunnel.HasExited) { Stop-Process -Id $tunnel.Id -Force -ErrorAction SilentlyContinue }
    Remove-Item $knownHosts -Force -ErrorAction SilentlyContinue
    Write-Host "Closed: the port on this PC is gone."
}
