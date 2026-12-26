[CmdletBinding()]
param(
    [string]$Origin = '',
    [string]$SshHost = '',
    [int]$Port = 47645,
    [string]$Project = '',
    [string]$FixKeyAcl = '',
    [switch]$Web,
    [switch]$WithCloudflared,
    [switch]$NoDesktop,
    [switch]$Help
)

$ErrorActionPreference = 'Stop'

function Show-Usage {
    @'
Usage: setup-windows-fixed-domain.ps1 -Origin <https://sub.example.com> -SshHost <ssh-alias> [options]

Options:
  -Origin <url>        Public HTTPS origin configured on your reverse proxy (required)
  -SshHost <alias>     Host alias in %USERPROFILE%\.ssh\config with RemoteForward (required)
  -Port <port>         Local serve port matching SSH RemoteForward & Nginx upstream (default: 47645)
  -Project <path>      Optional project directory to register as default workspace
  -FixKeyAcl <path>    Optional private key path; fixes Windows ACLs via icacls for OpenSSH
  -Web                 Also install optional headless web preview plugin (plugins/web)
  -WithCloudflared     Also download cloudflared (skipped by default in fixed-domain mode)
  -NoDesktop           Skip Desktop Companion extras and Desktop shortcut
  -Help                Show this help message
'@ | Write-Host
}

if ($Help -or [string]::IsNullOrWhiteSpace($Origin) -or [string]::IsNullOrWhiteSpace($SshHost)) {
    Show-Usage
    if ($Help) { exit 0 }
    exit 1
}

$Origin = $Origin.Trim().TrimEnd('/')
if ($Origin -notmatch '^https://') {
    throw "-Origin must start with https:// (got: $Origin)"
}
if ($Port -lt 1024 -or $Port -gt 65535) {
    throw "-Port must be between 1024 and 65535 (got: $Port)"
}

function Get-SshRemoteForwards([string]$Alias) {
    $sshExe = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe'
    if (!(Test-Path -LiteralPath $sshExe)) { $sshExe = 'ssh.exe' }
    $dump = & $sshExe -G $Alias 2>$null
    if ($LASTEXITCODE -ne 0) {
        throw "ssh -G $Alias failed; fix %USERPROFILE%\.ssh\config before setup."
    }
    $forwards = @()
    foreach ($line in $dump) {
        if ($line -match '^remoteforward\s+(.+)$') {
            $forwards += $Matches[1].Trim()
        }
    }
    return $forwards
}

$remoteForwards = @(Get-SshRemoteForwards $SshHost)
if (!$remoteForwards.Count) {
    throw "SSH host '$SshHost' has no RemoteForward. Expected RemoteForward 127.0.0.1:${Port} 127.0.0.1:${Port}."
}
$matchedForward = $false
foreach ($spec in $remoteForwards) {
    if ($spec -match "(?:^|:)(\d+)\s+\S+:(\d+)$") {
        $remotePort = [int]$Matches[1]
        $localPort = [int]$Matches[2]
        if ($localPort -eq $Port -and $remotePort -eq $Port) { $matchedForward = $true }
        elseif ($localPort -eq $Port -or $remotePort -eq $Port) {
            throw "Port $Port does not match SSH RemoteForward '$spec' on host '$SshHost'."
        }
    }
}
if (!$matchedForward) {
    throw "Port $Port does not match any SSH RemoteForward on host '$SshHost': $($remoteForwards -join ', ')"
}
if ($Project -and !(Test-Path -LiteralPath $Project -PathType Container)) {
    throw "Project directory does not exist: $Project"
}

$scriptDir = $PSScriptRoot
$repoRoot = (Resolve-Path (Join-Path $scriptDir '..\..')).Path
$bootstrapScript = Join-Path $repoRoot 'scripts\bootstrap.ps1'
if (!(Test-Path -LiteralPath $bootstrapScript)) {
    throw "Cannot find bootstrap.ps1 at $bootstrapScript"
}

# 1. Optional SSH key ACL fix for Windows OpenSSH
if ($FixKeyAcl) {
    if (!(Test-Path -LiteralPath $FixKeyAcl -PathType Leaf)) {
        throw "Key file not found for -FixKeyAcl: $FixKeyAcl"
    }
    Write-Host "[setup] Restricting ACL on SSH key: $FixKeyAcl" -ForegroundColor Cyan
    & icacls.exe $FixKeyAcl /inheritance:r /grant:r "$($env:USERNAME):(R)" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "icacls failed with exit code $LASTEXITCODE"
    }
}

# 2. Install gemini-bridge from local repo (dependencies fetched online)
$bootstrapParams = @{
    SourceDir = $repoRoot
}
if ($Web) { $bootstrapParams['Web'] = $true }
if (!$WithCloudflared) { $bootstrapParams['SkipCloudflared'] = $true }
if ($NoDesktop) {
    $bootstrapParams['NoDesktop'] = $true
    $bootstrapParams['NoShortcut'] = $true
}

Write-Host "[setup] Installing gemini-bridge from $repoRoot ..." -ForegroundColor Cyan
& $bootstrapScript @bootstrapParams

$installDir = if ($env:GEMINI_BRIDGE_INSTALL_DIR) { $env:GEMINI_BRIDGE_INSTALL_DIR } else { Join-Path $env:LOCALAPPDATA 'GeminiBridge\install' }
$bridgeExe = Join-Path $installDir 'venv\Scripts\gemini-bridge.exe'
if (!(Test-Path -LiteralPath $bridgeExe)) {
    $altExe = Join-Path $installDir 'bin\gemini-bridge.exe'
    if (Test-Path -LiteralPath $altExe) {
        $bridgeExe = $altExe
    } else {
        throw "gemini-bridge.exe not found under $installDir"
    }
}

# 3. Copy unpacked Chromium extension to %USERPROFILE%\Documents\gemini-bridge-extension
$extCandidates = @(
    (Join-Path $env:LOCALAPPDATA 'GeminiBridge\extension\chromium'),
    (Join-Path $installDir 'extension\chromium')
)
$extSrc = $extCandidates | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'manifest.json') } | Select-Object -First 1
$extDoc = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'gemini-bridge-extension'
$extHint = $extSrc
if ($extSrc) {
    try {
        if (Test-Path -LiteralPath $extDoc) { Remove-Item -LiteralPath $extDoc -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $extDoc | Out-Null
        Copy-Item -Path (Join-Path $extSrc '*') -Destination $extDoc -Recurse -Force
        $extHint = $extDoc
        Write-Host "[setup] Copied Chromium extension to: $extDoc" -ForegroundColor Cyan
    } catch {
        Write-Warning "Could not copy extension to $extDoc. Load directly from: $extSrc"
    }
}

# 4. Optionally register default project
if ($Project) {
    Write-Host "[setup] Registering default project: $Project" -ForegroundColor Cyan
    & $bridgeExe add $Project --default
    if ($LASTEXITCODE -ne 0) { throw "gemini-bridge add exited with code $LASTEXITCODE" }
}

# 5. Stage watchdog scripts & register user-level Scheduled Tasks (auto-restart on disconnect/logon)
$baseDataDir = Join-Path $env:LOCALAPPDATA 'GeminiBridge'
$runtimeScriptsDir = Join-Path $baseDataDir 'scripts'
$logsDir = Join-Path $baseDataDir 'logs'
New-Item -ItemType Directory -Force -Path $runtimeScriptsDir, $logsDir | Out-Null

$serveLoopDst = Join-Path $runtimeScriptsDir 'run-serve-loop.ps1'
$tunnelLoopDst = Join-Path $runtimeScriptsDir 'run-tunnel-loop.ps1'
$healthLoopDst = Join-Path $runtimeScriptsDir 'run-health-loop.ps1'
Copy-Item -LiteralPath (Join-Path $scriptDir 'loop-common.ps1') -Destination (Join-Path $runtimeScriptsDir 'loop-common.ps1') -Force
Copy-Item -LiteralPath (Join-Path $scriptDir 'run-serve-loop.ps1') -Destination $serveLoopDst -Force
Copy-Item -LiteralPath (Join-Path $scriptDir 'run-tunnel-loop.ps1') -Destination $tunnelLoopDst -Force
Copy-Item -LiteralPath (Join-Path $scriptDir 'run-health-loop.ps1') -Destination $healthLoopDst -Force

$serveLog = Join-Path $logsDir 'serve.log'
$tunnelLog = Join-Path $logsDir 'tunnel.log'
$healthLog = Join-Path $logsDir 'health.log'
$healthStatus = Join-Path $logsDir 'health-status.json'
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (!(Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }

function Register-BridgeTask([string]$TaskName, [string]$ArgumentString) {
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($existing) {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    }
    $action = New-ScheduledTaskAction -Execute $psExe -Argument $ArgumentString
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -StartWhenAvailable `
        -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit (New-TimeSpan -Seconds 0) `
        -RestartCount 999 `
        -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings | Out-Null
    Start-ScheduledTask -TaskName $TaskName
}

$serveArgs = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$serveLoopDst`" -BridgeExe `"$bridgeExe`" -Port $Port -Origin `"$Origin`" -SshHost `"$SshHost`" -LogFile `"$serveLog`""
$tunnelArgs = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$tunnelLoopDst`" -SshHost `"$SshHost`" -LogFile `"$tunnelLog`""
$healthArgs = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$healthLoopDst`" -BridgeExe `"$bridgeExe`" -Port $Port -Origin `"$Origin`" -SshHost `"$SshHost`" -LogFile `"$healthLog`" -StatusFile `"$healthStatus`""

Register-BridgeTask -TaskName 'GeminiBridge-Serve' -ArgumentString $serveArgs
Register-BridgeTask -TaskName 'GeminiBridge-Tunnel' -ArgumentString $tunnelArgs
Register-BridgeTask -TaskName 'GeminiBridge-Health' -ArgumentString $healthArgs

Start-Sleep -Seconds 3
Get-ScheduledTask -TaskName 'GeminiBridge-Serve', 'GeminiBridge-Tunnel', 'GeminiBridge-Health' | Format-Table TaskName, State -AutoSize

Write-Host ''
Write-Host '============================================================' -ForegroundColor Green
Write-Host '  Gemini Bridge fixed-domain setup complete (Windows)!' -ForegroundColor Green
Write-Host '============================================================' -ForegroundColor Green
Write-Host "  MCP URL:    $Origin/mcp"
Write-Host "  Local port: 127.0.0.1:$Port"
Write-Host "  SSH host:   $SshHost"
if ($extHint) { Write-Host "  Extension:  $extHint" }
Write-Host "  Logs:       $logsDir"
Write-Host ''
Write-Host 'Next steps:' -ForegroundColor Cyan
if ($extHint) {
    Write-Host "  1. In Chrome/Edge: open chrome://extensions -> Developer mode -> Load unpacked -> select:"
    Write-Host "       $extHint"
}
Write-Host '  2. In Gemini Web: open https://gemini.google.com/apps -> Connected Apps -> Custom'
Write-Host "     Paste: $Origin/mcp (leave Client ID / Client Secret empty)"
Write-Host "  3. Run: gemini-bridge approve <PAIRING_CODE>"
Write-Host "  4. Manage anytime: powershell -ExecutionPolicy Bypass -File `"$scriptDir\manage.ps1`" status"
Write-Host ''
